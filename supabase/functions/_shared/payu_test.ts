// deno test --allow-env supabase/functions/_shared/payu_test.ts
// The PayU helpers, and the four PayU functions run against a stand-in for PayU and the database.
// No network, no secrets, no real key.
import { assert, assertEquals, assertRejects, assertStringIncludes, assertThrows } from "jsr:@std/assert@1";
import { createHash } from "node:crypto";
import {
  accountDigest,
  askSettlements,
  checkoutForm,
  payerOf,
  payuAccount,
  readPayment,
  readRefunds,
  readSettlements,
  toPaise,
  webhookKey,
} from "./payu.ts";

const sha512 = (s: string) => createHash("sha512").update(s).digest("hex");
const TEST = { key: "TESTKEY", salt: "TESTSALT", live: false };
const TXN = "PU0123456789abcdef012345";
const TXN2 = "PUfedcba9876543210fedcba";
const PG = "11111111-2222-4333-8444-555555555555";
const USER = "99999999-2222-4333-8444-555555555555";

// ───────────────────────── Helpers ─────────────────────────

Deno.test("account: off until both secrets are set; live unless PAYU_MODE is test", () => {
  const from = (o: Record<string, string>) => payuAccount((n) => o[n]);
  assertEquals(from({}), null);
  assertEquals(from({ PAYU_MERCHANT_KEY: "k" }), null);
  assertEquals(from({ PAYU_MERCHANT_KEY: " k ", PAYU_MERCHANT_SALT: "s" }), { key: "k", salt: "s", live: true });
  assertEquals(from({ PAYU_MERCHANT_KEY: "k", PAYU_MERCHANT_SALT: "s", PAYU_MODE: "TEST" })?.live, false);
});

Deno.test("money: only plain amounts are read", () => {
  assertEquals(["5000", "5000.0", "5000.00", "0.5", 2, "2.0000"].map(toPaise), [500000, 500000, 500000, 50, 200, 200]);
  assertEquals(["", null, undefined, "5,000", "-1", "1e3", "5.001", "NaN"].map(toPaise), Array(8).fill(null));
});

Deno.test("payer: cleaned for PayU, or what is missing", () => {
  assertEquals(payerOf({ name: "Ravi  Kumar|x", email: " A@B.in ", phone: "+91 98765-43210" }), {
    firstname: "Ravi",
    email: "a@b.in",
    phone: "9876543210",
  });
  assertEquals((payerOf({ name: "రవి కుమార్", email: "a@b.in", phone: "09876543210" }) as { firstname: string }).firstname, "రవి");
  assertEquals((payerOf({ name: "|||", email: "a@b.in", phone: "9876543210" }) as { firstname: string }).firstname, "Customer");
  assertEquals(payerOf({ name: "R", email: null, phone: "9876543210" }), { missing: "email" });
  assertEquals(payerOf({ name: "R", email: "a|b@c.in", phone: "9876543210" }), { missing: "email" });
  assertEquals(payerOf({ name: "R", email: "a@b.in", phone: "12345" }), { missing: "phone" });
});

const payer = { firstname: "Ravi", email: "a@b.in", phone: "9876543210" };

Deno.test("form: signed the way PayU documents it", async () => {
  const f = await checkoutForm(TEST, { txn_id: TXN, purpose: "rent", amount_paise: 500000, month: "2026-12", hostel_id: PG }, payer, "https://x/r");
  assertEquals(f.action, "https://test.payu.in/_payment");
  const ref = "PG" + PG.replaceAll("-", "");
  assertEquals(f.fields.hash, sha512(`TESTKEY|${TXN}|5000.00|Rent 2026-12|Ravi|a@b.in|${ref}||||||||||TESTSALT`));
  assertEquals(f.fields.enforce_paymethod, "upi");
  assertEquals(f.fields.splitRequest, undefined);
  assert(!JSON.stringify(f).includes("TESTSALT"), "the salt must never leave the server");
});

Deno.test("form: rent straight to an owner carries the full amount and a signed split", async () => {
  const f = await checkoutForm(
    { ...TEST, live: true },
    { txn_id: TXN, purpose: "rent", amount_paise: 123450, month: "2026-12", hostel_id: PG, child_key: "ChildKey1" },
    payer,
    "https://x/r",
  );
  assertEquals(f.action, "https://secure.payu.in/_payment");
  const split = `{"type":"absolute","splitInfo":{"ChildKey1":{"aggregatorSubTxnId":"${TXN}S","aggregatorSubAmt":"1234.50"}}}`;
  assertEquals(f.fields.splitRequest, split);
  assertEquals(
    f.fields.hash,
    sha512(`TESTKEY|${TXN}|1234.50|Rent 2026-12|Ravi|a@b.in|PG${PG.replaceAll("-", "")}||||||||||TESTSALT|${split}`),
  );
});

