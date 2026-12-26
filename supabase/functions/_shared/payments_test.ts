// deno test --allow-env supabase/functions/_shared/payments_test.ts
// The Cashfree adapter, and the four payment functions run against a stand-in for Cashfree and the
// database. No network, no secrets, no real key.
import { assert, assertEquals, assertRejects, assertStringIncludes } from "jsr:@std/assert@1";
import { createHmac } from "node:crypto";
import { accountDigest, cashfreeAccount, createOrder, lookUp, payerOf, readOrder, readRefunds, readSettlement, signedByCashfree, toPaise } from "./cashfree.ts";

const TEST = { appId: "TESTAPP", secret: "TESTSECRET", live: false };
const TXN = "AP0123456789abcdef012345";
const TXN2 = "APfedcba9876543210fedcba";
const PG = "11111111-2222-4333-8444-555555555555";
const USER = "99999999-2222-4333-8444-555555555555";
const mins = (n: number) => new Date(Date.now() - n * 60_000).toISOString();

// ───────────────────────── Helpers ─────────────────────────

Deno.test("account: off until both secrets are set; live unless the environment is sandbox", () => {
  const from = (o: Record<string, string>) => cashfreeAccount((n) => o[n]);
  assertEquals(from({}), null);
  assertEquals(from({ CASHFREE_APP_ID: "a" }), null);
  assertEquals(from({ CASHFREE_APP_ID: " a ", CASHFREE_SECRET_KEY: "s" }), { appId: "a", secret: "s", live: true });
  assertEquals(from({ CASHFREE_APP_ID: "a", CASHFREE_SECRET_KEY: "s", CASHFREE_ENVIRONMENT: "Sandbox" })?.live, false);
  assertEquals(from({ CASHFREE_APP_ID: "a", CASHFREE_SECRET_KEY: "s", CASHFREE_ENVIRONMENT: "typo" })?.live, true);
});

Deno.test("money: only plain amounts are read", () => {
  assertEquals(["5000", "5000.0", "5000.00", "0.5", 2, 10.34, "2.0000"].map(toPaise), [500000, 500000, 500000, 50, 200, 1034, 200]);
  assertEquals(["", null, undefined, "5,000", "-1", "1e3", "5.001", NaN].map(toPaise), Array(8).fill(null));
});

Deno.test("payer: cleaned for Cashfree, or what is missing", () => {
  assertEquals(payerOf({ name: "Ravi  Kumar|x", email: " A@B.in ", phone: "+91 98765-43210" }), { name: "Ravi Kumar x", email: "a@b.in", phone: "9876543210" });
  assertEquals((payerOf({ name: "రవి కుమార్", email: "a@b.in", phone: "09876543210" }) as { name: string }).name, "రవి కుమార్");
  assertEquals((payerOf({ name: "Om", email: "a@b.in", phone: "9876543210" }) as { name: string }).name, "Customer", "Cashfree wants three letters");
  assertEquals(payerOf({ name: "R", email: null, phone: "9876543210" }), { missing: "email" });
  assertEquals(payerOf({ name: "R", email: "a|b@c.in", phone: "9876543210" }), { missing: "email" });
  assertEquals(payerOf({ name: "R", email: "a@b.in", phone: "12345" }), { missing: "phone" });
});

const later = (n: number) => mins(-n);
const cf = (o: Record<string, unknown> = {}) => ({
  order_id: TXN, order_amount: 5000, order_currency: "INR", order_status: "ACTIVE", payment_session_id: "session_1", order_expiry_time: later(12), order_meta: { return_url: null }, ...o,
});
const attempt = (payment_status: string, o: Record<string, unknown> = {}) => ({
  cf_payment_id: "5114912996630", payment_status, payment_amount: 5000, payment_currency: "INR", is_captured: payment_status === "SUCCESS",
  payment_time: mins(3), payment_group: "upi", bank_reference: "431998369241", ...o,
});

Deno.test("order: only a paid order with a captured payment of the right amount counts as paid", () => {
  const read = (order: Record<string, unknown>, ...tries: Record<string, unknown>[]) => readOrder(cf(order), tries);
  const PAID = { order_status: "PAID" };
  assertEquals(read(PAID, attempt("FAILED"), attempt("SUCCESS")), { state: "captured", paymentId: "5114912996630", bankRef: "431998369241", mode: "upi" });
  assertEquals(read(PAID, attempt("SUCCESS", { cf_payment_id: 885473311, payment_amount: 5118 })).state, "captured", "charges added for the payer are fine");
  assertEquals(read(PAID, attempt("SUCCESS", { payment_amount: 4999 })).state, "review");
  assertEquals(read(PAID, attempt("SUCCESS", { payment_currency: "USD" })).state, "review");
  assertEquals(read(PAID, attempt("SUCCESS", { cf_payment_id: null })).state, "review");
  assertEquals(read(PAID).state, "waiting", "the list of payments can be a moment behind");
  assertEquals(read(PAID, attempt("SUCCESS", { is_captured: false })).state, "waiting", "only held, not taken");
  assertEquals(read({}, attempt("SUCCESS")).state, "waiting", "the order itself decides");
  assertEquals(read({}, attempt("PENDING")).state, "waiting");
  assertEquals(read({}, attempt("FAILED", { payment_time: mins(1) }), attempt("PENDING", { payment_time: mins(5) })).state, "waiting", "an older try can still succeed");
});

Deno.test("order: one that can be paid now, one that is over, and one that is neither", () => {
  const read = (order: Record<string, unknown>, ...tries: Record<string, unknown>[]) => readOrder(cf(order), tries);
  const fresh = read({});
  assert(fresh.state === "active" && fresh.session === "session_1" && fresh.note === null && !fresh.trying && fresh.expiresAt > Date.now());
  const refused = read({}, attempt("USER_DROPPED", { payment_time: mins(5) }), attempt("FAILED", { payment_time: mins(1) }));
  assert(refused.state === "active" && refused.note === "The bank did not approve it.", "the last try counts");
  const now = read({}, attempt("NOT_ATTEMPTED", { payment_time: mins(0.2) }));
  assert(now.state === "active" && now.trying);
  const left = read({}, attempt("NOT_ATTEMPTED"));
  assert(left.state === "active" && !left.trying && left.note === null);
  assertEquals(read({ order_status: "EXPIRED" }), { state: "closed", note: "Not paid in time." });
  assertEquals(read({ order_status: "EXPIRED" }, attempt("USER_DROPPED")), { state: "closed", note: "Cancelled before paying." });
  assertEquals(read({ order_status: "EXPIRED" }, attempt("CANCELLED")), { state: "closed", note: "Cashfree is returning this money." });
  assertEquals(read({ order_status: "EXPIRED" }, attempt("NOT_ATTEMPTED")).state, "waiting", "a payment started in time is still honoured");
  assertEquals(read({ order_status: "EXPIRED" }, attempt("PENDING")).state, "waiting");
  assertEquals(read({ order_status: "TERMINATED" }).state, "closed");
  assertEquals(read({ order_status: "TERMINATION_REQUESTED" }).state, "waiting");
  assertEquals(read({ order_status: "SOMETHING_NEW" }).state, "waiting");
});

