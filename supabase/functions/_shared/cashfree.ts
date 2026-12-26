/**
 * Cashfree Payment Gateway: orders, Easy Split, refunds and the signature on webhooks.
 *
 * A page return, the SDK's answer and a webhook are only hints. Every state in the database comes from
 * lookUp(), splitArrived(), askRefunds() or askSettlement(), which ask Cashfree's own server.
 *
 * Read from Cashfree's API reference on 2026-12-24: https://www.cashfree.com/docs/llms.txt
 */

export interface Account {
  appId: string;
  secret: string;
  live: boolean;
}

/** The version whose requests, answers and webhooks this file was written for. */
const API_VERSION = "2025-01-01";

/** Null until both secrets are set. Only CASHFREE_ENVIRONMENT=sandbox uses Cashfree's test servers. */
export function cashfreeAccount(env: (name: string) => string | undefined = (n) => Deno.env.get(n)): Account | null {
  const appId = env("CASHFREE_APP_ID")?.trim();
  const secret = env("CASHFREE_SECRET_KEY")?.trim();
  if (!appId || !secret) return null;
  return { appId, secret, live: env("CASHFREE_ENVIRONMENT")?.trim().toLowerCase() !== "sandbox" };
}

/** Says which Cashfree account took a payment, without storing its App ID. */
export async function accountDigest(a: Account): Promise<string> {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(`${a.live ? "live" : "sandbox"}:${a.appId}`));
  return Array.from(new Uint8Array(bytes), (b) => b.toString(16).padStart(2, "0")).join("");
}

/** 5000, "5000.0" and "5000.00" are 500000. Anything that is not plain money is null. */
export function toPaise(value: unknown): number | null {
  const m = /^(\d{1,10})(?:\.(\d{1,2})0*)?$/.exec(String(value ?? "").trim());
  return m ? Number(m[1]) * 100 + Number((m[2] ?? "").padEnd(2, "0")) : null;
}

const object = (v: unknown): Record<string, unknown> =>
  v && typeof v === "object" && !Array.isArray(v) ? v as Record<string, unknown> : {};
const list = (v: unknown) => (Array.isArray(v) ? v : []).map(object);
const text = (v: unknown) => typeof v === "string" || typeof v === "number" ? String(v).trim() : "";

// ───────────────────────── Requests ─────────────────────────

/** Cashfree answered, but not with success. The message holds no answer body, so it can be logged. */
export class CashfreeRefusal extends Error {
  constructor(readonly status: number, readonly code: string, readonly reason: string) {
    super(`Cashfree answered ${status} ${code}`);
  }
}

