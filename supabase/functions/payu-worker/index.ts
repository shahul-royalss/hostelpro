/**
 * Asks PayU about payments that are due for a check. app.payu_tick() calls it every five minutes,
 * and only when something is due.
 *
 * Anyone holding the app's public key can call it, so it takes no input, does only idempotent work,
 * is limited to a few runs a minute and answers with counts.
 */
import { accountDigest, askSettlements, payuAccount, type PayuAccount } from "../_shared/payu.ts";
import { checkRefund, checkSplit, type Payment, recordAll, rpc } from "../_shared/payu_orders.ts";
import { ok, preflight, toResponse } from "../_shared/http.ts";
import { consumeRateLimit } from "../_shared/ratelimit.ts";
import { serviceClient } from "../_shared/supabase.ts";

const DAY = 86_400_000;
const isoDay = (ms: number) => new Date(ms + 5.5 * 3_600_000).toISOString().slice(0, 10); // India's date

/** Reads PayU's settlements from the oldest unsettled payment until today, three days at a time. */
async function recordSettlements(account: PayuAccount): Promise<number> {
  const db = serviceClient();
  const { data } = await db.from("payu_payments").select("captured_at").eq("state", "captured").neq("route", "owner")
    .is("settled_on", null).lt("captured_at", new Date(Date.now() - DAY / 2).toISOString())
    .gt("captured_at", new Date(Date.now() - 10 * DAY).toISOString()).order("captured_at").limit(1);
  if (!data?.length || await consumeRateLimit("payu-settlements", { max: 1, windowSeconds: 3000 }) > 0) return 0;
  let count = 0;
  for (let from = Date.parse(data[0].captured_at); from <= Date.now(); from += 3 * DAY) {
    for (const s of await askSettlements(account, isoDay(from), isoDay(Math.min(from + 2 * DAY, Date.now())))) {
      if (await rpc(db, "payu_settled", { p_payu_id: s.payuId, p_net_paise: s.netPaise, p_ref: s.ref, p_on: s.on })) count++;
    }
  }
  return count;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return preflight();
  try {
    const account = payuAccount();
    if (!account || await consumeRateLimit("payu-worker", { max: 3, windowSeconds: 60 }) > 0) return ok({ checked: 0 });
    const db = serviceClient();
    const mine = await accountDigest(account);
    const claimed = await rpc<Payment[]>(db, "payu_claim_due", { p_limit: 25 });
    const due = claimed.filter((p) => p.merchant_digest === mine);

    let failed = 0;
    const attempt = async (work: () => Promise<unknown>) => {
      try {
        await work();
      } catch (e) {
        failed++;
        console.error("[payu-worker]", e instanceof Error ? e.message : "failed");
      }
    };
    // The key was changed after these were opened, so PayU cannot be asked about them any more. Without a
    // person's decision they would block that month or plan for ever.
    for (const p of claimed.filter((p) => p.merchant_digest !== mine && p.state === "open")) {
      await attempt(() => rpc(db, "payu_review", { p_txn_id: p.txn_id, p_note: "Started with another PayU key. Look it up in that PayU account." }));
    }
    await attempt(async () => failed += await recordAll(db, account, due.filter((p) => p.state !== "captured")));
    for (const p of due.filter((p) => p.state === "captured")) {
      if (p.refund_state === "requested") await attempt(() => checkRefund(db, account, p));
      else await attempt(() => checkSplit(db, account, p));
    }
    let settled = 0;
    await attempt(async () => settled = await recordSettlements(account));
    return ok({ checked: due.length, settled, failed });
  } catch (e) {
    return toResponse(e);
  }
});
