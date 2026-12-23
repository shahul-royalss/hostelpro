/**
 * PayU: the signed checkout form, and the server-to-server questions that say what happened.
 *
 * A page return and a webhook are only hints. Every state in the database comes from readPayment()
 * or readRefunds() on a reply that this server asked PayU for.
 */

export interface PayuAccount {
  key: string;
  salt: string;
  live: boolean;
}

/** Null until both secrets are set. PAYU_MODE=test uses PayU's test servers. */
export function payuAccount(env: (name: string) => string | undefined = (n) => Deno.env.get(n)): PayuAccount | null {
  const key = env("PAYU_MERCHANT_KEY")?.trim();
  const salt = env("PAYU_MERCHANT_SALT")?.trim();
  if (!key || !salt) return null;
  return { key, salt, live: env("PAYU_MODE")?.trim().toLowerCase() !== "test" };
}

export async function digest(text: string, algorithm = "SHA-512"): Promise<string> {
  const bytes = await crypto.subtle.digest(algorithm, new TextEncoder().encode(text));
  return Array.from(new Uint8Array(bytes), (b) => b.toString(16).padStart(2, "0")).join("");
}

/** Says which PayU account took a payment, without storing the key. */
export const accountDigest = (a: PayuAccount) => digest(`${a.live ? "live" : "test"}:${a.key}`, "SHA-256");

/** The last part of the webhook address. PayU does not sign dispute messages, so the address itself is the proof. */
export const webhookKey = async (a: PayuAccount) => (await digest(`webhook|${a.salt}`, "SHA-256")).slice(0, 32);

export const rupeesText = (paise: number) => (paise / 100).toFixed(2);

/** "5000", "5000.0" and "5000.00" are 500000. Anything that is not plain money is null. */
export function toPaise(value: unknown): number | null {
  const m = /^(\d{1,10})(?:\.(\d{1,2})0*)?$/.exec(String(value ?? "").trim());
  return m ? Number(m[1]) * 100 + Number((m[2] ?? "").padEnd(2, "0")) : null;
}

const object = (v: unknown): Record<string, unknown> =>
  v && typeof v === "object" && !Array.isArray(v) ? v as Record<string, unknown> : {};
const text = (v: unknown) => typeof v === "string" || typeof v === "number" ? String(v).trim() : "";

// ───────────────────────── Checkout form ─────────────────────────

export interface Payer {
  firstname: string;
  email: string;
  phone: string;
}

/** The payer's details in the shape PayU accepts, or the one that is missing. */
export function payerOf(p: { name?: unknown; email?: unknown; phone?: unknown }): Payer | { missing: "email" | "phone" } {
  const email = text(p.email).toLowerCase();
  if (email.length > 150 || !/^[^|@\s]+@[^|@\s]+\.[^|@\s]+$/.test(email)) return { missing: "email" };
  const phone = text(p.phone).replace(/\D/g, "").replace(/^(?:0|91)(?=\d{10}$)/, "");
  if (!/^[6-9]\d{9}$/.test(phone)) return { missing: "phone" };
  const firstname = text(p.name).replace(/[^\p{L}\p{M}\p{N} .]/gu, " ").trim().split(/\s+/)[0].slice(0, 60);
  return { firstname: firstname || "Customer", email, phone };
}

export interface FormOrder {
  txn_id: string;
  purpose: "rent" | "plan";
  amount_paise: number;
  month?: string | null;
  plan_id?: string | null;
  hostel_id: string;
  child_key?: string | null;
}

/** All of one payment to one child account. The parts must add up to the payment. */
export function splitOf(txnId: string, childKey: string, paise: number) {
  return {
    type: "absolute",
    splitInfo: { [childKey]: { aggregatorSubTxnId: `${txnId}S`, aggregatorSubAmt: rupeesText(paise) } },
  };
}

