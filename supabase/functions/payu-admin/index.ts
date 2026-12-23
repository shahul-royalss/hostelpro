/**
 * Payment work that needs PayU's own servers, for a Super Admin signed in with a two-step code.
 *
 *   setup        are PayU's keys set, does PayU accept them, and the webhook address to save in PayU
 *   check        ask PayU about one payment now
 *   refund       return a payment to the payer, or what is left of it after a part refund
 *   retry_split  send a payment to the owner's PayU account again
 *
 * Routes, transfers and lists are database functions (sa_payu_*), which check the same things.
 */
import { accountDigest, accountWorks, askRefund, payuAccount, splitNow, webhookKey } from "../_shared/payu.ts";
import { checkRefund, checkSplit, type Payment, recordAll, rpc } from "../_shared/payu_orders.ts";
import { requireCaller } from "../_shared/caller.ts";
import { HttpError, ok, preflight, readJsonBody, toResponse } from "../_shared/http.ts";
import { consumeRateLimit, throttled } from "../_shared/ratelimit.ts";
import { callerClient, projectUrl, serviceClient } from "../_shared/supabase.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return preflight();
  try {
    const body = await readJsonBody(req, 2048);
    const caller = await requireCaller(req, "super_admin");
    // The same gate as the sa_payu_* functions: an active Super Admin with a two-step session.
    const { error: refused } = await callerClient(caller.jwt).rpc("sa_payu_overview");
    if (refused) throw new HttpError(403, "Sign in with your two-step code to manage payments.");
    const wait = await consumeRateLimit(`payu-admin:${caller.id}`, { max: 30, windowSeconds: 300 });
    if (wait > 0) throw throttled("Too many tries. Please wait a moment.", wait);

    const account = payuAccount();
    if (body.action === "setup") {
      return ok({
        keys_set: account !== null,
        live: account?.live ?? true,
        works: account ? await accountWorks(account) : false,
        webhook: account ? `${projectUrl()}/functions/v1/payu-return/${await webhookKey(account)}` : null,
      });
    }
    if (!account) throw new HttpError(409, "PayU's key and salt are not set yet.");

    const db = serviceClient();
    const load = async () => {
      const { data } = await db.from("payu_payments").select("*").eq("txn_id", String(body.txn_id ?? "")).maybeSingle<Payment>();
      if (!data) throw new HttpError(404, "Payment not found.");
      return data;
    };
    const p = await load();
    if (p.merchant_digest !== await accountDigest(account)) {
      throw new HttpError(409, "This payment was taken with a different PayU key.");
    }

    if (body.action === "check") {
      if (p.state !== "captured") await recordAll(db, account, [p]);
      else {
        await checkSplit(db, account, p);
        await checkRefund(db, account, p);
      }
    } else if (body.action === "refund") {
      let started: Payment;
      try {
        started = await rpc<Payment>(db, "payu_refund_begin", { p_actor: caller.id, p_txn_id: p.txn_id, p_reason: String(body.reason ?? "") });
      } catch (e) {
        const { code, detail } = e as { code?: string; detail?: string };
        if (code === "22023" || code === "42501") throw new HttpError(409, detail ?? "This payment cannot be refunded.");
        throw e;
      }
      const asked = await askRefund(account, {
        payuId: p.payu_id!,
        token: started.refund_token!,
        paise: p.amount_paise - (p.refunded_paise ?? 0),
        childKey: p.child_key,
        reason: String(body.reason),
      });
      // If PayU does not answer, the refund stays "requested" and the worker finds out what happened.
      await rpc(db, "payu_refund_result", {
        p_txn_id: p.txn_id,
        p_state: asked.accepted ? "requested" : "failed",
        p_request_id: asked.requestId,
        p_note: asked.accepted ? null : asked.note || "PayU refused the refund.",
      });
      if (!asked.accepted) throw new HttpError(409, `PayU refused the refund: ${asked.note || "no reason given"}`);
    } else if (body.action === "retry_split") {
      if (p.state !== "captured" || !p.child_key || !p.payu_id || p.split_state === "done") {
        throw new HttpError(409, "This payment does not need to be sent again.");
      }
      if (p.refund_state === "requested" || (p.refunded_paise ?? 0) > 0) {
        throw new HttpError(409, "Money of this payment goes back to the tenant, so it cannot be sent to the owner.");
      }
      const problem = await splitNow(account, p.payu_id, p.txn_id, p.child_key, p.amount_paise);
      await rpc(db, "payu_split_result", { p_txn_id: p.txn_id, p_ok: problem === null, p_note: problem });
      if (problem) throw new HttpError(409, `PayU said: ${problem}`);
    } else {
      throw new HttpError(400, "Unknown action.");
    }
    const { state, split_state, refund_state } = await load();
    return ok({ state, split_state, refund_state });
  } catch (e) {
    return toResponse(
      e instanceof HttpError ? e : (console.error("[payu-admin]", e instanceof Error ? e.message : "failed"),
        new HttpError(503, "PayU did not answer. Nothing was changed twice. Try again in a minute.")),
    );
  }
});
