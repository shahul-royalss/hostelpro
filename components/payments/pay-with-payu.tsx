"use client";

import { useCallback, useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { Lock } from "lucide-react";
import { Button } from "@/components/ui/button";
import { payWithPayu, type PayOrder, type PayReply } from "@/lib/actions/payu";
import { formatINR } from "@/lib/utils";

/** The words for every answer. `hold` hides the pay button, so nobody pays twice while a bank decides. */
function words(r: PayReply, plan: boolean): { text: string; hold: boolean } {
  const amount = formatINR((r.amount_paise ?? 0) / 100);
  switch (r.state) {
    case "received":
      return { text: plan ? `We received ${amount}. Your plan is active.` : `We received ${amount}. Your rent is marked as paid.`, hold: true };
    case "waiting":
      return { text: "Your bank has not answered yet. If money left your account, do not pay again.", hold: true };
    case "checking":
      return { text: "We are checking this payment. Do not pay again. We will tell you when it is done.", hold: true };
    case "paid":
      return { text: "This month is already paid.", hold: true };
    case "failed":
      return { text: `This payment did not go through. ${r.note ?? ""} If money left your account, it will come back in a few days.`, hold: false };
    case "changed":
      return { text: `The amount changed to ${amount}. Refresh this page, then pay.`, hold: true };
    case "not_ready":
      return {
        text: plan ? "Online payment is not ready yet. Email us to renew." : "Online rent is not switched on for your property yet. Pay at the desk.",
        hold: true,
      };
    case "plan_ended":
      return { text: "Online rent is off because your property's plan has ended. Pay at the desk.", hold: true };
    case "suspended":
      return { text: "This property is suspended. Email us for help.", hold: true };
    case "need_phone":
      return {
        text: plan ? "Add your phone number under Profile in the app, then pay." : "Your record has no phone number. Ask the office to add it, then pay.",
        hold: false,
      };
    case "no_stay":
    case "no_rent":
      return { text: "There is no rent to pay online for this month.", hold: true };
    default:
      return { text: "", hold: false };
  }
}

/** Posts the signed form to PayU's page. The browser leaves this site for it. */
function goToPayu({ action, fields }: PayReply) {
  const url = new URL(action ?? "");
  if (url.protocol !== "https:" || !["secure.payu.in", "test.payu.in"].includes(url.host) || url.pathname !== "/_payment" || !fields) {
    throw new Error("Not a PayU form");
  }
  const form = document.createElement("form");
  form.method = "POST";
  form.action = url.href;
  for (const [name, value] of Object.entries(fields)) {
    const input = document.createElement("input");
    input.type = "hidden";
    input.name = name;
    input.value = value;
    form.append(input);
  }
  document.body.append(form);
  form.submit();
}

export interface PayChoice {
  order: PayOrder;
  label: string;
}

/**
 * One or more pay buttons with a single answer below them. `checkFirst` looks up a payment that was
 * started earlier, for example when the payer comes back from PayU.
 */
export function PayWithPayu({ choices, checkFirst = false }: { choices: PayChoice[]; checkFirst?: boolean }) {
  const router = useRouter();
  const [busy, setBusy] = useState<string | null>(checkFirst ? "check" : null);
  const [note, setNote] = useState("");
  const [hold, setHold] = useState(false);
  /** The bank or PayU still has to answer, so asking again makes sense. */
  const [pending, setPending] = useState(false);
  const [canRestart, setCanRestart] = useState(false);
  /** The payer has said that no money left their account, so the unfinished payment may be replaced. */
  const [restart, setRestart] = useState(false);
  const [askEmail, setAskEmail] = useState<PayChoice | null>(null);
  const first = choices[0];

  const run = useCallback(
    async (choice: PayChoice, options: { open?: boolean; email?: string; restart?: boolean } = {}) => {
      setBusy(options.open ? choice.label : "check");
      let leaving = false;
      try {
        const result = await payWithPayu(choice.order, options);
        if (!result.ok) return setNote(result.error);
        const reply = result.data;
        setAskEmail(reply.state === "need_email" ? choice : null);
        if (reply.state === "ready") {
          goToPayu(reply);
          leaving = true;
          return;
        }
        const said = words(reply, choice.order.purpose === "plan");
        setNote(said.text);
        setHold(said.hold);
        setPending(reply.state === "waiting" || reply.state === "checking");
        setCanRestart(reply.state === "waiting" && reply.can_restart === true);
        setRestart(false);
        // A failed payment is closed now, so the page may offer another way to pay.
        if (reply.state === "received" || reply.state === "failed") router.refresh();
      } catch {
        setNote("This payment could not be started. Please try again.");
      } finally {
        if (!leaving) setBusy(null);
      }
    },
    [router],
  );

  useEffect(() => {
    if (checkFirst && first) void run(first);
    // Coming back with the browser's Back button restores this page as it was left: ask again.
    const back = (e: PageTransitionEvent) => {
      if (e.persisted && first) void run(first);
    };
    window.addEventListener("pageshow", back);
    return () => window.removeEventListener("pageshow", back);
    // Only once: `choices` is a new array on every render of the page above.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  if (!first) return null;
  return (
    <div className="space-y-3">
      {hold || askEmail ? null : (
        <div className="grid gap-2">
          {choices.map((c) => (
            <Button key={c.label} size="xl" disabled={busy !== null} loading={busy === c.label} onClick={() => run(c, { open: true, restart })}>
              <Lock aria-hidden /> {c.label}
            </Button>
          ))}
          <p className="text-center text-xs text-muted">UPI, cards and net banking. Secure payment by PayU.</p>
        </div>
      )}
      {askEmail ? (
        <form
          className="space-y-2"
          onSubmit={(e) => {
            e.preventDefault();
            void run(askEmail, { open: true, restart, email: String(new FormData(e.currentTarget).get("email") ?? "") });
          }}
        >
          <label className="block text-sm">
            Where should the receipt go?
            <input name="email" type="email" required maxLength={50} autoComplete="email" placeholder="you@example.com"
              className="mt-1 block h-11 w-full rounded-control border border-line bg-white px-3 text-base" />
          </label>
          <Button type="submit" size="lg" disabled={busy !== null}>Continue</Button>
        </form>
      ) : null}
      <p role="status" className="text-sm text-label empty:hidden">{busy === "check" ? "Checking your payment…" : note}</p>
      {pending ? (
        <div className="flex flex-wrap gap-2">
          <Button variant="outline" size="lg" disabled={busy !== null} onClick={() => run(first)}>Check again</Button>
          {canRestart ? (
            <Button
              variant="ghost"
              size="lg"
              disabled={busy !== null}
              onClick={() => {
                if (!window.confirm("First check your bank messages. Go on only if no money left your account.")) return;
                setRestart(true);
                setHold(false);
                setPending(false);
                setNote("");
              }}
            >
              Money was not taken
            </Button>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}