const reply = (row: Record<string, unknown> | null, txn = TXN) => ({
  status: 1,
  msg: "1 out of 1 Transactions Fetched Successfully",
  transaction_details: row ? { [txn]: { txnid: txn, transaction_amount: "5000.00", amt: "5000.00", ...row } } : {},
});
const NOT_FOUND = { status: 0, msg: "0 out of 1", transaction_details: { [TXN]: { mihpayid: "Not Found", status: "Not Found" } } };
const CAPTURED = { mihpayid: "403993715531077182", bank_ref_num: "431998369241", mode: "UPI", status: "success", unmappedstatus: "captured" };

Deno.test("payment: only a captured payment of the right amount counts as paid", () => {
  const read = (r: Record<string, unknown>) => readPayment(r, TXN, 500000);
  assertEquals(read(reply(CAPTURED)), { state: "captured", payuId: "403993715531077182", bankRef: "431998369241", mode: "UPI" });
  // A scan-to-pay capture reports its own mode, and charges added for the payer raise amt only.
  assertEquals(read(reply({ ...CAPTURED, mode: "SBQR", amt: "5118.00" })).state, "captured");
  assertEquals(read(reply({ ...CAPTURED, transaction_amount: "4999.00" })).state, "review");
  assertEquals(read(reply({ ...CAPTURED, txnid: TXN2 })).state, "review");
  assertEquals(read(reply({ ...CAPTURED, mihpayid: "x" })).state, "review");
  assertEquals(read(reply({ status: "success", unmappedstatus: "auth" })).state, "waiting");
  assertEquals(read(reply({ status: "pending", unmappedstatus: "initiated" })).state, "opened");
  assertEquals(read(reply({ status: "pending", unmappedstatus: "in progress" })).state, "waiting");
  assertEquals(read(reply({ status: "failure", unmappedstatus: "userCancelled" })), { state: "closed", note: "Cancelled before paying." });
  assertEquals(read(reply({ status: "failure", unmappedstatus: "autoRefund" })), { state: "closed", note: "PayU is returning this money." });
  assertEquals(read(reply({ status: "failure", unmappedstatus: "failed" })), { state: "closed", note: "The bank did not approve it." });
  assertEquals(read(NOT_FOUND).state, "missing");
  // A wrong key or an outage says nothing about the payment, so it must not read as "not paid".
  assertThrows(() => read({ status: 0, msg: "Invalid Hash." }));
  assertThrows(() => read(reply(null)));
});

Deno.test("refunds: total returned, and what became of ours", () => {
  const rows = (...r: Record<string, string>[]) => ({ status: 1, "Refund Details": { "4039": r } });
  assertEquals(readRefunds(rows({ RefundToken: "RF1", RequestID: "9", Amount: "10.00", Status: "success" }, { RefundToken: "x", Amount: "5.00", Status: "SUCCESS" }), "RF1"), {
    refundedPaise: 1500,
    requestId: "9",
    seen: true,
    failed: false,
  });
  assertEquals(readRefunds(rows({ RefundToken: "RF1", RequestID: "9", Amount: "10.00", Status: "FAILURE" }), "RF1").failed, true);
  assertEquals(readRefunds(rows({ RefundToken: "RF1", RequestID: "9", Amount: "10.00", Status: "QUEUED" }), "RF1"), {
    refundedPaise: 0,
    requestId: "9",
    seen: true,
    failed: false,
  });
  assertEquals(readRefunds({ status: 0, msg: "none" }, "RF1"), { refundedPaise: 0, requestId: null, seen: false, failed: false });
});

