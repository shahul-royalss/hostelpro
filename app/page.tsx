import type { Metadata } from "next";
import Image from "next/image";
import Link from "next/link";
import { redirect } from "next/navigation";
import { ArrowRight, Mail } from "lucide-react";
import { getSessionUser } from "@/lib/permissions";
import { ROLE_HOME } from "@/lib/roles";
import { LEGAL } from "@/lib/legal-config";
import { SITE_PLANS, rupees } from "@/lib/site-plans";
import { SiteShell } from "@/components/site/site-shell";
import s from "./home.module.css";

const { productName, operatorName, postalAddress, legalEmail } = LEGAL;

export const metadata: Metadata = {
  title: { absolute: productName + " | Rent and property management" },
  description: "Manage rooms, rent, receipts and repairs for PGs, hostels, flats, houses and shops. See how Apnivaas works, what it costs and how rent payments are handled.",
  robots: { index: true, follow: true },
};

const audiences = [
  {
    icon: "type-hostel",
    title: "PG and hostel owners",
    text: "Keep a live picture of every floor, room and bed. Owners see which beds are free, wardens mark attendance and leave, and tenants check the food menu and their dues on their own phones.",
  },
  {
    icon: "type-landlord",
    title: "Landlords",
    text: "Rent out flats, houses or whole buildings. Each home has its own rent, deposit and tenant record, and a caretaker can log repairs and visitors without seeing your accounts.",
  },
  {
    icon: "type-shop",
    title: "Shop owners",
    text: "Record who rents each shop, what they pay and when it is due. Shopkeepers get a receipt for every payment, so there is no argument about which month is settled.",
  },
  {
    icon: "type-other",
    title: "Other regular collections",
    text: "Collect a fixed amount from the same people every month, such as parking spaces, storage units or society maintenance. Everybody sees what they have paid and what is pending.",
  },
];

const features = [
  {
    icon: "rooms",
    title: "Rooms and tenants",
    text: "See which beds are free before a new resident arrives. Assign a room, flat or shop to the right tenant and keep their move-in date, deposit and monthly rent together.",
  },
  {
    icon: "receipt",
    title: "Rent and receipts",
    text: "Check exactly how much is still due this month. Owners can record a payment at the desk, and tenants can look up past receipts without asking staff for another copy.",
  },
  {
    icon: "announcement",
    title: "Notices and repairs",
    text: "Tell residents when the water will be off or the lift needs servicing. A tenant can report a repair and follow its progress in the same workspace.",
  },
  {
    icon: "team",
    title: "Staff with limits",
    text: "Add a manager for expenses and menus, or a warden for rooms and attendance. The owner approves every staff account, and each role opens only the screens its work needs.",
  },
  {
    icon: "reports",
    title: "Income and expenses",
    text: "Compare what came in with what you spent on food, power, water and repairs. Month-by-month figures show whether a property is paying its way.",
  },
  {
    icon: "nav-property",
    title: "More than one property",
    text: "Run several buildings from one owner account. Each property keeps its own rooms, staff, tenants and accounts, and you switch between them from the home screen.",
  },
];

const steps = [
  ["Create your account", "Download the Android app, choose what you rent out and sign up as the owner. Your first property is free for one month."],
  ["Add your rooms, flats or shops", "Enter the rent and deposit for each one. You can change them later as prices move."],
  ["Bring in your tenants and staff", "Add people yourself, or approve the requests they send from the app."],
  ["Collect rent and keep the record", "Record cash and bank payments at the desk, or let tenants pay online where it is enabled. Every payment gets a receipt."],
] as const;

const questions = [
  ["Do tenants pay to use " + productName + "?", "No. Only the property owner pays for a plan. Tenants use the app free of charge to see their dues, receipts, notices and repair requests."],
  ["What happens when a plan ends?", "Nothing is deleted. Everybody can still sign in and read their records, but nobody can add or change anything until the owner renews."],
  ["Which languages does the app speak?", "English, Hindi, Telugu, Tamil, Malayalam and Kannada. Each person chooses their own language, so an owner and a tenant can use the same property in different ones."],
  ["Who can see my information?", "Only people at your property whose job needs it. A tenant sees their own rent and never another tenant's. The privacy policy lists each kind of information and who can open it."],
  ["Can I take my data with me?", "Yes. An owner can ask for an export of the workspace before leaving, and anybody can ask for their account to be deleted."],
] as const;

