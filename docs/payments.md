# Payments: Cashfree

Cashfree is the only way to pay online. Tenants pay rent with it in the Android app or on the website, and
owners pay for a plan on the website. Rent paid in cash is recorded at the desk, as before.

## What counts as paid

Our server asks Cashfree's server about every payment. When Cashfree says the money was received, the month
is posted to the rent book at once. A page that says "success", a webhook, a screenshot or anything sent by
the phone never marks a month as paid; each one only makes the server ask again. A job also asks every
five minutes, so a payment is found even when the tenant closes the app.

Each payment is one Cashfree order. Cashfree takes money for an order only once, so a tenant can try again on
the same order without paying twice.

## Where the rent goes

A Super Admin sets one route for each property (app: Payments, Routes). Without a route the property cannot
take rent online, and its tenants see "Pay at the desk".

| Route | What happens | Needs |
|---|---|---|
| Owner's Cashfree account | Cashfree Easy Split pays the full rent into the owner's own bank account | Easy Split active, and the owner's vendor ID |
| My own property | The rent goes to the holder of the Cashfree account | Nothing more |

Cashfree's fee, and what it charges for paying a vendor, is on the holder of the Cashfree account, never on
the tenant or the owner. Rent offers UPI only. A plan can be paid with every method Cashfree has switched on.

## Switching it on

1. **Keys.** In Cashfree's dashboard, open Payment Gateway, Developers, API Keys, and create the live keys. In your own
   terminal, in the project folder, run
   `powershell -ExecutionPolicy Bypass -File scripts/set-cashfree-keys.ps1`. It asks for the App ID and the Secret
   Key, checks them with Cashfree, saves them in Supabase and shows neither. It ends with the webhook
   address on your clipboard.
2. **Webhook.** In Cashfree: Payment Gateway, Developers, Webhooks, **Add Webhook Endpoint**. Paste
   `https://nimxvgzscbanhtvgnjll.supabase.co/functions/v1/pay-webhook`, choose version `2025-01-01`, press Test, and choose these events:
   Success Payment, Failed Payment, User Dropped Payment, Refund, Dispute Created, Dispute Updated and
   Dispute Closed. The function has to be live first.
3. **Whitelisting.** In Cashfree: Payment Gateway, Developers, Whitelisting. The Android app `com.nivorasr.app` is
   approved. Add the website too: **Add New**, **Website URL**, `https://apnivaas.vercel.app`. Without it, plans and rent
   cannot be paid on the website. Cashfree looks for the contact, terms and refund pages and for prices in
   rupees; they are at `/contact`, `/legal/terms`, `/legal/refunds` and `/pricing`.
4. **Check.** In the app, sign in as Super Admin with the two-step code and open Payments. It says whether
   Cashfree accepts the keys.
5. **One real payment.** Set "My own property" for a property you own, sign in as its tenant and pay a small real
   rent. Check that the month turns to paid, that the money reaches your bank, and that a refund comes back.
6. **Easy Split, for other owners.** Ask your Cashfree account manager or support to activate Easy Split on the
   live account. It is not active yet. Until then only "My own property" works.
7. **Each owner.** In Cashfree: Payment Gateway, Easy Split - Vendor, **Add Vendor**. Give a vendor ID (letters, numbers,
   `_` and `-`, up to 50), the owner's phone, email, business type and settlement cycle, their bank account
   or UPI ID, and the KYC documents. When Cashfree shows the vendor as active, put that vendor ID in the
   app: Payments, Routes, the property, "Owner's Cashfree account".

**A trial with test money.** Set the test keys, `CASHFREE_ENVIRONMENT=sandbox` and `CASHFREE_TEST_USERS` with the user IDs that
may try it, separated by commas. Nobody else can pay while it is on. Afterwards remove both and save the live
keys again. The key script accepts live keys only.

## Putting version 1.11.0 live

In this order. From step 2 until step 4 nobody can pay online; cash at the desk keeps working.