Deno.test("settlements: captures with a bank reference only", async () => {
  const sample = {
    status: 0,
    result: {
      data: [
        {
          utrNumber: "523871332950",
          settlementCompletedDate: "2025-08-26 02:51:22.000000",
          transaction: [
            { action: "capture", payuId: "24868774786", merchantNetAmount: "2467.13" },
            { action: "refund", payuId: "24868774787", merchantNetAmount: "-10" },
          ],
        },
        { utrNumber: null, settlementCompletedDate: "0000-00-00 00:00:00", transaction: [{ action: "capture", payuId: "1234567", merchantNetAmount: "1" }] },
      ],
    },
  };
  assertEquals(readSettlements(sample), [{ payuId: "24868774786", netPaise: 246713, ref: "523871332950", on: "2025-08-26" }]);
  assertEquals(readSettlements({ status: 1 }), []);
  const original = globalThis.fetch;
  let seen: Request | undefined;
  globalThis.fetch = ((url: string, init: RequestInit) => {
    seen = new Request(url, init);
    return Promise.resolve(Response.json(sample));
  }) as typeof fetch;
  try {
    await askSettlements({ ...TEST, live: true }, "2026-12-20", "2026-12-22");
  } finally {
    globalThis.fetch = original;
  }
  const date = seen!.headers.get("date")!;
  assert(date.endsWith("GMT"), "the signed Date header must be sent");
  assertStringIncludes(seen!.headers.get("authorization")!, `username="TESTKEY", algorithm="sha512", headers="date", signature="${sha512(`|${date}|TESTSALT`)}"`);
  assert(!seen!.url.includes("/?"), "PayU refuses a trailing slash");
});

// ───────────────────────── The functions ─────────────────────────

type Handler = (req: Request) => Response | Promise<Response>;
const jwt = (aal: string) => ["e30", btoa(JSON.stringify({ sub: USER, aal })).replace(/=+$/, ""), "c2ln"].join(".");

const world = {
  role: "student",
  rows: [] as Record<string, unknown>[],
  rpc: {} as Record<string, unknown>,
  payu: {} as Record<string, unknown>,
  calls: [] as { name: string; args: Record<string, unknown> }[],
};
const called = (name: string) => world.calls.filter((c) => c.name === name).map((c) => c.args);

const load: Record<string, () => Promise<unknown>> = {
  checkout: () => import("../payu-checkout/index.ts"),
  back: () => import("../payu-return/index.ts"),
  worker: () => import("../payu-worker/index.ts"),
  admin: () => import("../payu-admin/index.ts"),
};
const handlers: Record<string, Handler> = {};

const DB = "http://db.test";
for (const [k, v] of Object.entries({ SUPABASE_URL: DB, SUPABASE_ANON_KEY: "anon", SUPABASE_SERVICE_ROLE_KEY: "service", PAYU_MODE: "test", PAYU_TEST_USERS: `x, ${USER}` })) {
  Deno.env.set(k, v);
}
const keys = (on: boolean) =>
  on
    ? (Deno.env.set("PAYU_MERCHANT_KEY", TEST.key), Deno.env.set("PAYU_MERCHANT_SALT", TEST.salt))
    : (Deno.env.delete("PAYU_MERCHANT_KEY"), Deno.env.delete("PAYU_MERCHANT_SALT"));

globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
  const req = new Request(input, init);
  const url = new URL(req.url);
  if (url.origin !== DB) {
    const body = new URLSearchParams(await req.text());
    const command = body.get("command") ?? "settlements";
    if (body.has("hash")) assertEquals(body.get("hash"), sha512(["TESTKEY", command, body.get("var1"), "TESTSALT"].join("|")));
    world.calls.push({ name: `payu:${command}`, args: Object.fromEntries(body) });
    const answer = world.payu[command];
    if (answer === undefined) return new Response("down", { status: 502 });
    return Response.json(typeof answer === "function" ? answer(body) : answer);
  }
  if (url.pathname === "/auth/v1/user") return Response.json({ id: USER, aud: "authenticated" });
  if (url.pathname.includes("/factors")) return Response.json([{ id: "f1", status: "verified", factor_type: "totp" }]);
  if (url.pathname === "/rest/v1/users") {
    return Response.json({ id: USER, role: world.role, status: "active", hostel_id: PG, full_name: "Ravi K", email: null, email_verified_at: null, must_change_password: false, deleted_at: null });
  }
  if (url.pathname === "/rest/v1/payu_payments") {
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
  Object.assign(world, { role: "student", rows: [], rpc: {}, payu: {}, calls: [] }, set);
  return await handlers[name](request);
}
const post = (body: unknown, aal = "aal2") =>
  new Request("http://fn/x", { method: "POST", headers: { Authorization: `Bearer ${jwt(aal)}`, "Content-Type": "application/json" }, body: JSON.stringify(body) });
const checkout = async (body: Record<string, unknown>, set: Partial<typeof world>) => {
  const res = await run("checkout", post({ purpose: "rent", month: "2026-12", ...body }), set);
  return { status: res.status, ...(await res.json()) };
};