Deno.test("refunds: total returned for this payment, and what became of ours", () => {
  const r = (refund_id: string, refund_amount: number, refund_status: string, cf_payment_id: unknown = "77") => ({ refund_id, refund_amount, refund_status, cf_payment_id, cf_refund_id: "9" });
  assertEquals(readRefunds([r("RF1", 10, "SUCCESS"), r("dash", 5, "SUCCESS", 77)], "77", "RF1"), { refundedPaise: 1500, requestId: "9", seen: true, failed: false });
  assertEquals(readRefunds([r("auto", 5000, "SUCCESS", "78")], "77", "RF1").refundedPaise, 0, "money of another try on the same order");
  for (const s of ["CANCELLED", "REJECTED"]) assertEquals(readRefunds([r("RF1", 10, s)], "77", "RF1").failed, true);
  for (const s of ["PENDING", "PENDING_APPROVAL", "ONHOLD"]) {
    assertEquals(readRefunds([r("RF1", 10, s)], "77", "RF1"), { refundedPaise: 0, requestId: "9", seen: true, failed: false });
  }
  assertEquals(readRefunds([], "77", "RF1"), { refundedPaise: 0, requestId: null, seen: false, failed: false });
});

const sign = (body: string, timestamp: string, secret = TEST.secret) => createHmac("sha256", secret).update(timestamp + body).digest("base64");

Deno.test("signature: over the raw body, with this account's key, and not old", async () => {
  const bytes = new TextEncoder().encode('{"a":"₹1"}');
  const good = async (t: string, s: string | null, body = bytes) => await signedByCashfree(TEST, body, t, s);
  const t = String(Date.now());
  assertEquals(await good(t, sign('{"a":"₹1"}', t)), true);
  const seconds = String(Math.floor(Date.now() / 1000));
  assertEquals(await good(seconds, sign('{"a":"₹1"}', seconds)), true);
  assertEquals(await good(t, sign('{"a":"₹1"}', t, "OTHER")), false);
  assertEquals(await good(t, sign('{"a":"₹2"}', t)), false);
  assertEquals(await good(String(Date.now() + 1), sign('{"a":"₹1"}', t)), false);
  for (const s of [null, "", "%%%", "AAAA"]) assertEquals(await good(t, s), false);
  for (const age of [61, -6]) {
    const old = String(Date.now() - age * 60_000);
    assertEquals(await good(old, sign('{"a":"₹1"}', old)), false);
  }
  assertEquals(await good("", sign('{"a":"₹1"}', "")), false);
});

// ───────────────────────── The functions ─────────────────────────

type Handler = (req: Request) => Response | Promise<Response>;
const jwt = (aal: string) => ["e30", btoa(JSON.stringify({ sub: USER, aal })).replace(/=+$/, ""), "c2ln"].join(".");

/** What Cashfree answers: "GET order", "POST orders" and so on. A Response, a value, or a function of the body. */
const world = {
  role: "student",
  rows: [] as Record<string, unknown>[],
  rpc: {} as Record<string, unknown>,
  cf: {} as Record<string, unknown>,
  calls: [] as { name: string; args: Record<string, unknown> }[],
};
const called = (name: string) => world.calls.filter((c) => c.name === name).map((c) => c.args);

const load: Record<string, () => Promise<unknown>> = {
  checkout: () => import("../pay-checkout/index.ts"),
  webhook: () => import("../pay-webhook/index.ts"),
  worker: () => import("../pay-worker/index.ts"),
  admin: () => import("../pay-admin/index.ts"),
};
const handlers: Record<string, Handler> = {};

const DB = "http://db.test";
const ENV = { SUPABASE_URL: DB, SUPABASE_ANON_KEY: "anon", SUPABASE_SERVICE_ROLE_KEY: "service", CASHFREE_ENVIRONMENT: "sandbox", CASHFREE_TEST_USERS: `x, ${USER}` };
for (const [k, v] of Object.entries(ENV)) Deno.env.set(k, v);
const keys = (on: boolean) => {
  for (const [k, v] of [["CASHFREE_APP_ID", TEST.appId], ["CASHFREE_SECRET_KEY", TEST.secret]]) on ? Deno.env.set(k, v) : Deno.env.delete(k);
};
keys(true);

const no = (status: number, code: string, message = "no") => () => Response.json({ message, code, type: "invalid_request_error" }, { status });
const NOT_FOUND = no(404, "order_not_found");

globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
  const req = new Request(input, init);
  const url = new URL(req.url);
  if (url.origin !== DB) {
    assertEquals(url.origin, "https://sandbox.cashfree.com");
    assertEquals([req.headers.get("x-client-id"), req.headers.get("x-client-secret"), req.headers.get("x-api-version")], [TEST.appId, TEST.secret, "2025-01-01"]);
    // "/pg/orders/AP…/payments" is "payments", "/pg/orders/AP…" is "order".
    const path = url.pathname.replace("/pg/", "").replace(/orders\/AP[0-9a-f]{22}$/, "order").replace(/orders\/AP[0-9a-f]{22}\//, "").replace(/^easy-split\/order$/, "recon").replace("easy-split/split", "split");
    const name = `${req.method} ${path}`;
    const args = req.method === "GET" ? { id: /AP[0-9a-f]{22}/.exec(url.pathname)?.[0] } : JSON.parse(await req.text());
    world.calls.push({ name, args });
    const answer = world.cf[name] ?? (name === "GET payments" || name === "GET refunds" ? [] : undefined);
    const value = typeof answer === "function" ? answer(args) : answer;
    if (value === undefined) return new Response("down", { status: 502 });
    return value instanceof Response ? value : Response.json(value);
  }
  if (url.pathname === "/auth/v1/user") return Response.json({ id: USER, aud: "authenticated" });
  if (url.pathname.includes("/factors")) return Response.json([{ id: "f1", status: "verified", factor_type: "totp" }]);
  if (url.pathname === "/rest/v1/users") {
    return Response.json({ id: USER, role: world.role, status: "active", hostel_id: PG, full_name: "Ravi K", email: null, email_verified_at: null, must_change_password: false, deleted_at: null });
  }
  if (url.pathname === "/rest/v1/online_payments") {
    const single = req.headers.get("accept")?.includes("vnd.pgrst.object");
    return Response.json(single ? world.rows[0] ?? null : world.rows);
  }
  const name = url.pathname.replace("/rest/v1/rpc/", "");
  if (name === "rate_limit") return Response.json(world.rpc.rate_limit ?? { allowed: true, retry_after_seconds: 0 });
  if (url.pathname.startsWith("/rest/v1/rpc/")) {
    const args = req.method === "GET" ? {} : JSON.parse(await req.text() || "{}");
    world.calls.push({ name, args });
    const answer = world.rpc[name];
    const value = typeof answer === "function" ? answer(args) : answer;
    if (value instanceof Response) return value;
    return Response.json(value ?? null);
  }
  return Response.json([], { status: 201 }); // audit rows
}) as typeof fetch;

