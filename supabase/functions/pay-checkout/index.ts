/**
 * Pay rent (a tenant) or a plan (an owner) with Cashfree.
 *
 *   status  what is owed, or what became of the payment that was started
 *   open    the session that opens Cashfree's payment page or a payment app
 *
 * The amount, the property and the receiving account all come from the database. The app sends the
 * amount it showed only so that a change since then is caught.
 *
 * One Cashfree order belongs to each open payment. Cashfree takes money for an order only once, so the
 * same order is handed out again for every new try, and it is replaced only after it has ended.
 */
import {
  accountDigest,
  cashfreeAccount,
  CashfreeRefusal,
  createOrder,
  endOrder,
  type Found,
  lookUp,
  payerOf,
} from "../_shared/cashfree.ts";
import { type Payment, record, rpc } from "../_shared/payments.ts";
import { requireCaller } from "../_shared/caller.ts";
import { HttpError, ok, preflight, readJsonBody, toResponse } from "../_shared/http.ts";
import { consumeRateLimit, throttled } from "../_shared/ratelimit.ts";
import { projectUrl, serviceClient } from "../_shared/supabase.ts";

/** How long a finished payment is reported to a payer who comes back to ask. */
const REPORT_FOR_MS = 30 * 60_000;
/** An order with less time than this is replaced, so that nobody is cut off while paying. */
const MIN_LEFT_MS = 3 * 60_000;

interface Order extends Omit<Payment, "state"> {
  state: string;
  month: string | null;
  plan_id: string | null;
  /** What is owed now, which can differ from the amount of a payment started earlier. */
  due_paise?: number;
  /** False when the property's route changed after the order was opened: its rent would go to the old account. */
  route_current?: boolean;
}

/** Cashfree's test payments are open to everybody, so in sandbox only the user IDs in CASHFREE_TEST_USERS can pay. */
function accountFor(userId: string) {
  const a = cashfreeAccount();
  return a && (a.live || (Deno.env.get("CASHFREE_TEST_USERS") ?? "").split(",").some((id) => id.trim() === userId)) ? a : null;
}

const isMonth = (v: unknown): v is string => typeof v === "string" && /^\d{4}-(0[1-9]|1[0-2])$/.test(v);
const isUuid = (v: unknown): v is string => typeof v === "string" && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(v);