const mins = (n: number) => new Date(Date.now() - n * 60_000).toISOString();
const DIGEST = await accountDigest(TEST);
const PAYER = { name: "Ravi K", email: "a@b.in", phone: "9876543210" };
const row = (o: Record<string, unknown> = {}) => ({
  txn_id: TXN, purpose: "rent", amount_paise: 500000, due_paise: 500000, month: "2026-12", plan_id: null, hostel_id: PG,
  state: "open", route: "platform", child_key: null, opened_at: mins(1), captured_at: null, payu_id: null,
  merchant_digest: DIGEST, split_state: null, refund_state: null, refund_token: null, ...o,
});
/** payu_open_rent: the open order until it is closed, then what is owed, then a new order. */
const orders = (first: Record<string, unknown>) => (args: { p_expected_paise: number | null }) =>
  called("payu_closed").length === 0 ? first : args.p_expected_paise === null
    ? { state: "none", amount_paise: 500000 }
    : row({ state: "ready", txn_id: TXN2 });
const OPEN = { action: "open", expected_paise: 500000 };

Deno.test("checkout: works only for people who may pay, and only with clean input", async () => {
  assertEquals((await checkout({ action: "pay" }, {})).status, 400);
  assertEquals((await checkout({ action: "open" }, {})).status, 400);
  assertEquals((await checkout({ action: "status", month: "2026-13" }, {})).status, 400);
  assertEquals((await checkout({ action: "status" }, { role: "warden" })).status, 403);
  const anon = new Request("http://fn/x", { method: "POST", body: JSON.stringify({ action: "status", month: "2026-12" }) });
  assertEquals((await run("checkout", anon, {})).status, 401);
});

Deno.test("checkout: off until PayU's keys are set, but a paid month still shows", async () => {
  keys(false);
  assertEquals((await checkout(OPEN, { rpc: { payu_open_rent: { state: "none", amount_paise: 500000 } } })).data.state, "not_ready");
  assertEquals((await checkout({ action: "status" }, { rpc: { payu_open_rent: { state: "paid" } } })).data.state, "paid");
  keys(true);
});

Deno.test("checkout: in test mode only the named people can pay, because PayU's test cards are public", async () => {
  Deno.env.set("PAYU_TEST_USERS", "somebody-else");
  const r = await checkout(OPEN, { rpc: { payu_payer: PAYER, payu_open_rent: { state: "none", amount_paise: 500000 } } });
  assertEquals([r.data.state, called("payu_open_rent")[0].p_expected_paise], ["not_ready", null]);
  Deno.env.set("PAYU_TEST_USERS", USER);
});

Deno.test("checkout: opens a new order with a form for PayU", async () => {
  const r = await checkout(OPEN, { rpc: { payu_payer: PAYER, payu_open_rent: row({ state: "ready" }) } });
  assertEquals([r.data.state, r.data.fields.txnid, r.data.fields.amount, r.data.action], ["ready", TXN, "5000.00", "https://test.payu.in/_payment"]);
  assertEquals(r.data.fields.surl, `${DB}/functions/v1/payu-return`);
  assertEquals(called("payu_open_rent")[0].p_user_id, USER);
  const web = await checkout({ ...OPEN, web: true }, { rpc: { payu_payer: PAYER, payu_open_rent: row({ state: "ready" }) } });
  assertEquals(web.data.fields.surl, `${DB}/functions/v1/payu-return?to=rent`);
});

Deno.test("checkout: asks for an e-mail before an order exists", async () => {
  const r = await checkout(OPEN, { rpc: { payu_payer: { ...PAYER, email: null } } });
  assertEquals(r.data.state, "need_email");
  assertEquals(called("payu_open_rent").length, 0);
});

Deno.test("checkout: a payment that went through is recorded from PayU's answer", async () => {
  const r = await checkout({ action: "status" }, {
    rows: [row({ state: "captured", payu_id: CAPTURED.mihpayid, posted_at: mins(0) })],
    rpc: { payu_open_rent: row() },
    payu: { verify_payment: reply(CAPTURED) },
  });
  assertEquals(r.data.state, "received");
  assertEquals(called("payu_captured"), [{ p_txn_id: TXN, p_amount_paise: 500000, p_payu_id: CAPTURED.mihpayid, p_bank_ref: "431998369241", p_mode: "UPI" }]);
});

