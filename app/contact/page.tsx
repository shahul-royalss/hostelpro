import type { Metadata } from "next";
import Link from "next/link";
import { ArrowRight, Mail } from "lucide-react";
import { LEGAL } from "@/lib/legal-config";
import { SiteShell } from "@/components/site/site-shell";
import s from "../home.module.css";

const { productName, operatorName, postalAddress, legalEmail } = LEGAL;

export const metadata: Metadata = {
  title: "Contact us",
  description: `How to reach ${operatorName} about ${productName}: account help, plans, rent payments, refunds and privacy requests.`,
  robots: { index: true, follow: true },
};

export default function ContactPage() {
  return (
    <SiteShell>
      <section className={s.intro}>
        <h1>Contact us</h1>
        <p>{productName} is operated by {operatorName}, {postalAddress}. Email is the best way to reach us, because it lets us look up your property before we reply.</p>
        <a className={s.primary} href={"mailto:" + legalEmail}><Mail size={19} />{legalEmail}</a>
      </section>

      <section className={s.details}>
        <h2>What to tell us</h2>
        <div>
          <h3>A rent payment</h3>
          <p>Send the property name, the rent month, the date, the amount and the transaction reference from your UPI app. If your bank shows a debit but the app still says unpaid, please do not pay again while we check.</p>
          <h3>Signing in</h3>
          <p>Tell us the email address or phone number on the account and what you see on the screen. We will never ask for your password, a one-time code or your UPI PIN.</p>
          <h3>A plan or a new property</h3>
          <p>Tell us the kind of property, how many rooms, flats or shops it has, and which plan you are interested in.</p>
          <h3>Privacy or deleting an account</h3>
          <p>You can ask to see, correct or delete your information. The account deletion page explains what is removed and what an owner has to keep.</p>
          <Link className={s.inline} href="/legal/account-deletion">Delete an account <ArrowRight size={17} /></Link>
        </div>
      </section>

      <section className={s.details}>
        <h2>Ask your property first</h2>
        <div>
          <p>Your owner or manager handles rent amounts, deposits, room changes, notice periods and refunds of rent, because those are part of your agreement with them. They can usually answer faster than we can.</p>
          <Link className={s.inline} href="/legal/refunds">Cancellation and refund policy <ArrowRight size={17} /></Link>
        </div>
      </section>
    </SiteShell>
  );
}
