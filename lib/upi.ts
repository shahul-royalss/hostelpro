import { formatINR, formatPeriodMonth } from "@/lib/utils";

/** ₹8,500, or ₹8,500.50 when there are paise: the payer types exactly this amount. */
export function formatPaise(paise: number): string {
  return paise % 100 === 0
    ? formatINR(paise / 100)
    : new Intl.NumberFormat("en-IN", { style: "currency", currency: "INR" }).format(paise / 100);
}

/** The day in India, the same on the server and in every browser. */
export function formatDayInIndia(iso: string): string {
  return new Intl.DateTimeFormat("en-IN", { day: "numeric", month: "short", year: "numeric", timeZone: "Asia/Kolkata" }).format(new Date(iso));
}

/** The filled-in payment, for a payment app or as a QR code. The @ stays readable: some apps do not decode it. */
export function upiLink(pay: { upiId: string; name: string; paise: number; month: string }): string {
  const fields = {
    pa: pay.upiId,
    pn: pay.name,
    am: (pay.paise / 100).toFixed(2),
    cu: "INR",
    tn: `Rent ${formatPeriodMonth(pay.month)}`,
  };
  return `upi://pay?${Object.entries(fields).map(([k, v]) => `${k}=${encodeURIComponent(v).replace("%40", "@")}`).join("&")}`;
}
