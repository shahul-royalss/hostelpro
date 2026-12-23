"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Check, Copy } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { directRentSent, withdrawDirectRent, type SentReply } from "@/lib/actions/direct-rent";
import { formatDayInIndia, formatPaise } from "@/lib/upi";

/** A value the payer needs in the payment app. It stays selectable for browsers that refuse to copy. */
function CopyLine({ label, value, copy = value }: { label: string; value: string; copy?: string }) {
  const [copied, setCopied] = useState(false);
  return (
    <div className="flex items-center justify-between gap-3">
      <div className="min-w-0">
        <dt className="text-xs text-label-secondary">{label}</dt>
        <dd className="select-all break-all text-callout font-medium text-label">{value}</dd>
      </div>
      <Button
        variant="outline"
        className="h-11 shrink-0"
        aria-label={`Copy ${label}`}
        onClick={() => navigator.clipboard?.writeText(copy).then(() => setCopied(true), () => setCopied(false))}
      >
        {copied ? <Check aria-hidden /> : <Copy aria-hidden />} {copied ? "Copied" : "Copy"}
      </Button>
    </div>
  );
}

/** The words for every answer that is not "sent". */
function words(reply: SentReply, paise: number): string {
  switch (reply.state) {
    case "paid":
      return "Nothing is owed for this month now.";
    case "checking":
      return "An online payment for this month is still being checked. Do not pay again.";
    case "changed":
      return `The amount is now ${formatPaise(reply.amount_paise ?? 0)}. If you already sent ${formatPaise(paise)}, show the owner your payment. If not, refresh this page and pay the new amount.`;
    default:
      return "Something went wrong. Refresh this page and try again.";
  }
}

/** "I have paid", with the UPI reference if there is one. Two `upiIds` mean that the owner changed it: ask which one was paid. */
export function TellOwner({ month, paise, upiIds }: { month: string; paise: number; upiIds: string[] }) {
  const router = useRouter();
  const [telling, setTelling] = useState(false);
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState("");

  async function tell(utr: string, upiId: string) {
    setBusy(true);
    setNote("");
    try {
      const result = await directRentSent({ month, paise, upiId, utr });
      if (!result.ok) return setNote(result.error);
      if (result.data.state === "sent") return router.refresh();
      setTelling(false);
      setNote(words(result.data, paise));
    } catch {
      setNote("We could not reach the server. Do not pay again. Tap I have paid once more.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      {telling ? (
        <form
          className="space-y-3"
          onSubmit={(e) => {
            e.preventDefault();
            const form = new FormData(e.currentTarget);
            void tell(String(form.get("utr") ?? ""), String(form.get("upi") ?? upiIds[0]));
          }}
        >
          {upiIds.length > 1 ? (
            <fieldset className="space-y-1 text-sm">
              <legend>Which UPI ID did you pay?</legend>
              {upiIds.map((id) => (
                <label key={id} className="flex min-h-11 items-center gap-2 break-all">
                  <input type="radio" name="upi" value={id} required className="size-5 shrink-0" /> {id}
                </label>
              ))}
            </fieldset>
          ) : null}
          <label className="block text-sm">
            UPI reference (UTR), if you have it
            <Input name="utr" inputMode="numeric" autoComplete="off" maxLength={20} placeholder="12 digits" className="mt-1 h-11 text-base" />
          </label>
          <div className="flex flex-wrap gap-2">
            <Button type="submit" size="lg" loading={busy} disabled={busy}>Tell the owner</Button>
            <Button variant="ghost" size="lg" type="button" disabled={busy} onClick={() => setTelling(false)}>Not yet</Button>
          </div>
        </form>
      ) : (
        <Button variant="outline" size="xl" onClick={() => { setTelling(true); setNote(""); }}>I have paid</Button>
      )}
      <p role="status" className="text-sm text-label empty:hidden">{note}</p>
    </>
  );
}

export interface DirectPayProps {
  paise: number;
  upiId: string;
  name: string;
  /** The filled-in payment. Payment apps only open it for a business UPI ID. */
  link: string;
  business: boolean;
  qr: { size: number; path: string };
}

/** Where to pay one month, straight to the owner's UPI ID. Only the owner can say that the money arrived. */
export function DirectPay({ paise, upiId, name, link, business, qr }: DirectPayProps) {
  const amount = formatPaise(paise);

  return (
    <div className="space-y-4">
      <p className="text-sm text-label-secondary">Straight to the owner. No fee.</p>
      <dl className="space-y-3">
        <CopyLine label="UPI ID" value={upiId} />
        <CopyLine label="Amount" value={amount} copy={paise % 100 === 0 ? String(paise / 100) : (paise / 100).toFixed(2)} />
        <div>
          <dt className="text-xs text-label-secondary">Name</dt>
          <dd className="break-words text-callout font-medium text-label">{name}</dd>
        </div>
      </dl>
      {business ? (
        <div className="hidden space-y-2 [@media(pointer:coarse)]:block">
          <Button asChild size="xl"><a href={link}>Open payment app</a></Button>
          <p className="text-xs text-label-secondary">Did the app refuse? Copy the UPI ID and pay with it.</p>
        </div>
      ) : null}
      <ol className="list-decimal space-y-1 pl-5 text-sm text-label">
        <li>Open your payment app and paste the UPI ID.</li>
        <li>Check that the name is {name}.</li>
        <li>Enter {amount} and pay.</li>
      </ol>
      <figure className="space-y-2">
        <figcaption className="text-sm text-label">Or scan this from another phone.</figcaption>
        <svg viewBox={`0 0 ${qr.size} ${qr.size}`} role="img" aria-label={`QR code to pay ${amount} to ${name}`}
          shapeRendering="crispEdges" className="h-auto w-full max-w-56 rounded-control bg-white">
          <path d={qr.path} fill="#000" />
        </svg>
      </figure>
    </div>
  );
}

/** The tenant has told the owner. No way to pay again until the owner answers or the tenant takes it back. */
export function DirectWaiting({ id, paise, sentAt, utr }: { id: string; paise: number; sentAt: string; utr: string | null }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState("");

  async function withdraw() {
    if (!window.confirm("Did no money leave your account? The owner will no longer look for this payment.")) return;
    setBusy(true);
    try {
      const result = await withdrawDirectRent(id);
      setNote(result.ok ? "" : result.error);
      router.refresh();
    } catch {
      setNote("We could not reach the server. Please try again.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-3">
      <p role="status" className="text-callout font-medium text-label">Waiting for the owner to confirm</p>
      <p className="text-sm text-label-secondary">
        {formatPaise(paise)}, sent on {formatDayInIndia(sentAt)}.{utr ? ` UPI reference ${utr}.` : ""} Do not pay again.
      </p>
      <Button variant="ghost" size="lg" disabled={busy} onClick={withdraw}>I did not pay</Button>
      <p role="alert" className="text-sm text-ink-red empty:hidden">{note}</p>
    </div>
  );
}
