import type { Metadata } from "next";
import Link from "next/link";
import { ArrowRight, Mail } from "lucide-react";
import { LEGAL } from "@/lib/legal-config";
import { SITE_PLANS, rupees } from "@/lib/site-plans";
import { SiteShell } from "@/components/site/site-shell";
import s from "../home.module.css";

const { productName, operatorName, legalEmail } = LEGAL;

export const metadata: Metadata = {
  title: "Pricing",
  description: `What ${productName} costs for property owners in India, what each plan includes, and how renewals, cancellations and refunds work.`,
  robots: { index: true, follow: true },
};

const included = [
  "Every room, bed, flat or shop at the property, with its rent and deposit",
  "Every tenant and staff account, at no extra charge",
  "Rent records, receipts, dues and reminders",
  "Notices, repair requests, attendance, leave and visitor records",
  "Income and expense figures by month",
  "The Android app in six languages, and this website",
];

export default function PricingPage() {
  return (
    <SiteShell>
      <section className={s.intro}>
        <h1>Plans and pricing</h1>
        <p>The property owner pays for {productName}. Tenants and staff use it free of charge. Your first property is free for one month when you sign up in the Android app.</p>
      </section>

      <section className={s.block} aria-label="Plans">
        <ul className={s.plans}>
          {SITE_PLANS.map((p) => (
            <li key={p.id}>
              <h2>{p.name}</h2>
              <strong>{rupees(p.total)}</strong>
              <span>{rupees(p.perMonth)} a month</span>
              <p>{p.note}</p>
            </li>
          ))}
        </ul>
        <p>Prices are in Indian rupees and cover one property. Every plan includes the same features. Only the length changes.</p>
      </section>

      <section className={s.details}>
        <h2>What a plan includes</h2>
        <ul className={s.list}>{included.map((x) => <li key={x}>{x}</li>)}</ul>
      </section>

      <section className={s.details}>
        <h2>Paying and renewing</h2>
        <div>
          <h3>Starting or renewing a plan</h3>
          <p>Sign in on this website as the property owner and open Plan. Choose a length and pay by UPI, card or net banking on the secure page of Cashfree Payments. Your plan starts as soon as Cashfree confirms the payment, and a plan bought early starts when the current one ends. If you need help, email us.</p>
          <h3>If your plan ends</h3>
          <p>Your property becomes read-only. Everybody can still sign in and read their records, and nothing is deleted. Renewing brings editing back.</p>
          <h3>Setting up a large property</h3>
          <p>If you would like {operatorName} to enter your rooms and tenants for you, ask for a quote. We agree the fee with you before any work starts.</p>
          <a className={s.inline} href={`mailto:${legalEmail}?subject=${encodeURIComponent(productName + " plan")}`}><Mail size={17} /> {legalEmail}</a>
        </div>
      </section>

      <section className={s.details}>
        <h2>Rent is separate</h2>
        <div>
          <p>These prices are for the owner&rsquo;s use of {productName}. Rent and deposits are set by each property owner under their own agreement with the tenant, and they are paid to that owner.</p>
          <Link className={s.inline} href="/legal/refunds">Cancellation and refund policy <ArrowRight size={17} /></Link>
        </div>
      </section>
    </SiteShell>
  );
}
