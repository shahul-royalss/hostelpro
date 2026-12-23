/**
 * Pay rent (a tenant) or a plan (an owner) with PayU.
 *
 *   status  what is owed, or what became of the payment that was started
 *   open    the signed form for PayU's page
 *
 * The amount, the property and the receiving account all come from the database. The app sends the
 * amount it showed only so that a change since then is caught.
 */
import { accountDigest, askPayments, checkoutForm, payerOf, payuAccount, readPayment } from "../_shared/payu.ts";
import { ageMs, type Payment, record, rpc } from "../_shared/payu_orders.ts";
import { requireCaller } from "../_shared/caller.ts";
import { HttpError, ok, preflight, readJsonBody, toResponse } from "../_shared/http.ts";
import { consumeRateLimit, throttled } from "../_shared/ratelimit.ts";
import { projectUrl, serviceClient } from "../_shared/supabase.ts";

/** A payment the bank may still answer can be replaced after this long, if the payer says so. */
const RESTART_AFTER_MS = 16 * 60_000;
/** How long a finished payment is reported to a payer who comes back to ask. */
const REPORT_FOR_MS = 30 * 60_000;

interface Order extends Omit<Payment, "state"> {
  state: string;
  month: string | null;
  plan_id: string | null;
  hostel_id: string;
  /** What is owed now, which can differ from the amount of a payment started earlier. */
  due_paise?: number;
}

/** PayU's test cards are public, so in test mode only the user IDs in PAYU_TEST_USERS can pay. */
function accountFor(userId: string) {
  const a = payuAccount();
  return a && (a.live || (Deno.env.get("PAYU_TEST_USERS") ?? "").split(",").some((id) => id.trim() === userId)) ? a : null;
}

const isMonth = (v: unknown): v is string => typeof v === "string" && /^\d{4}-(0[1-9]|1[0-2])$/.test(v);
const isUuid = (v: unknown): v is string => typeof v === "string" && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(v);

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
    const wait = await consumeRateLimit(`payu:${caller.id}`, { max: 30, windowSeconds: 300 });
    if (wait > 0) throw throttled("Too many tries. Please wait a moment.", wait);

    const db = serviceClient();
    const account = accountFor(caller.id);
    const digest = account ? await accountDigest(account) : "";
    const order = async (forNew: boolean): Promise<Order> => {
      try {
        return rent
          ? await rpc(db, "payu_open_rent", {
            p_user_id: caller.id,
            p_month: body.month,
            p_expected_paise: forNew ? body.expected_paise : null,
            p_merchant_digest: digest,
          })
          : await rpc(db, "payu_open_plan", {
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
    /** Closes a payment that is being replaced. Money that still arrives for it is recorded. */
    const replace = async (old: Order): Promise<Order> => {
      await rpc(db, "payu_closed", { p_txn_id: old.txn_id, p_note: "Replaced by a new try." });
      return order(true);
    };

    // Ask for the payer's details first, so an order is not left behind while they type.
    let payer: ReturnType<typeof payerOf> | null = null;
    if (open && account) {
      const email = typeof body.email === "string" ? body.email : null;
      payer = payerOf(await rpc(db, "payu_payer", { p_user_id: caller.id, p_email: email }));
      if ("missing" in payer) {
        return payer.missing === "email" ? ok({ state: "need_email" }) : ok({ state: "need_phone" });
      }
    }

    // Without PayU's keys nothing new can start, but a month can still show as paid.
    let o = await order(open && account !== null);
    // PayU often answers before the payer is back here: say how that payment ended.
    if (!open && (o.state === "none" || o.state === "paid")) {
      const { data: last } = await db.from("payu_payments").select("txn_id,payu_id,amount_paise,state,posted_at,note")
        .eq("user_id", caller.id).eq("purpose", rent ? "rent" : "plan")
        .eq(rent ? "period_month" : "hostel_id", rent ? body.month : body.hostel_id)
        .gt("opened_at", new Date(Date.now() - REPORT_FOR_MS).toISOString())
        .order("opened_at", { ascending: false }).limit(1).maybeSingle();
      if (last?.state === "captured") {
        return ok({ state: last.posted_at ? "received" : "checking", txn_id: last.txn_id, payu_id: last.payu_id, amount_paise: last.amount_paise });
      }
      if (last?.state === "closed" && o.state === "none") {
        return ok({ state: "failed", note: last.note, amount_paise: o.amount_paise ?? last.amount_paise, month: body.month ?? null });
      }
    }
    if (o.state === "none" && !account) o = { ...o, state: "not_ready" };

    if (o.state === "open" || o.state === "review") {
      if (!account || o.merchant_digest !== digest) return ok({ state: "checking", txn_id: o.txn_id });
      const found = readPayment(await askPayments(account, [o.txn_id]), o.txn_id, o.amount_paise);
      const now = await record(db, o as unknown as Payment, found);
      if (now === "captured") {
        const { data } = await db.from("payu_payments").select("posted_at,payu_id").eq("txn_id", o.txn_id).single();
        return ok({ state: data?.posted_at ? "received" : "checking", txn_id: o.txn_id, payu_id: data?.payu_id, amount_paise: o.amount_paise });
      }
      if (now === "review") return ok({ state: "checking", txn_id: o.txn_id });

      const canRestart = ageMs(o.opened_at) > RESTART_AFTER_MS;
      if (found.state === "waiting" && !(open && canRestart && body.restart === true)) {
        return ok({ state: "waiting", txn_id: o.txn_id, amount_paise: o.amount_paise, opened_at: o.opened_at, can_restart: canRestart });
      }
      if (!open) {
        const note = found.state === "closed" ? found.note : null;
        return ok({ state: note ? "failed" : "none", note, amount_paise: o.due_paise, month: o.month, plan_id: o.plan_id });
      }
      const same = rent ? o.amount_paise === body.expected_paise && o.due_paise === o.amount_paise : o.plan_id === body.plan_id;
      if (now === "closed") o = await order(true);
      else if (found.state === "missing" && same) o = { ...o, state: "ready" };
      else o = await replace(o);
    }

    if (o.state !== "ready" || !payer || "missing" in payer || !account) {
      return ok({ state: o.state, amount_paise: o.amount_paise ?? null, month: o.month ?? body.month ?? null });
    }
    const returnUrl = `${projectUrl()}/functions/v1/payu-return${body.web === true ? `?to=${rent ? "rent" : "plan"}` : ""}`;
    const form = await checkoutForm(account, { ...o, purpose: rent ? "rent" : "plan" }, payer, returnUrl);
    return ok({ state: "ready", txn_id: o.txn_id, amount_paise: o.amount_paise, month: o.month, plan_id: o.plan_id, ...form });
  } catch (e) {
    return toResponse(
      e instanceof HttpError ? e : (console.error("[payu-checkout]", e instanceof Error ? e.message : "failed"),
        new HttpError(503, "Could not reach PayU. If money left your account, do not pay again. Check again in a minute.")),
    );
  }
});
