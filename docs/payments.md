# Payments: PayU

PayU is the only payment provider. An owner can also let tenants pay the owner's UPI ID without any
provider: see "Free: straight to the owner's UPI ID". Tenants pay rent with it in the Android app or on the website, and
owners pay for a plan on the website.

## What counts as paid

Our server asks PayU's server about every payment. When PayU says the money was captured, the month is
posted to the rent book at once. A page that says "success", a webhook, a screenshot or anything sent
by the phone never marks a month as paid; each one only makes the server ask again. A job also asks
every five minutes, so a payment is found even when the tenant closes the app.

## Free: straight to the owner's UPI ID

For a property without a PayU route, the owner can switch on "Tenants can pay my UPI ID" in the app. The
tenant pays from any payment app and taps **I have paid**, with the UPI reference if they have it. The
owner looks in the bank and taps **Received** or **Not received**, in the app or on the website under
Finance. Only **Received** marks the month as paid. The tenant's word, a UPI reference and an answer from
a payment app never do. Apnivaas does not receive, hold or refund this money, so nothing appears in
"Needs a look".

- Payment apps refuse a filled-in link to a **personal** UPI ID, so the tenant copies the ID and types the
  amount. A **business** UPI ID opens with everything filled in, and copying it always works too.
- While the owner has not answered, that month cannot be paid again, also not through PayU. The tenant can
  take it back with **I did not pay**.
- A new owner of the property has to save their own UPI ID first. The old one stops at once. Payments still
  waiting for the earlier owner are taken back, and each tenant is told to ask the earlier owner.
- To put it live: database first (`2026-12-24-direct-rent.sql`, `2026-12-24-legal-version-direct-rent.sql`),
  then the website, then the app. The website's Rent page needs the new database functions, also for PayU.

## Where the rent goes

A Super Admin sets one route for each property (app: Payments, Routes). Without a route the property
cannot take rent online.

| Route | What happens | Needs |
|---|---|---|
| Straight to the owner | PayU sends the full rent to the owner's own PayU account | Split Payments active, and the owner's PayU merchant key |
| Through Apnivaas | PayU pays ShaReshi Tech, which sends the full rent to the owner's UPI ID | PayU's approval in writing; its reference is saved with the route |
| Your own property | The property belongs to the holder of the PayU account | Nothing more |

PayU's fee is taken from what PayU pays out, never from the owner's rent.

## Switching it on

1. In Supabase, open Edge Functions, Secrets, and add `PAYU_MERCHANT_KEY` and `PAYU_MERCHANT_SALT`.
   For a trial with PayU's test account, also add `PAYU_MODE` with the value `test`, and `PAYU_TEST_USERS` with
   the user IDs that may try it, separated by commas. PayU's test cards are public, so nobody else can pay
   while test mode is on. Remove both afterwards.
2. In the app, sign in as Super Admin with the two-step code and open Payments. It says whether PayU accepts
   the key. Copy the webhook address with the button.
3. In PayU, open Settings, Webhooks, and save that address for Successful, Failed, Refund and Dispute.
   The end of the address is secret: PayU does not sign dispute messages.
4. Set the route of one property you own, sign in as its tenant and pay a small real rent. Check that the
   month turns to paid, that the money reaches your bank, and that a refund comes back.
5. Only then set routes for other owners.

## Putting version 1.9.0 live

In this order. Each step works with the version before it, and nothing is deleted until the new app is out.

1. In Supabase, Authentication, URL Configuration: add `https://apnivaas.vercel.app/**` to the redirect URLs and
   make `https://apnivaas.vercel.app` the Site URL. Until then password-reset links open the old address, which
   passes them on (`redirects()` in `next.config.ts`).
2. Save a copy of the old payment tables outside the repository.
3. Database: `2026-12-23-payu-payments.sql`, `2026-12-23-workspace-kinds.sql`, `2026-12-23-legal-version-payu.sql`, `2026-12-23-payu-backup-read.sql`.
   Each has a `.down.sql` that undoes it.