export default async function RootPage() {
  const user = await getSessionUser();
  if (user) redirect(ROLE_HOME[user.role]);

  return (
    <SiteShell>
      <section className={s.hero}>
        <div className={s.lead}>
          <h1>Every property.<br /><em>One rent book.</em></h1>
          <p>Manage rooms, rent and repairs across PGs, hostels, flats, houses and shops. Give tenants a place to check their dues and find receipts.</p>
          <div className={s.actions}>
            <Link className={s.primary} href="/login">Open workspace <ArrowRight size={19} /></Link>
            <Link href="/pricing">See pricing</Link>
          </div>
        </div>
        <Image src="/icons/home/neighbourhood.svg" width={650} height={505}
          alt="A neighbourhood of apartments, a PG and a corner shop" priority className={s.art} />
      </section>

      <section className={s.details} aria-labelledby="what">
        <h2 id="what">What {productName} does</h2>
        <div>
          <p>{productName} is a subscription service for people who rent out property in India. It replaces the rent notebook, the visitor register and the endless messages asking who has paid. An owner sets up a property once, and everybody connected to it works from the same record: the owner, the staff and the tenants.</p>
          <p>The service has two parts. The Android app is where most of the daily work happens. This website is for signing in from a computer, reading our policies and getting help. Both read the same records.</p>
          <Link className={s.inline} href="/about">More about us <ArrowRight size={17} /></Link>
        </div>
      </section>

      <section aria-labelledby="who" className={s.block}>
        <h2 id="who">Made for the way you rent</h2>
        <div className={s.cards}>
          {audiences.map(({ icon, title, text }) => (
            <article key={icon}>
              <Image src={"/icons/home/" + icon + ".webp"} width={84} height={84} alt="" />
              <h3>{title}</h3>
              <p>{text}</p>
            </article>
          ))}
        </div>
      </section>

      <section className={s.features} id="features" aria-label="Features">
        {features.map(({ icon, title, text }) => (
          <article key={title}>
            <Image src={"/icons/home/" + icon + ".webp"} width={68} height={68} alt="" />
            <h2>{title}</h2>
            <p>{text}</p>
          </article>
        ))}
      </section>

      <section className={s.details} aria-labelledby="how">
        <h2 id="how">How it works</h2>
        <ol className={s.steps}>
          {steps.map(([title, text]) => (
            <li key={title}>
              <h3>{title}</h3>
              <p>{text}</p>
            </li>
          ))}
        </ol>
      </section>

      <section className={s.details} id="pricing">
        <h2>Plans and pricing</h2>
        <div>
          <p>Owners who sign up in the Android app get one month free for their first property. After that, choose the plan that suits you. Prices are in Indian rupees, for one property.</p>
          <ul className={s.plans}>
            {SITE_PLANS.map((p) => (
              <li key={p.id}>
                <h3>{p.name}</h3>
                <strong>{rupees(p.total)}</strong>
                <span>{rupees(p.perMonth)} a month</span>
              </li>
            ))}
          </ul>
          <Link className={s.inline} href="/pricing">What each plan includes <ArrowRight size={17} /></Link>
        </div>
      </section>

      <section className={s.details} id="payments">
        <h2>Rent payments</h2>
        <div>
          <h3>Who sets the rent?</h3>
          <p>Your property owner sets your rent and deposit under your rental agreement. These are separate from the owner&rsquo;s {productName} plan. Check the property name, billing month and outstanding amount before paying. Ask the owner to correct any mistake first.</p>
          <h3>How does online payment work?</h3>
          <p>Where the owner has online rent switched on, you can pay in the Android app or on this website through Cashfree Payments. You review the amount and authorise the payment in your UPI app. {productName} asks Cashfree directly whether the payment succeeded, and never relies on a screenshot. The full rent goes to the property owner, and the owner sees each payment in the app.</p>
          <h3>What if I was charged twice?</h3>
          <p>If your bank shows a debit, check the payment status in the app before trying again. Then send us the property name, date, amount and transaction reference so we can trace the payment. Never share a password, OTP or UPI PIN with anybody, including us.</p>
          <Link className={s.inline} href="/legal/refunds">Cancellation and refund policy <ArrowRight size={17} /></Link>
        </div>
      </section>

      <section className={s.details} id="questions">
        <h2>Common questions</h2>
        <div>
          {questions.map(([q, a]) => (
            <div key={q} className={s.question}>
              <h3>{q}</h3>
              <p>{a}</p>
            </div>
          ))}
        </div>
      </section>

      <section className={s.contact} id="contact">
        <div>
          <h2>Contact us</h2>
          <p>{productName} is an online property management service operated by {operatorName} in {postalAddress}. We deliver access through the website and Android app. No physical items are shipped.</p>
        </div>
        <div>
          <h3>Need help with your workspace?</h3>
          <p>For account access, billing, cancellation or a payment query, email our support team.</p>
          <a href={"mailto:" + legalEmail}><Mail size={19} />{legalEmail}</a>
        </div>
      </section>
    </SiteShell>
  );
}