async function run(name: string, request: Request, set: Partial<typeof world>) {
  if (!handlers[name]) {
    const original = Deno.serve;
    Object.assign(Deno, { serve: (h: Handler) => (handlers[name] = h) });
    await load[name]();
    Object.assign(Deno, { serve: original });
  }
  Object.assign(world, { role: "student", rows: [], rpc: {}, cf: {}, calls: [] }, set);
  return await handlers[name](request);
}
const post = (body: unknown, aal = "aal2") =>
  new Request("http://fn/x", { method: "POST", headers: { Authorization: `Bearer ${jwt(aal)}`, "Content-Type": "application/json" }, body: JSON.stringify(body) });
const checkout = async (body: Record<string, unknown>, set: Partial<typeof world>) => {
  const res = await run("checkout", post({ purpose: "rent", month: "2026-12", ...body }), set);
  return { status: res.status, ...(await res.json()) };
};

const DIGEST = await accountDigest(TEST);
const PAYER = { name: "Ravi K", email: "a@b.in", phone: "9876543210" };
const row = (o: Record<string, unknown> = {}) => ({
  txn_id: TXN, purpose: "rent", amount_paise: 500000, due_paise: 500000, month: "2026-12", plan_id: null, hostel_id: PG,
  state: "open", route: "own", vendor_id: null, opened_at: mins(1), captured_at: null, cf_payment_id: null,
  merchant_digest: DIGEST, split_state: null, refund_state: null, refund_token: null, ...o,
});
/** online_open_rent: the open order until it is closed, then what is owed, then a new order. */
const orders = (first: Record<string, unknown>) => (args: { p_expected_paise: number | null }) =>
  called("online_closed").length === 0 ? first : args.p_expected_paise === null
    ? { state: "none", amount_paise: 500000 }
    : row({ state: "ready", txn_id: TXN2 });
const OPEN = { action: "open", expected_paise: 500000 };
const created = (args: Record<string, unknown>) => cf({ order_id: args.order_id, order_amount: args.order_amount, payment_session_id: "session_new" });
const newOrder = { "POST orders": created };
const payable = (first: Record<string, unknown>) => ({ online_payer: PAYER, online_open_rent: orders(first) });

Deno.test("checkout: works only for people who may pay, and only with clean input", async () => {
  assertEquals((await checkout({ action: "pay" }, {})).status, 400);
  assertEquals((await checkout({ action: "open" }, {})).status, 400);
  assertEquals((await checkout({ action: "status", month: "2026-13" }, {})).status, 400);
  assertEquals((await checkout({ action: "status" }, { role: "warden" })).status, 403);
  const anon = new Request("http://fn/x", { method: "POST", body: JSON.stringify({ action: "status", month: "2026-12" }) });
  assertEquals((await run("checkout", anon, {})).status, 401);
});

Deno.test("checkout: off until Cashfree's keys are set, but a paid month still shows", async () => {
  keys(false);
  assertEquals((await checkout(OPEN, { rpc: { online_open_rent: { state: "none", amount_paise: 500000 } } })).data.state, "not_ready");
  assertEquals((await checkout({ action: "status" }, { rpc: { online_open_rent: { state: "paid" } } })).data.state, "paid");
  keys(true);
});

Deno.test("checkout: in the sandbox only the named people can pay", async () => {
  Deno.env.set("CASHFREE_TEST_USERS", "somebody-else");
  const r = await checkout(OPEN, { rpc: { online_payer: PAYER, online_open_rent: { state: "none", amount_paise: 500000 } } });
  assertEquals([r.data.state, called("online_open_rent")[0].p_expected_paise], ["not_ready", null]);
  Deno.env.set("CASHFREE_TEST_USERS", USER);
});

Deno.test("checkout: when Cashfree refuses the time limit, the order is opened without one", async () => {
  const r = await checkout(OPEN, {
    rpc: { online_payer: PAYER, online_open_rent: row({ state: "ready" }) },
    cf: { "POST orders": (sent: Record<string, unknown>) => sent.order_expiry_time
      ? Response.json({ code: "order_expiry_time_invalid", message: "no", type: "invalid_request_error" }, { status: 400 })
      : cf({ payment_session_id: "session_new" }) },
  });
  assertEquals([r.data.state, r.data.session, called("POST orders").length], ["ready", "session_new", 2]);
});

Deno.test("checkout: opens a new order at Cashfree and hands out its session", async () => {
  const r = await checkout(OPEN, { rpc: { online_payer: PAYER, online_open_rent: row({ state: "ready" }) }, cf: newOrder });
  assertEquals(r.data, { state: "ready", txn_id: TXN, amount_paise: 500000, month: "2026-12", plan_id: null, session: "session_new", environment: "sandbox" });
  const { order_expiry_time, ...sent } = called("POST orders")[0];
  assertEquals(sent, {
    order_id: TXN,
    order_amount: 5000,
    order_currency: "INR",
    customer_details: { customer_id: USER.replaceAll("-", ""), customer_name: "Ravi K", customer_email: "a@b.in", customer_phone: "9876543210" },
    order_meta: { notify_url: `${DB}/functions/v1/pay-webhook`, payment_methods: "upi" },
    order_note: "Rent 2026-12",
  });
  const left = Date.parse(String(order_expiry_time)) - Date.now();
  assert(left > 16 * 60_000 && left < 21 * 60_000, "Cashfree refuses less than 15 minutes");
  assertEquals(called("online_session"), [{ p_txn_id: TXN, p_session: "session_new" }]);
  assertEquals(called("online_open_rent")[0].p_user_id, USER);
  await checkout({ ...OPEN, web: true }, { rpc: { online_payer: PAYER, online_open_rent: row({ state: "ready" }) }, cf: newOrder });
  assertEquals((called("POST orders")[0].order_meta as Record<string, unknown>).return_url, "https://apnivaas.vercel.app/student/pay?returned=1");
});

Deno.test("checkout: rent for an owner carries the full amount for the owner's vendor", async () => {
  const mine = row({ state: "ready", route: "owner", vendor_id: "vendor_1", amount_paise: 123450 });
  await checkout(OPEN, { rpc: { online_payer: PAYER, online_open_rent: mine }, cf: newOrder });
  assertEquals([called("POST orders")[0].order_amount, called("POST orders")[0].order_splits], [1234.5, [{ vendor_id: "vendor_1", amount: 1234.5 }]]);
});