Deno.test("checkout: when PayU answered before the payer came back, the end of that payment is reported", async () => {
  const none = { payu_open_rent: { state: "none", amount_paise: 500000 } };
  const status = { action: "status" };
  const paid = await checkout(status, { rpc: { payu_open_rent: { state: "paid" } }, rows: [row({ state: "captured", posted_at: mins(0) })] });
  assertEquals([paid.data.state, paid.data.amount_paise], ["received", 500000]);
  const extra = await checkout(status, { rpc: { payu_open_rent: { state: "paid" } }, rows: [row({ state: "captured", posted_at: null })] });
  assertEquals(extra.data.state, "checking");
  const refused = await checkout(status, { rpc: none, rows: [row({ state: "closed", note: "The bank did not approve it." })] });
  assertEquals([refused.data.state, refused.data.note, refused.data.amount_paise], ["failed", "The bank did not approve it.", 500000]);
  assertEquals((await checkout(status, { rpc: none })).data.state, "none");
  const desk = await checkout(status, { rpc: { payu_open_rent: { state: "paid" } }, rows: [row({ state: "closed", note: "x" })] });
  assertEquals(desk.data.state, "paid", "a month settled at the desk after a failed try is simply paid");
});

Deno.test("checkout: money for a month that was already paid is not called received", async () => {
  const r = await checkout({ action: "status" }, {
    rows: [row({ state: "captured", posted_at: null })],
    rpc: { payu_open_rent: row() },
    payu: { verify_payment: reply(CAPTURED) },
  });
  assertEquals(r.data.state, "checking");
});

Deno.test("checkout: a payer who only looked at the page can start again at once", async () => {
  const r = await checkout(OPEN, {
    rpc: { payu_payer: PAYER, payu_open_rent: orders(row()) },
    payu: { verify_payment: reply({ status: "pending", unmappedstatus: "initiated" }) },
  });
  assertEquals([r.data.state, r.data.txn_id], ["ready", TXN2]);
  assertEquals(called("payu_closed").length, 1);
});

Deno.test("checkout: a payment the bank may still answer is protected from a second one", async () => {
  const pending = { verify_payment: reply({ status: "pending", unmappedstatus: "in progress" }) };
  const early = await checkout({ ...OPEN, restart: true }, { rpc: { payu_payer: PAYER, payu_open_rent: orders(row()) }, payu: pending });
  assertEquals([early.data.state, early.data.can_restart], ["waiting", false]);
  const late = { rpc: { payu_payer: PAYER, payu_open_rent: orders(row({ opened_at: mins(17) })) }, payu: pending };
  const asked = await checkout(OPEN, late);
  assertEquals([asked.data.state, asked.data.can_restart], ["waiting", true]);
  assertEquals((await checkout({ ...OPEN, restart: true }, late)).data.txn_id, TXN2);
});

Deno.test("checkout: an order PayU never saw is reused, unless the amount changed or it is old", async () => {
  const payu = { verify_payment: NOT_FOUND };
  const same = await checkout(OPEN, { rpc: { payu_payer: PAYER, payu_open_rent: orders(row()) }, payu });
  assertEquals([same.data.state, same.data.txn_id], ["ready", TXN]);
  const changed = await checkout(OPEN, { rpc: { payu_payer: PAYER, payu_open_rent: orders(row({ amount_paise: 400000 })) }, payu });
  assertEquals(changed.data.txn_id, TXN2);
  const old = await checkout(OPEN, { rpc: { payu_payer: PAYER, payu_open_rent: orders(row({ opened_at: mins(61) })) }, payu });
  assertEquals(old.data.txn_id, TXN2);
});

Deno.test("checkout: a refused payment says why and what is owed now", async () => {
  const r = await checkout({ action: "status" }, {
    rpc: { payu_open_rent: orders(row({ due_paise: 450000 })) },
    payu: { verify_payment: reply({ status: "failure", unmappedstatus: "failed" }) },
  });
  assertEquals([r.data.state, r.data.note, r.data.amount_paise], ["failed", "The bank did not approve it.", 450000]);
});

Deno.test("checkout: when PayU does not answer nothing is recorded and the payer is warned", async () => {
  const r = await checkout({ action: "status" }, { rpc: { payu_open_rent: row() } });
  assertEquals(r.status, 503);
  assertStringIncludes(r.error, "do not pay again");
  assertEquals(world.calls.filter((c) => c.name.startsWith("payu_") && c.name !== "payu_open_rent"), []);
  const wrongSalt = await checkout({ action: "status" }, { rpc: { payu_open_rent: row() }, payu: { verify_payment: { status: 0, msg: "Invalid Hash." } } });
  assertEquals(wrongSalt.status, 503);
});

