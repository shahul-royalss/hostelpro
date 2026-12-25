/**
 * Where Cashfree sends its messages about payments, refunds and disputes.
 *
 * Public (deployed with --no-verify-jwt), because Cashfree signs in to nothing. The signature over the raw
 * body is the only proof, and a message without it is answered 401 and does nothing. A payment or refund
 * message only starts a lookup at Cashfree. A dispute cannot be looked up by order there, so the signed
 * message itself is recorded.
 *
 * Cashfree sends a message again until the answer is 2xx, and switches the address off after five
 * failures in a row, so 5xx is only for a message that was ours and could not be handled.
 */
import { type Account, accountDigest, cashfreeAccount, signedByCashfree } from "../_shared/cashfree.ts";
import { checkRefund, type Payment, refresh, rpc } from "../_shared/payments.ts";
import { serviceClient } from "../_shared/supabase.ts";

const MAX_BYTES = 131_072;

const answer = (status: number, text: string) =>
  new Response(text, { status, headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" } });

async function readRaw(req: Request): Promise<Uint8Array | null> {
  const parts: Uint8Array[] = [];
  let size = 0;
  for await (const part of req.body ?? []) {
    size += part.length;
    if (size > MAX_BYTES) return null;
    parts.push(part);
  }
  return new Uint8Array(await new Blob(parts as BlobPart[]).arrayBuffer());
}

type Fields = Record<string, unknown>;
const object = (v: unknown): Fields => v && typeof v === "object" && !Array.isArray(v) ? v as Fields : {};

async function handle(message: Fields, account: Account): Promise<void> {
  const type = String(message.type ?? "");
  const data = object(message.data);
  const orderId = String(
    object(data.order).order_id ?? object(data.refund).order_id ?? object(data.auto_refund).order_id ?? object(data.order_details).order_id ?? "",
  );
  if (!/^AP[0-9a-f]{22}$/.test(orderId)) return; // a test message, or an order that is not ours

  const db = serviceClient();
  const load = async () => {
    const { data: row, error } = await db.from("online_payments").select("*").eq("txn_id", orderId).maybeSingle<Payment>();
    if (error) throw new Error(error.message);
    return row;
  };
  let p = await load();
  if (!p || p.merchant_digest !== await accountDigest(account)) return;

  if (type.startsWith("DISPUTE_")) {
    if (p.state !== "captured") {
      await refresh(db, account, p);
      p = await load();
    }
    const d = object(data.dispute);
    const status = String(d.dispute_status ?? type).replace(/[^A-Za-z]+/g, " ").trim().toLowerCase().slice(0, 60);
    const until = /^\d{4}-\d\d-\d\d/.exec(String(d.respond_by ?? ""))?.[0];
    const note = type === "DISPUTE_CLOSED" ? `Dispute closed: ${status}.` : `Dispute: ${status}.${until ? ` Reply by ${until}.` : ""}`;
    if (!p?.cf_payment_id || !await rpc(db, "online_disputed", { p_cf_payment_id: p.cf_payment_id, p_note: note })) {
      throw new Error("a dispute for a payment that is not recorded as paid");
    }
  } else {
    if (p.state !== "captured") {
      await refresh(db, account, p);
      // A refund can be the first message that gets through: the payment is recorded above, its refund below.
      if (!type.includes("REFUND")) return;
      p = await load();
    }
    if (p?.state === "captured" && (type.includes("REFUND") || p.refund_state === "requested")) await checkRefund(db, account, p);
  }
}

Deno.serve(async (req) => {
  const account = cashfreeAccount();
  const raw = req.method === "POST" && account ? await readRaw(req).catch(() => null) : null;
  if (!account || !raw || !await signedByCashfree(account, raw, req.headers.get("x-webhook-timestamp"), req.headers.get("x-webhook-signature"))) {
    return answer(401, "Not signed.");
  }
  try {
    await handle(object(JSON.parse(new TextDecoder().decode(raw))), account);
    return answer(200, "OK");
  } catch (e) {
    // Never echo the message or the reason.
    console.error("[pay-webhook]", e instanceof Error ? e.message : "failed");
    return answer(503, "Try again.");
  }
});
