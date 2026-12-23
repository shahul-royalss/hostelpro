import { PayWithPayu } from "@/components/payments/pay-with-payu";
import { GlassCard, GlassCardHeader } from "@/components/shared/glass-card";
import { PageHeader } from "@/components/shared/page-header";
import { LEGAL } from "@/lib/legal-config";
import { requireHostelContext } from "@/lib/permissions";
import { createClient } from "@/lib/supabase/server";
import { formatDate, formatINR } from "@/lib/utils";

type PlanStatus = {
  state: "trial" | "active" | "expiring" | "expired";
  end_date: string | null;
  days_left: number | null;
  last_payment: { amount_paise: number; paid_at: string } | null;
};
type Plan = { plan_id: string; name: string; months: number; bonus_months: number; price_per_month: number; amount: number };

const count = (n: number, unit: string) => `${n} ${unit}${n === 1 ? "" : "s"}`;

/** The owner's plan for the property that is open, and the button to pay for the next one. */
export default async function PlanPage({ searchParams }: { searchParams: Promise<{ returned?: string }> }) {
  const [{ ctx }, { returned }] = await Promise.all([requireHostelContext("owner"), searchParams]);
  const db = await createClient();
  const [status, catalog] = await Promise.all([
    db.rpc("ow_plan_status", { p_hostel_id: ctx.hostel.id }),
    db.rpc("plan_catalog"),
  ]);
  if (status.error || catalog.error) {
    return <p role="alert">We could not load your plan. Refresh this page to try again.</p>;
  }
  const now = status.data as PlanStatus;
  const plans = (catalog.data ?? []) as Plan[];
  const until = now.end_date ? formatDate(now.end_date) : "";

  return (
    <>
      <PageHeader title="Plan" description={ctx.hostel.name} />
      <div className="grid gap-6 lg:grid-cols-2">
        <GlassCard as="section">
          <GlassCardHeader title="Your plan" />
          <p className="text-title-sm text-navy">
            {now.state === "expired" ? (until ? `Ended on ${until}` : "No plan") : now.state === "trial" ? `Free until ${until}` : `Active until ${until}`}
          </p>
          <p className="mt-1 text-sm text-muted">
            {now.state === "expired"
              ? "Your property is read-only until a plan starts. Nothing was deleted."
              : `${count(now.days_left ?? 0, "day")} left. A plan you buy now starts when this one ends.`}
          </p>
          {now.last_payment ? (
            <p className="mt-4 text-sm text-muted">
              Last payment: {formatINR(now.last_payment.amount_paise / 100)} on {formatDate(now.last_payment.paid_at)}
            </p>
          ) : null}
        </GlassCard>
        <GlassCard as="section">
          <GlassCardHeader title={now.state === "expired" ? "Start a plan" : "Renew"} />
          <ul className="mb-4 divide-y divide-line">
            {plans.map((p) => (
              <li key={p.plan_id} className="flex items-baseline justify-between gap-3 py-3 text-sm">
                <span>
                  <strong className="text-navy">{p.name}</strong>
                  <span className="block text-muted">
                    {count(p.months, "month")}{p.bonus_months > 0 ? ` and ${count(p.bonus_months, "month")} free` : ""}
                  </span>
                </span>
                <span className="text-right">
                  <strong className="text-navy">{formatINR(p.amount)}</strong>
                  <span className="block text-muted">{formatINR(p.price_per_month)} a month</span>
                </span>
              </li>
            ))}
          </ul>
          <PayWithPayu
            choices={plans.map((p) => ({
              order: { purpose: "plan", hostelId: ctx.hostel.id, planId: p.plan_id },
              label: `Pay ${formatINR(p.amount)} for ${p.name}`,
            }))}
            checkFirst={returned === "1"}
          />
          <p className="mt-4 text-xs text-muted">
            Need help? <a className="underline" href={`mailto:${LEGAL.legalEmail}`}>{LEGAL.legalEmail}</a>
          </p>
        </GlassCard>
      </div>
    </>
  );
}