/** The fields to POST to PayU's payment page, signed with the salt that never leaves this server. */
export async function checkoutForm(a: PayuAccount, o: FormOrder, payer: Payer, returnUrl: string) {
  const amount = rupeesText(o.amount_paise);
  const productinfo = o.purpose === "rent" ? `Rent ${o.month}` : `Apnivaas plan ${o.plan_id}`;
  const udf1 = `PG${o.hostel_id.replaceAll("-", "")}`;
  const split = o.child_key ? JSON.stringify(splitOf(o.txn_id, o.child_key, o.amount_paise)) : null;
  // key|txnid|amount|productinfo|firstname|email|udf1|udf2..udf5|five empty|SALT[|splitRequest]
  const signed = [a.key, o.txn_id, amount, productinfo, payer.firstname, payer.email, udf1, ...Array(9).fill(""), a.salt];
  if (split) signed.push(split);
  if (signed.slice(0, 7).some((v) => v.includes("|"))) throw new Error("A checkout value contains a separator.");
  const fields: Record<string, string> = {
    key: a.key,
    txnid: o.txn_id,
    amount,
    productinfo,
    ...payer,
    udf1,
    surl: returnUrl,
    furl: returnUrl,
    hash: await digest(signed.join("|")),
  };
  if (o.purpose === "rent") fields.enforce_paymethod = "upi";
  if (split) fields.splitRequest = split;
  return { action: `https://${a.live ? "secure" : "test"}.payu.in/_payment`, fields };
}

// ───────────────────────── Server-to-server ─────────────────────────

/** One PayU web-service command. vars are var1, var2 and so on; undefined ones are left out. */
export async function command(a: PayuAccount, name: string, ...vars: (string | undefined)[]): Promise<Record<string, unknown>> {
  const body = new URLSearchParams({
    key: a.key,
    command: name,
    hash: await digest([a.key, name, vars[0], a.salt].join("|")),
  });
  vars.forEach((v, i) => v !== undefined && body.set(`var${i + 1}`, v));
  const res = await fetch(`https://${a.live ? "info" : "test"}.payu.in/merchant/postservice.php?form=2`, {
    method: "POST",
    redirect: "error",
    body,
    signal: AbortSignal.timeout(12_000),
  });
  if (!res.ok) throw new Error(`PayU ${name} answered ${res.status}`);
  return object(await res.json());
}

export type Found =
  | { state: "captured"; payuId: string; bankRef: string; mode: string }
  /** closed: no money was taken, or PayU is returning it. review: a person must look. */
  | { state: "closed" | "review"; note: string }
  /** opened: saw the page, never pressed Pay. waiting: the bank has not answered. missing: PayU never saw it. */
  | { state: "opened" | "waiting" | "missing" };

const CLOSED: Record<string, string> = {
  usercancelled: "Cancelled before paying.",
  bounced: "The payment page was closed.",
  dropped: "The payment page was closed.",
  autorefund: "PayU is returning this money.",
};

/** Asks about up to 25 payments at once; read each one with readPayment(). */
export const askPayments = (a: PayuAccount, txnIds: string[]) => command(a, "verify_payment", txnIds.join("|"));

export function readPayment(reply: Record<string, unknown>, txnId: string, amountPaise: number): Found {
  const row = object(object(reply.transaction_details)[txnId]);
  const status = text(row.status).toLowerCase();
  const detail = text(row.unmappedstatus).toLowerCase();
  // No row at all is an error reply, such as a wrong key, and says nothing about the payment.
  if (!status) throw new Error("PayU did not answer for this payment.");
  if (status === "not found") return { state: "missing" };
  // amt also holds charges added on top for the payer, so the order is compared with transaction_amount.
  if ((row.txnid != null && row.txnid !== txnId) || toPaise(row.transaction_amount ?? row.amt) !== amountPaise) {
    return { state: "review", note: "PayU shows a different amount for this order." };
  }
  if (status === "success" && detail === "captured") {
    const payuId = text(row.mihpayid);
    if (!/^\d{5,30}$/.test(payuId)) return { state: "review", note: "PayU gave no payment ID." };
    return { state: "captured", payuId, bankRef: text(row.bank_ref_num), mode: text(row.mode) };
  }
  if (status === "failure") return { state: "closed", note: CLOSED[detail] ?? "The bank did not approve it." };
  return { state: detail === "initiated" ? "opened" : "waiting" };
}

/** True when PayU accepts the key and salt. A made-up order gives "Not Found"; a wrong salt gives no row. */
export async function accountWorks(a: PayuAccount): Promise<boolean> {
  const probe = `PU${"0".repeat(22)}`;
  try {
    return readPayment(await askPayments(a, [probe]), probe, 100).state === "missing";
  } catch {
    return false;
  }
}

// ───────────────────────── Split settlement ─────────────────────────

