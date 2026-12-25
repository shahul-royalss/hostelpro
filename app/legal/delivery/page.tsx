import type { Metadata } from "next";
import Link from "next/link";
import { LEGAL } from "@/lib/legal-config";
import { DocBody, DocHeader, Section } from "../layout";

export const metadata: Metadata = {
  title: "Shipping and delivery policy",
  description: `How ${LEGAL.productName} provides digital access to your property workspace and records rent payments online.`,
};

export const dynamic = "force-dynamic";

export default function DeliveryPage() {
  return (
    <>
      <DocHeader
        title="Shipping and delivery policy"
        summary={`${LEGAL.operatorName} provides ${LEGAL.productName} online through this website and the Android app. The service is entirely digital. There are no physical goods, shipping charges or delivery addresses.`}
        updated="2026-12-25"
      />
      <DocBody>
        <Section id="access" title="Getting access">
          <p>
            You need an internet connection. If you already have an account,{" "}
            <Link href="/login">sign in</Link> to open your workspace. Owners, tenants and staff
            can create an account in the Android app.
          </p>
          <ul>
            <li>
              <strong>Owners.</strong> When you create your own account, your first workspace is
              free for one month. After that, access follows your plan: it starts as soon as Cashfree
              Payments confirms the payment, with nothing to install or wait for.
            </li>
            <li>
              <strong>Tenants.</strong> Your property manages admissions and room assignments.
              You can review your rent and receipts in the app once linked to your property.
            </li>
            <li>
              <strong>Staff.</strong> When you request access in the app, the property owner must
              approve your request and assign your role before you can open the workspace.
            </li>
          </ul>
        </Section>

        <Section id="payments" title="How rent payments are confirmed">
          <p>
            Where online rent is switched on, tenants pay through Cashfree Payments. {LEGAL.productName} checks
            each payment with Cashfree and marks the month as paid as soon as Cashfree confirms it, usually
            within seconds. The receipt is then in the app.
          </p>
          <p>
            The full rent goes on to the property owner: Cashfree pays it into the owner&rsquo;s own
            account or, where the property is run by the holder of our Cashfree account, into that
            account. The owner sees each payment in the app.
          </p>
          <p>
            Staff can also record payments received at the property. If a receipt is missing or
            a payment appears twice, see the{" "}
            <Link href="/legal/refunds">cancellation and refund policy</Link>.
          </p>
        </Section>

        <Section id="help" title="Help with access">
          <p>
            If you are waiting to join a property, contact its owner or manager. For help with
            your account or subscription, email{" "}
            <a href={`mailto:${LEGAL.legalEmail}`} className="break-words">{LEGAL.legalEmail}</a>{" "}
            with your workspace name and a description of the problem.
          </p>
          <p>
            See the <Link href="/legal/terms#accounts">account requirements</Link> and{" "}
            <Link href="/legal/terms#payments">subscription and payment terms</Link>.
          </p>
        </Section>
      </DocBody>
    </>
  );
}