Deno.test("checkout: an owner buys a plan", async () => {
  const body = { purpose: "plan", month: undefined, hostel_id: PG, action: "open", plan_id: "monthly", web: true };
  const order = row({ state: "ready", purpose: "plan", month: null, plan_id: "monthly", amount_paise: 109900 });
  const r = await checkout(body, { role: "owner", rpc: { payu_payer: PAYER, payu_open_plan: order } });
  assertEquals([r.data.state, r.data.fields.productinfo, r.data.fields.enforce_paymethod], ["ready", "Apnivaas plan monthly", undefined]);
  assertEquals((await checkout(body, { role: "student" })).status, 403);
});

const form = (o: Record<string, string>, to = "") => new Request(`http://fn/payu-return${to}`, { method: "POST", body: new URLSearchParams(o) });

Deno.test("return: a posted success is not believed; PayU's own answer is recorded", async () => {
  const forged = { status: "success", unmappedstatus: "captured", txnid: TXN, amount: "5000.00", mihpayid: "999999999", hash: "0".repeat(128) };
  const res = await run("back", form(forged), { rows: [row()], payu: { verify_payment: reply({ status: "failure", unmappedstatus: "userCancelled" }) } });
  assertEquals(res.status, 200);
  assertEquals(called("payu_captured"), []);
  assertEquals(called("payu_closed").length, 1);
  await run("back", form(forged), { rows: [row()], payu: { verify_payment: reply(CAPTURED) } });
  assertEquals(called("payu_captured")[0].p_payu_id, CAPTURED.mihpayid);
});

Deno.test("return: a payment closed earlier is still recorded when the money arrives", async () => {
  await run("back", form({ txnid: TXN, status: "success" }), { rows: [row({ state: "closed" })], payu: { verify_payment: reply(CAPTURED) } });
  assertEquals(called("payu_captured").length, 1);
});

Deno.test("return: junk is ignored, and the browser only goes to our own pages", async () => {
  for (const req of [form({ txnid: "x' or 1=1" }), form({}), new Request("http://fn/r", { method: "POST", body: "{bad" }), new Request("http://fn/r", { method: "POST", body: "a".repeat(40_000) }), new Request("http://fn/r")]) {
    assertEquals((await run("back", req, { rows: [row()] })).status, 200);
    assertEquals(world.calls, []);
  }
  const home = await run("back", form({}, "?to=rent"), {});
  assertEquals([home.status, home.headers.get("location")], [303, "https://apnivaas.vercel.app/student/pay?returned=1"]);
  assertEquals((await run("back", form({}, "?to=https://evil.example"), {})).status, 200);
});

Deno.test("return: refund and dispute webhooks", async () => {
  const json = (o: unknown, path = "r") => new Request(`http://fn/${path}`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(o) });
  const paid = row({ state: "captured", payu_id: "4039937155", refund_token: "RF1", refund_state: "requested" });
  await run("back", json({ action: "refund", merchantTxnId: TXN, mihpayid: "4039937155 ", status: "success" }), {
    rows: [paid],
    payu: { getAllRefundsFromTxnIds: { "Refund Details": { "4039937155": [{ RefundToken: "RF1", RequestID: "7", Amount: "5000.00", Status: "success" }] } } },
  });
  assertEquals(called("payu_refund_result"), [{ p_txn_id: TXN, p_state: "done", p_refunded_paise: 500000, p_request_id: "7" }]);
  const dispute = { event: "dispute", txn_id: "4039937155", cb_type: "Chargeback", due_date: "2026-12-30" };
  await run("back", json(dispute), { rows: [paid] });
  assertEquals(called("payu_disputed"), [], "anybody can post to the plain address");
  await run("back", json(dispute, `payu-return/${await webhookKey(TEST)}`), { rows: [paid] });
  assertEquals(called("payu_disputed"), [{ p_payu_id: "4039937155", p_note: "Chargeback, reply by 2026-12-30" }]);
  // Somebody who uses up the open address's limit cannot hide a dispute, and a failure makes PayU send it again.
  const down = () => Response.json({ message: "boom", code: "XX000" }, { status: 500 });
  const keyed = `payu-return/${await webhookKey(TEST)}`;
  const full = { rate_limit: { allowed: false, retry_after_seconds: 60 } };
  await run("back", json(dispute, keyed), { rows: [paid], rpc: full });
  assertEquals(called("payu_disputed").length, 1);
  await run("back", form({ txnid: TXN }), { rows: [row()], rpc: full, payu: { verify_payment: reply(CAPTURED) } });
  assertEquals(called("payu_captured"), []);
  assertEquals((await run("back", json(dispute, keyed), { rows: [paid], rpc: { payu_disputed: down } })).status, 503);
});

