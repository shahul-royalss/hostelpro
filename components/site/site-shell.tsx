import Image from "next/image";
import Link from "next/link";
import { ArrowUpRight } from "lucide-react";
import { LEGAL } from "@/lib/legal-config";
import s from "@/app/home.module.css";

/** Header and footer shared by the public pages: home, about, pricing and contact. */
function Brand() {
  return (
    <Link href="/" className={s.brand} aria-label={LEGAL.productName + " home"}>
      <Image src="/icons/icon-192.png" width={46} height={46} alt="" />
      {LEGAL.productName}
    </Link>
  );
}

export function SiteShell({ children }: { children: React.ReactNode }) {
  return (
    <div className={s.page}>
      <header className={s.header}>
        <Brand />
        <nav aria-label="Main">
          <Link href="/#features">Features</Link>
          <Link href="/pricing">Pricing</Link>
          <Link href="/about">About</Link>
          <Link href="/contact">Contact</Link>
        </nav>
        <Link href="/login" className={s.signin}>Sign in <ArrowUpRight size={17} /></Link>
      </header>
      <main>{children}</main>
      <footer className={s.footer}>
        <div>
          <Brand />
          <p>
            Operated by {LEGAL.operatorName}, {LEGAL.postalAddress}.<br />
            <a href={"mailto:" + LEGAL.legalEmail}>{LEGAL.legalEmail}</a>
          </p>
        </div>
        <nav aria-label="Company and policies">
          <Link href="/about">About us</Link>
          <Link href="/pricing">Pricing</Link>
          <Link href="/contact">Contact us</Link>
          <Link href="/legal/terms">Terms of use</Link>
          <Link href="/legal/privacy">Privacy policy</Link>
          <Link href="/legal/refunds">Cancellation and refunds</Link>
          <Link href="/legal/delivery">Shipping and delivery</Link>
          <Link href="/legal/account-deletion">Delete account</Link>
        </nav>
      </footer>
    </div>
  );
}
