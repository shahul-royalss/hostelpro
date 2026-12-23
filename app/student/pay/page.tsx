import { BadgeCheck, ReceiptText } from "lucide-react";
import { InsetEmpty, InsetList, InsetRow, ListSectionHeader } from "@/components/dashboard/inset-list";
import { DirectPay, DirectWaiting, TellOwner } from "@/components/payments/direct-pay";
import { PayWithPayu } from "@/components/payments/pay-with-payu";
import { MobilePage } from "@/components/shell/role-shells";
import { requireHostelContext } from "@/lib/permissions";
import { qrPath } from "@/lib/qr";
import { createClient } from "@/lib/supabase/server";
import { formatDayInIndia, formatPaise, upiLink } from "@/lib/upi";
import { formatDate, formatINR, formatPeriodMonth } from "@/lib/utils";

type Month = { period_month: string; amount_due: number; amount_paid: number };
type Payment = {
  txn_id: string;
  period_month: string;
  amount_paise: number;
  opened_at: string;
  paid_at: string | null;
  state: "open" | "captured" | "closed" | "review";
  posted: boolean;
  refund_state: string | null;
  refunded_paise: number;
};

/** Rent the tenant sent to the owner's own UPI ID. Only "received" means paid. */
type Sent = {
  id: string;
  month: string;
  amount_paise: number;
  state: "sent" | "received" | "missing" | "withdrawn";
  sent_at: string;
  utr: string | null;
  note: string | null;
  upi_id: string;
};
type RentWay = { way: "payu" | "direct" | "desk"; upi_id: string | null; payee: string | null; business: boolean; claims: Sent[] };

const SENT_WORDS = {
  sent: "Waiting for the owner",
  received: "The owner received it",
  missing: "The owner did not find it",
  withdrawn: "You said you did not pay",
} as const;

/** Only a change of owner takes a payment back with a note. */
const sentWords = (c: Sent) => (c.state === "withdrawn" && c.note ? "The property has a new owner" : SENT_WORDS[c.state]);

/** The bank has not answered, or the money is here but not in the rent book: ask before offering to pay. */
const unsettled = (p: Payment) =>
  p.state === "open" || p.state === "review" ||
  (p.state === "captured" && !p.posted && p.refund_state !== "requested" && p.refunded_paise < p.amount_paise);

function paymentWords(p: Payment) {
  if (p.refunded_paise >= p.amount_paise) return "Refunded";
  if (p.refund_state === "requested") return "Refund started";
  if (p.state === "captured") return !p.posted ? "Received, we are checking it" : p.refunded_paise > 0 ? "Partly refunded" : "Paid";
  if (p.state === "closed") return "Not paid";
  return "Waiting for the bank";
}

