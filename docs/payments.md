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

One switch decides for everybody: **Collect rent for all properties** (app: Money, Payments). It starts switched off; see
"When to turn the switch on" before you use it. While it is on, every property without a setting of its own takes rent
through Apnivaas, new ones too. A property can have its own route (app: Properties, the property, Online rent), which wins
over the switch. While a property has no route, its tenants see "Pay at the desk".

| Route | What happens | Needs |
|---|---|---|
| Through Apnivaas | Cashfree pays the rent into the bank account of the holder of the Cashfree account, who sends the full rent to the owner's UPI ID | The owner's UPI ID, which the owner enters in the app |
| Owner's Cashfree account | Cashfree Easy Split pays the full rent into the owner's own bank account | Easy Split active, and the owner's vendor ID |
| My own property | The rent goes to the holder of the Cashfree account | Nothing more |
| Off | No online rent for this property, whatever the switch says | Nothing more |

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
4. **Check.** In the app, sign in as Super Admin with the two-step code and open Money, Payments. It says whether
   Cashfree accepts the keys.
5. **One real payment.** Set "My own property" for a property you own, sign in as its tenant, in the app installed from
   Google Play or on the website, and pay a small real rent. Check that the month turns to paid, that the money reaches your bank, and that a refund comes back.
6. **Easy Split, for other owners.** Ask your Cashfree account manager or support to activate Easy Split on the
   live account. It is not active yet. Until then rent for other owners goes "Through Apnivaas".
7. **Each owner.** In Cashfree: Payment Gateway, Easy Split - Vendor, **Add Vendor**. Give a vendor ID (letters, numbers,
   `_` and `-`, up to 50), the owner's phone, email, business type and settlement cycle, their bank account
   or UPI ID, and the KYC documents. When Cashfree shows the vendor as active, put that vendor ID in the
   app: Properties, the property, Online rent, "Owner's Cashfree account". See "Moving to Easy Split".

**A trial with test money.** Set the test keys, `CASHFREE_ENVIRONMENT=sandbox` and `CASHFREE_TEST_USERS` with the user IDs that
may try it, separated by commas. Nobody else can pay while it is on. Afterwards remove both and save the live
keys again. The key script accepts live keys only.

## Sending rent on to the owners (every working day)

The app records transfers. It never moves money: you send each one from your own bank or UPI app.

1. Open **Money, To send**. Each card is one owner and property. It shows what Cashfree has already paid into your bank and
   what is still with Cashfree. Send only what is in your bank. The app asks Cashfree about this for ten days. If money is in
   your bank and the app does not know it, open the payment and press **Check with Cashfree**, or tick it yourself.
2. A card without a UPI ID: the owner has not said where to send the rent. The owner sees the request on their home
   screen; call them if it stays open.
3. Make **one transfer for each property**, also when two properties have the same owner. Copy the UPI ID, send the amount,
   and check the name your bank shows against the name on the card. For a UPI ID that changed recently, or a large first
   transfer, call the owner first.
4. **Write each transfer down right after you sent it**, before you make the next one: leave the ticks on the payments you
   covered, press **I sent {amount}**, and enter the bank reference (UTR) and the date. Each reference counts once. If you
   wait, a payment can be refunded or disputed in between. The app then says so and does not take the entry: record the
   payments that are left, and settle the rest with the owner yourself.
5. The owner sees the transfer and presses **It is in my bank**. Until then you can undo a wrong entry under **Money,
   Sent**. Afterwards you cannot, and neither when one of its payments was refunded or disputed after you sent the money.

The terms promise the full rent within 2 working days after Cashfree has paid it out. Cashfree's fee is yours, so Cashfree
pays you less than you send. Keep that difference in the account.

A refunded or disputed payment is never listed. If rent is refunded after you sent it on, the tenant gets it back from
your Cashfree account, and you settle it with the owner yourself.

**Before you collect for others.** Taking rent for other owners and passing it on may count as payment aggregation,
which the Reserve Bank of India regulates. Ask Cashfree in writing whether your account may do this until Easy Split is
active, keep the answer, and ask your accountant how to book this money. The app cannot settle either question.

## Moving to Easy Split

1. When Cashfree has activated Easy Split, add the owner as a vendor (step 7 above).
2. Set "Owner's Cashfree account" with the vendor ID for that property. New payments go straight to the owner.
3. Payments made before the change stay under **To send** until you have sent them.
4. When every property has its own route, switch **Collect rent for all properties** off. A property that is added later
   then starts without online rent.

## Putting version 1.12.0 live

On top of 1.11.0, in this order:

1. Make a backup.
2. Database: `2026-12-27-collect-for-owners.sql`, then `2026-12-27-legal-version-collect.sql`. Each has a `.down.sql`.
   **Collect rent for all properties starts switched off**, so nothing changes for tenants yet: a property with its own
   route takes rent as before, every other one still says "Pay at the desk".