4. Functions: `payu-checkout`, `payu-worker`, `payu-admin`, `payu-return` (`--no-verify-jwt`), `mobile-auth`,
   `owner-create-staff`, `warden-register-student`, `sa-create-owner`.
5. Website: deploy it, open the legal pages and the pricing page, and point the `hostelpro-keepwarm` job at the
   new address.
6. PayU's key and salt, the webhook and one real payment: "Switching it on", above.
7. Hand out the APK and upload the AAB. In PayU, add the new address and start the website check again.
8. Last: `2026-12-23-retire-old-gateways.sql` (it stops if an old table holds money the rent book does not know), then
   delete the old functions and their secrets in Supabase and Vercel. This cannot be undone.

Version 1.10.0 adds free rent to the owner's UPI ID. Order: `2026-12-24-direct-rent.sql` and
`2026-12-24-legal-version-direct-rent.sql`, then `2026-12-24-free-rent-first.sql`, then the website, then the app.
When an owner has free UPI on, tenants see it even if a PayU route is set. PayU is used when free UPI is off.

## Day to day (Super Admin, Payments)

- **Needs a look**: money that arrived for a month already paid, an amount that does not match, a split or
  refund that failed, a dispute. Each one says what to do.
- **To send** (only for the route through Apnivaas): the rent each owner is still owed. Send it from your
  bank, then save the bank reference. Saving never moves money. The owner confirms it in their app.
- **Refund** returns the payment to the account it came from and lowers the rent book. Refunding a plan
  ends it, and a plan bought after it starts that much earlier. A part refund made in PayU's dashboard is
  picked up on the next check. If what is left then fits the month, it is posted by itself.
- **Dispute**: rent in a dispute is not offered for sending. When the bank has decided, choose **Dispute won**,
  and the payment stays, or **Dispute lost**, and the month or plan counts as unpaid again.
- **A new PayU key**: payments that were opened with the old key move to "Needs a look", because PayU can no
  longer be asked about them. Look each one up in the old account, then close it.

## How it is built

| Part | Where |
|---|---|
| Tables, rules and permissions | `db/migrations/2026-12-23-payu-payments.sql` |
| Start or check a payment | `supabase/functions/payu-checkout` |
| Where PayU sends the payer back, and its webhooks | `supabase/functions/payu-return` (public) |
| The five-minute job | `supabase/functions/payu-worker`, called by `app.payu_tick()` |
| Refunds, checks and setup | `supabase/functions/payu-admin` |
| App | `apnivaas_app/lib/features/payments/payu_checkout.dart`, `lib/features/super_admin/sa_rent_payments_screen.dart` |
| Website | `components/payments/pay-with-payu.tsx`, `app/student/pay`, `app/owner/plan` |
| Straight to the owner's UPI ID | `db/migrations/2026-12-24-direct-rent.sql`, `apnivaas_app/lib/features/payments/direct_pay.dart`, `components/payments/direct-pay.tsx`, `components/payments/direct-rent-list.tsx`, `lib/qr.ts` |

The key and salt exist only as Supabase secrets. The app and the website get a signed form and never the salt.

Tests: `deno test --allow-env supabase/functions/_shared/payu_test.ts`;
`bash scripts/run-sql-test.sh db/migrations/2026-12-23-payu-payments.sql db/migrations/2026-12-23-payu-payments.test.sql`
(always rolled back); `flutter test test/payu_payments_test.dart`.

## Not proven yet

A payment and a refund were made in PayU's test system on 23 December 2026. A live payment, a split to an
owner's account and a settlement have not been made with this code.

## PayU's pages

[Checkout](https://docs.payu.in/docs/payu-hosted-checkout-build-integration) ·
[Verify a payment](https://docs.payu.in/reference/verify_payment_api) ·
[Webhooks](https://docs.payu.in/docs/webhook-events-and-sample-payloads) ·
[Refunds](https://docs.payu.in/reference/refund_transaction_api) ·
[Split payments](https://docs.payu.in/reference/split-during-transaction-using-_payment) ·
[Terms](https://payu.in/tnc-new/)