Deno.test("checkout: rent collected for an owner is an order without a split", async () => {
  const r = await checkout(OPEN, { rpc: { online_payer: PAYER, online_open_rent: row({ state: "ready", route: "platform" }) }, cf: newOrder });
  assertEquals([r.data.state, called("POST orders")[0].order_amount, "order_splits" in called("POST orders")[0]], ["ready", 5000, false]);
});

Deno.test("checkout: asks for an e-mail before an order exists", async () => {
  assertEquals((await checkout(OPEN, { rpc: { online_payer: { ...PAYER, email: null } } })).data.state, "need_email");
  assertEquals((await checkout(OPEN, { rpc: { online_payer: { ...PAYER, phone: null } } })).data.state, "need_phone");
  assertEquals(called("online_open_rent").length, 0);
});

Deno.test("checkout: when Cashfree refuses the order, nothing stays open and the Super Admin is told", async () => {
  const r = await checkout(OPEN, { rpc: { online_payer: PAYER, online_open_rent: row({ state: "ready", vendor_id: "gone" }) }, cf: { "POST orders": no(400, "vendor_invalid", "Vendor of 9876543210") } });
  assertEquals([r.data.state, r.data.note], ["failed", "Cashfree could not open the payment. Try again in a few minutes."]);
  assertEquals(called("online_closed"), [{ p_txn_id: TXN, p_note: "Cashfree did not open the order (vendor_invalid).", p_alert: true }]);
  assert(!JSON.stringify([r, world.calls]).includes("Vendor of"), "Cashfree's own text is not passed on");
});

Deno.test("checkout: with wrong keys or no answer the order stays open for the next try", async () => {
  for (const answer of [no(401, "request_failed"), no(429, "rate_limited"), undefined]) {
    const r = await checkout(OPEN, { rpc: { online_payer: PAYER, online_open_rent: row({ state: "ready" }) }, cf: { "POST orders": answer } });
    assertEquals([r.status, called("online_closed").length], [503, 0]);
    assert(!JSON.stringify(r).includes(TEST.secret));
  }
});

Deno.test("checkout: a double tap gets the order that the first tap opened", async () => {
  const r = await checkout(OPEN, { rpc: { online_payer: PAYER, online_open_rent: row({ state: "ready" }) }, cf: { "POST orders": no(409, "order_already_exists"), "GET order": cf() } });
  assertEquals([r.data.state, r.data.session], ["ready", "session_1"]);
});

const PAID = { "GET order": cf({ order_status: "PAID" }), "GET payments": [attempt("SUCCESS")] };

Deno.test("checkout: a payment that went through is recorded from Cashfree's answer", async () => {
  const r = await checkout({ action: "status" }, { rows: [row({ state: "captured", posted_at: mins(0) })], rpc: { online_open_rent: row() }, cf: PAID });
  assertEquals(r.data.state, "received");
  assertEquals(called("online_captured"), [{ p_txn_id: TXN, p_amount_paise: 500000, p_cf_payment_id: "5114912996630", p_bank_ref: "431998369241", p_mode: "upi" }]);
  const again = await checkout(OPEN, { rows: [row({ state: "captured", posted_at: mins(0) })], rpc: payable(row()), cf: PAID });
  assertEquals([again.data.state, called("POST orders").length], ["received", 0], "pressing Pay again does not open a second order");
});

Deno.test("checkout: an order with another amount is never recorded as paid", async () => {
  const r = await checkout({ action: "status" }, { rpc: { online_open_rent: row() }, cf: { ...PAID, "GET order": cf({ order_status: "PAID", order_amount: 1 }) } });
  assertEquals([r.data.state, called("online_captured").length, called("online_review").length], ["checking", 0, 1]);
});

Deno.test("checkout: when Cashfree answered before the payer came back, the end of that payment is reported", async () => {
  const none = { online_open_rent: { state: "none", amount_paise: 500000 } };
  const status = { action: "status" };
  const paid = await checkout(status, { rpc: { online_open_rent: { state: "paid" } }, rows: [row({ state: "captured", posted_at: mins(0) })] });
  assertEquals([paid.data.state, paid.data.amount_paise], ["received", 500000]);
  const extra = await checkout(status, { rpc: { online_open_rent: { state: "paid" } }, rows: [row({ state: "captured", posted_at: null })] });
  assertEquals(extra.data.state, "checking");
  const refused = await checkout(status, { rpc: none, rows: [row({ state: "closed", note: "Not paid in time." })] });
  assertEquals([refused.data.state, refused.data.note, refused.data.amount_paise], ["failed", "Not paid in time.", 500000]);
  assertEquals((await checkout(status, { rpc: none })).data.state, "none");
  const desk = await checkout(status, { rpc: { online_open_rent: { state: "paid" } }, rows: [row({ state: "closed", note: "x" })] });
  assertEquals(desk.data.state, "paid", "a month settled at the desk after a failed try is simply paid");
});

Deno.test("checkout: money for a month that was already paid is not called received", async () => {
  const r = await checkout({ action: "status" }, { rows: [row({ state: "captured", posted_at: null })], rpc: { online_open_rent: row() }, cf: PAID });
  assertEquals(r.data.state, "checking");
});

Deno.test("checkout: every new try uses the same order while Cashfree can still take money for it", async () => {
  for (const tries of [[], [attempt("FAILED")], [attempt("USER_DROPPED")], [attempt("NOT_ATTEMPTED")]]) {
    const r = await checkout(OPEN, { rpc: payable(row()), cf: { "GET order": cf(), "GET payments": tries } });
    assertEquals([r.data.state, r.data.txn_id, r.data.session], ["ready", TXN, "session_1"]);
    assertEquals([called("POST orders").length, called("PATCH order").length, called("online_closed").length], [0, 0, 0]);
  }
});

Deno.test("checkout: a payment the bank may still answer is protected from a second one", async () => {
  const cases = [[cf(), [attempt("PENDING")]], [cf({ order_status: "EXPIRED" }), [attempt("NOT_ATTEMPTED")]], [cf({ order_status: "TERMINATION_REQUESTED" }), []]];
  for (const [order, tries] of cases) {
    for (const body of [OPEN, { action: "status" }]) {
      const r = await checkout(body, { rpc: payable(row()), cf: { "GET order": order, "GET payments": tries } });
      assertEquals([r.data.state, r.data.txn_id, called("POST orders").length, called("online_closed").length], ["waiting", TXN, 0, 0]);
    }
  }
});

