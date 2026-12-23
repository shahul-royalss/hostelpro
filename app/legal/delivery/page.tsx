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
        updated="2026-12-24"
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
              free for one month. After that, access follows your plan: it starts as soon as PayU
              confirms the payment, with nothing to install or wait for.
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
            Where online rent is switched on, tenants pay through PayU. {LEGAL.productName} checks
            each payment with PayU and marks the month as paid as soon as PayU confirms it, usually
            within seconds. The receipt is then in the app.
          </p>
          <p>
            Where the owner takes rent on their own UPI ID instead, the money goes from the tenant&rsquo;s
            bank to the owner&rsquo;s. The month is marked as paid only when the owner confirms it.
          </p>
          <p>
            Rent paid through PayU goes on in full to the property owner: PayU pays it into the
            owner&rsquo;s own PayU account or, where PayU has approved that arrangement, to {LEGAL.operatorName}, which sends
            it on to the UPI ID the owner gave. The owner sees each step in the app.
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
