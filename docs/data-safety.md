# Data safety — the answer sheet

**Copy this into Play Console → App content → Data safety.** One section per question Console asks,
with the code that justifies each answer.

Every answer here was read out of the source, not assumed. The files that decide it:
`db/schema.sql`, `db/migrations/2026-12-25-cashfree-payments.sql`,
`db/migrations/2026-09-12-notifications-and-rent-due.sql`, `lib/storage.ts`,
`supabase/functions/_shared/cashfree.ts`, `supabase/functions/push-send/index.ts`,
`apnivaas_app/lib/features/payments/cashfree_checkout.dart`,
`apnivaas_app/lib/core/notify/push_service.dart`,
`apnivaas_app/android/app/src/main/AndroidManifest.xml` and `package.json`.

Companions: [`play-submission-pack.md`](./play-submission-pack.md) (the rest of the submission),
[`data-retention-and-privacy.md`](./data-retention-and-privacy.md) (the full inventory and the
retention periods), [`payments.md`](./payments.md) (how the money path works). Where the pack's
own Data safety table, its payment notes or its settlement section disagree with this sheet, this
sheet is the one to copy into Console. Treat the disagreement as a defect in the pack.

> **This form is a legal declaration.** An answer that is wrong in either direction is a policy
> violation: understating collection is a misrepresentation, and overstating it invites a review
> question you cannot answer from the schema. Read §1 before ticking anything.

**Last derived from the code:** 25 December 2026, when Cashfree became the only payment provider (§3.11). Derive it again whenever the schema, `lib/storage.ts`, the push path, the payment page or the
production dependency list changes.

---

## 1. The four definitions that decide every row

**"Collected"** = transmitted off the user's device. Everything in this app lives on a server, so
anything a user types or uploads is collected. There is no on-device-only data to exclude.

**"Shared"** = transferred to a **third party** who uses it for their own purposes. Play explicitly
**excludes transfers to a service provider** processing on your behalf, on your instructions.
Supabase, Vercel, **Cashfree and Google** are service providers — Google because Firebase Cloud
Messaging receives the device token and the notification text in order to deliver a notification
Apnivaas asked it to deliver. The answer to "Is this data shared?" is **No** on every row — see §4
for Cashfree, which is the one a reviewer may probe, and §3.5 for Google's.

**"Processed ephemerally"** = held in memory for the request and never written down. **Nothing here
is ephemeral** — this is a record-keeping product; persistence is the point. Answer **No**
everywhere, including for `audit_log.ip`. Nulling IP at 90 days is retention, not ephemerality.

**"Collected by your app"** includes data that libraries and SDKs inside the app transmit off the
device, "irrespective of whether data is transmitted to you or a third-party server" (Play Console
Help, *Provide information for Google Play's Data safety section*,
support.google.com/googleplay/android-developer/answer/10787469). The recipient does not matter;
what matters is that the app sent it. That is why §3.2 and §3.4 look at Cashfree's library instead of stopping at
"it is not our form": the app opens that page inside its own screen.

---

## 2. The data-type table

Purposes use Play's own vocabulary. **Analytics, Advertising or marketing, Personalization and
Developer communications are never selected** — `package.json` has **34** production dependencies
and contains no analytics, telemetry, error-reporting, session-replay or ad SDK, and the Android
manifest removes the advertising-ID permission explicitly. That removal was checked on the versionCode 4
build artifacts by a check that also requires `INTERNET` as a positive control
(`docs/play-technical-compliance.md` §2). Those artifacts were built for the abandoned
`com.srnivora.app` listing. The upload is now versionCode 6 of `com.nivorasr.app`, and the check has
to be run on it.

Cashfree brings a library: `flutter_cashfree_pg_sdk` and, under it, `com.cashfree.pg:api` with its `core`,
`ui`, `network` and `analytics` parts. What a payer enters is declared below under **User payment info**, and
what the library reports by itself is in §3.4.