Deno.test("checkout: a changed amount ends the old order at Cashfree before a new one is opened", async () => {
  const old = row({ amount_paise: 400000 });
  const order = cf({ order_amount: 4000 });
  const r = await checkout(OPEN, { rpc: payable(old), cf: { ...newOrder, "GET order": order, "PATCH order": { ...order, order_status: "TERMINATED" } } });
  assertEquals([r.data.state, r.data.txn_id, r.data.session], ["ready", TXN2, "session_new"]);
  assertEquals(world.calls.map((c) => c.name).filter((n) => /^(PATCH|POST)|closed/.test(n)), ["PATCH order", "online_closed", "POST orders"]);
  const busy = await checkout(OPEN, { rpc: payable(old), cf: { ...newOrder, "GET order": order, "PATCH order": { ...order, order_status: "TERMINATION_REQUESTED" } } });
  assertEquals([busy.data.state, called("POST orders").length, called("online_closed").length], ["waiting", 0, 0]);
  // The payment went through while the order was being ended.
  let asked = 0;
  const late = () => asked++ ? cf({ order_amount: 4000, order_status: "PAID" }) : order;
  const tries = () => asked > 1 ? [attempt("SUCCESS", { payment_amount: 4000 })] : [];
  const paid = await checkout(OPEN, { rows: [row({ state: "captured", posted_at: mins(0) })], rpc: payable(old), cf: { ...newOrder, "GET order": late, "GET payments": tries, "PATCH order": { ...order, order_status: "PAID" } } });
  assertEquals([paid.data.state, called("online_captured").length, called("POST orders").length], ["received", 1, 0]);
});

Deno.test("checkout: an order for an account the rent no longer goes to is replaced", async () => {
  const old = row({ route: "owner", vendor_id: "vendor_old", route_current: false });
  const r = await checkout(OPEN, { rpc: payable(old), cf: { ...newOrder, "GET order": cf(), "PATCH order": cf({ order_status: "TERMINATED" }) } });
  assertEquals([r.data.txn_id, r.data.session, called("PATCH order").length], [TXN2, "session_new", 1]);
  const unopened = await checkout(OPEN, { rpc: payable(old), cf: { ...newOrder, "GET order": NOT_FOUND } });
  assertEquals([unopened.data.txn_id, called("POST orders").map((o) => o.order_splits)], [TXN2, [undefined]]);
});

Deno.test("checkout: an order that is over, nearly over, or cannot lead back to the website is replaced", async () => {
  const ended = { ...cf(), order_status: "TERMINATED" };
  const over = await checkout(OPEN, { rpc: payable(row()), cf: { ...newOrder, "GET order": cf({ order_status: "EXPIRED" }) } });
  assertEquals([over.data.txn_id, called("PATCH order").length], [TXN2, 0]);
  const short = await checkout(OPEN, { rpc: payable(row()), cf: { ...newOrder, "GET order": cf({ order_expiry_time: later(1) }), "PATCH order": ended } });
  assertEquals(short.data.txn_id, TXN2);
  const web = await checkout({ ...OPEN, web: true }, { rpc: payable(row()), cf: { ...newOrder, "GET order": cf(), "PATCH order": ended } });
  assertEquals(web.data.txn_id, TXN2);
});

Deno.test("checkout: a row that Cashfree has no order for is used again, unless the amount changed or it is old", async () => {
  const set = (o: Record<string, unknown>) => ({ rpc: payable(row(o)), cf: { ...newOrder, "GET order": NOT_FOUND } });
  assertEquals((await checkout(OPEN, set({}))).data.txn_id, TXN);
  assertEquals((await checkout(OPEN, set({ amount_paise: 400000 }))).data.txn_id, TXN2);
  assertEquals((await checkout(OPEN, set({ opened_at: mins(61) }))).data.txn_id, TXN2);
});

Deno.test("checkout: a refused payment says why and what is owed now", async () => {
  const status = (order: unknown, ...tries: unknown[]) => checkout({ action: "status" }, { rpc: { online_open_rent: orders(row({ due_paise: 450000 })) }, cf: { "GET order": order, "GET payments": tries } });
  const r = await status(cf(), attempt("FAILED"));
  assertEquals([r.data.state, r.data.note, r.data.amount_paise], ["failed", "The bank did not approve it.", 450000]);
  assertEquals(called("online_closed"), [], "the order can still be paid");
  assertEquals((await status(cf({ order_status: "EXPIRED" }))).data.note, "Not paid in time.");
  assertEquals((await status(cf())).data.state, "none");
  assertEquals((await status(cf(), attempt("NOT_ATTEMPTED", { payment_time: mins(0.1) }))).data.state, "waiting", "the payment app was opened just now");
});

Deno.test("checkout: what Cashfree's page told the app is logged without personal data, and changes nothing", async () => {
  const said: string[] = [], warn = console.warn;
  console.warn = (...a: unknown[]) => said.push(a.join(" "));
  try {
    const status = (seen: unknown) => checkout({ action: "status", seen }, { rpc: { online_open_rent: row({ state: "none" }) } });
    assertEquals((await status("installer_package_not_approved: com.google.android.packageinstaller is not a trusted source.")).data.state, "none");
    await status("x: a.b@okaxis 98765 43210 9876543210\n[fake] <line>");
    await status("y".repeat(500));
    for (const odd of [undefined, null, 7, {}, "", "@"]) assertEquals((await status(odd)).data.state, "none");
  } finally {
    console.warn = warn;
  }
  const head = "[pay-checkout] Cashfree's page said: ";
  assertEquals(said, [
    head + "installer_package_not_approved: com.google.android.packageinstaller is not a trusted source.",
    head + "x: fake line",
    head + "y".repeat(160),
  ]);
});

Deno.test("checkout: when Cashfree does not answer nothing is recorded and the payer is warned", async () => {
  for (const answer of [undefined, no(401, "request_failed"), no(404, ""), {}, cf({ order_id: TXN2 })]) {
    const r = await checkout({ action: "status" }, { rpc: { online_open_rent: row() }, cf: { "GET order": answer } });
    assertEquals(r.status, 503);
    assertStringIncludes(r.error, "do not pay again");
    assertEquals(world.calls.filter((c) => c.name.startsWith("online_") && c.name !== "online_open_rent"), []);
  }
});

Deno.test("checkout: a payment made with other keys is left for a person", async () => {
  const r = await checkout(OPEN, { rpc: payable(row({ merchant_digest: "other" })) });
  assertEquals([r.data.state, called("GET order").length], ["checking", 0]);
});

Deno.test("checkout: an owner buys a plan with any method", async () => {
  const body = { purpose: "plan", month: undefined, hostel_id: PG, action: "open", plan_id: "monthly", web: true };
  const order = row({ state: "ready", purpose: "plan", month: null, plan_id: "monthly", amount_paise: 109900 });
  const r = await checkout(body, { role: "owner", rpc: { online_payer: PAYER, online_open_plan: order }, cf: newOrder });
  assertEquals([r.data.state, r.data.plan_id, r.data.amount_paise], ["ready", "monthly", 109900]);
  const sent = called("POST orders")[0];
  assertEquals([sent.order_note, sent.order_splits, sent.order_meta], ["Apnivaas plan monthly", undefined, { notify_url: `${DB}/functions/v1/pay-webhook`, return_url: "https://apnivaas.vercel.app/owner/plan?returned=1" }]);
  assertEquals((await checkout(body, { role: "student" })).status, 403);
});