/** Rent that is still owed, one way to pay it a month, what was paid online and what was sent to the owner. */
export default async function PayPage({ searchParams }: { searchParams: Promise<{ returned?: string }> }) {
  const [, { returned }] = await Promise.all([requireHostelContext("student"), searchParams]);
  const db = await createClient();
  const [months, payments, rentWay] = await Promise.all([
    db.rpc("rpc_student_fee_months"),
    db.rpc("st_payu_payments"),
    db.rpc("st_rent_way"),
  ]);
  const paid = (payments.data ?? []) as Payment[];
  const way = rentWay.data as RentWay | null;
  const direct = way?.way === "direct" && way.upi_id ? { upiId: way.upi_id, name: way.payee ?? "", business: way.business } : null;
  const sent = way?.claims ?? []; // Newest first.
  const owed = ((months.data ?? []) as Month[])
    .map((m) => ({ month: m.period_month, paise: Math.round((Number(m.amount_due) - Number(m.amount_paid)) * 100) }))
    .filter((m) => m.paise > 0)
    .sort((a, b) => a.month.localeCompare(b.month));
  // The payment PayU just sent them back from, which is the newest one.
  const last = returned === "1" ? paid[0] : undefined;
  const ask = new Set(paid.filter((p) => (p === last && !direct) || unsettled(p)).map((p) => p.period_month));

  function payPart(m: { month: string; paise: number }) {
    const waiting = sent.find((c) => c.month === m.month && c.state === "sent");
    if (waiting) return <DirectWaiting id={waiting.id} paise={waiting.amount_paise} sentAt={waiting.sent_at} utr={waiting.utr} />;
    const newest = sent.find((c) => c.month === m.month);
    const missing = newest?.state === "missing" ? newest : null;
    // The owner's answer waits for the tenant, however rent is paid now.
    const answer = missing ? (
      <p className="break-words rounded-control bg-red-soft p-3 text-sm text-ink-red">
        The owner did not find {formatPaise(missing.amount_paise)}.{missing.note ? ` Their note: ${missing.note}.` : ""} Check your payment
        app first. If the money left your account, do not pay again: tap I have paid and add the UPI reference.
      </p>
    ) : null;
    if (direct && !ask.has(m.month)) {
      const link = upiLink({ ...direct, ...m });
      return (
        <>
          {answer}
          <DirectPay {...direct} paise={m.paise} link={link} qr={qrPath(link)} />
          <TellOwner {...m} upiIds={[...new Set([direct.upiId, ...(missing ? [missing.upi_id] : [])])]} />
        </>
      );
    }
    return (
      <>
        {answer}
        {missing ? <TellOwner {...m} upiIds={[missing.upi_id]} /> : null}
        {way?.way === "payu" || ask.has(m.month) ? (
          <PayWithPayu
            choices={[{ order: { purpose: "rent", month: m.month, paise: m.paise }, label: `Pay ${formatINR(m.paise / 100)} now` }]}
            checkFirst={ask.has(m.month)}
          />
        ) : (
          <p className="text-sm text-label-secondary">Online rent is not switched on for your property yet. Pay at the desk.</p>
        )}
      </>
    );
  }

  return (
    <MobilePage role="student" title="Rent" backHref="/student">
      <div className="space-y-6">
        {last?.state === "captured" && last.posted ? (
          <p role="status" className="rounded-card squircle bg-teal-soft p-4 text-sm text-ink-teal">
            We received {formatINR(last.amount_paise / 100)} for {formatPeriodMonth(last.period_month)}. Your rent is marked as paid.
          </p>
        ) : null}
        {months.error || payments.error || rentWay.error ? (
          <p role="alert" className="text-sm text-red">We could not load your rent. Refresh this page to try again.</p>
        ) : owed.length === 0 ? (
          <InsetList><InsetEmpty icon={BadgeCheck} title="Nothing to pay" hint="You have no rent to pay." /></InsetList>
        ) : (
          owed.map((m) => (
            <section key={m.month} className="material-regular space-y-4 rounded-card squircle p-5">
              <div className="flex items-baseline justify-between gap-3">
                <h2 className="text-headline text-label">{formatPeriodMonth(m.month)}</h2>
                <span className="text-title-sm font-semibold text-label">{formatPaise(m.paise)}</span>
              </div>
              {payPart(m)}
            </section>
          ))
        )}
        {paid.length > 0 ? (
          <section>
            <ListSectionHeader title="Paid online" />
            <InsetList>
              {paid.map((p) => (
                <InsetRow
                  key={p.txn_id}
                  icon={ReceiptText}
                  title={formatPeriodMonth(p.period_month)}
                  subtitle={`${paymentWords(p)} · ${formatDate(p.paid_at ?? p.opened_at)}`}
                  value={formatINR(p.amount_paise / 100)}
                />
              ))}
            </InsetList>
          </section>
        ) : null}
        {sent.length > 0 ? (
          <section>
            <ListSectionHeader title="Sent to the owner" />
            <InsetList>
              {sent.map((c) => (
                <InsetRow
                  key={c.id}
                  icon={ReceiptText}
                  title={formatPeriodMonth(c.month)}
                  subtitle={`${sentWords(c)} · ${formatDayInIndia(c.sent_at)}`}
                  value={formatPaise(c.amount_paise)}
                />
              ))}
            </InsetList>
          </section>
        ) : null}
      </div>
    </MobilePage>
  );
}
