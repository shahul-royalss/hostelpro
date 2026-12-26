/**
 * Asks Cashfree about payments that are due for a check, and whether it has paid earlier ones into the
 * bank. app.online_tick() calls it every five minutes,
 * and only when something is due.
 *
 * Anyone holding the app's public key can call it, so it takes no input, does only idempotent work,
 * is limited to a few runs a minute and answers with counts.
 */
import { accountDigest, cashfreeAccount } from "../_shared/cashfree.ts";
import { checkRefund, checkSettlement, checkSplit, type Payment, refresh, rpc } from "../_shared/payments.ts";
import { ok, preflight, toResponse } from "../_shared/http.ts";
import { consumeRateLimit } from "../_shared/ratelimit.ts";
import { serviceClient } from "../_shared/supabase.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return preflight();
  try {
    const account = cashfreeAccount();
    if (!account || await consumeRateLimit("pay-worker", { max: 3, windowSeconds: 60 }) > 0) return ok({ checked: 0 });
    const db = serviceClient();
    const mine = await accountDigest(account);
    const claimed = await rpc<Payment[]>(db, "online_claim_due", { p_limit: 25 });

    let checked = 0;
    let failed = 0;
    const check = async (p: Payment) => {
      try {
        if (p.merchant_digest !== mine) {
          // The keys were changed after this was opened, so Cashfree cannot be asked about it any more.
          // Without a person's decision it would block that month or plan for ever.
          if (p.state === "open") {
            await rpc(db, "online_review", { p_txn_id: p.txn_id, p_note: "Started with another Cashfree account. Look it up there." });
          }
          return;
        }
        checked++;
        if (p.state !== "captured") await refresh(db, account, p);
        else if (p.refund_state === "requested") await checkRefund(db, account, p);
        else await checkSplit(db, account, p);
      } catch (e) {
        failed++;
        console.error("[pay-worker]", p.txn_id, e instanceof Error ? e.message : "failed");
      }
    };
    // Five at a time: quick enough for a full list, and gentle on Cashfree's rate limit.
    for (let i = 0; i < claimed.length; i += 5) await Promise.all(claimed.slice(i, i + 5).map(check));

    let settled = 0;
    // A problem here must not hide the work above.
    const unsettled = await rpc<Payment[]>(db, "online_claim_unsettled", { p_limit: 5 }).catch((e) => {
      failed++;
      console.error("[pay-worker]", e instanceof Error ? e.message : "failed");
      return [];
    });
    await Promise.all((unsettled ?? []).filter((p) => p.merchant_digest === mine).map(async (p) => {
      try {
        if (await checkSettlement(db, account, p)) settled++;
      } catch (e) {
        failed++;
        console.error("[pay-worker]", p.txn_id, e instanceof Error ? e.message : "failed");
      }
    }));
    return ok({ checked, settled, failed });
  } catch (e) {
    return toResponse(e);
  }
});