Deno.test("worker: records many payments with one question, and one bad row does not stop the rest", async () => {
  const two = {
    status: 1,
    transaction_details: {
      [TXN]: { txnid: TXN, transaction_amount: "5000.00", ...CAPTURED },
      [TXN2]: { txnid: TXN2, transaction_amount: "5000.00", status: "failure", unmappedstatus: "bounced" },
    },
  };
  const res = await run("worker", post({}), {
    rpc: {
      payu_claim_due: [row(), row({ txn_id: TXN2 }), row({ txn_id: "PU" + "1".repeat(22), merchant_digest: "other" })],
      payu_captured: () => Response.json({ message: "boom", code: "XX000" }, { status: 500 }),
    },
    payu: { verify_payment: two },
  });
  assertEquals((await res.json()).data, { checked: 2, settled: 0, failed: 1 });
  assertEquals(called("payu_review").map((c) => c.p_txn_id), ["PU" + "1".repeat(22)], "one from an older key goes to a person");
  assertEquals(called("payu:verify_payment").map((c) => c.var1), [`${TXN}|${TXN2}`]);
  assertEquals(called("payu_closed").length, 1);
});

Deno.test("worker: split and refund checks", async () => {
  const split = { state: "captured", route: "owner", child_key: "ChildKey1", payu_id: "4039937155", split_state: "pending" };
  await run("worker", post({}), { rpc: { payu_claim_due: [row({ ...split, captured_at: mins(5) })] }, payu: { get_split_info: { status: 0 } } });
  assertEquals(called("payu_split_result"), []);
  await run("worker", post({}), { rpc: { payu_claim_due: [row({ ...split, captured_at: mins(61) })] }, payu: { get_split_info: { status: 0 } } });
  assertEquals(called("payu_split_result")[0].p_ok, false);
  await run("worker", post({}), { rpc: { payu_claim_due: [row({ ...split, captured_at: mins(5) })] }, payu: { get_split_info: { status: 1, splitStatus: "success" } } });
  assertEquals(called("payu_split_result")[0].p_ok, true);
  const refund = { state: "captured", payu_id: "4039937155", refund_state: "requested", refund_token: "RF1" };
  await run("worker", post({}), { rpc: { payu_claim_due: [row({ ...refund, refund_at: mins(30) })] }, payu: { getAllRefundsFromTxnIds: { status: 0 } } });
  assertEquals(called("payu_refund_result"), []);
  await run("worker", post({}), { rpc: { payu_claim_due: [row({ ...refund, refund_at: mins(25 * 60) })] }, payu: { getAllRefundsFromTxnIds: { status: 0 } } });
  assertEquals(called("payu_refund_result")[0].p_state, "failed");
  // The rest of a payment that was partly refunded before: old news is not news, and ours can still fail.
  const rest = row({ ...refund, refund_at: mins(30), refunded_paise: 100000 });
  const answer = (status: string) => ({ getAllRefundsFromTxnIds: { "Refund Details": { x: [{ RefundToken: "D1", Amount: "1000.00", Status: "success" }, { RefundToken: "RF1", RequestID: "8", Amount: "4000.00", Status: status }] } } });
  await run("worker", post({}), { rpc: { payu_claim_due: [rest] }, payu: answer("QUEUED") });
  assertEquals(called("payu_refund_result"), []);
  await run("worker", post({}), { rpc: { payu_claim_due: [rest] }, payu: answer("success") });
  assertEquals([called("payu_refund_result")[0].p_state, called("payu_refund_result")[0].p_refunded_paise], ["done", 500000]);
  await run("worker", post({}), { rpc: { payu_claim_due: [rest] }, payu: answer("FAILURE") });
  assertEquals(called("payu_refund_result")[0].p_state, "failed");
});

Deno.test("worker: does nothing without PayU's keys", async () => {
  keys(false);
  assertEquals((await (await run("worker", post({}), {})).json()).data, { checked: 0 });
  assertEquals(world.calls, []);
  keys(true);
});

