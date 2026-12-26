import type { Metadata } from "next";
import Link from "next/link";
import { LEGAL } from "@/lib/legal-config";
import { Callout, DocBody, DocHeader, Section } from "../layout";

export const metadata: Metadata = {
  title: "Cancellation and refund policy",
  description: `How to request a rent or deposit refund, report a duplicate payment and stop using an ${LEGAL.productName} workspace.`,
};

export const dynamic = "force-dynamic";

export default function RefundsPage() {
  return (
    <>
      <DocHeader
        title="Cancellation and refund policy"
        summary={`Your property owner handles rent and deposit refunds. ${LEGAL.operatorName} operates ${LEGAL.productName} and can help you trace an online payment or resolve a subscription issue.`}
        updated="2026-12-27"
      />
      <DocBody>
        <Callout title="Debited but still showing unpaid?">
          <p>
            If you paid online, open your rent in the app or on this website. It asks Cashfree
            Payments what happened to the payment and marks the month as paid once Cashfree confirms it. If the payment did not go through,
            your bank returns the money. Please do not pay a second time while it is being checked.
          </p>
        </Callout>

        <Section id="rent" title="Moving out or requesting a refund">
          <p>
            Contact your property owner or manager about ending your stay, giving notice or
            requesting a rent or deposit refund. Your agreement with the property determines the
            notice period, the amount due and when the owner will return any balance. Ask the
            property to correct any errors on your receipt.
          </p>
        </Section>

        <Section id="payment-help" title="Duplicate charges and missing payments">
          <p>
            A second payment for a month that is already settled is not kept as rent. It is returned
            in full through Cashfree to the account it came from. Once a refund is with the bank, it can
            take 5 to 7 working days to show in your account.
          </p>
          <p>
            This is the same whether or not the rent has already been sent on to the owner. If it
            had been, {LEGAL.operatorName} settles that with the owner.
          </p>
          <p>
            If you see two debits for the same rent month or a payment you made online is
            missing, tell the property and email{" "}
            <a href={`mailto:${LEGAL.legalEmail}`} className="break-words">{LEGAL.legalEmail}</a>.
            Include the property name, rent month, payment date, amount and any transaction
            references. Keep your PIN, passwords and one-time codes private.
          </p>
          <p>
            Your month shows as paid before the money reaches the owner, and that is
            normal. See{" "}
            <Link href="/legal/delivery#payments">how rent payments are confirmed</Link>.
          </p>
        </Section>

        <Section id="subscriptions" title="Cancelling a workspace subscription">
          <p>
            A property operator can stop using {LEGAL.productName} at any time and can request a
            data export first. A plan is paid once for a fixed time and never renews by itself, so
            there is no automatic payment to cancel. When it ends, the workspace becomes read-only
            and existing records remain available.
          </p>
          <p>
            If you were charged twice for a plan, or paid for one that did not start, we return the
            money. For this or any other question about cancelling, billing or a refund, email{" "}
            <a href={`mailto:${LEGAL.legalEmail}`} className="break-words">{LEGAL.legalEmail}</a>{" "}
            with your workspace name. Fees for workspaces set up by the platform administrator
            are agreed separately with each operator.
          </p>
          <p>
            Read the <Link href="/legal/terms#payments">subscription and payment terms</Link> and{" "}
            <Link href="/legal/terms#availability">terms for stopping the service</Link>.
          </p>
        </Section>
      </DocBody>
    </>
  );
}