const hook = (o: unknown, secret = TEST.secret) => {
  const body = JSON.stringify(o);
  const t = String(Date.now());
  return new Request("http://fn/pay-webhook", { method: "POST", headers: { "x-webhook-timestamp": t, "x-webhook-signature": sign(body, t, secret) }, body });
};
const SUCCESS = { type: "PAYMENT_SUCCESS_WEBHOOK", data: { order: { order_id: TXN }, payment: { payment_status: "SUCCESS", cf_payment_id: "1" } } };

Deno.test("webhook: without a good signature nothing happens", async () => {
  const bare = () => new Request("http://fn/pay-webhook", { method: "POST", body: JSON.stringify(SUCCESS) });
  const changed = hook(SUCCESS);
  const forged = new Request("http://fn/x", { method: "POST", headers: changed.headers, body: JSON.stringify({ ...SUCCESS, x: 1 }) });
  for (const req of [bare(), hook(SUCCESS, "OTHER"), forged, new Request("http://fn/x"), hook({ ...SUCCESS, pad: "a".repeat(140_000) })]) {
    assertEquals((await run("webhook", req, { rows: [row()], cf: PAID })).status, 401);
    assertEquals(world.calls, []);
  }
  keys(false);
  assertEquals((await run("webhook", hook(SUCCESS), { rows: [row()] })).status, 401);
  keys(true);
});

Deno.test("webhook: a signed success is not believed either; Cashfree's own answer is recorded", async () => {
  assertEquals((await run("webhook", hook(SUCCESS), { rows: [row()], cf: { "GET order": cf(), "GET payments": [attempt("FAILED")] } })).status, 200);
  assertEquals(called("online_captured"), []);
  assertEquals((await run("webhook", hook(SUCCESS), { rows: [row()], cf: PAID })).status, 200);
  assertEquals(called("online_captured")[0].p_cf_payment_id, "5114912996630");
  await run("webhook", hook(SUCCESS), { rows: [row({ state: "closed" })], cf: PAID });
  assertEquals(called("online_captured").length, 1, "a payment closed earlier is recorded when the money arrives");
});

Deno.test("webhook: a message that could not be handled is asked for again", async () => {
  assertEquals((await run("webhook", hook(SUCCESS), { rows: [row()] })).status, 503);
  const down = () => Response.json({ message: "boom", code: "XX000" }, { status: 500 });
  assertEquals((await run("webhook", hook(SUCCESS), { rows: [row()], cf: PAID, rpc: { online_captured: down } })).status, 503);
});

Deno.test("webhook: messages about other orders, and test messages, are accepted and ignored", async () => {
  for (const o of [{ type: "WEBHOOK", data: { test_object: { test_key: "x" } } }, {}, [], { data: { order: { order_id: "x' or 1=1" } } }]) {
    assertEquals((await run("webhook", hook(o), { rows: [row()] })).status, 200);
  }
  assertEquals((await run("webhook", hook(SUCCESS), { rows: [] })).status, 200);
  assertEquals((await run("webhook", hook(SUCCESS), { rows: [row({ merchant_digest: "other" })] })).status, 200);
  assertEquals(world.calls, []);
});

const refund = (refund_id: string, refund_amount: number, refund_status: string) => ({ refund_id, refund_amount, refund_status, cf_refund_id: "7", cf_payment_id: 4039937155 });

Deno.test("webhook: refunds are read from Cashfree, also those made in its dashboard", async () => {
  const message = { type: "REFUND_STATUS_WEBHOOK", data: { refund: { order_id: TXN, refund_status: "SUCCESS", refund_amount: 1 } } };
  const paid = row({ state: "captured", cf_payment_id: "4039937155", refund_token: "RF1", refund_state: "requested" });
  await run("webhook", hook(message), { rows: [paid], cf: { "GET refunds": [refund("RF1", 5000, "SUCCESS")] } });
  assertEquals(called("online_refund_result"), [{ p_txn_id: TXN, p_state: "done", p_refunded_paise: 500000, p_request_id: "7" }]);
  await run("webhook", hook(message), { rows: [{ ...paid, refund_state: null, refund_token: null }], cf: { "GET refunds": [refund("dashboard", 100, "SUCCESS")] } });
  assertEquals(called("online_refund_result")[0].p_refunded_paise, 10000);
  // The payment itself was never recorded: its month must not stay paid after the money went back.
  const rows: Record<string, unknown>[] = [row()];
  const captured = () => rows[0] = { ...paid, cf_payment_id: "5114912996630", refund_state: null, refund_token: null };
  await run("webhook", hook(message), {
    rows,
    rpc: { online_captured: captured },
    cf: { ...PAID, "GET refunds": [{ ...refund("dashboard", 5000, "SUCCESS"), cf_payment_id: "5114912996630" }] },
  });
  assertEquals([called("online_captured").length, called("online_refund_result")[0]?.p_refunded_paise], [1, 500000]);
  // A repeated success message for a paid order needs no question at all.
  await run("webhook", hook(SUCCESS), { rows: [{ ...paid, refund_state: null }] });
  assertEquals(world.calls, []);
});

Deno.test("webhook: a signed dispute is recorded, and sent again when that fails", async () => {
  const dispute = (type: string, dispute_status: string) => ({
    type,
    data: { dispute: { dispute_status, respond_by: "2026-12-30T23:59:59+05:30" }, order_details: { order_id: TXN, cf_payment_id: 1 }, customer_details: { customer_phone: "9876543210" } },
  });
  const paid = row({ state: "captured", cf_payment_id: "4039937155" });
  const yes = { online_disputed: true };
  assertEquals((await run("webhook", hook(dispute("DISPUTE_CREATED", "CHARGEBACK_CREATED")), { rows: [paid], rpc: yes })).status, 200);
  assertEquals(called("online_disputed"), [{ p_cf_payment_id: "4039937155", p_note: "Dispute: chargeback created. Reply by 2026-12-30." }]);
  await run("webhook", hook(dispute("DISPUTE_CLOSED", "CHARGEBACK_MERCHANT_WON")), { rows: [paid], rpc: yes });
  assertEquals(called("online_disputed")[0].p_note, "Dispute closed: chargeback merchant won.");
  assertEquals((await run("webhook", hook(dispute("DISPUTE_CREATED", "X")), { rows: [paid], rpc: { online_disputed: false } })).status, 503);
  assertEquals((await run("webhook", hook(dispute("DISPUTE_CREATED", "X"), "OTHER"), { rows: [paid], rpc: yes })).status, 401);
  assertEquals(called("online_disputed"), []);
});