/** What Cashfree's page told the app, for the log: words and codes only, no address and no long number. */
const seenBy = (v: unknown) =>
  typeof v === "string"
    ? v.replace(/\S*@\S*/g, "").replace(/\d{5,}/g, "").replace(/[^A-Za-z0-9 .,:_-]+/g, " ").replace(/ +/g, " ").trim().slice(0, 160)
    : "";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return preflight();
  try {
    const body = await readJsonBody(req, 2048);
    const rent = body.purpose !== "plan";
    const open = body.action === "open";
    if (
      (!open && body.action !== "status") || (rent ? !isMonth(body.month) : !isUuid(body.hostel_id)) ||
      (open && (rent ? !Number.isSafeInteger(body.expected_paise) : typeof body.plan_id !== "string"))
    ) {
      throw new HttpError(400, "Refresh the page and try again.");
    }
    const caller = await requireCaller(req, rent ? "student" : "owner");
    const wait = await consumeRateLimit(`pay:${caller.id}`, { max: 40, windowSeconds: 300 });
    if (wait > 0) throw throttled("Too many tries. Please wait a moment.", wait);
    const seen = open ? "" : seenBy(body.seen);
    if (seen) console.warn("[pay-checkout] Cashfree's page said:", seen);

    const db = serviceClient();
    const account = accountFor(caller.id);
    const digest = account ? await accountDigest(account) : "";
    const order = async (forNew: boolean): Promise<Order> => {
      try {
        return rent
          ? await rpc(db, "online_open_rent", {
            p_user_id: caller.id,
            p_month: body.month,
            p_expected_paise: forNew ? body.expected_paise : null,
            p_merchant_digest: digest,
          })
          : await rpc(db, "online_open_plan", {
            p_user_id: caller.id,
            p_hostel_id: body.hostel_id,
            p_plan_id: forNew ? body.plan_id : null,
            p_merchant_digest: digest,
          });
      } catch (e) {
        const { code, detail } = e as { code?: string; detail?: string };
        if (code === "22023" || code === "42501") throw new HttpError(code === "42501" ? 403 : 409, detail ?? "Try again.");
        throw e;
      }
    };

    // Ask for the payer's details first, so an order is not left behind while they type.
    let payer: ReturnType<typeof payerOf> | null = null;
    if (open && account) {
      const email = typeof body.email === "string" ? body.email : null;
      payer = payerOf(await rpc(db, "online_payer", { p_user_id: caller.id, p_email: email }));
      if ("missing" in payer) {
        return payer.missing === "email" ? ok({ state: "need_email" }) : ok({ state: "need_phone" });
      }
    }

    // Without Cashfree's keys nothing new can start, but a month can still show as paid.
    let o = await order(open && account !== null);
    // Cashfree often answers before the payer is back here: say how that payment ended.
    if (!open && (o.state === "none" || o.state === "paid")) {
      const { data: last } = await db.from("online_payments").select("txn_id,cf_payment_id,amount_paise,state,posted_at,note")
        .eq("user_id", caller.id).eq("purpose", rent ? "rent" : "plan")
        .eq(rent ? "period_month" : "hostel_id", rent ? body.month : body.hostel_id)
        .gt("opened_at", new Date(Date.now() - REPORT_FOR_MS).toISOString())
        .order("opened_at", { ascending: false }).limit(1).maybeSingle();
      if (last?.state === "captured") {
        return ok({ state: last.posted_at ? "received" : "checking", txn_id: last.txn_id, cf_payment_id: last.cf_payment_id, amount_paise: last.amount_paise });
      }
      if (last?.state === "closed" && o.state === "none") {
        return ok({ state: "failed", note: last.note, amount_paise: o.amount_paise ?? last.amount_paise, month: body.month ?? null });
      }
    }
    if (o.state === "none" && !account) o = { ...o, state: "not_ready" };

    let session = "";
    if (o.state === "open" || o.state === "review") {
      if (!account || o.merchant_digest !== digest) return ok({ state: "checking", txn_id: o.txn_id });
      const waiting = { state: "waiting", txn_id: o.txn_id, amount_paise: o.amount_paise, opened_at: o.opened_at, month: o.month, plan_id: o.plan_id };
      /** Asks Cashfree and records the answer. A Response ends the request. */
      const ask = async (): Promise<Found | Response> => {
        const found = await lookUp(account, o.txn_id, o.amount_paise);
        const now = await record(db, o as unknown as Payment, found);
        if (now === "captured") {
          const { data } = await db.from("online_payments").select("posted_at,cf_payment_id").eq("txn_id", o.txn_id).single();
          return ok({ state: data?.posted_at ? "received" : "checking", txn_id: o.txn_id, cf_payment_id: data?.cf_payment_id, amount_paise: o.amount_paise });
        }
        if (now === "review") return ok({ state: "checking", txn_id: o.txn_id });
        if (found.state === "waiting") return ok(waiting);
        // Closed by its age only: nothing is left of it at Cashfree.
        return now === "closed" && found.state === "missing" ? { state: "closed", note: "" } : found;
      };

      const found = await ask();
      if (found instanceof Response) return found;
      if (!open) {
        // The payment app was opened a moment ago, and Cashfree may not have its answer yet.
        if (found.state === "active" && found.trying) return ok(waiting);
        const note = found.state === "closed" || found.state === "active" ? found.note || null : null;
        return ok({ state: note ? "failed" : "none", note, amount_paise: o.due_paise, month: o.month, plan_id: o.plan_id });
      }

      const same = rent ? o.amount_paise === body.expected_paise && o.due_paise === o.amount_paise && o.route_current !== false
        : o.plan_id === body.plan_id;
      const reuse = found.state === "active" && same && found.session !== "" && found.expiresAt - Date.now() > MIN_LEFT_MS &&
        (body.web !== true || found.back !== "");
      if (reuse) {
        session = found.session;
        o = { ...o, state: "ready" };
      } else if (found.state === "missing" && same) {
        o = { ...o, state: "ready" };
      } else {
        // The old order must be over before there is a new one, or both could be paid.
        if (found.state === "active" && !(await endOrder(account, o.txn_id))) {
          const again = await ask();
          if (again instanceof Response) return again;
          if (again.state !== "closed") return ok(waiting);
        } else if (found.state !== "closed") {
          await rpc(db, "online_closed", { p_txn_id: o.txn_id, p_note: "Replaced by a new try." });
        }
        o = await order(true);
        // Another request of the same payer was faster. The next try finds its order.
        if (o.state === "open") return ok({ state: "waiting", txn_id: o.txn_id, amount_paise: o.amount_paise, opened_at: o.opened_at, month: o.month, plan_id: o.plan_id });
      }
    }

    if (o.state !== "ready" || !payer || "missing" in payer || !account) {
      return ok({ state: o.state, amount_paise: o.amount_paise ?? null, month: o.month ?? body.month ?? null });
    }
    if (!session) {
      const site = Deno.env.get("SITE_URL")?.trim() || "https://apnivaas.vercel.app";
      try {
        session = await createOrder(account, { ...o, purpose: rent ? "rent" : "plan" }, payer, caller.id, {
          notify: `${projectUrl()}/functions/v1/pay-webhook`,
          back: body.web === true ? `${site}${rent ? "/student/pay" : "/owner/plan"}?returned=1` : undefined,
        });
      } catch (e) {
        // No clear answer, or wrong keys: the row stays open and the next try finds out what Cashfree has.
        if (!(e instanceof CashfreeRefusal) || e.status >= 500 || [401, 403, 429].includes(e.status)) throw e;
        const found = e.status === 409 ? await lookUp(account, o.txn_id, o.amount_paise) : null;
        if (found?.state === "active" && found.session) session = found.session; // a double tap
        else {
          console.error("[pay-checkout] order refused", e.status, e.code);
          await rpc(db, "online_closed", { p_txn_id: o.txn_id, p_note: `Cashfree did not open the order (${e.code || e.status}).`, p_alert: true });
          return ok({ state: "failed", note: "Cashfree could not open the payment. Try again in a few minutes.", amount_paise: o.amount_paise, month: o.month, plan_id: o.plan_id });
        }
      }
    }
    await rpc(db, "online_session", { p_txn_id: o.txn_id, p_session: session });
    return ok({
      state: "ready",
      txn_id: o.txn_id,
      amount_paise: o.amount_paise,
      month: o.month,
      plan_id: o.plan_id,
      session,
      environment: account.live ? "production" : "sandbox",
    });
  } catch (e) {
    return toResponse(
      e instanceof HttpError ? e : (console.error("[pay-checkout]", e instanceof Error ? e.message : "failed"),
        new HttpError(503, "Could not reach Cashfree. If money left your account, do not pay again. Check again in a minute.")),
    );
  }
});
