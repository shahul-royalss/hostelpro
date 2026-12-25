import type { Metadata } from "next";
import Link from "next/link";
import { ArrowRight } from "lucide-react";
import { LEGAL } from "@/lib/legal-config";
import { SiteShell } from "@/components/site/site-shell";
import s from "../home.module.css";

const { productName, operatorName, postalAddress } = LEGAL;

export const metadata: Metadata = {
  title: "About us",
  description: `${productName} is property and rent management software for owners in India, operated by ${operatorName}.`,
  robots: { index: true, follow: true },
};

export default function AboutPage() {
  return (
    <SiteShell>
      <section className={s.intro}>
        <h1>About {productName}</h1>
        <p>{productName} is software that helps people in India run the property they rent out. It is built and operated by {operatorName}, based in {postalAddress}.</p>
      </section>

      <section className={s.details}>
        <h2>Why we built it</h2>
        <div>
          <p>Most small properties run on a notebook, a few phone numbers and memory. That works until two people remember a payment differently, a deposit is forgotten, or the person holding the notebook is away. {productName} keeps one shared record that the owner, the staff and the tenant can all check.</p>
          <p>We started with paying-guest homes and hostels, where one building can hold dozens of tenants who move in and out through the year. The same record now works for landlords with flats and houses, for owners who rent out shops, and for other collections that repeat every month.</p>
        </div>
      </section>

      <section className={s.details}>
        <h2>What we provide</h2>
        <div>
          <h3>A subscription, not a physical product</h3>
          <p>Owners pay for access to the {productName} Android app and website. Access starts as soon as the account is ready. Nothing is shipped to you.</p>
          <h3>Tools for the people at a property</h3>
          <p>Owners manage rooms, rent, staff, income and expenses. Wardens and caretakers keep attendance, leave, visitors and repairs up to date. Managers handle menus, tasks and bills. Tenants see their dues, receipts, notices and the progress of anything they have reported.</p>
          <h3>Online rent, where the owner has switched it on</h3>
          <p>Tenants can pay rent online through Cashfree Payments, a licensed Indian payment company. Cashfree handles the payment. We never see or store a UPI PIN, a card number or a bank password.</p>
        </div>
      </section>

      <section className={s.details}>
        <h2>What we do not do</h2>
        <div>
          <p>We do not own, inspect or let any of the properties listed in {productName}, and we are not a party to anybody&rsquo;s rental agreement. The owner sets the rent, the deposit and the house rules. We do not lend money, and we do not sell anybody&rsquo;s personal information.</p>
          <Link className={s.inline} href="/legal/privacy">Read the privacy policy <ArrowRight size={17} /></Link>
        </div>
      </section>

      <section className={s.details}>
        <h2>Talk to us</h2>
        <div>
          <p>Questions about the service, a payment or your account go to the same support address, and a person reads them.</p>
          <Link className={s.inline} href="/contact">Contact details <ArrowRight size={17} /></Link>
        </div>
      </section>
    </SiteShell>
  );
}