Deno.test("worker: checks many payments, and one bad row does not stop the rest", async () => {
  const other = "AP" + "1".repeat(22);
  const res = await run("worker", post({}), {
    rpc: {
      online_claim_due: [row(), row({ txn_id: TXN2 }), row({ txn_id: other, merchant_digest: "other" })],
      online_captured: () => Response.json({ message: "boom", code: "XX000" }, { status: 500 }),
    },
    cf: {
      "GET order": ({ id }: { id: string }) => cf({ order_id: id, order_status: id === TXN ? "PAID" : "EXPIRED" }),
      "GET payments": ({ id }: { id: string }) => id === TXN ? [attempt("SUCCESS")] : [],
    },
  });
  assertEquals((await res.json()).data, { checked: 2, settled: 0, failed: 1 });
  assertEquals(called("online_review").map((c) => c.p_txn_id), [other], "one from an older account goes to a person");
  assertEquals(called("GET order").map((c) => c.id).sort(), [TXN, TXN2]);
  assertEquals(called("online_closed").map((c) => c.p_txn_id), [TXN2]);
});

Deno.test("worker: an abandoned row is closed after an hour, not before", async () => {
  const at = async (n: number) => {
    await run("worker", post({}), { rpc: { online_claim_due: [row({ opened_at: mins(n) })] }, cf: { "GET order": NOT_FOUND } });
    return called("online_closed").length;
  };
  assertEquals([await at(59), await at(61)], [0, 1]);
});

Deno.test("worker: split and refund checks", async () => {
  const worker = (r: Record<string, unknown>, answers: Record<string, unknown>) => run("worker", post({}), { rpc: { online_claim_due: [row({ state: "captured", cf_payment_id: "4039937155", ...r })] }, cf: answers });
  const split = { route: "owner", vendor_id: "vendor_1", split_state: "pending" };
  await worker({ ...split, captured_at: mins(5) }, { "GET recon": { settlement: null, vendors: [] } });
  assertEquals(called("online_split_result"), []);
  await worker({ ...split, captured_at: mins(5) }, { "GET recon": NOT_FOUND });
  assertEquals(called("online_split_result"), []);
  await worker({ ...split, captured_at: mins(61) }, { "GET recon": { vendors: [{ vendor_id: "somebody" }] } });
  assertEquals(called("online_split_result")[0].p_ok, false);
  await worker({ ...split, captured_at: mins(61) }, {});
  assertEquals(called("online_split_result"), [], "no answer is not a failed split");
  await worker({ ...split, captured_at: mins(5) }, { "GET recon": { vendors: [{ vendor_id: "vendor_1", settlement_id: null }] } });
  assertEquals(called("online_split_result")[0].p_ok, true);

  const back = { refund_state: "requested", refund_token: "RF1" };
  await worker({ ...back, refund_at: mins(30) }, { "GET refunds": [] });
  assertEquals(called("online_refund_result"), []);
  await worker({ ...back, refund_at: mins(25 * 60) }, { "GET refunds": [] });
  assertEquals(called("online_refund_result")[0].p_state, "failed");
  // The rest of a payment that was partly refunded before: old news is not news, and ours can still fail.
  const rest = { ...back, refund_at: mins(30), refunded_paise: 100000 };
  const answer = (status: string) => ({ "GET refunds": [refund("D1", 1000, "SUCCESS"), refund("RF1", 4000, status)] });
  await worker(rest, answer("PENDING"));
  assertEquals(called("online_refund_result"), []);
  await worker(rest, answer("SUCCESS"));
  assertEquals([called("online_refund_result")[0].p_state, called("online_refund_result")[0].p_refunded_paise], ["done", 500000]);
  await worker(rest, answer("CANCELLED"));
  assertEquals(called("online_refund_result")[0].p_state, "failed");
});

const paidOut = (o: Record<string, unknown> = {}) => ({
  cf_payment_id: "4039937155", order_id: TXN, entity: "settlement", order_amount: 5000, service_charge: 100, service_tax: 18.0045, settlement_amount: 4881.99,
  transfer_time: "2026-12-27T01:30:00+05:30", transfer_utr: "N87912312", ...o,
});

Deno.test("settlement: only when the money of this payment has left Cashfree", () => {
  const read = (o: Record<string, unknown>) => readSettlement(paidOut(o), "4039937155");
  assertEquals(read({}), { netPaise: 488199, feePaise: 11800, ref: "N87912312", on: "2026-12-27" });
  assertEquals(read({ transfer_time: "2026-12-26T20:00:00Z", cf_payment_id: 4039937155 })?.on, "2026-12-27", "the day in India");
  assertEquals(read({ service_charge: undefined })?.feePaise, null);
  assertEquals(read({ service_charge: 0, service_tax: null, settlement_amount: 5000 }), { netPaise: 500000, feePaise: 0, ref: "N87912312", on: "2026-12-27" });
  for (const o of [{ transfer_utr: "" }, { transfer_utr: null }, { transfer_time: null }, { settlement_amount: null }, { settlement_amount: -5 }, { cf_payment_id: "1" }]) assertEquals(read(o), null);
  for (const o of [null, [], "x", {}]) assertEquals(readSettlement(o, "4039937155"), null);
});

Deno.test("worker: asks a few payments whether Cashfree has paid them into the bank", async () => {
  const held = (o: Record<string, unknown> = {}) => row({ state: "captured", route: "platform", cf_payment_id: "4039937155", ...o });
  const worker = async (rows: unknown, answer: unknown) => {
    const res = await run("worker", post({}), { rpc: { online_claim_due: [], online_claim_unsettled: rows, online_settled: true }, cf: { "GET settlements": answer } });
    return (await res.json()).data;
  };
  assertEquals(await worker([held(), held({ txn_id: TXN2, merchant_digest: "other" })], paidOut()), { checked: 0, settled: 1, failed: 0 });
  assertEquals(called("online_claim_unsettled"), [{ p_limit: 5 }]);
  assertEquals(called("online_settled"), [{ p_cf_payment_id: "4039937155", p_net_paise: 488199, p_fee_paise: 11800, p_ref: "N87912312", p_on: "2026-12-27" }]);
  assertEquals(called("GET settlements").length, 1, "one from another account is left alone");
  assertEquals(await worker([held()], NOT_FOUND), { checked: 0, settled: 0, failed: 0 });
  assertEquals(await worker([held()], paidOut({ transfer_utr: "" })), { checked: 0, settled: 0, failed: 0 });
  assertEquals(await worker([held()], undefined), { checked: 0, settled: 0, failed: 1 });
  assertEquals(called("online_settled"), []);
  assertEquals(await worker(() => Response.json({ message: "boom", code: "XX000" }, { status: 500 }), undefined), { checked: 0, settled: 0, failed: 1 });
});

Deno.test("worker: does nothing without Cashfree's keys", async () => {
  keys(false);
  assertEquals((await (await run("worker", post({}), {})).json()).data, { checked: 0 });
  assertEquals(world.calls, []);
  keys(true);
});