| Play data type | Collected | Shared | Ephemeral | Required / optional | Purpose | Where it lives in the code |
|---|---|---|---|---|---|---|
| **Personal info › Name** | **Yes** | No | No | **Required** | App functionality, Account management | `students.full_name` (NOT NULL), `users.full_name` (NOT NULL), `students.guardian_name`, `visitors.visitor_name` (NOT NULL). Also sent to Cashfree with an online payment — §3.3. Also received from Google at Continue with Google — §3.6. From 1.3.0: `users.emergency_contact_name`, `demo_requests.name`, and the name Facebook or Truecaller shares at sign-up — §3.7 |
| **Personal info › Email address** | **Yes** | No | No | Optional | App functionality, Account management | `users.email`, `students.email` (both nullable). Staff sign in by email; **students sign in by phone**, mapped to a synthetic email in Supabase Auth. Also sent to Cashfree with an online payment — §3.3. Also received from Google at Continue with Google — §3.6 |
| **Personal info › Phone number** | **Yes** | No | No | **Required** | App functionality, Account management | `students.phone` (NOT NULL — it is the student's login identifier), `students.guardian_phone`, `users.phone`, `visitors.visitor_phone`. Also sent to Cashfree with an online payment — §3.3. From 1.3.0: `users.emergency_contact_phone`, `demo_requests.phone`, and the verified phone Truecaller shares — §3.7 |
| **Personal info › Address** | **Yes** | No | No | Optional | App functionality | `students.permanent_address` (nullable), `hostels.address`, and from 1.3.0 `hostels.locality` / `city` / `pincode` (the PG's, typed by a self-signed-up owner) |
| **Personal info › User IDs** | **Yes** | No | No | **Required** | App functionality, Account management, Fraud prevention & security | Supabase Auth `uid`, `users.id`, `students.id`, `hostel_id`, role. Plus the payment references of Cashfree and the bank (`online_payments.cf_payment_id`, `bank_ref`) — §3.1. Plus the Google account ID (`auth.identities.provider_id`) for anyone who uses Continue with Google — §3.6. From 1.3.0: `external_identities.subject` (Facebook or Truecaller ID) — §3.7 |
| **Personal info › Other info** | **Yes** | No | No | Optional | App functionality, Fraud prevention, security and compliance | `students.id_proof_type` — the *kind* of government ID a resident holds. See §6. From 1.3.0: `users.gender`, `users.date_of_birth` (Play lists both under Other info) and `user_documents.kind` — §3.7 |
| Personal info › Race and ethnicity | No | — | — | — | — | No such column exists |
| Personal info › Political or religious beliefs | No | — | — | — | — | No such column exists |
| Personal info › Sexual orientation | No | — | — | — | — | No such column exists |
| **Financial info › Purchase history** | **Yes** | No | No | **Required** | App functionality, **Fraud prevention, security and compliance** | `fee_payments` (`amount_due`, `amount_paid`, `status`, `paid_on`, `mode`, `notes`), `students.monthly_fee`, and **all of `public.online_payments`** (rent and an owner’s plan: amount, method, references, status, refunds) — see §3.1. Fraud prevention is a genuine second purpose here: every payment is checked with Cashfree’s server, and one payment can be posted only once |
| **Financial info › User payment info** | **Yes** | No | No | Optional | App functionality, **Fraud prevention, security and compliance** | On Cashfree's own page, which its library shows inside the app, the payer picks a payment app or enters a UPI ID. None of it reaches Apnivaas's servers. Optional, because rent can always be paid in cash. See §3.2 |
| Financial info › Credit score | No | — | — | — | — | No such column exists |
| Financial info › Other financial info | No | — | — | — | — | Play defines this as salary, debts and similar. An outstanding rent balance is a transaction record and is disclosed under Purchase history |
| **Photos and videos › Photos** | **Yes** | No | No | Optional | App functionality | `students.photo_url`, `students.id_proof_url` — in the Android app a warden adds a new resident's photo and ID proof at registration, from the camera or the photo picker (`apnivaas_app/lib/features/warden/actions/register_student_sheet.dart:116-117`, `:324-339`). `fee_payments`/`expenses` receipts. `complaints.photo_url` is not written by the Android app: the resident app has no complaint photo field (`apnivaas_app/lib/features/student/raise_complaint_sheet.dart:28-30`). Buckets `student-docs`, `complaint-photos`, `receipts` — all **private**. From 1.3.0: profile photos in the private `avatars` bucket (every role, `users.avatar_path`) and identity documents in the private `identity-documents` bucket (`user_documents`), uploaded by the person themselves — §3.7 |
| Photos and videos › Videos | No | — | — | — | — | `lib/storage.ts` `ALLOWED` permits only `image/jpeg`, `image/png`, `image/webp`, `application/pdf`. No video type is accepted |
| **Files and docs** | **Yes** | No | No | Optional | App functionality, Fraud prevention, security and compliance | Same buckets: `application/pdf` is accepted for `student-docs` and `receipts`, so an ID proof or a receipt uploaded as a PDF is a document, not a photo. See §6. From 1.3.0 also `identity-documents` (accepts PDF) — §3.7. (The 1.3.0 app can only pick images there; the bucket and the policy allow PDF.) |
| **App activity › App interactions** | **Yes** | No | No | **Required** | App functionality; fraud prevention, security and compliance | `audit_log` (`action`, `target_type`, `target_id`, `actor_user_id`, `at`) and `security_alerts`. While somebody pays, Cashfree's library also reports the steps of the payment screen — §3.4 |
| **App activity › Other user-generated content** | **Yes** | No | No | Optional | App functionality | `complaints.title`/`description`/`resolution_note`, `complaint_events.note`, `leaves.decision_note` (a warden's approve or reject note, written from the Android warden app — `apnivaas_app/lib/features/warden/data/warden_repository.dart:484-491`), `announcements.body`, `tasks.description`, `fee_payments.notes`, `expenses.note`, `visitors.relation`. `leaves.reason` is not typed in the Android app, which has no resident leave feature; its only `leaves` access is the warden's list and decision (`warden_repository.dart:452-499`) |
| App activity › In-app search history | No | — | — | — | — | Not recorded |
| **App activity › Installed apps** | **Yes** | No | No | Optional | App functionality | Cashfree's library looks at which payment apps are on the phone, to show them. Apnivaas neither stores nor sends that list. Whether the library's own reports to Cashfree ever name those apps could not be ruled out from its code, so answer Yes. Only payment apps are visible to it: there is no `QUERY_ALL_PACKAGES` — §3.4 |
| **Device or other IDs** | **Yes** | No | No | **Required** | App functionality; fraud prevention, security and compliance | `audit_log.ip`, `audit_log.user_agent`, `security_alerts.ip`, plus Vercel access logs. **`public.push_devices.token` — the FCM registration token — since 2026-09-12; §3.5.** While a payment is open, Cashfree's library and page see the kind of device and the connection — §3.4 |
| **Location › Approximate location** | **Yes** (from 1.3.0) | No | **Yes** for the tenant's search; No for the owner's PG pin | Optional | App functionality | `ACCESS_COARSE_LOCATION` stays declared because Android 12+ lets the person grant approximate only. Same two uses as the precise row below. IP is **never** used for geolocation — §3.7, §3.8 |
| **Location › Precise location** | **Yes** (from legal version 2026-10-26) | No | **Yes** for the tenant's search; No for the owner's PG pin | Optional | App functionality | `ACCESS_FINE_LOCATION`, one foreground fix at `LocationAccuracy.high` (`apnivaas_app/lib/data/device/signup_device.dart`), no stream, no background location. A tenant's "PGs near you" sends it to `st_nearby_hostels`, which measures distances and stores nothing (ephemeral). The owner's PG pin is saved as `hostels.latitude` / `longitude` (`ow_update_pg_profile`) and never shown to others (they see a distance) — §3.8 |
| Messages (email / SMS / in-app) | **No** | — | — | — | — | Work-item text, declared under Other user-generated content. Reasoning in the submission pack §2.6 |
| Health and fitness | **No** | — | — | — | — | No health feature and no health column. Reasoning in the submission pack §2.7 |
| **App info and performance › Crash logs** | **Yes** | No | No | Optional | App functionality | Apnivaas has no crash reporter. Cashfree's library sends Cashfree the errors of its own code (`cf_analytics.crash`, sent to `payments.cashfree.com/…/exceptions/…`) — §3.4. Android Vitals is collected by Google Play itself and does not need declaring |
| **App info and performance › Diagnostics** | **Yes** | No | No | Optional | App functionality | Cashfree's library sends the phone's model, maker, Android version, screen size, language, network type and whether the phone is rooted, with the steps of the payment — §3.4 |
| Audio files | No | — | — | — | — | No audio MIME type accepted |
| Calendar | No | — | — | — | — | No calendar access |
| Contacts | No | — | — | — | — | No `READ_CONTACTS`; guardian and visitor phone numbers are typed in by staff, not read from the device address book |
| Web browsing history | No | — | — | — | — | Not recorded |

---

## 3. Payments — the section to get exactly right

Rent and plans are paid with Cashfree ([`payments.md`](./payments.md)). In the app, Cashfree's library opens
Cashfree's own page, where the tenant picks a payment app. On the website, the browser goes to Cashfree's page and
comes back. Plans are paid on the website only.

### 3.1 What `public.online_payments` stores

One row for each payment: a link to who paid, the property, the month or the plan, the amount, Cashfree's
payment number and session, the bank's reference, the method, when it was opened, paid and posted, the state
of the split to the owner, and any refund or dispute with the reason typed for it.

**Never stored:** a card number, an expiry date, a CVV, a UPI PIN, the payer's UPI ID or bank account, or a
netbanking login. The server reads only the fields above from Cashfree's answer and drops the rest.

### 3.2 "User payment info" — answer Yes, and know why

Play asks about what leaves the phone from inside the app, whoever receives it. The payer picks a payment app or
enters a UPI ID, and Cashfree's library does that inside the app. So the answer is **collected: Yes; shared: No;
optional**. That Apnivaas never sees those details is true, and is what the privacy policy says, but it is
not what this row asks.

### 3.3 What Apnivaas sends to Cashfree

The payer's name, email address and mobile number, the amount, our order number and an internal customer
number that is not a phone or an email address. A payer without an email address on record types one first.
Nothing is sent until the payer presses Pay.

### 3.4 What Cashfree's library does in the app

Read on 24 December 2026 from the published files of `com.cashfree.pg` (`api` 2.6.1, `analytics` 1.0.19). It has
an analytics part and an error reporter of its own. They send Cashfree (`receiver.cashfree.com`,
`payments.cashfree.com`): the payment session, the steps of the payment, errors of the library's own code, and
the phone's model, maker, Android version, screen size, language, network type and whether it is rooted. No
advertising ID and no location was found. It also reads which payment apps are on the phone.

That is why **Crash logs**, **Diagnostics** and **Installed apps** are Yes, although nothing of it reaches Apnivaas.
Cashfree publishes no list of its own for this form. Ask its support for one, and compare it before you submit.

### 3.5 Notifications — the FCM registration token

Apnivaas sends push notifications: rent is due, the owner posted a notice, a payment arrived, a task
was assigned. That needs two things Play asks about.

**The token is a device identifier, and it is declared.** Firebase Cloud Messaging issues each
install a registration token; `public.push_devices` stores it against the signed-in user's id so
the server knows which phone to ring. It is collected, not shared, and its purpose is **App
functionality** — it serves no other purpose, and the only party it reaches is the one that issued
it. **Where it goes:** Google mints it on the device, `push_devices` holds it, and
`supabase/functions/push-send/index.ts` POSTs it straight back to Google at
`https://fcm.googleapis.com/v1/projects/<id>/messages:send`, carrying the `title` and `body` of the
notification being delivered. That Edge Function is the only thing in the codebase that reads
`push_devices.token`, so Google is the only recipient — a **service provider** on §4's test, the
same as Supabase and Cashfree, which is why `/legal/privacy` names it as a sub-processor for
notifications rather than putting this row in the Shared column. Note the second consequence:
notification text leaves the platform with the token and lands in the device tray, where it is
readable on a lock screen. Google's own disclosure guidance for FCM says the same
(firebase.google.com/docs/android/play-data-disclosure). That is why the **Device or other IDs**
row in §2 now carries App functionality alongside the security purpose.

**Deleting the account deletes the token.** `push_devices.user_id` is
`references public.users(id) on delete cascade`, and signing out unregisters the row explicitly.
A phone that has not checked in for 90 days is pruned by `app.send_rent_reminders()`.

**POST_NOTIFICATIONS is a runtime permission, not a data type.** Play's Data safety form has no box
for it. The manifest declares it (`apnivaas_app/android/app/src/main/AndroidManifest.xml:50`), and the
ask is the system dialog itself: there is no in-app rationale screen before it
(`AndroidManifest.xml:25-26`; `Permission.notification.request()` in `_askPermission`,
`apnivaas_app/lib/core/notify/push_service.dart:183-193`). The dialog appears only once the signed-in
person has agreed to the Terms of Use and Privacy Policy at the consent gate, not at sign-in. Push
starts from `initState` for someone who agreed on an earlier launch and from `_accept` for someone
agreeing now (`apnivaas_app/lib/features/legal/consent_gate.dart:93-95`, `:150-166`), and
`apnivaas_app/lib/main.dart:227-236` only stops it on sign-out. A refusal does not stop registration:
`start()` registers the token straight after asking (`push_service.dart:116-118`, `:180-182`), so the
token declaration above applies whatever the person answers. Delivery to a real phone has not yet
been proven; the declaration does not depend on it, because the token is registered and stored
whether or not a notification ever arrives. The permission is not tied to any of the answers above.

**Still no advertising id.** Firebase Cloud Messaging does not pull in
`play-services-ads-identifier` — Analytics does, and Analytics is deliberately not installed. The
manifest removes `com.google.android.gms.permission.AD_ID` explicitly with `tools:node="remove"`,
so a future dependency cannot merge one in silently, and the Advertising ID declaration in Console
is therefore **No**. Verify that on the BUILT artifact rather than on the source, with
`apnivaas_app/scripts/verify-adid.sh`. A missing AD_ID line proves nothing unless the same read also
finds a permission that is certainly there, so the script refuses to report clean unless it also
sees `android.permission.INTERNET` (`verify-adid.sh:27-29`, `:74-87`); its earlier version passed on
APK manifests it could not read (`verify-adid.sh:18-25`). On 2026-09-13 it reported all three
versionCode 4 artifacts clean, with `INTERNET` found. Run it again on any rebuild, the versionCode 6
upload included. A result from one build does not carry over to the next.

### 3.6 Google sign-in ("Continue with Google", from legal version 2026-10-17)

Owners and residents whose login is a Google account's address may sign in with Google
(`docs/google-sign-in.md`). Google then sends, and Supabase Auth keeps in `auth.identities.identity_data`:
the Google account ID (`sub`), name, email address, whether Google verified it, and a profile photo
**link** (a URL; the app never downloads or stores the image). Nothing is posted to the Google account
and no other Google data is requested (scopes: openid, email, profile).

- **Already declared, new source:** Personal info › Name, Email address and User IDs, all for Account
  management. No new data type is ticked.
- **Account creation methods** (App content → Data safety → Account creation): add **Google sign-in /
  OAuth** next to username and password once a build with the button ships.
- **Permissions unchanged:** google_sign_in's dependency `androidx.biometric` declares USE_BIOMETRIC and
  USE_FINGERPRINT; both are removed in `AndroidManifest.xml` (`tools:node="remove"`), so the merged
  manifest still has exactly the ten permissions the privacy policy lists. Checked in a release build on
  2026-10-17. (From 1.3.0 the count is eleven: `ACCESS_COARSE_LOCATION` — §3.7.)
- **Deletion:** the identity rows go with the account (`auth.identities` cascades from `auth.users`).

### 3.7 Self sign-up, photos, documents, location, plans (from legal version 2026-10-25, app 1.3.0)

Built per `docs/self-signup-onboarding-spec.md`; migration `db/migrations/2026-10-25-self-signup-onboarding.sql`.
Privacy policy and terms describe all of it from version 2026-10-25.

- **Account creation methods** (App content → Data safety → Account creation): owners and tenants can now
  create an account in the app. Tick **Google sign-in / OAuth**. Add Facebook and Truecaller only when a
  build actually shows those buttons (they appear only when their dart-defines are set and the SDKs exist).
  The **account deletion URL** stays `/legal/account-deletion`.
- **New data, all already-existing Play types** (rows in §2 carry the column names): gender, date of birth
  and an emergency contact (tenant's details form, `me_update_profile`); profile photo (`avatars`, ≤ 1 MB
  JPEG, every role); identity documents (`identity-documents`, ≤ 5 MB, `user_documents.kind`); join
  requests (`hostel_join_requests`, message ≤ 300 chars — declare under Other user-generated content);
  demo requests (`demo_requests`: name, phone, PG name, city, bed band, slot); plan payments
  (`subscription_payments`); the PG's address and optional coordinates (`hostels`); Facebook / Truecaller
  IDs (`external_identities`, only once enabled).
- **Approximate location is the one new type.** Declare it Collected, Optional, App functionality. It is
  processed ephemerally for the tenant search and stored only as the PG's own position.
- **Who can read photos and documents** (`app.can_view_user_media`): self; the owner of the person's PG
  (or of any PG a staff member has access to); its wardens (photos of everyone, documents of residents);
  its managers (photos of staff and owners only); the owner and wardens of a PG with a **pending** join
  request from the person; Super Admin. Signed URLs live 60 s in the app.
- **Retention** (`app.apply_retention()` section 17): pending join requests lapse after 30 days; decided
  ones are deleted 180 days after the decision; demo requests 180 days after the slot; uploads that no
  row points at are erased after 1 day; photos and documents go with the account (erasure triggers);
  plan payments are kept like every other money record.
- **Shared:** still No for every row. Cashfree processes plan payments as a service provider (§4);
  Meta and Truecaller confirm identity at sign-in only when enabled, which Play treats as the user's own
  sign-in choice, not sharing.
- **Permissions:** the five of ours were INTERNET, ACCESS_NETWORK_STATE, CAMERA,
  POST_NOTIFICATIONS and ACCESS_COARSE_LOCATION; four come with FCM. Count them again
  in the merged manifest of the release build. `geolocator_android` also merges a
  `GeolocatorLocationService` with `foregroundServiceType="location"` (no permission); the app never
  starts it. Decide before the Play upload whether to remove it with `tools:node="remove"` so the build
  does not prompt a foreground-service declaration. (From legal version 2026-10-26 the count is
  thirteen — §3.8.)

### 3.8 Round 3 (from legal version 2026-10-26)

Built per `docs/round3-spec.md` (R1–R10) and `docs/round3-api.md`; migration
`db/migrations/2026-10-26-round3.sql`; legal row `db/migrations/2026-10-26-legal-version-round3.sql`.
Privacy policy and terms describe all of it from version 2026-10-26.

- **Account creation methods:** add **Username and password** (email + password, `mobile-auth`
  `signup_password`, `signup_source = 'self_email'`) for owners, tenants and staff. Staff sign-ups are
  applicants (`staff_applicant = true`, no access) until the owner accepts them (`staff_join_requests`).
- **Precise location is the one new type** (§2 row): Collected, Optional, App functionality; ephemeral
  for the tenant search, stored only as the PG's pin.
- **Biometric app lock (`local_auth`):** not a data type. The check runs in Android's BiometricPrompt on
  the phone; only an on/off preference file is kept on the device. Nothing biometric is collected.
- **New data, already-ticked types:** PG logo and up to six covers (`pg-media` bucket, private, JPEG,
  readable by any signed-in user only while the PG is listed and on an active or trial plan) — Photos;
  PG description, amenities, reviews (`pg_reviews`, rating + comment ≤ 300, shown with the reviewer's
  first name), staff-request and check-out-request messages and notes — Other user-generated content;
  UPI payment claims (`payment_claims`: amount, month, UTR, the owner's VPA, status) — Purchase history;
  the deleted-accounts list (`account_deletions`) — User IDs and Name, security purpose.
- **UPI rent:** paid in the tenant's own UPI app straight to the owner's VPA (Android intent, no
  browser). Apnivaas never receives the money and never sees the payer's UPI ID; a claim is marked paid
  only when the owner or a warden confirms it (`wd_record_payment`). **Shared:** still No.
- **Retention:** reviews stay after the tenant leaves and go with the account; payment claims are kept
  like every other money record. A Super Admin permanent delete (`sa_purge_account`) erases the login,
  profile PII, photos, documents, reviews and requests, and keeps fee payments, receipts, UPI claims,
  plan payments and the audit trail pointing at "Deleted user" (§7.1). Dues start at the tenant's
  check-in date (R2), which changes no Data safety answer.
- **Permissions:** the seven of ours are INTERNET, ACCESS_NETWORK_STATE, CAMERA,
  POST_NOTIFICATIONS, ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION and USE_BIOMETRIC (USE_FINGERPRINT and
  AD_ID stay removed); four come with FCM (WAKE_LOCK, VIBRATE, c2dm RECEIVE, the app's
  DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION).
  `test/legal_consent_test.dart` checks the count of ours against both policies; re-count the merged
  manifest of the release build before upload.

### 3.9 Round 5 (from legal version 2026-10-31, app 1.4.0)

Built per `docs/round5-api.md`; migration `db/migrations/2026-10-31-round5.sql`; legal row
`db/migrations/2026-10-31-legal-version-round5.sql`. Nothing on the Data safety form changes:

- **Facebook Login SDK (`flutter_facebook_auth`, facebook-login 18.x).** It is used for sign-in only.
  `AutoLogAppEventsEnabled` and `AdvertiserIDCollectionEnabled` are false in the manifest, and AD_ID
  stays removed (`tools:node="remove"`). The Facebook user ID, name and email were already declared
  under Personal info › User IDs / Name / Email for sign-in (§3.7). Sign-in goes through the Facebook
  app (`nativeOnly`), with no browser and no web view. The SDK adds no `<uses-permission>` of its own
  beyond INTERNET, which is already counted. Re-count the merged manifest of the release build: it
  must still be thirteen.
- **Staff Google and Facebook sign-in.** Same data, more roles. Nothing new is collected.
- **Language choice.** One file on the phone (`app_language`). It is never sent, so it is not collected.
- **Free beds on a PG's page.** Counts derived from rooms and beds the PG already stores. No personal data.
- **Sign-up no longer asks for city or pincode.** One less optional field. The answers do not change.

### 3.10 Round 6 (from legal version 2026-11-01, app 1.4.1)

Built per `docs/round6-api.md`; migration `db/migrations/2026-11-01-round6.sql`; legal row
`db/migrations/2026-11-01-legal-version-round6.sql`. Nothing on the Data safety form changes:

- **The PG's map pin on its page.** The owner's pin was already declared (Location › Precise location,
  owners only, §3.7–3.8). A listed PG's page now shows it to signed-in tenants. It describes a
  business's location chosen by its owner, not a user's whereabouts, and nothing new is collected.
- **Beds: available or not.** One yes/no derived from beds the PG already stores. No personal data.
- **Maps (flutter_map).** Tiles are fetched from Esri (satellite) and OpenStreetMap (street map), which
  see the IP address and the map area, as any web request does. Nothing is sent with the user's
  identity, so it is not "collected" or "shared" in Play's definitions (§1). Named in the privacy policy.
- **Truecaller SDK (`truecaller_sdk`, truecaller-sdk 3.x).** Sign-in only, `OPTION_VERIFY_ONLY_TC_USERS`.
  The verified phone number, name and Truecaller ID were already declared for sign-in (§3.7). The SDK
  merges ONE permission, `com.truecaller.permission.sdk.internal.read_account_state` (asks the
  Truecaller app whether the person is signed in to it; without it the OAuth flow reports itself
  unusable). The count is now FOURTEEN, and both copies of the privacy policy name it. No phone,
  call-log or SMS permission is merged.
- **Play in-app update check (`com.google.android.play:app-update`).** Asks Google Play whether a newer
  version exists. Sends nothing of ours; adds no permission.

### 3.11 Cashfree (from legal version 2026-12-25, app 1.11.0)

- **Purchase history** and **User payment info** stay Yes, with the evidence in §3.1 and §3.2.
- **Installed apps**, **Crash logs** and **Diagnostics** become Yes, and **App interactions** gains App functionality,
  because of Cashfree's library (§3.4). Apnivaas itself still has no analytics and no crash reporter.
- **Permissions: twelve.** Cashfree's library also asks for `NFC`, to read bank cards, which Apnivaas does not use.
  It must be removed in the manifest (`tools:node="remove"`), or the count is thirteen and both privacy
  policies are wrong. `scripts/release.sh` prints the build's list, and `test/legal_consent_test.dart` checks
  ours against both policies.

## 4. Cashfree: service provider, not third party

Cashfree takes a payment that Apnivaas opened, for an amount Apnivaas set, under ShaReshi Tech's merchant
agreement, and reports the result. Play leaves a transfer to a service provider that works on your behalf
out of "shared". Cashfree also keeps records the law asks of it. That is a duty, not a use of the data for
its own business, so the answer stays **No**.

### 4.1 Where the rent goes

From 1.12.0, until Cashfree Easy Split is active for a property, Cashfree pays its rent to ShaReshi Tech, which sends the
full rent on to the UPI ID the owner gave. With Easy Split, Cashfree pays the owner's own account. For a property of
the holder of the Cashfree account, the rent stays there. See [`payments.md`](./payments.md).

The owner's UPI ID and the name on it (`online_send_to`), and each transfer (`online_payouts`), are kept on our server.
So **User payment info** is also collected from owners by Apnivaas itself. The answers in the form stay the same:
collected, not shared, optional.

## 5. Payments and the Play Payments policy

**Rent is paid outside Google Play Billing** because it buys a real place to live or work for a month.
Play's billing rule is for digital goods used in the app; for physical goods and real-world services it asks
for another payment method. Paying rent unlocks nothing in the app. It changes one line in the rent book.

**An owner's plan is a digital service**, so the app does not sell it. The app shows the current plan and
nothing to pay with; plans are paid on the website. A "renew" button in the app that charged
through Cashfree would break the Payments policy on the day it shipped.

| Console question | Answer | Reason |
|---|---|---|
| **In-app purchases** | **No** | That label is about Google Play Billing products, and there are none |
| **Financial features** | Say what the app does: residents pay rent for a real place through Cashfree. No loans, credit, banking, insurance, investments or crypto | The rent goes to the property owner. Until Easy Split is active for a property, ShaReshi Tech receives it and sends all of it on. Say so if the form asks whether the app moves money for others |
| **Content rating › "Can users purchase digital goods?"** | **No** | Rent is a real-world service. If the questionnaire asks about real-world purchases separately, answer that one Yes |
## 6. Government ID — no box exists, declare it anyway

**Play's Data safety form has no "Government ID" data type.** That is a gap in the form, not
permission to stay quiet, and Apnivaas holds exactly this: `students.id_proof_type` plus a scan at
`students.id_proof_url` in the private `student-docs` bucket.
[`data-retention-and-privacy.md`](./data-retention-and-privacy.md) §4.4 calls it "the highest-value
data in the system".

Declare it in three places:

1. **Photos** — an ID scanned as JPEG/PNG/WEBP.
2. **Files and docs** — the same ID uploaded as a PDF. Both paths are open in `lib/storage.ts`, so
   both types must be ticked. Most people tick only Photos and miss this.
3. **Personal info › Other info** — `id_proof_type` is a structured personal attribute that is
   neither a photo nor a file.

Then say it in plain words in the privacy policy: *this app stores identity documents.*

---

## 7. Security practices section

| Question | Answer | Evidence |
|---|---|---|
| Is all user data encrypted in transit? | **Yes** | TLS to Vercel and to Supabase throughout; HSTS and a nonce-based CSP in `middleware.ts`; the manifest sets no `usesCleartextTraffic`. Cashfree's page, its library and its reports to us use HTTPS only |
| Do you provide a way for users to request that their data be deleted? | **Yes** | `/legal/account-deletion` is live (HTTP 200 signed out, verified), backed by the erasure runbook in [`data-retention-and-privacy.md`](./data-retention-and-privacy.md) §6.3. Inside the app, **Delete my account and data** files a deletion request: residents open it from the Profile tab (`apnivaas_app/lib/features/student/profile_screen.dart:160`), staff by tapping their picture at the top left (`apnivaas_app/lib/features/shell/staff_profile_sheet.dart:139`), and a second request inside 30 days returns the first instead of filing another (`apnivaas_app/lib/features/legal/account_deletion.dart:34-37`). See §7.1 for what deletion does to payment records |
| Has your app been independently reviewed against a global security standard? | **No** | `SECURITY.md` is a thorough internal review. It is not a third-party audit, and claiming otherwise in Console is a misrepresentation |
| Committed to follow the Play Families Policy? | **No** | Not a children's app — submission pack §4 |

### 7.1 What deletion does to payment records — the answer that has to hold

A payment record stays, because the money has to be traceable for tax, refunds and disputes. It holds no
name, email address or phone number, and its link to the person goes when that person's record is erased.
The rent book keeps the month as it was paid. Cashfree and the banks keep records of their own that Apnivaas
cannot delete, and the deletion page says so.
## 8. Checks before you submit

1. `https://apnivaas.vercel.app/legal/privacy` opens signed out, is dated 27 December 2026, names Cashfree and
   lists twelve permissions.
2. `test/legal_consent_test.dart` passes: the copy in the app has the same version and permissions.
3. `https://apnivaas.vercel.app/legal/account-deletion` opens signed out.
4. No older version is active on any track, or the form still covers it (§3.11).

## 9. Filling in the form

The rows to tick, in the order Console shows them, are in
[`play-store-release-guide.md`](./play-store-release-guide.md), section B, step 6.