export async function splitArrived(a: PayuAccount, payuId: string): Promise<boolean> {
  return text((await command(a, "get_split_info", payuId)).splitStatus).toLowerCase() === "success";
}

/** Splits a captured payment whose split did not happen on its own. Null means it worked. */
export async function splitNow(a: PayuAccount, payuId: string, txnId: string, childKey: string, paise: number): Promise<string | null> {
  const reply = await command(a, "payment_split", JSON.stringify({ ...splitOf(txnId, childKey, paise), payuId }));
  if (text(reply.splitStatus).toLowerCase() === "success" || await splitArrived(a, payuId)) return null;
  return text(reply.error_message) || text(reply.message) || "PayU did not split the payment.";
}

// ───────────────────────── Refunds ─────────────────────────

/** Asks PayU to return the whole payment. PayU refuses a token it has seen, so a repeat cannot pay twice. */
export async function askRefund(
  a: PayuAccount,
  r: { payuId: string; token: string; paise: number; childKey: string | null; reason: string },
): Promise<{ accepted: boolean; requestId: string | null; note: string }> {
  const amount = rupeesText(r.paise);
  const reply = await command(
    a,
    "cancel_refund_transaction",
    r.payuId,
    r.token,
    amount,
    undefined,
    undefined,
    undefined,
    undefined,
    r.childKey ? JSON.stringify({ [r.childKey]: { amount, aggregatorRefundAmount: 0 } }) : undefined,
    JSON.stringify({ refundDetails: { remarks: r.reason.replace(/[^\p{L}\p{M}\p{N} .,-]/gu, " ").slice(0, 80) } }),
  );
  return {
    accepted: text(reply.error_code) === "102",
    requestId: text(reply.request_id) || null,
    note: text(reply.msg).slice(0, 160),
  };
}

export const askRefunds = (a: PayuAccount, txnId: string) => command(a, "getAllRefundsFromTxnIds", txnId);

/** The total PayU has returned for one payment, and what became of the refund we asked for. */
export function readRefunds(reply: Record<string, unknown>, token: string | null) {
  const rows = Object.values(object(reply["Refund Details"])).flat().map(object);
  const refundedPaise = rows.filter((r) => /^success/i.test(text(r.Status)))
    .reduce((sum, r) => sum + (toPaise(r.Amount) ?? 0), 0);
  const ours = rows.find((r) => token && text(r.RefundToken) === token);
  return {
    refundedPaise,
    requestId: text(ours?.RequestID) || null,
    seen: ours !== undefined,
    failed: refundedPaise === 0 && /^fail/i.test(text(ours?.Status)),
  };
}

// ───────────────────────── Settlements to our own bank account ─────────────────────────

export interface Settled {
  payuId: string;
  netPaise: number;
  ref: string;
  on: string;
}

export function readSettlements(reply: unknown): Settled[] {
  const days = object(object(reply).result).data;
  return (Array.isArray(days) ? days : []).map(object).flatMap((s) => {
    const ref = text(s.utrNumber);
    const on = text(s.settlementCompletedDate).slice(0, 10);
    if (!ref || !/^\d{4}-\d\d-\d\d$/.test(on) || on.startsWith("0000")) return [];
    return (Array.isArray(s.transaction) ? s.transaction : []).map(object)
      .filter((t) => t.action === "capture" && /^\d{5,30}$/.test(text(t.payuId)))
      .map((t) => ({ payuId: text(t.payuId), netPaise: Math.round(Number(t.merchantNetAmount) * 100) || 0, ref, on }));
  });
}

/** Settlements completed between two dates (YYYY-MM-DD), three days apart at most. */
export async function askSettlements(a: PayuAccount, from: string, to: string): Promise<Settled[]> {
  const date = new Date().toUTCString();
  const signature = await digest(`|${date}|${a.salt}`);
  const url = `https://${a.live ? "info" : "apitest"}.payu.in/settlement/range?dateFrom=${from}&dateTo=${to}&page=1&pageSize=5000`;
  const res = await fetch(url, {
    redirect: "error",
    headers: {
      Date: date,
      Authorization: `hmac username="${a.key}", algorithm="sha512", headers="date", signature="${signature}"`,
    },
    signal: AbortSignal.timeout(20_000),
  });
  if (!res.ok) throw new Error(`PayU settlements answered ${res.status}`);
  return readSettlements(await res.json());
}