const admin = (body: Record<string, unknown>, set: Partial<typeof world>, aal = "aal2") => run("admin", post(body, aal), { role: "super_admin", ...set });

Deno.test("admin: Super Admin with a two-step code only", async () => {
  assertEquals((await admin({ action: "setup" }, { role: "owner" })).status, 403);
  assertEquals((await admin({ action: "setup" }, {}, "aal1")).status, 403);
  const refused = () => Response.json({ code: "42501", message: "no" }, { status: 403 });
  assertEquals((await admin({ action: "setup" }, { rpc: { sa_online_overview: refused } })).status, 403);
});

Deno.test("admin: setup tells working keys from wrong ones, and never shows them", async () => {
  const webhook = `${DB}/functions/v1/pay-webhook`;
  const works = await (await admin({ action: "setup" }, { cf: { "GET order": NOT_FOUND } })).text();
  assertEquals(JSON.parse(works).data, { keys_set: true, live: false, works: true, webhook });
  assert(!works.includes(TEST.appId) && !works.includes(TEST.secret));
  assertEquals((await (await admin({ action: "setup" }, { cf: { "GET order": no(401, "request_failed") } })).json()).data.works, false);
  keys(false);
  assertEquals((await (await admin({ action: "setup" }, {})).json()).data, { keys_set: false, live: true, works: false, webhook });
  keys(true);
});

Deno.test("admin: refund", async () => {
  const paid = row({ state: "captured", cf_payment_id: "4039937155" });
  const set = (answer: unknown) => ({ rows: [paid], rpc: { online_refund_begin: { ...paid, refund_token: "RF1" } }, cf: { "POST refunds": answer } });
  const ask = { action: "refund", txn_id: TXN, reason: "Paid twice" };
  assertEquals((await admin(ask, set(refund("RF1", 5000, "PENDING")))).status, 200);
  assertEquals(called("POST refunds"), [{ refund_amount: 5000, refund_id: "RF1", refund_note: "Paid twice", refund_speed: "STANDARD" }]);
  assertEquals(called("online_refund_result")[0].p_state, "requested");
  assertEquals((await admin(ask, set(no(400, "refund_failed", "Low balance")))).status, 409);
  assertEquals(called("online_refund_result")[0], { p_txn_id: TXN, p_state: "failed", p_request_id: null, p_note: "Low balance" });
  // Cashfree takes refunds only from listed IP addresses. The message says what to do, without the address.
  const blocked = await (await admin(ask, set(no(403, "ip_not_whitelisted", "The IP address 203.0.113.10 is not on the whitelist")))).json();
  assertStringIncludes(blocked.error, "Refund it in the Cashfree dashboard");
  assert(!blocked.error.includes("203.0"));
  // No answer: it stays requested, so nobody asks Cashfree a second time by mistake.
  assertEquals((await admin(ask, set(undefined))).status, 503);
  assertEquals(called("online_refund_result"), []);
  const part = { ...paid, refunded_paise: 100000, refund_state: "done" };
  await admin({ ...ask, reason: "The rest" }, { ...set(refund("RF1", 4000, "PENDING")), rows: [part] });
  assertEquals(called("POST refunds")[0].refund_amount, 4000);
});

Deno.test("admin: check reads the split and the refunds of a paid order", async () => {
  const paid = row({ state: "captured", route: "owner", vendor_id: "vendor_1", split_state: "pending", cf_payment_id: "4039937155", captured_at: mins(5) });
  await admin({ action: "check", txn_id: TXN }, { rows: [paid], cf: { "GET recon": { vendors: [{ vendor_id: "vendor_1" }] }, "GET refunds": [refund("dashboard", 5000, "SUCCESS")] } });
  assertEquals([called("online_split_result")[0].p_ok, called("online_refund_result")[0].p_state], [true, "done"]);
});

Deno.test("admin: check also asks whether collected rent is in the bank", async () => {
  const held = row({ state: "captured", route: "platform", cf_payment_id: "4039937155" });
  const ask = async (o: Record<string, unknown>) => (await admin({ action: "check", txn_id: TXN }, { rows: [{ ...held, ...o }], rpc: { online_settled: true }, cf: { "GET settlements": paidOut() } })).status;
  assertEquals([await ask({}), called("online_settled").length], [200, 1]);
  assertEquals([await ask({ settled_on: "2026-12-27" }), called("GET settlements").length], [200, 0]);
  assertEquals([await ask({ route: "owner" }), called("GET settlements").length], [200, 0]);
});

Deno.test("admin: rent that goes back to the tenant is not sent to the owner as well", async () => {
  const stuck = { state: "captured", route: "owner", vendor_id: "vendor_1", cf_payment_id: "4039937155", split_state: "failed" };
  const again = async (o: Record<string, unknown>, answers: Record<string, unknown> = { "POST split": { status: "OK" } }) =>
    (await admin({ action: "retry_split", txn_id: TXN }, { rows: [row({ ...stuck, ...o })], cf: { "GET recon": { vendors: [] }, ...answers } })).status;
  assertEquals(await again({ refund_state: "requested" }), 409);
  assertEquals(await again({ refund_state: "done", refunded_paise: 500000 }), 409);
  assertEquals(called("POST split"), []);
  assertEquals(await again({ refund_state: "failed" }), 200);
  assertEquals(called("POST split"), [{ split: [{ vendor_id: "vendor_1", amount: 5000 }], disable_split: true }]);
  assertEquals(await again({}, { "GET recon": { vendors: [{ vendor_id: "vendor_1" }] } }), 200);
  assertEquals(called("POST split"), [], "the owner has it already");
  assertEquals(await again({}, { "POST split": no(403, "ip_not_whitelisted") }), 409);
  assertStringIncludes(String(called("online_split_result")[0].p_note), "in the Cashfree dashboard");
});

Deno.test("admin: a payment made with another Cashfree account is left alone", async () => {
  const res = await admin({ action: "refund", txn_id: TXN, reason: "x y z" }, { rows: [row({ state: "captured", merchant_digest: "other" })] });
  assertEquals(res.status, 409);
  assertEquals(called("online_refund_begin"), []);
});

Deno.test("adapter: an order without a session or with another amount is not used", async () => {
  const make = () => createOrder(TEST, { txn_id: TXN, purpose: "rent", amount_paise: 500000, month: "2026-12" }, PAYER, USER, { notify: "https://x/n" });
  for (const answer of [cf({ payment_session_id: "" }), cf({ order_amount: 1 })]) {
    Object.assign(world, { cf: { "POST orders": answer } });
    await assertRejects(make);
  }
  Object.assign(world, { cf: { "GET order": cf(), "GET payments": { message: "x" } } });
  await assertRejects(() => lookUp(TEST, TXN, 500000));
});
