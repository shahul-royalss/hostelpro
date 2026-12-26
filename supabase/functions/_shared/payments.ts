import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import { type Account, askRefunds, askSettlement, type Found, lookUp, readRefunds, splitArrived } from "./cashfree.ts";

/** The columns of public.online_payments that these functions use. app.online_json() has the same names. */
export interface Payment {
  txn_id: string;
  purpose: "rent" | "plan";
  amount_paise: number;
  state: "open" | "captured" | "closed" | "review";
  /** platform: collected for the owner, and sent on by hand. */
  route: "owner" | "own" | "platform";
  vendor_id: string | null;
  opened_at: string;
  captured_at: string | null;
  cf_payment_id: string | null;
  merchant_digest: string;
  split_state: "pending" | "done" | "failed" | null;
  refund_state: "requested" | "done" | "failed" | null;
  refund_token: string | null;
  refund_at?: string | null;
  refunded_paise?: number;
  /** Only on a row read from the table. */
  settled_on?: string | null;
}

const MINUTE = 60_000;
const ageMs = (iso: string | null) => iso ? Date.now() - Date.parse(iso) : 0;

/** Runs a payment function in the database and throws when it refuses. */
export async function rpc<T = unknown>(db: SupabaseClient, name: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw Object.assign(new Error(`${name}: ${error.message}`), { code: error.code, detail: error.message });
  return data as T;
}

/**
 * Writes what Cashfree said about one payment, and returns the state it now has.
 *
 * A row that Cashfree has no order for is closed after an hour, so an abandoned try does not hold a month
 * for ever. If money arrives for a closed payment later, online_captured() still records it.
 */
export async function record(db: SupabaseClient, p: Pick<Payment, "txn_id" | "amount_paise" | "state" | "opened_at">, found: Found): Promise<Payment["state"]> {
  if (found.state === "captured") {
    await rpc(db, "online_captured", {
      p_txn_id: p.txn_id,
      p_amount_paise: p.amount_paise,
      p_cf_payment_id: found.paymentId,
      p_bank_ref: found.bankRef,
      p_mode: found.mode,
    });
    return "captured";
  }
  if (p.state === "closed") return "closed";
  if (found.state === "review") {
    await rpc(db, "online_review", { p_txn_id: p.txn_id, p_note: found.note });
    return "review";
  }
  const abandoned = found.state === "missing" && ageMs(p.opened_at) > 60 * MINUTE;
  if (found.state !== "closed" && !abandoned) return p.state;
  await rpc(db, "online_closed", { p_txn_id: p.txn_id, p_note: found.state === "closed" ? found.note : "The payment was not started." });
  return "closed";
}

/** Asks Cashfree about one payment and records the answer. */
export async function refresh(db: SupabaseClient, account: Account, p: Payment): Promise<void> {
  if (p.state !== "captured") await record(db, p, await lookUp(account, p.txn_id, p.amount_paise));
  else {
    await checkSplit(db, account, p);
    await checkRefund(db, account, p);
  }
}

/** The split is part of the order. If the owner's vendor is not on it after an hour, a person is told. */
export async function checkSplit(db: SupabaseClient, account: Account, p: Payment): Promise<void> {
  if (!p.vendor_id || p.split_state === "done") return;
  if (await splitArrived(account, p.txn_id, p.vendor_id)) {
    await rpc(db, "online_split_result", { p_txn_id: p.txn_id, p_ok: true });
  } else if (ageMs(p.captured_at) > 60 * MINUTE) {
    await rpc(db, "online_split_result", { p_txn_id: p.txn_id, p_ok: false, p_note: "Cashfree does not show the owner on this payment." });
  }
}

/** Reads the refunds of one payment, including any made in the Cashfree dashboard. */
export async function checkRefund(db: SupabaseClient, account: Account, p: Payment): Promise<void> {
  if (!p.cf_payment_id) return;
  const r = readRefunds(await askRefunds(account, p.txn_id), p.cf_payment_id, p.refund_token);
  if (r.refundedPaise > (p.refunded_paise ?? 0)) {
    await rpc(db, "online_refund_result", {
      p_txn_id: p.txn_id,
      p_state: "done",
      p_refunded_paise: r.refundedPaise,
      p_request_id: r.requestId,
    });
  } else if (p.refund_state === "requested" && (r.failed || (!r.seen && ageMs(p.refund_at ?? null) > 24 * 60 * MINUTE))) {
    await rpc(db, "online_refund_result", {
      p_txn_id: p.txn_id,
      p_state: "failed",
      p_note: r.failed ? "Cashfree could not return the money." : "Cashfree has no record of this refund. Try again.",
    });
  }
}

/** Records when Cashfree paid a payment into the bank. False while it has not. */
export async function checkSettlement(db: SupabaseClient, account: Account, p: Payment): Promise<boolean> {
  if (!p.cf_payment_id) return false;
  const s = await askSettlement(account, p.txn_id, p.cf_payment_id);
  return s !== null && await rpc<boolean>(db, "online_settled", {
    p_cf_payment_id: p.cf_payment_id,
    p_net_paise: s.netPaise,
    p_fee_paise: s.feePaise,
    p_ref: s.ref,
    p_on: s.on,
  });
}
