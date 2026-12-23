/**
 * Where PayU sends the payer's browser after checkout, and where it posts its webhooks.
 *
 * Public, because PayU signs in to nothing. So the body is only a hint about which payment to look
 * up: the answer always comes from PayU's own server. A dispute cannot be looked up there, so one is
 * believed only on the address with the key, which the Super Admin copies from the app into PayU
 * (Settings, Webhooks: Successful, Failed, Refund and Dispute).
 */
import { accountDigest, digest, payuAccount, type PayuAccount, webhookKey } from "../_shared/payu.ts";
import { checkRefund, type Payment, recordAll, rpc } from "../_shared/payu_orders.ts";
import { consumeRateLimit } from "../_shared/ratelimit.ts";
import { serviceClient } from "../_shared/supabase.ts";

const MAX_BYTES = 32_768;
const PAGES: Record<string, string> = { rent: "/student/pay", plan: "/owner/plan" };

async function readHint(req: Request): Promise<Record<string, unknown>> {
  const reader = req.body?.getReader();
  if (!reader) return {};
  const parts: Uint8Array[] = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > MAX_BYTES) {
      await reader.cancel();
      return {};
    }
    parts.push(value);
  }
  const text = await new Blob(parts as BlobPart[]).text();
  if (!text.trimStart().startsWith("{")) return Object.fromEntries(new URLSearchParams(text));
  const parsed = JSON.parse(text);
  return parsed && typeof parsed === "object" ? parsed : {};
}

/** fromPayu: the message came to the address with the key, which only PayU has. */
async function lookUp(hint: Record<string, unknown>, account: PayuAccount, fromPayu: boolean): Promise<void> {
  const value = (...names: string[]) => names.map((n) => String(hint[n] ?? "").trim()).find(Boolean) ?? "";
  const dispute = value("event") === "dispute";
  const txnId = value("txnid", "merchantTxnId", "merchantTransactionId");
  const payuId = value("mihpayid", ...(dispute ? ["txn_id"] : []));
  const byTxn = /^PU[0-9a-f]{22}$/.test(txnId);
  if ((!byTxn && !/^\d{5,30}$/.test(payuId)) || (dispute && !fromPayu)) return;

  const db = serviceClient();
  const { data: p } = await db.from("payu_payments").select("*")
    .eq(byTxn ? "txn_id" : "payu_id", byTxn ? txnId : payuId).maybeSingle<Payment>();
  // The limit is for the open address. PayU's own messages must not be lost because somebody else used it up.
  if (!p || (!fromPayu && await consumeRateLimit(`payu-return:${p.txn_id}`, { max: 6, windowSeconds: 120 }) > 0)) return;

  if (dispute) {
    await rpc(db, "payu_disputed", {
      p_payu_id: p.payu_id,
      p_note: `${value("cb_type") || "Dispute"}, reply by ${value("due_date") || "the date in PayU"}`,
    });
    return;
  }
  if (p.merchant_digest !== await accountDigest(account)) return;
  if (p.state !== "captured") await recordAll(db, account, [p]);
  else if (value("action") === "refund" || p.refund_state === "requested") await checkRefund(db, account, p);
}

Deno.serve(async (req) => {
  const account = payuAccount();
  if (req.method === "POST" && account) {
    const key = new URL(req.url).pathname.split("/").pop() ?? "";
    const fromPayu = await digest(key) === await digest(await webhookKey(account));
    try {
      await lookUp(await readHint(req), account, fromPayu);
    } catch (e) {
      // The worker asks PayU again within minutes. Never echo the body or the reason.
      console.error("[payu-return]", e instanceof Error ? e.message : "failed");
      // Nothing else brings a dispute back, so PayU has to send this message again.
      if (fromPayu) return new Response("Try again.", { status: 503 });
    }
  }
  // Set only for payments started on the website. The page there asks for the result again.
  const page = PAGES[new URL(req.url).searchParams.get("to") ?? ""];
  if (page) {
    const site = Deno.env.get("SITE_URL")?.trim() || "https://apnivaas.vercel.app";
    return new Response(null, { status: 303, headers: { Location: `${site}${page}?returned=1`, "Cache-Control": "no-store" } });
  }
  return new Response("Go back to Apnivaas to see your payment. If money left your account, do not pay again.", {
    headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" },
  });
});