async function call(a: Account, method: "GET" | "POST" | "PATCH", path: string, body?: unknown): Promise<unknown> {
  const res = await fetch(`https://${a.live ? "api" : "sandbox"}.cashfree.com/pg${path}`, {
    method,
    redirect: "error",
    headers: {
      "x-client-id": a.appId,
      "x-client-secret": a.secret,
      "x-api-version": API_VERSION,
      Accept: "application/json",
      ...(body === undefined ? {} : { "Content-Type": "application/json" }),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(12_000),
  });
  const answer = await res.json().catch(() => null);
  if (!res.ok) {
    const { code, message } = object(answer);
    throw new CashfreeRefusal(res.status, text(code).replace(/[^\w.-]/g, "").slice(0, 60), text(message).slice(0, 160));
  }
  return answer;
}

// ───────────────────────── Orders ─────────────────────────

export interface Payer {
  name: string;
  email: string;
  phone: string;
}

/** The payer's details in the shape Cashfree accepts, or the one that is missing. */
export function payerOf(p: { name?: unknown; email?: unknown; phone?: unknown }): Payer | { missing: "email" | "phone" } {
  const email = text(p.email).toLowerCase();
  if (email.length > 100 || !/^[^|@\s]+@[^|@\s]+\.[^|@\s]+$/.test(email)) return { missing: "email" };
  const phone = text(p.phone).replace(/\D/g, "").replace(/^(?:0|91)(?=\d{10}$)/, "");
  if (!/^[6-9]\d{9}$/.test(phone)) return { missing: "phone" };
  const name = text(p.name).replace(/[^\p{L}\p{M}\p{N} .]/gu, " ").replace(/\s+/g, " ").trim().slice(0, 100);
  return { name: name.length >= 3 ? name : "Customer", email, phone };
}

export interface NewOrder {
  txn_id: string;
  purpose: "rent" | "plan";
  amount_paise: number;
  month?: string | null;
  plan_id?: string | null;
  vendor_id?: string | null;
}

/**
 * Cashfree wants at least 15 minutes from the moment it reads the request, so exactly 15 is refused. A
 * payment started in time can still arrive after this.
 */
export const ORDER_MINUTES = 20;

/**
 * Opens an order and returns its session. Cashfree refuses an order_id it has seen, so a repeat never
 * makes a second order.
 *
 * The split is part of the order: it needs no second request, and without Easy Split or with an inactive
 * vendor Cashfree refuses the order, so rent never lands in the wrong account. Its other way, "split after
 * payment", works only when Cashfree has enabled it, and only from an allowed IP address.
 */
export async function createOrder(
  a: Account,
  o: NewOrder,
  payer: Payer,
  customerId: string,
  urls: { notify: string; back?: string },
): Promise<string> {
  const amount = o.amount_paise / 100;
  const request = {
    order_id: o.txn_id,
    order_amount: amount,
    order_currency: "INR",
    customer_details: {
      customer_id: customerId.replaceAll("-", ""),
      customer_name: payer.name,
      customer_email: payer.email,
      customer_phone: payer.phone,
    },
    order_meta: {
      notify_url: urls.notify,
      ...(urls.back ? { return_url: urls.back } : {}),
      ...(o.purpose === "rent" ? { payment_methods: "upi" } : {}),
    },
    order_expiry_time: `${new Date(Date.now() + ORDER_MINUTES * 60_000).toISOString().slice(0, 19)}Z`,
    order_note: o.purpose === "rent" ? `Rent ${o.month}` : `Apnivaas plan ${o.plan_id}`,
    ...(o.vendor_id ? { order_splits: [{ vendor_id: o.vendor_id, amount }] } : {}),
  };
  const order = object(await call(a, "POST", "/orders", request).catch((e) => {
    // A payment without our time limit is better than no payment: Cashfree then sets its own.
    if (!(e instanceof CashfreeRefusal) || !e.code.includes("expiry")) throw e;
    const { order_expiry_time: _, ...rest } = request;
    return call(a, "POST", "/orders", rest);
  }));
  const session = text(order.payment_session_id);
  if (!session || toPaise(order.order_amount) !== o.amount_paise) throw new Error("Cashfree gave no usable order.");
  return session;
}

export type Found =
  | { state: "captured"; paymentId: string; bankRef: string; mode: string }
  /** closed: the order ended without money. review: a person must look. */
  | { state: "closed" | "review"; note: string }
  /** The order can be paid now. note: how the last try ended. trying: a payment page or app was opened just now. */
  | { state: "active"; session: string; expiresAt: number; back: string; note: string | null; trying: boolean }
  /** waiting: a payment on this order can still succeed. missing: Cashfree has no such order. */
  | { state: "waiting" | "missing" };

const ENDED: Record<string, string> = {
  FAILED: "The bank did not approve it.",
  USER_DROPPED: "Cancelled before paying.",
  VOID: "Cashfree is returning this money.",
  CANCELLED: "Cashfree is returning this money.",
};

/** What Cashfree's server says about one order. */
export async function lookUp(a: Account, txnId: string, amountPaise: number): Promise<Found> {
  let order: Record<string, unknown>;
  try {
    order = object(await call(a, "GET", `/orders/${txnId}`));
  } catch (e) {
    if (e instanceof CashfreeRefusal && e.status === 404 && e.code.endsWith("not_found")) return { state: "missing" };
    throw e;
  }
  // An answer without the order says nothing about the payment.
  if (order.order_id !== txnId || !text(order.order_status)) throw new Error("Cashfree did not answer for this order.");
  if (toPaise(order.order_amount) !== amountPaise || order.order_currency !== "INR") {
    return { state: "review", note: "Cashfree shows a different amount for this order." };
  }
  const reply = await call(a, "GET", `/orders/${txnId}/payments`);
  if (!Array.isArray(reply)) throw new Error("Cashfree did not list the payments of this order.");
  return readOrder(order, list(reply));
}

export function readOrder(order: Record<string, unknown>, payments: Record<string, unknown>[]): Found {
  const status = text(order.order_status);
  const time = (p: Record<string, unknown>) => Date.parse(text(p.payment_time)) || 0;
  const tries = [...payments].sort((x, y) => time(y) - time(x));
  const paid = tries.find((p) => p.payment_status === "SUCCESS" && p.is_captured !== false);
  if (status === "PAID") {
    // The order and its payments are two questions; the second answer can be a moment behind.
    if (!paid) return { state: "waiting" };
    const paymentId = text(paid.cf_payment_id);
    if (!/^[\w-]{3,40}$/.test(paymentId)) return { state: "review", note: "Cashfree gave no payment ID." };
    // Charges added for the payer raise payment_amount, so only less than the order is wrong.
    if (
      (toPaise(paid.payment_amount) ?? 0) < (toPaise(order.order_amount) ?? Infinity) ||
      (paid.payment_currency != null && paid.payment_currency !== "INR")
    ) {
      return { state: "review", note: "Cashfree shows a different amount for this payment." };
    }
    return { state: "captured", paymentId, bankRef: text(paid.bank_reference), mode: text(paid.payment_group) };
  }
  if (paid || tries.some((p) => p.payment_status === "PENDING")) return { state: "waiting" };
  const started = tries.find((p) => p.payment_status === "NOT_ATTEMPTED");
  const note = tries[0] ? ENDED[text(tries[0].payment_status)] ?? null : null;
  if (status === "ACTIVE") {
    return {
      state: "active",
      session: text(order.payment_session_id),
      expiresAt: Date.parse(text(order.order_expiry_time)) || 0,
      back: text(object(order.order_meta).return_url),
      note,
      trying: tries[0] !== undefined && tries[0] === started && Date.now() - time(started) < 60_000,
    };
  }
  // A payment that began before the order expired is still honoured, until Cashfree marks it as dropped.
  if (status === "EXPIRED" && !started) return { state: "closed", note: note ?? "Not paid in time." };
  if (status === "TERMINATED") return { state: "closed", note: note ?? "Replaced by a new try." };
  return { state: "waiting" };
}

/** Asks Cashfree to end an order. True only when it can no longer be paid. */
export async function endOrder(a: Account, txnId: string): Promise<boolean> {
  return object(await call(a, "PATCH", `/orders/${txnId}`, { order_status: "TERMINATED" })).order_status === "TERMINATED";
}

/** True when Cashfree accepts the keys: a made-up order is then "not found" instead of "not allowed". */
export async function accountWorks(a: Account): Promise<boolean> {
  try {
    return (await lookUp(a, `AP${"0".repeat(22)}`, 100)).state === "missing";
  } catch {
    return false;
  }
}

// ───────────────────────── Easy Split ─────────────────────────

/** True when Cashfree lists the owner's vendor on the order. */
export async function splitArrived(a: Account, txnId: string, vendorId: string): Promise<boolean> {
  try {
    const reply = object(await call(a, "GET", `/easy-split/orders/${txnId}`));
    return list(reply.vendors).some((v) => v.vendor_id === vendorId);
  } catch (e) {
    if (e instanceof CashfreeRefusal && e.status === 404) return false;
    throw e;
  }
}

/** Cashfree takes refunds and later splits only from IP addresses on the account's list, and ours change. */
const fromDashboard = (e: CashfreeRefusal, what: string) =>
  e.code === "ip_not_whitelisted" ? `Cashfree does not take this from our server. ${what} in the Cashfree dashboard.` : null;

/** Splits a paid order whose split is missing. Null means the owner's vendor has it. Cashfree never splits twice. */
export async function splitNow(a: Account, txnId: string, vendorId: string, paise: number): Promise<string | null> {
  if (await splitArrived(a, txnId, vendorId)) return null;
  try {
    await call(a, "POST", `/easy-split/orders/${txnId}/split`, {
      split: [{ vendor_id: vendorId, amount: paise / 100 }],
      disable_split: true,
    });
    return null;
  } catch (e) {
    if (!(e instanceof CashfreeRefusal) || e.status >= 500) throw e;
    if (await splitArrived(a, txnId, vendorId)) return null;
    return fromDashboard(e, "Send the money to the owner") ?? (e.reason || "Cashfree did not split the payment.");
  }
}

// ───────────────────────── Refunds ─────────────────────────

const REFUND_FAILED = /^(CANCELLED|REJECTED|FAILED)$/;

/**
 * Asks Cashfree to return a payment, or what is left of it. Cashfree refuses a refund_id it has seen, so a
 * repeat cannot pay twice. A split payment is taken back from the owner's vendor, which is Cashfree's default.
 */
export async function askRefund(
  a: Account,
  r: { txnId: string; token: string; paise: number; reason: string },
): Promise<{ accepted: boolean; requestId: string | null; note: string }> {
  const note = r.reason.replace(/[^\p{L}\p{M}\p{N} .,-]/gu, " ").trim().slice(0, 100);
  try {
    const refund = object(await call(a, "POST", `/orders/${r.txnId}/refunds`, {
      refund_amount: r.paise / 100,
      refund_id: r.token,
      refund_note: note.length >= 3 ? note : "Refund",
      refund_speed: "STANDARD",
    }));
    return {
      accepted: !REFUND_FAILED.test(text(refund.refund_status)),
      requestId: text(refund.cf_refund_id) || null,
      note: text(refund.status_description).slice(0, 160),
    };
  } catch (e) {
    // Without a clear no, the refund may exist. The caller leaves it "requested" and the worker finds out.
    if (!(e instanceof CashfreeRefusal) || e.status >= 500) throw e;
    return { accepted: false, requestId: null, note: fromDashboard(e, "Refund it") ?? e.reason };
  }
}

export const askRefunds = (a: Account, txnId: string) => call(a, "GET", `/orders/${txnId}/refunds`);

/** The total Cashfree has returned for one payment, and what became of the refund we asked for. */
export function readRefunds(reply: unknown, paymentId: string, token: string | null) {
  if (!Array.isArray(reply)) throw new Error("Cashfree did not list the refunds.");
  // Cashfree also lists money it returned by itself for another try on the same order.
  const rows = list(reply).filter((r) => text(r.cf_payment_id) === paymentId);
  const ours = rows.find((r) => token && text(r.refund_id) === token);
  return {
    refundedPaise: rows.filter((r) => r.refund_status === "SUCCESS").reduce((sum, r) => sum + (toPaise(r.refund_amount) ?? 0), 0),
    requestId: text(ours?.cf_refund_id) || null,
    seen: ours !== undefined,
    failed: REFUND_FAILED.test(text(ours?.refund_status)),
  };
}

// ───────────────────────── Settlements ─────────────────────────

export interface Settlement {
  /** What reached the bank account, after Cashfree's charge. */
  netPaise: number;
  /** Cashfree's charge with tax. Null when Cashfree does not tell it. */
  feePaise: number | null;
  ref: string;
  /** The day in India on which Cashfree paid, "2026-12-27". */
  on: string;
}

export async function askSettlement(a: Account, txnId: string, paymentId: string): Promise<Settlement | null> {
  try {
    return readSettlement(await call(a, "GET", `/orders/${txnId}/settlements`), paymentId);
  } catch (e) {
    if (e instanceof CashfreeRefusal && e.status === 404) return null; // nothing yet
    throw e;
  }
}

/** Null until the money has left Cashfree: only then is there a bank reference and a time. */
export function readSettlement(reply: unknown, paymentId: string): Settlement | null {
  const s = object(reply);
  /** Tax can have more than two decimals. */
  const paise = (v: unknown) => /^\d{1,10}(\.\d+)?$/.test(text(v)) ? Math.round(Number(v) * 100) : null;
  const ref = text(s.transfer_utr);
  const at = Date.parse(text(s.transfer_time));
  const netPaise = paise(s.settlement_amount);
  if (text(s.cf_payment_id) !== paymentId || !ref || !at || netPaise === null) return null;
  const charge = paise(s.service_charge);
  return {
    netPaise,
    feePaise: charge === null ? null : charge + (paise(s.service_tax) ?? 0),
    ref,
    on: new Date(at + 330 * MINUTE).toISOString().slice(0, 10),
  };
}

// ───────────────────────── Webhooks ─────────────────────────

const MINUTE = 60_000;

/**
 * Base64(HMAC-SHA256(timestamp + raw body, secret key)). An hour is allowed, because Cashfree sends a failed
 * message again for up to 42 minutes and does not say whether it signs it afresh.
 */
export async function signedByCashfree(a: Account, raw: Uint8Array, timestamp: string | null, signature: string | null): Promise<boolean> {
  if (!signature || !/^\d{10}(\d{3})?$/.test(timestamp ?? "")) return false;
  const age = Date.now() - Number(timestamp!.padEnd(13, "0"));
  if (age > 60 * MINUTE || age < -5 * MINUTE) return false;
  let given: Uint8Array<ArrayBuffer>;
  try {
    given = Uint8Array.from(atob(signature.trim()), (c) => c.charCodeAt(0));
  } catch {
    return false;
  }
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(a.secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const head = new TextEncoder().encode(timestamp!);
  const signed = new Uint8Array(head.length + raw.length);
  signed.set(head);
  signed.set(raw, head.length);
  return await crypto.subtle.verify("HMAC", key, given, signed); // constant time
}
