"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { GlassCard, GlassCardHeader } from "@/components/shared/glass-card";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { decideDirectRent } from "@/lib/actions/direct-rent";
import { formatDayInIndia, formatPaise } from "@/lib/upi";
import { formatPeriodMonth } from "@/lib/utils";

export interface DirectRent {
  id: string;
  hostel_name: string;
  tenant_name: string;
  period_month: string;
  amount_paise: number;
  upi_id: string;
  utr: string | null;
  state: "sent" | "received" | "missing";
  sent_at: string;
  decided_at: string | null;
  note: string | null;
}

/** Rent that tenants say they sent to the owner's UPI ID. A month is paid only after "Received". */
export function DirectRentList({ rents }: { rents: DirectRent[] }) {
  const router = useRouter();
  const [busy, setBusy] = useState<string | null>(null);
  const [refusing, setRefusing] = useState<string | null>(null);
  const [error, setError] = useState("");
  const waiting = rents.filter((r) => r.state === "sent");
  const decided = rents.filter((r) => r.state !== "sent");

  async function decide(id: string, received: boolean, note = "") {
    setBusy(id);
    setError("");
    try {
      const result = await decideDirectRent({ id, received, note });
      if (!result.ok) setError(result.error);
      else setRefusing(null);
      router.refresh();
    } catch {
      setError("We could not reach the server. Refresh this page to see if your answer was saved.");
    } finally {
      setBusy(null);
    }
  }

  return (
    <GlassCard as="section" className="mb-6">
      <GlassCardHeader
        title="Check your bank"
        description={waiting.length > 0 ? "Look in your bank or payment app first." : "No rent payments to confirm."}
      />
      <p role="alert" className="mb-3 text-sm text-ink-red empty:hidden">{error}</p>
      <ul className="divide-y divide-line/70">
        {waiting.map((r) => (
          <li key={r.id} className="space-y-3 py-4 first:pt-0">
            <div className="flex items-baseline justify-between gap-3">
              <p className="min-w-0 break-words font-medium text-charcoal">{r.tenant_name}</p>
              <p className="shrink-0 font-semibold text-navy">{formatPaise(r.amount_paise)}</p>
            </div>
            <p className="break-words text-sm text-muted">
              {formatPeriodMonth(r.period_month)} · {r.hostel_name} · sent on {formatDayInIndia(r.sent_at)} to {r.upi_id}
              {r.utr ? ` · UPI reference ${r.utr}` : ""}
            </p>
            {refusing === r.id ? (
              <form
                className="space-y-3"
                onSubmit={(e) => {
                  e.preventDefault();
                  void decide(r.id, false, String(new FormData(e.currentTarget).get("note") ?? ""));
                }}
              >
                <label className="block text-sm">
                  Note for the tenant (optional)
                  <Input name="note" maxLength={200} className="mt-1 h-11 text-base" />
                </label>
                <div className="flex flex-wrap gap-2">
                  <Button type="submit" variant="outline-red" className="h-11" disabled={busy !== null} loading={busy === r.id}>Not received</Button>
                  <Button type="button" variant="ghost" className="h-11" disabled={busy !== null} onClick={() => setRefusing(null)}>Back</Button>
                </div>
              </form>
            ) : (
              <div className="flex flex-wrap gap-2">
                <Button
                  className="h-11"
                  disabled={busy !== null}
                  loading={busy === r.id}
                  onClick={() => {
                    if (window.confirm(`Is ${formatPaise(r.amount_paise)} from ${r.tenant_name} in your account?`)) void decide(r.id, true);
                  }}
                >
                  Received
                </Button>
                <Button variant="outline" className="h-11" disabled={busy !== null} onClick={() => setRefusing(r.id)}>Not received</Button>
              </div>
            )}
          </li>
        ))}
        {decided.map((r) => (
          <li key={r.id} className="flex items-baseline justify-between gap-3 py-3 text-sm">
            <p className="min-w-0 break-words text-charcoal">
              {r.tenant_name} · {formatPeriodMonth(r.period_month)}
              <span className="block text-muted">
                {r.state === "received" ? "Received" : "Not received"} · {formatDayInIndia(r.decided_at ?? r.sent_at)}{r.note ? ` · ${r.note}` : ""}
              </span>
            </p>
            <p className="shrink-0 font-medium text-charcoal">{formatPaise(r.amount_paise)}</p>
          </li>
        ))}
      </ul>
    </GlassCard>
  );
}
