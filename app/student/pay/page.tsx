import { BadgeCheck, ReceiptText } from "lucide-react";
import { InsetEmpty, InsetList, InsetRow, ListSectionHeader } from "@/components/dashboard/inset-list";
import { PayOnline } from "@/components/payments/pay-online";
import { MobilePage } from "@/components/shell/role-shells";
import { requireHostelContext } from "@/lib/permissions";
import { createClient } from "@/lib/supabase/server";
import { formatDate, formatINR, formatPaise, formatPeriodMonth } from "@/lib/utils";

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

/** Rent that is still owed, one button for each month, and what was paid online. */
export default async function PayPage({ searchParams }: { searchParams: Promise<{ returned?: string }> }) {
  const [, { returned }] = await Promise.all([requireHostelContext("student"), searchParams]);
  const db = await createClient();
  const [months, payments, online] = await Promise.all([
    db.rpc("rpc_student_fee_months"),
    db.rpc("st_online_payments"),
    db.rpc("st_online_rent"),
  ]);
  const paid = (payments.data ?? []) as Payment[];
  const owed = ((months.data ?? []) as Month[])
    .map((m) => ({ month: m.period_month, paise: Math.round((Number(m.amount_due) - Number(m.amount_paid)) * 100) }))
    .filter((m) => m.paise > 0)
    .sort((a, b) => a.month.localeCompare(b.month));
  // The payment Cashfree just sent them back from, which is the newest one.
  const last = returned === "1" ? paid[0] : undefined;
  const ask = new Set(paid.filter((p) => p === last || unsettled(p)).map((p) => p.period_month));

  return (
    <MobilePage role="student" title="Rent" backHref="/student">
      <div className="space-y-6">
        {last?.state === "captured" && last.posted ? (
          <p role="status" className="rounded-card squircle bg-teal-soft p-4 text-sm text-ink-teal">
            We received {formatINR(last.amount_paise / 100)} for {formatPeriodMonth(last.period_month)}. Your rent is marked as paid.
          </p>
        ) : null}
        {months.error || payments.error || online.error ? (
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
              {online.data === true || ask.has(m.month) ? (
                <PayOnline
                  choices={[{ order: { purpose: "rent", month: m.month, paise: m.paise }, label: `Pay ${formatPaise(m.paise)} now` }]}
                  checkFirst={ask.has(m.month)}
                />
              ) : (
                <p className="text-sm text-label-secondary">Online rent is not switched on for your property yet. Pay at the desk.</p>
              )}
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
      </div>
    </MobilePage>
  );
}
