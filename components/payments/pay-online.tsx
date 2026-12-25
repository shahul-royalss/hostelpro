"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { Lock } from "lucide-react";
import { Button } from "@/components/ui/button";
import { payOnline, type PayOrder, type PayReply } from "@/lib/actions/pay-online";
import { formatPaise } from "@/lib/utils";

/**
 * The words for every answer. `hold` hides the pay button. It stays while a bank is quiet, because a payment
 * that was only closed looks the same, and the server hands out the same order, which is paid only once.
 */
function words(r: PayReply, plan: boolean): { text: string; hold: boolean } {
  const amount = formatPaise(r.amount_paise ?? 0);
  switch (r.state) {
    case "received":
      return { text: plan ? `We received ${amount}. Your plan is active.` : `We received ${amount}. Your rent is marked as paid.`, hold: true };
    case "waiting":
      return { text: "Your bank has not answered yet. If money left your account, do not pay again.", hold: false };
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
    case "need_email":
      return { text: "", hold: false };
    default:
      return { text: "The payment was not finished. You can try again.", hold: false };
  }
}

type CashfreeSdk = (config: { mode: "production" | "sandbox" }) => {
  checkout(options: { paymentSessionId: string; redirectTarget: "_self" }): Promise<{ redirect?: boolean }>;
};

/** Cashfree requires its script to come from its own address. */
const SDK = "https://sdk.cashfree.com/js/v3/cashfree.js";
let loading: Promise<CashfreeSdk> | null = null;

function loadCashfree(): Promise<CashfreeSdk> {
  loading ??= new Promise<CashfreeSdk>((resolve, reject) => {
    const script = document.createElement("script");
    const stop = () => {
      loading = null; // The next tap loads it again.
      script.remove();
      reject(new Error("Cashfree did not load"));
    };
    const timer = window.setTimeout(stop, 20_000);
    script.src = SDK;
    script.onerror = () => { window.clearTimeout(timer); stop(); };
    script.onload = () => {
      window.clearTimeout(timer);
      const sdk = (window as { Cashfree?: CashfreeSdk }).Cashfree;
      if (sdk) resolve(sdk);
      else stop();
    };
    document.head.append(script);
  });
  return loading;
}

/**
 * Opens Cashfree's page. True when the browser is leaving this site for it. On a phone Cashfree may show it
 * over this page instead: then this waits until that is closed, and only our server knows how it ended.
 */
async function goToCashfree({ session, environment }: PayReply): Promise<boolean> {
  if (!session || (environment !== "production" && environment !== "sandbox")) throw new Error("No payment session");
  const cashfree = (await loadCashfree())({ mode: environment });
  const result = await cashfree.checkout({ paymentSessionId: session, redirectTarget: "_self" });
  return result?.redirect === true;
}

export interface PayChoice {
  order: PayOrder;
  label: string;
}

/**
 * One or more pay buttons with a single answer below them. `checkFirst` looks up a payment that was
 * started earlier, for example when the payer comes back from Cashfree.
 */
export function PayOnline({ choices, checkFirst = false }: { choices: PayChoice[]; checkFirst?: boolean }) {
  const router = useRouter();
  const [busy, setBusy] = useState<string | null>(checkFirst ? "check" : null);
  const [note, setNote] = useState("");
  const [hold, setHold] = useState(false);
  /** The bank or Cashfree still has to answer, so asking again makes sense. */
  const [pending, setPending] = useState(false);
  const [askEmail, setAskEmail] = useState<PayChoice | null>(null);
  const slow = useRef(0);
  const started = useRef(false);
  const first = choices[0];

  const run = useCallback(
    async (choice: PayChoice, options: { open?: boolean; email?: string } = {}) => {
      window.clearTimeout(slow.current);
      setBusy(options.open ? choice.label : "check");
      let leaving = false;
      try {
        let result = await payOnline(choice.order, options);
        if (result.ok && result.data.state === "ready" && options.open) {
          setAskEmail(null);
          setNote("");
          leaving = await goToCashfree(result.data);
          started.current = true;
          if (leaving) {
            slow.current = window.setTimeout(() => {
              setBusy(null);
              setNote("The payment page did not open. Please try again.");
            }, 15_000);
            return;
          }
          setBusy("check");
          result = await payOnline(choice.order);
        }
        if (!result.ok) return setNote(result.error);
        const reply = result.data;
        setAskEmail(reply.state === "need_email" ? choice : null);
        const said = words(reply, choice.order.purpose === "plan");
        setNote(said.text);
        setHold(said.hold);
        setPending(reply.state === "waiting" || reply.state === "checking");
        if (reply.state === "received" || reply.state === "failed") router.refresh();
      } catch {
        setNote(started.current
          ? "We could not check this payment. If money left your account, do not pay again. Refresh this page in a minute."
          : "This payment could not be started. Please try again.");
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
      if (e.persisted && started.current && first) void run(first);
    };
    window.addEventListener("pageshow", back);
    return () => {
      window.clearTimeout(slow.current);
      window.removeEventListener("pageshow", back);
    };
    // Only once: `choices` is a new array on every render of the page above.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  if (!first) return null;
  return (
    <div className="space-y-3">
      {hold || askEmail ? null : (
        <div className="grid gap-2">
          {choices.map((c) => (
            <Button key={c.label} size="xl" disabled={busy !== null} loading={busy === c.label} onClick={() => run(c, { open: true })}>
              <Lock aria-hidden /> {c.label}
            </Button>
          ))}
          <p className="text-center text-xs text-muted">{first.order.purpose === "rent" ? "Pay with any UPI app." : "UPI, cards and net banking."} Secure payment by Cashfree Payments.</p>
        </div>
      )}
      {askEmail ? (
        <form
          className="space-y-2"
          onSubmit={(e) => {
            e.preventDefault();
            void run(askEmail, { open: true, email: String(new FormData(e.currentTarget).get("email") ?? "") });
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
        <Button variant="outline" size="lg" disabled={busy !== null} onClick={() => run(first)}>Check again</Button>
      ) : null}
    </div>
  );
}