3. Functions: `pay-checkout`, `pay-worker`, `pay-admin`.
4. Website: merge to `main`. Check that `/legal/privacy` shows 27 December 2026.
5. App: upload the AAB to Google Play, **Internal testing**, install it from the join link and pay one small real rent
   ([`play-store-release-guide.md`](./play-store-release-guide.md)). Cashfree takes real payments only in an app that
   came from Google Play. In an app installed from an APK file it closes its page at once with
   `installer_package_not_approved`.
6. From step 2 on, the Super Admin uses app 1.12.0 only. **Do not use the Routes tab of app 1.11.0 any more.** Its "Off" now
   means "follow the switch", and it shows properties that take rent through Apnivaas as off.
7. Move the same release to Production, so that the owners get 1.12.0.

### When to turn the switch on

Turn on **Collect rent for all properties** (Money, Payments) only when all of this is true:

- Cashfree has agreed **in writing** that your account may take rent for other owners until Easy Split is active.
- Your own phone has 1.12.0.
- The owners have 1.12.0. Version 1.11.0 cannot ask where their rent should go and tells them that online rent is off.
- The website and the terms of 27 December 2026 are live.

Right after you turned it on, ask every owner to open the online rent screen in the app and fill in **Send my rent to**. The app
shows that card only once rent goes through Apnivaas.

To begin with one owner, leave the switch off and choose "Through Apnivaas" for that property alone (Properties, the
property, Online rent). The same conditions count for that owner.

### The way back

**Turn the switch off and keep the tables.** Set any property that has "Through Apnivaas" as its own route to "Off". From
then on nobody can start a new payment through Apnivaas. A payment page that is already open can still be paid. Rent that is
already here stays under **To send**: send it on and record it as usual. The functions of 1.11.0 also work with the new
tables, if one of them has to go back.

The file `2026-12-27-collect-for-owners.down.sql` is only for the time before the first use. It refuses as soon as one tenant
has opened the payment page of a property that goes through Apnivaas, even without paying. It also deletes the UPI IDs of the
owners. Read its first lines before you run it.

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

## Day to day (Super Admin, Money, Payments)

- **Needs you**: money that arrived for a month already paid, an amount that does not match, a split or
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
- **A new owner of a property**: a route set for the old owner no longer counts, so the property follows the switch. The
  new owner enters their own UPI ID. For Easy Split, set the route again with the new vendor ID.
- **Deleting an owner's account**: not possible while rent for that owner is still to be sent, or is held by a dispute or a
  refund. Send or settle it first. The nightly clean-up keeps such a login too and raises a security alert.

## How it is built

| Part | Where |
|---|---|
| Tables, rules and permissions | `db/migrations/2026-12-25-cashfree-payments.sql`, `2026-12-27-collect-for-owners.sql` |
| Talking to Cashfree, and the rules of a payment | `supabase/functions/_shared/cashfree.ts`, `_shared/payments.ts` |
| Start or check a payment | `supabase/functions/pay-checkout` |
| Cashfree's signed messages | `supabase/functions/pay-webhook` (public) |
| The five-minute job, which also asks what Cashfree has paid out | `supabase/functions/pay-worker`, called by `app.online_tick()` |
| Where an owner wants rent sent, and transfers on their way | `apnivaas_app/lib/features/owner/payments/online_rent_screen.dart` |
| Refunds, checks and setup | `supabase/functions/pay-admin` |
| App | `apnivaas_app/lib/features/payments/cashfree_checkout.dart`, `lib/features/student/pay_rent.dart`, `lib/features/super_admin/sa_money_screen.dart` |
| Website | `components/payments/pay-online.tsx`, `lib/actions/pay-online.ts`, `app/student/pay`, `app/owner/plan` |

The keys exist only as Supabase secrets. The app and the website get a payment session and never a key.
The website loads Cashfree's script from Cashfree's own address when the payer presses Pay
(`lib/security-headers.ts` allows only that). Cashfree publishes no list for a Content-Security-Policy: the
rules were read from the script itself on 24 December 2026.

Tests: `deno test --allow-env supabase/functions/_shared/payments_test.ts`;
`bash scripts/run-sql-test.sh db/migrations/2026-12-25-cashfree-payments.sql db/migrations/2026-12-25-cashfree-payments.test.sql`;
`bash scripts/run-sql-test.sh db/migrations/2026-12-27-collect-for-owners.before.test.sql db/migrations/2026-12-27-collect-for-owners.sql db/migrations/2026-12-27-collect-for-owners.test.sql`

No live payment, refund or split has been made with this code yet.

## Cashfree's pages

[Create an order](https://www.cashfree.com/docs/api-reference/payments/latest/orders/create-order) ·
[Website checkout](https://www.cashfree.com/docs/payments/online/web/redirect) ·
[Flutter library](https://www.cashfree.com/docs/payments/online/mobile/flutter) ·
[Webhooks](https://www.cashfree.com/docs/payments/online/webhooks/configure) ·
[Whitelisting](https://www.cashfree.com/docs/payments/online/go-live/whitelist) ·
[Easy Split](https://www.cashfree.com/docs/payments/split/overview) ·
[Add a vendor](https://www.cashfree.com/docs/payments/split/vendor/add)
