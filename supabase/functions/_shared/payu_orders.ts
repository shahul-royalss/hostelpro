import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import { askPayments, askRefunds, type Found, type PayuAccount, readPayment, readRefunds, splitArrived } from "./payu.ts";

/** The columns of public.payu_payments that these functions use. app.payu_json() has the same names. */
export interface Payment {
  txn_id: string;
  purpose: "rent" | "plan";
  amount_paise: number;
  state: "open" | "captured" | "closed" | "review";
  route: "owner" | "platform" | "own";
  child_key: string | null;
  opened_at: string;
  captured_at: string | null;
  payu_id: string | null;
  merchant_digest: string;
  split_state: "pending" | "done" | "failed" | null;
  refund_state: "requested" | "done" | "failed" | null;
  refund_token: string | null;
  refund_at?: string | null;
  refunded_paise?: number;
}

const MINUTE = 60_000;
export const ageMs = (iso: string | null) => iso ? Date.now() - Date.parse(iso) : 0;

/** Runs a payment function in the database and throws when it refuses. */
export async function rpc<T = unknown>(db: SupabaseClient, name: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw Object.assign(new Error(`${name}: ${error.message}`), { code: error.code, detail: error.message });
  return data as T;
}

/**
 * Writes what PayU said about one payment, and returns the state it now has.
 *
 * A payment that PayU has never seen is closed after an hour, and one where the payer only looked at
 * the page after a day, so an abandoned try does not hold a month for ever. If money arrives for a
 * closed payment later, payu_captured() still records it.
 */
export async function record(db: SupabaseClient, p: Payment, found: Found): Promise<Payment["state"]> {
  if (found.state === "captured") {
    await rpc(db, "payu_captured", {
      p_txn_id: p.txn_id,
      p_amount_paise: p.amount_paise,
      p_payu_id: found.payuId,
      p_bank_ref: found.bankRef,
      p_mode: found.mode,
    });
    return "captured";
  }
  if (p.state === "closed") return "closed";
  if (found.state === "review") {
    await rpc(db, "payu_review", { p_txn_id: p.txn_id, p_note: found.note });
    return "review";
  }
  const abandoned = (found.state === "missing" && ageMs(p.opened_at) > 60 * MINUTE) ||
    (found.state === "opened" && ageMs(p.opened_at) > 24 * 60 * MINUTE);
  if (found.state !== "closed" && !abandoned) return p.state;
  await rpc(db, "payu_closed", { p_txn_id: p.txn_id, p_note: found.state === "closed" ? found.note : "The payment page was closed." });
  return "closed";
}

/** Asks PayU about up to 25 payments that are not captured yet and records each answer. */
export async function recordAll(db: SupabaseClient, account: PayuAccount, payments: Payment[]): Promise<number> {
  if (!payments.length) return 0;
  const reply = await askPayments(account, payments.map((p) => p.txn_id));
  let failed = 0;
  for (const p of payments) {
    try {
      await record(db, p, readPayment(reply, p.txn_id, p.amount_paise));
    } catch (e) {
      failed++;
      console.error("[payu] could not record", p.txn_id, e instanceof Error ? e.message : "");
    }
  }
  return failed;
}

/** PayU splits a payment soon after it is captured. After an hour without a split a person is told. */
export async function checkSplit(db: SupabaseClient, account: PayuAccount, p: Payment): Promise<void> {
  if (!p.child_key || !p.payu_id || p.split_state === "done") return;
  if (await splitArrived(account, p.payu_id)) {
    await rpc(db, "payu_split_result", { p_txn_id: p.txn_id, p_ok: true });
  } else if (ageMs(p.captured_at) > 60 * MINUTE) {
    await rpc(db, "payu_split_result", { p_txn_id: p.txn_id, p_ok: false, p_note: "PayU did not split this payment." });
  }
}

/** Reads the refunds of one payment, including any made in the PayU dashboard. */
export async function checkRefund(db: SupabaseClient, account: PayuAccount, p: Payment): Promise<void> {
  const r = readRefunds(await askRefunds(account, p.txn_id), p.refund_token);
  if (r.refundedPaise > (p.refunded_paise ?? 0)) {
    await rpc(db, "payu_refund_result", {
      p_txn_id: p.txn_id,
      p_state: "done",
      p_refunded_paise: r.refundedPaise,
      p_request_id: r.requestId,
    });
  } else if (p.refund_state === "requested" && (r.failed || (!r.seen && ageMs(p.refund_at ?? null) > 24 * 60 * MINUTE))) {
    await rpc(db, "payu_refund_result", {
      p_txn_id: p.txn_id,
      p_state: "failed",
      p_note: r.failed ? "PayU could not return the money." : "PayU has no record of this refund. Try again.",
    });
  }
}