Deno.test("admin: Super Admin with a two-step code only", async () => {
  assertEquals((await run("admin", post({ action: "setup" }), { role: "owner" })).status, 403);
  assertEquals((await run("admin", post({ action: "setup" }, "aal1"), { role: "super_admin" })).status, 403);
  const refused = () => Response.json({ code: "42501", message: "no" }, { status: 403 });
  assertEquals((await run("admin", post({ action: "setup" }), { role: "super_admin", rpc: { sa_payu_overview: refused } })).status, 403);
});

Deno.test("admin: setup tells a working key from a wrong one, and never shows it", async () => {
  const probe = "PU" + "0".repeat(22);
  const good = { status: 0, transaction_details: { [probe]: { mihpayid: "Not Found", status: "Not Found" } } };
  const works = await (await run("admin", post({ action: "setup" }), { role: "super_admin", payu: { verify_payment: good } })).text();
  const webhook = `${DB}/functions/v1/payu-return/${await webhookKey(TEST)}`;
  assertEquals(JSON.parse(works).data, { keys_set: true, live: false, works: true, webhook });
  assert(!works.includes(TEST.key) && !works.includes(TEST.salt));
  const bad = await run("admin", post({ action: "setup" }), { role: "super_admin", payu: { verify_payment: { status: 0, msg: "Invalid Hash." } } });
  assertEquals((await bad.json()).data.works, false);
});

Deno.test("admin: refund", async () => {
  const paid = row({ state: "captured", payu_id: "4039937155" });
  const set = (answer: unknown) => ({ role: "super_admin", rows: [paid], rpc: { payu_refund_begin: { ...paid, refund_token: "RF1" } }, payu: { cancel_refund_transaction: answer } });
  const good = await run("admin", post({ action: "refund", txn_id: TXN, reason: "Paid twice" }), set({ status: 1, error_code: 102, request_id: "55" }));
  assertEquals(good.status, 200);
  const sent = called("payu:cancel_refund_transaction")[0];
  assertEquals([sent.var1, sent.var2, sent.var3, sent.var8], ["4039937155", "RF1", "5000.00", undefined]);
  assertEquals(called("payu_refund_result")[0].p_state, "requested");
  const no = await run("admin", post({ action: "refund", txn_id: TXN, reason: "Paid twice" }), set({ status: 0, error_code: 105, msg: "Low balance" }));
  assertEquals(no.status, 409);
  assertEquals(called("payu_refund_result")[0], { p_txn_id: TXN, p_state: "failed", p_request_id: null, p_note: "Low balance" });
  // No answer: it stays requested, so nobody asks PayU a second time by mistake.
  assertEquals((await run("admin", post({ action: "refund", txn_id: TXN, reason: "Paid twice" }), set(undefined))).status, 503);
  assertEquals(called("payu_refund_result"), []);
  const part = { ...paid, refunded_paise: 100000, refund_state: "done" };
  await run("admin", post({ action: "refund", txn_id: TXN, reason: "The rest" }), { ...set({ status: 1, error_code: 102, request_id: "56" }), rows: [part] });
  assertEquals(called("payu:cancel_refund_transaction")[0].var3, "4000.00");
});

Deno.test("admin: rent that goes back to the tenant is not sent to the owner as well", async () => {
  const stuck = { state: "captured", route: "owner", child_key: "ChildKey1", payu_id: "4039937155", split_state: "failed" };
  const again = async (o: Record<string, unknown>) =>
    (await run("admin", post({ action: "retry_split", txn_id: TXN }), { role: "super_admin", rows: [row({ ...stuck, ...o })], payu: { payment_split: { splitStatus: "success" } } })).status;
  assertEquals(await again({ refund_state: "requested" }), 409);
  assertEquals(await again({ refund_state: "done", refunded_paise: 500000 }), 409);
  assertEquals(called("payu:payment_split"), []);
  assertEquals(await again({ refund_state: "failed" }), 200);
  assertEquals(called("payu:payment_split").length, 1);
});

Deno.test("admin: a payment made with another PayU key is left alone", async () => {
  const res = await run("admin", post({ action: "refund", txn_id: TXN, reason: "x y z" }), { role: "super_admin", rows: [row({ state: "captured", merchant_digest: "other" })] });
  assertEquals(res.status, 409);
  assertEquals(called("payu_refund_begin"), []);
});

Deno.test("a checkout value with a separator is refused before it is signed", async () => {
  await assertRejects(() => checkoutForm(TEST, { txn_id: TXN, purpose: "rent", amount_paise: 100, month: "1|2", hostel_id: PG }, payer, "https://x/r"));
});