1. Make a backup.
2. Database: `2026-12-25-cashfree-payments.sql` (it stops if an old payment table holds a row), then
   `2026-12-25-legal-version-cashfree.sql`. Each has a `.down.sql`.
3. Functions: `pay-checkout`, `pay-worker`, `pay-admin`, and `pay-webhook` with `--no-verify-jwt`. Then delete the
   functions of the earlier provider and their secrets in Supabase.
4. Website: merge to `main`. Check that `/legal/privacy` shows 25 December 2026.
5. "Switching it on", steps 1 to 5.
6. Hand out the APK, then upload the AAB ([`play-store-release-guide.md`](./play-store-release-guide.md)). Older apps say "Pay at the desk" until they are
   updated.
7. Last: `2026-12-26-retire-old-payments.sql`. It deletes what is left of the earlier ways to pay and stops if an old table
   holds money the rent book does not know. **This cannot be undone.**

## Day to day (Super Admin, Payments)

- **Needs a look**: money that arrived for a month already paid, an amount that does not match, a split or
  refund that failed, a dispute. Each one says what to do.
- **Refund** returns the whole payment, or what is left of it, to the account it came from and lowers the rent
  book. Refunding a plan ends it, and a plan bought after it starts that much earlier. A refund made in
  Cashfree's dashboard is recorded when Cashfree's message arrives. If it does not, open the payment and press
  **Check with Cashfree**.
- **Refund of rent that went to an owner**: Cashfree takes it from that owner's vendor balance by default, so tell the
  owner first.
- **Dispute**: when the bank has decided, choose **Dispute won**, and the payment stays, or **Dispute lost**, and the
  month or plan counts as unpaid again.
- **A split that failed**: check the vendor in Cashfree, then try the split again.
- **A new owner of a property**: set the route again with the new owner's vendor ID.

## How it is built

| Part | Where |
|---|---|
| Tables, rules and permissions | `db/migrations/2026-12-25-cashfree-payments.sql` |
| Talking to Cashfree, and the rules of a payment | `supabase/functions/_shared/cashfree.ts`, `_shared/payments.ts` |
| Start or check a payment | `supabase/functions/pay-checkout` |
| Cashfree's signed messages | `supabase/functions/pay-webhook` (public) |
| The five-minute job | `supabase/functions/pay-worker`, called by `app.online_tick()` |
| Refunds, checks and setup | `supabase/functions/pay-admin` |
| App | `apnivaas_app/lib/features/payments/cashfree_checkout.dart`, `lib/features/super_admin/sa_rent_payments_screen.dart` |
| Website | `components/payments/pay-online.tsx`, `lib/actions/pay-online.ts`, `app/student/pay`, `app/owner/plan` |

The keys exist only as Supabase secrets. The app and the website get a payment session and never a key.
The website loads Cashfree's script from Cashfree's own address when the payer presses Pay
(`lib/security-headers.ts` allows only that). Cashfree publishes no list for a Content-Security-Policy: the
rules were read from the script itself on 24 December 2026.

Tests: `deno test --allow-env supabase/functions/_shared/payments_test.ts`;
`bash scripts/run-sql-test.sh db/migrations/2026-12-25-cashfree-payments.sql db/migrations/2026-12-25-cashfree-payments.test.sql`

No live payment, refund or split has been made with this code yet.

## Cashfree's pages

[Create an order](https://www.cashfree.com/docs/api-reference/payments/latest/orders/create-order) ·
[Website checkout](https://www.cashfree.com/docs/payments/online/web/redirect) ·
[Flutter library](https://www.cashfree.com/docs/payments/online/mobile/flutter) ·
[Webhooks](https://www.cashfree.com/docs/payments/online/webhooks/configure) ·
[Whitelisting](https://www.cashfree.com/docs/payments/online/go-live/whitelist) ·
[Easy Split](https://www.cashfree.com/docs/payments/split/overview) ·
[Add a vendor](https://www.cashfree.com/docs/payments/split/vendor/add)
