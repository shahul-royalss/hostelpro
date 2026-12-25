# Play Console submission pack — Apnivaas

Everything that has to be typed, pasted or ticked in Play Console, with the reasoning behind each
answer. **Every answer here was derived from the code**, not assumed: `db/schema.sql`,
`lib/storage.ts`, `package.json`, `app/`, and the verified
artifact report in [`play-technical-compliance.md`](./play-technical-compliance.md).

Where another document disagrees with this one, check which was derived more recently. For the Data
safety answers that is [`data-safety.md`](./data-safety.md) (§2). §10 records corrections to older
documents.

> **Revised 25 December 2026: Cashfree is the only payment provider** ([`payments.md`](./payments.md)). The Data
> safety answers now live only in [`data-safety.md`](./data-safety.md), and the steps for a release in
> [`play-store-release-guide.md`](./play-store-release-guide.md). The rest of this pack was written for
> version 1.0.0 and is dated where it matters.
>
> **Revised 2026-09-13: the legal text those answers need is live on the web.** The Data safety
> answers changed on 2026-09-13 (§2.4) rely on legal version 2026-09-13, which is recorded in
> production's `public.legal_versions`. Commit `4fd41ef` reached `origin/main` at 20:44 IST that
> day, and at 20:53 IST the live privacy and account-deletion pages both carried version
> 2026-09-13. The in-app copy reaches users with versionCode 6, so submit those answers together
> with versionCode 6. See §7.1 and §9 step 1.
>
> **Revised 2026-09-14: a new Play Console app, package `com.nivorasr.app`.** Until 2026-09-13 this
> pack was written for a Console app locked to `com.srnivora.app`. That listing is abandoned.
> Nothing was ever released from it, and the builds made for it (versionCodes 1–4, the last verified
> one being versionCode 4) will not be uploaded. The code now builds `com.nivorasr.app`
> (`apnivaas_app/android/app/build.gradle.kts:60`, `:109`) at `1.0.0+6` (`apnivaas_app/pubspec.yaml:19`),
> so the upload is versionCode 6, release name "1.0.0 (6)". versionCode 5 was built on 2026-09-14 and
> never uploaded to Play; versionCode 6, built two days later, superseded it. Every Console task is
> done again on the new app (§9). The answers themselves do not change.
>
> **Revised 2026-09-20: the submission is in Console and the closed test is running.** The new app
> for `com.nivorasr.app` was created on 2026-09-19; the store listing, the app category, every App
> content declaration and the Data safety form were submitted together as one batch of 13 changes,
> with countries and regions set to India only; and the closed testing release "1.0.0 (6)" passed
> review and is published to the closed track. 12 testers opted in on 2026-09-20, so the 14-day run
> ends about 2026-10-04, after which "Apply for production" unlocks. Production is Inactive. The
> demo tenant is complete: all four accounts exist, and the demo owner's second factor is enrolled
> (§6.1). §9 says which numbered steps are done and which are left. The answers themselves do not
> change.

> **Not legal advice.** The Data safety form is a legal declaration by the developer. Read §2 before
> ticking anything; a wrong answer there is a policy violation, not a typo.

**Contents:** [Store listing](#1-store-listing-copy) · [Data safety](#2-data-safety-form) ·
[Content rating](#3-content-rating-questionnaire) · [Target audience](#4-target-audience-and-content)
· [Declarations](#5-the-declarations) · [App access](#6-app-access--the-one-that-blocks-review-for-this-app)
· [URLs](#7-required-urls) · [Closed testing](#8-the-closed-testing-requirement) ·
[Checklist](#9-release-checklist)

**The Data safety answers are also published on their own**, in the shape Console asks for them, at
[`data-safety.md`](./data-safety.md). Use that one at the keyboard; §2 here is where the reasoning
lives.

---

## 1. Store listing copy

### 1.1 The listing to upload now

**Revised 2026-09-13.** The listing for `com.nivorasr.app` (until 2026-09-13, `com.srnivora.app`) does not use the copy or the images this
section used to carry. Those were written for the web-app wrapper (a TWA),
which has since been removed. They are kept in §1.2 as a record of what the older answers in this file were
reasoning about. Do not paste from §1.2.

| What | Where | Checked 2026-09-13 |
|---|---|---|
| App name | `Apnivaas`, typed when the new app is created in Console (§9 step 11; [`play-console-submission.md`](./play-console-submission.md)) | Same as `app_name` in `apnivaas_app/android/app/src/main/res/values/strings.xml` |
| Short description | `dist/store-listing/short-description.txt` | 77 / 80 characters |
| Full description | `dist/store-listing/full-description.txt` | 3,827 / 4,000 characters. Has a NOTIFICATIONS section, so do not paste it until a push notification has been seen arriving on a real phone |
| Full description without push | `dist/store-listing/full-description-without-push.txt` | 3,572 / 4,000 characters. The same text with the NOTIFICATIONS section removed. **Paste this one for now**: push delivery to a real phone has not been proven yet |

The same three text files are tracked in git under `docs/store-listing/`, and matched the
`dist/store-listing/` copies byte for byte on 2026-09-13. `dist/` itself is ignored by git, so the
images below exist only on the build machine, except the icon, `public/store/icon-512.png`, which is
tracked. Counts were taken with the command in §1.2.

#### Listing assets

| Asset | Spec | Status |
|---|---|---|
| App icon | 512×512 PNG, 32-bit | `public/store/icon-512.png` ✔ 512×512, RGBA |
| Feature graphic | 1024×500 PNG, no alpha | `dist/store-listing/apnivaas-feature-graphic.png` ✔ 1024×500, RGB (a copy is kept at `public/store/feature-graphic-1024x500.png`) |
| Phone screenshots | min 2, 320–3840 px per side, max 2:1 | `dist/store-listing/apnivaas-phone-{resident,warden,manager,owner}.png` — 4 at 1080×1920, RGB ✔ |
| 10-inch tablet screenshots | 1080–7680 px per side, 16:9 or 9:16 | `dist/store-listing/apnivaas-tablet10-{resident,warden,manager,owner}.png` — 4 at 1440×2560, RGB ✔ |

Dimensions and colour type were read from each file's PNG header on 2026-10-14. The script that once
checked the icon (`scripts/store-assets.mjs`) was removed that day, with the retired listing's
graphics ([`store-assets.md`](./store-assets.md)).

**Phone and 10-inch tablet screenshots both exist, so fill in both slots.** This section used to say
tablet screenshots were not present and that the listing should not claim tablet support. That was
true of the TWA's image set, not of this one.

**Check any listing edit against what the Android app actually does.** Residents have no leave
feature and cannot attach a photo to a complaint; wardens cannot edit the mess menu (only managers
can); and managers do not see notices. The retired copy in §1.2 claims some of these.

Also required in the listing form: an **app category** (Business, or Productivity — Business is the
better fit for a property-management tool), a **support email address**, and optionally a website
and phone number. The support email is public once the listing is live, so use a real, monitored
address, not a personal one.

## 2. Data safety form

Copy the answers from [`data-safety.md`](./data-safety.md). This pack had a second copy of the table, and two
copies of a legal declaration drift apart.
## 3. Content rating questionnaire

The rating is issued by IARC from a questionnaire; Google does not rate the app itself. Answer it
honestly — an inaccurate rating is grounds for removal.

**Category: "Utility, Productivity, Communication, or Other."** Not a game.

| Question | Answer | Reasoning |
|---|---|---|
| Violence — realistic, fantasy, or otherwise | No | None |
| Sexuality or nudity | No | None |
| Profanity or crude humour | No | None. Free-text fields could theoretically contain anything, but that is user conduct within one private tenant, not app content |
| Controlled substances — drugs, alcohol, tobacco | No | None |
| Gambling, real or simulated | No | None |
| Horror or fear themes | No | None |
| **Do users interact or exchange content or information?** | **Yes** | Complaints, resolution notes, notices and tasks flow between residents and staff, and wardens decide leave requests. Answer yes even though the content never leaves the tenant — the question is about capability, not reach |
| Can users share their current location with other users? | No | No location capability of any kind |
| Is unrestricted internet access provided (an open browser)? | No | The Android app is a Flutter build with no browser and no address bar. `apnivaas_app/pubspec.yaml` declares no WebView or `url_launcher` dependency, but `supabase_flutter` depends on `url_launcher`, so it is resolved transitively (`apnivaas_app/pubspec.lock:1191-1206`), and `url_launcher_android` 6.3.32 declares a non-exported `io.flutter.plugins.urllauncher.WebViewActivity` in its plugin manifest, which is merged into the app's. Nothing in `apnivaas_app/lib` calls `launchUrl`, so nothing opens it, and the answer stays No. This used to cite the TWA's `autoVerify` binding to `apnivaas.vercel.app`; the TWA is retired |
| **Can users purchase digital goods?** | **No** | Rent is a **real-world service** — a bed in a physical building for a calendar month — not a digital good. There is no Play Billing library and no digital product of any kind. If the questionnaire also asks about **real-world** purchases, that one is **Yes**: a resident can pay rent from the app. See §5, which explains why Play requires this to sit outside Play Billing |
| Does the app share personal information with third parties? | No | Service providers only — Supabase, Vercel, Cashfree and Google (Firebase Cloud Messaging). See data-safety.md §4 for why a payment provider is not a third party under this question |
| Is this a news app? | No | — |

**Expected outcome: Everyone / PEGI 3 / IARC "3+"**, most likely with a mild social-interaction note
because of the "users interact" answer. That note is normal for a business app and costs nothing.

Do not be tempted to answer "no" to the interaction question to avoid the descriptor. It is the one
answer on this questionnaire a reviewer can trivially verify by opening the complaints screen.

---

## 4. Target audience and content

### 4.1 The answer

**Target age group: 18 and over. Select nothing below 18.**

**"Could your app unintentionally appeal to children?" → No.** It is a property-administration tool.
There is nothing in it — no characters, no games, no bright cartoon styling, no child-oriented
content — that would draw a child in. The store listing itself says you cannot sign up.

Consequence: Apnivaas is **not** in the Designed for Families programme, is not subject to the Play
Families Policy, and the "Committed to follow Families Policy" answer in §2.8 is No.

### 4.2 The part that deserves honesty rather than a shrug

**Some residents of some hostels will be under 18.** PG and hostel residents in India routinely
include school and junior-college students.
[`data-retention-and-privacy.md`](./data-retention-and-privacy.md) §3 says this outright and does not
soften it. Pretending otherwise in this document would be worse than useless.

So why is "18 and over" still the right answer? Because Play's question is about **who the app is
designed and marketed for**, not about who might conceivably end up holding a phone with it
installed. Apnivaas is sold to hostel operators; its users are owners, managers, wardens and
residents of a business's premises; and a minor resident reaches it only because an adult member of
staff created an account for them. Selecting an under-18 age group would pull the app into the
Families programme and its content, ads and data requirements — a programme built for children's
media, which this is not, and which Apnivaas would fail on paperwork it has no reason to produce.

What the honest position does require:

1. **The app cannot detect a minor.** There is no `date_of_birth` and no age column anywhere in
   `db/schema.sql` — verified. It cannot apply an age gate because it does not know.
2. **The privacy policy must not claim the service is adults-only.** It is not. Claiming so would be
   a false statement that the schema contradicts.
3. **The India-specific duty falls on the hostel operator, not on Play.** DPDP §9 requires verifiable
   parental consent before processing a child's data, and prohibits tracking, behavioural monitoring
   and targeted advertising directed at children. The **prohibitions are satisfied by construction**:
   no ads, no ad ID, no analytics, no tracking SDK, no behavioural profiling — verified in
   `package.json`, `apnivaas_app/pubspec.lock` and the Android manifest (§2.2). The **consent duty**
   cannot be discharged by the product, because the product cannot tell who it applies to. It must
   be a written obligation in the
   tenant contract, handled in the hostel's own registration paperwork.
4. **Record the decision.** §3 of the retention document asks for a dated choice between "keep age
   out of the system and handle consent out of band" and "add a minor flag". The current de facto
   answer is the first. Write it down with today's date so it is a decision and not a drift.

None of this changes the Play answer. All of it changes what has to be true before a real tenant is
onboarded.

---

## 5. The declarations

All of these live under **App content** in Play Console.

| Declaration | Answer | Evidence |
|---|---|---|
| **Ads** — does your app contain ads? | **No** | No ad SDK in `package.json` or `apnivaas_app/pubspec.lock`; the Android manifest removes `com.google.android.gms.permission.AD_ID` (§2.2), and the versionCode 4 permission dump and AD_ID check found none (technical report §2). Run both again on the versionCode 6 upload. The "Contains ads" badge will not appear on the listing |
| **In-app purchases** | **No** | The label describes **Google Play Billing** products. There is no Play Billing library (`apnivaas_app/pubspec.lock` resolves no billing or `in_app_purchase` package) and no Play product to sell. Rent is an external, real-world payment, which that badge does not describe — see below |
| **Government app** | **No** | A private commercial product. Not developed by or on behalf of any government |
| **Financial features** | **"My app doesn't provide any financial features."** | Still the right answer now that the app takes payments — but for a reason, not by default. See below; this is the one a reviewer probes |
| **Health** | **No health features** | No health data collection, no medical device integration, no health claims. The `leaves.reason` free-text caveat in §2.7 is a minimisation note, not a health feature |
| **News app** | **No** | — |
| **COVID-19 contact tracing / status** | **No** | — |
| **Data safety** | Completed per §2 | — |
| **Content ratings** | Completed per §3 | — |
| **Target audience and content** | Completed per §4 | — |
| **App access** | **Required — see §6** | The whole app is behind a login |
| Content guidelines + US export laws acknowledgements | Accept | Standard |

### Payments and financial features

The answers, and why rent is paid outside Google Play Billing, are in
[`data-safety.md`](./data-safety.md) §5.
## 6. App access — the one that blocks review for this app

**Play Console → App content → App access → "All or some functionality is restricted."**

This is not optional and it is not a formality. Apnivaas has **no public sign-up by design**: the
Super Admin creates Owners, the Owner creates Managers and Wardens, the Warden registers Students.
A Play reviewer who installs the app sees a login screen and can go no further. An app a reviewer
cannot get into is rejected — this is one of the most common rejection reasons for B2B products, and
it is entirely avoidable.

Provide, in Console:

1. **One instruction set per demo account, four in all:** **Warden**, **Resident**, **Manager** and
   **Owner** (Console allows up to five). They show different apps. The warden set covers
   registration, rooms, fees taken at the desk, complaints, leave requests and visitors; the resident
   set is the only place a reviewer sees rent and the payment screen (every set can reach "Delete my
   account and data": residents from Profile, staff by tapping their picture);
   the manager set covers expenses and the mess menu; the owner set covers the property dashboard and
   staff.
2. **Instructions in English**, covering the thing a reviewer will not guess: **residents sign in
   with a phone number, not an email address.** Say so explicitly, with the exact phone number to
   type.
3. **Credentials that keep working.** Play requires them to be valid at all times and reusable, and
   specifically requires that a reviewer is not blocked by a one-time code. Two consequences for this
   app:
   - The demo accounts must have `must_change_password = false`, or the reviewer hits the forced
     password-change screen and stops.
   - **Owner always needs two-step verification, and cannot be exempted without a new build.**
     `mfaRequiredRoles` at `apnivaas_app/lib/core/auth/auth_controller.dart:122` is a compile-time
     `const {superAdmin, owner}` with no runtime source, so changing `MFA_REQUIRED_ROLES` on Vercel
     or `app.mfa_required_roles()` in Postgres does **not** let an owner in without a code. Once a
     factor is enrolled, every sign-in asks for its code (`mfaGate` returns `codeOwed`,
     `auth_controller.dart:164`). So, **for the demo owner only**, the operator enrols an
     authenticator and pastes its **SETUP KEY** into the owner's instruction set; every reviewer adds
     that same key to their own authenticator app and can sign in again and again. The steps are
     Set 4 in
     [`play-console-submission.md`](./play-console-submission.md#app-access--what-to-enter-in-console).
     This was decided on 2026-09-13. It replaces the earlier advice to leave the demo owner with no
     factor for the reviewer to enrol, which would have locked out every reviewer after the first.
     The key protects only fabricated data. **For a real owner the rule stays: never hand over a
     TOTP seed.**

     **Done for this release: the demo owner's factor is enrolled**, and its setup key was captured
     at enrolment and is held outside this repository, ready to paste into Set 4 (§6.1). Read the
     enrolment as a one-way door: a factor that already exists will not show its setup key again, and
     the enrolment screen does not reopen for it. If the key is ever lost, the only route back is to
     remove the factor and enrol a new one, which is the same procedure above.
4. **A demo tenant with realistic data.** An empty hostel looks like a broken app.

### 6.1 The demo tenant that now exists

Built 2026-09-04 in the live project, deliberately as a **separate hostel** so a reviewer never sees
a real resident's name, phone, guardian details or ID proof. Re-read with read-only SQL on
2026-09-13, and all four accounts re-confirmed present and active on 2026-09-20:

| Role | Signs in with | Notes |
|---|---|---|
| Warden | `demo.warden1@nivora.app` | No two-step verification for this role: after the intro screens and **Agree and continue**, the warden shell. The earlier `demo.warden@nivora.app` was deactivated when this account was created, so it is not a sign-in anyone can be given |
| Resident | phone `9000000001` | **A phone number, not an email** — the app maps it to a synthetic address internally |
| Manager | `demo.manager@nivora.app` | **Created and active** (confirmed 2026-09-20). It is made from the demo owner's staff screen, which is also how to rebuild it if it is ever lost (Set 3; §9 step 7). The temporary trigger below spares it the email proof |
| Owner | `demo.owner@nivora.app` | Owns Demo PG. **Two-step verification is enrolled** (confirmed 2026-09-20). Its setup key was captured at enrolment and is held outside this repository; paste it into Set 4 in place of `SETUP KEY` (§6 item 3). An enrolled factor will not show its key again, so a lost key means removing the factor and enrolling a new one |

Hostel **"Demo PG (Play review)"**: one resident, one open and one resolved complaint, and, from the
2026-09-13 seed (`db/migrations/2026-09-13-demo-pg-play-review-seed.sql`), four months of expenses,
a week's mess menu (28 meals), three notices in all, a pending and an approved leave, and two
visitors. **Online rent is switched off for it, on purpose.** The warden, resident and owner
accounts have `must_change_password = false`. Sign in to all four on a phone before every
submission: a demo account nobody has used since the last release is how a reviewer meets a password
that has stopped working.

**A temporary exception for demo addresses, applied to production on 2026-09-13.** A new staff
account changes its temporary password on first sign-in. After that change, an account without a
proved email address is sent to a verify-email screen that cannot be dismissed
(`apnivaas_app/lib/features/auth/change_password_screen.dart:190-191`). The Edge Functions that create
accounts also refuse an unverified caller (`requireVerifiedEmail()`,
`supabase/functions/_shared/verification.ts:108`). Nobody reads mail sent to `demo.*@nivora.app`.
`db/migrations/2026-09-13-demo-review-skip-email-verification.sql` therefore adds the trigger
`users_zz_demo_review_email_verified`. Before insert, or on update of the email, it stamps
`public.users.email_verified_at` only when all of these hold:

- the row is in Demo PG (`d3300000-0000-4000-8000-000000000001`);
- the address is `demo.<name>@nivora.app`;
- the row is not already stamped;
- on an update, the address itself changed.

These conditions are in the migration at lines 21-25 and 42-55. It fires after `users_update_guard`
(lines 29-31; the trigger was present in production on a read-only check on 2026-09-14). A
rolled-back probe confirmed each case. The owner, warden and resident were verified on 2026-09-04.
The account it exists for is `demo.manager@nivora.app`, so that account neither hits the
verify-email screen nor is refused if it ever creates accounts. Every real hostel still owes the
proof. **It is temporary. Remove it after review** (§9 step 30):

```sql
drop trigger if exists users_zz_demo_review_email_verified on public.users;
drop function if exists app.demo_review_email_verified();
```

**The passwords are not in this file, and must not be** — see the rule below. They were handed over
separately and belong in the Console form and the team's private ops record.

### 6.2 The instructions to paste into the App access form

Use the four per-account instruction sets under
[App access — what to enter in Console](./play-console-submission.md#app-access--what-to-enter-in-console)
in `play-console-submission.md`: Set 1 Warden, Set 2 Resident, Set 3 Manager and Set 4 Owner, with
the demo owner's setup key pasted in place of `SETUP KEY`. All four accounts exist, and the key is
held outside this repository (§6.1). Add each as
its own instruction set in Console, with the username and password in Console's own fields and the
matching block in "Any other information". That file holds the only copy of the text.

**Do not put these credentials in this file, in the repository, or in any screenshot.** They go into
the Play Console App access form and into whatever private ops record the team keeps. Rotate them
after the review completes.

---

## 7. Required URLs

| Where | URL | Status |
|---|---|---|
| Store listing → Privacy policy | `https://apnivaas.vercel.app/legal/privacy` | **HTTP 200 ✔** since 24 Aug 2026. At 20:53 IST on 2026-09-13 it carried legal version 2026-09-13, the text the Data safety answers rely on, and no longer mentioned 2026-09-12 (§7.1) |
| App content → Data safety → data deletion | `https://apnivaas.vercel.app/legal/account-deletion` | **HTTP 200 ✔** since 24 Aug 2026. At 20:53 IST on 2026-09-13 it carried version 2026-09-13, including the in-app deletion route (§7.1). **The package it names is not live yet.** The page prints `ANDROID_PACKAGE` (`app/legal/account-deletion/page.tsx:142`), which the code sets to `com.nivorasr.app` (`lib/legal-config.ts:96`), but a signed-out GET on 2026-09-14 still found `com.srnivora.app`. Push the change and re-check before §9 step 18 |
| ~~Digital Asset Links~~ | `https://apnivaas.vercel.app/.well-known/assetlinks.json` | **Retired with the TWA.** The file has been an empty list since 2026-10-14, and `com.nivorasr.app` declares no `autoVerify` link, so nothing in this submission depends on it (§9 step 14) |

The 307-to-`/login` blocker recorded here on 21 August is **resolved**: `PUBLIC_PATHS` in
`lib/supabase/middleware.ts` now includes `/legal`, `app/legal/` exists with `privacy`,
`terms` and `account-deletion` routes, and all three are deployed. Re-verify any time with:

```sh
for u in /legal/privacy /legal/account-deletion /legal/terms; do
  curl -sS -o /dev/null -w "$u -> HTTP %{http_code}\n" "https://apnivaas.vercel.app$u"
done
```

### 7.1 What the privacy policy has to say

The checks are in [`data-safety.md`](./data-safety.md) §8.
## 8. The closed testing requirement

> **Where this stands, confirmed in Play Console on 2026-09-20.** The test is running. The closed
> testing release "1.0.0 (6)" passed review and is published to the closed track of
> `com.nivorasr.app`, and **12 testers opted in on 2026-09-20**, so the 14-day continuous run ends
> about **2026-10-04** and "Apply for production" unlocks after that. Production is Inactive:
> nothing has been released to it. Everything below is what the run still has to survive, and what
> the production-access application will ask about; it is also the procedure the next release
> repeats.

### Does it apply?

**Yes, if the Play developer account is a personal account created on or after 13 November 2023** —
which any account registered for this app now will be.

**It runs on the new app.** Since 2026-09-14 the app is `com.nivorasr.app` (§9 step 11). The closed
test, its opted-in testers and its 14 days all belong to that app's closed testing track, on the
operator's personal account.

Requirement, in summary: run a **closed test with at least 12 testers, opted in continuously for at
least 14 days**, before you may apply for production access
([Play Console Help](https://support.google.com/googleplay/android-developer/answer/14151465)).

**It does not apply to organisation accounts.** Registering as an organisation requires a D-U-N-S
number and its own verification, which takes its own time — so this is a choice between two delays,
not a way to avoid one. If a registered business entity already has a D-U-N-S number, the
organisation route is usually faster overall and skips the 12-tester exercise entirely.

### What it means for the calendar

The 14 days is a floor, not the schedule. A realistic timeline:

| Stage | Realistic duration |
|---|---|
| Account registration + identity verification | 2–7 days (can be longer; start it first). Once per account, so none if the account is already verified |
| Console setup, listing, all declarations | 1–2 days |
| Recruit 12 testers and get all 12 opted in | 1–7 days — this is the step that actually slips |
| **Closed test running, all 12 continuously opted in** | **14 days minimum** |
| Apply for production; Google reviews the application | up to 7 days |
| First production release review | 1–7 days |

**Roughly four to six weeks from paying the $25 to a live listing**, assuming nothing is rejected.

Two traps specific to the 14 days:

- **The clock is continuous.** If a tester opts out, or you drop below 12 at any point, the count
  resets. Recruit 15 to hold 12.
- **Testers must be opted in via the closed-track opt-in link**, not merely told about the app.
  Installing is not the same as opting in.

### The trap specific to Apnivaas

**Twelve testers need twelve working accounts, and this app has no sign-up.** A tester who installs
it sees a login screen and nothing else. Before the test starts:

1. Provision demo accounts across roles — a handful of residents, a warden, a manager, an owner — in
   a fabricated hostel, so testers see a real product rather than an empty one. **Demo PG (Play
   review)** (§6.1) is seeded for this and now has all four role accounts, including
   `demo.manager@nivora.app`, but it holds only one resident, so twelve testers need more accounts
   than it has on its own.
2. Give every tester their sign-in details along with the opt-in link, and tell residents explicitly
   that they log in with a **phone number**.
3. Set `must_change_password = false` on the demo accounts. **Owners always need two-step
   verification on Android, and `MFA_REQUIRED_ROLES` cannot change that** (§6 item 3). A tester who
   is given the demo owner gets its setup key, exactly as in Set 4; no real owner's key is ever
   handed out. A tester who cannot get past a forced password change or a code prompt is a tester
   who stops using the app, and the production-access application asks about tester engagement.
4. The application form asks how you recruited testers and what feedback you got. Keep notes as the
   test runs; reconstructing them 14 days later produces the vague answer that gets the application
   sent back.

---

## 9. Release checklist

In order. Each step assumes the previous one is done, with one exception: the upload (step 13) and
the store listing, app content and testers (steps 15–23) can be done in either order —
[play-console-submission.md](play-console-submission.md) does the app content first. Console will not
roll the closed test out until all of them are complete.

> **How far this has got, confirmed in Play Console on 2026-09-20. Steps 7, 11 to 21, 23 and 24 are
> done.** The new app for `com.nivorasr.app` was created on 2026-09-19 (step 11); the versionCode 6
> bundle went up to closed testing, where the release "1.0.0 (6)" passed review and is published
> (step 13); the store listing, the app category, every App content declaration and the Data safety
> form were completed and submitted together as one batch of 13 changes (steps 15 to 21), with
> countries and regions set to **India only**; and 12 testers opted in on 2026-09-20 (steps 23 and
> 24), so the 14-day continuous run ends about 2026-10-04. **What is left is step 22 and steps 25
> to 31**, and step 26 cannot start until the run completes. Production is Inactive: nothing has
> been released to it. Of the steps before Console, only step 7 is recorded as done here; check the
> rest against what they ask for. Every step is kept as written, because the next release runs the
> same sequence.

**Before Play Console**

1. **Confirm legal version 2026-09-13 is live (§7.1), and that the deletion page names the new
   package.** Done on the web: `main` reached `origin/main` at 20:44 IST on 2026-09-13, and at
   20:53 IST both URLs returned HTTP 200 signed out and carried version 2026-09-13. The privacy page
   had the in-app checkout, the ten Android permissions and Google's
   part in push. The deletion page had the in-app deletion route. The in-app copy arrives with
   versionCode 6 (step 13). **Not done yet: the package.** `/legal/account-deletion` prints
   `ANDROID_PACKAGE` (`app/legal/account-deletion/page.tsx:142`), which the code now sets to
   `com.nivorasr.app` (`lib/legal-config.ts:96`). A signed-out GET on 2026-09-14 still found
   `com.srnivora.app` on the live page. Push that change, then confirm the page names
   `com.nivorasr.app`. The legal version stays 2026-09-13, because neither the privacy policy nor the
   terms names the package. Re-check the live pages on the day you submit. The Data safety answers in
   step 18 declare what that text describes, and a privacy policy that contradicts the form is a
   violation on its own. Owner: whoever owns `app/legal/`.
2. **Back up the upload keystore.** Copy `C:\Users\shahu\.hostelpro-keys\` — the `.p12` *and*
   `keystore.properties`, which `apnivaas_app/android/app/build.gradle.kts:45` reads for local release
   builds — somewhere durable and private. It is outside the repository, so nothing else is backing
   it up.
3. ~~**Decide the `applicationId` permanently.**~~ Decided: `com.nivorasr.app`, the `namespace` and
   `applicationId` at `apnivaas_app/android/app/build.gradle.kts:60` and `:109`. The same string is the
   email-link scheme (`apnivaas_app/android/app/src/main/AndroidManifest.xml:142`,
   `apnivaas_app/lib/core/config/env.dart:40`) and the iOS bundle id
   (`apnivaas_app/ios/Runner.xcodeproj/project.pbxproj:386`). It becomes permanent for the new app the
   moment its first bundle is uploaded (step 13). Until 2026-09-13 this step said `com.srnivora.app`,
   the package of a Console app that is now abandoned. Nothing was released from that app, and
   nothing more goes to it. Before that, this step was about the web-app (TWA) wrapper, since
   removed.
4. **Add the new email-link redirect in Supabase.** Under Supabase → Authentication → URL
   Configuration → Redirect URLs, add exactly `com.nivorasr.app://verify-email` and save. GoTrue does
   not refuse a redirect missing from that list. It silently sends the link to the Site URL instead
   (`apnivaas_app/lib/core/config/env.dart:73-84`), so without this entry a confirmation link never
   returns to the app. The old `com.srnivora.app://verify-email` entry can be removed.
5. **Check Firebase, and delete nothing of the new app's.** Firebase project `nivorapg` holds two
   Android apps. `com.nivorasr.app` is the app. `com.srnivora.app` is left over from the abandoned
   listing and may be deleted later. `apnivaas_app/android/app/google-services.json` (gitignored,
   `apnivaas_app/.gitignore:53`) has a client for each (`com.nivorasr.app` at line 12,
   `com.srnivora.app` at line 31), and the Google Services plugin uses the one matching the
   `applicationId`. `FCM_SERVICE_ACCOUNT` is project-level and needs no change.
6. **Install the versionCode 6 release build on a real phone and launch it.** `release.sh` stages
   `dist/APNIVAAS-1.0.0.apk` (arm64, 25,372,605 bytes) and `dist/APNIVAAS-1.0.0-universal.apk`
   (68,799,987 bytes) next to the AAB (`apnivaas_app/scripts/release.sh:420-422`). A
   different package installs as a separate app. On a phone that still has a `com.srnivora.app`
   build, uninstall that build first so you know which app you are testing. Confirm the splash
   screen and launcher icon look right, that sign-in works, and whether a push notification actually
   arrives. Delivery to a real phone is still unproven. Until a notification arrives, the listing
   uses `full-description-without-push.txt` (§1.1). The "no address bar" check that used to be part
   of this step applied only to the retired TWA.
7. **Finish the demo tenant (§6.1). Done.** Demo PG exists and is seeded,
   `demo.manager@nivora.app` is created and active, and the demo owner's authenticator is enrolled:
   its setup key was captured at enrolment and is held outside this repository, ready for Set 4
   (§6 item 3). The method is kept below, because a demo account that is ever lost is rebuilt the
   same way, and because the next release checks the same things.

   Signed in as the demo owner, create `demo.manager@nivora.app` from the staff screen, then sign in
   to it once and set its
   password. A new staff account starts with `must_change_password = true`
   (`apnivaas_app/lib/features/auth/change_password_screen.dart:23`). After the change, an account
   without a proved email address is sent to a verify-email screen that cannot be dismissed
   (`:190-191`). The temporary trigger in §6.1 is what spares this one. Any other tester staff
   account escapes that screen only if it, too, is a `demo.<name>@nivora.app` address in Demo PG.
   Enrol the demo owner's authenticator and keep its setup key for Set 4 (§6 item 3); an enrolled
   factor never shows its key again, so replacing a lost key means removing the factor and enrolling
   a new one. Then sign in
   to all four accounts on a phone with the passwords you will type into Console. Provision extra
   tester accounts for §8.
8. **Confirm the listing assets exist** — `public/store/icon-512.png`,
   `dist/store-listing/apnivaas-feature-graphic.png`, and in `dist/store-listing/` four phone screenshots, four
   10-inch tablet screenshots and the description text (§1.1).

**Play Console — account**

Both steps belong to the developer account, not to an app. If the new app is created in the account
that held the abandoned listing, the fee is already paid. Confirm that identity verification is
complete, then move on.

9. **Pay the US$25 registration fee.** One time, non-refundable, per Google account.
10. **Complete identity verification** immediately. Government ID, and a D-U-N-S number if registering
    as an organisation. This can take days and everything else waits on it. Decide personal vs
    organisation here, knowing what §8 says about the trade-off.

**Play Console — create the new app**

11. **Create a new app. Done 2026-09-19.** Do not use the abandoned one: it is locked to `com.srnivora.app` and cannot
    take a `com.nivorasr.app` bundle. Enter the name `Apnivaas`, a default language, app-or-game (app)
    and free-or-paid (free — and note that free→paid cannot be reversed later). Every step from here
    on is done on this new app. Nothing entered on the abandoned app carries over: store listing, App
    content, Data safety, App access, content rating and testers are all entered again, with the same
    answers.
12. **Accept Play App Signing.** Mandatory for new apps; do not opt for uploading your own app signing
    key. Play creates a new app signing key for this app, shown under Protected with Play → Play Store
    distribution → Go to Play app signing → App signing key section
    ([Play Console Help](https://support.google.com/googleplay/android-developer/answer/9842756)).
    The abandoned app's signing key plays no part. The upload key is a different key, and it has not
    changed: its SHA-256 starts `24:23:97` and ends `FB:64:65`
    ([`play-technical-compliance.md`](./play-technical-compliance.md) §4; read from the versionCode 4
    AAB with `keytool -printcert -jarfile` on 2026-09-13). Read it again from each AAB before
    uploading it.
13. **Upload the versionCode 6 AAB** (`dist/APNIVAAS-1.0.0.aab`, which `apnivaas_app/scripts/release.sh`
    writes at line 422) to a **closed testing** track, release name "1.0.0 (6)". Not production:
    production access is exactly what the closed test earns. **Done: that bundle is uploaded, and
    the release "1.0.0 (6)" passed review and is published to the closed track.** The file built on
    2026-09-16 is 66,433,003 bytes, with SHA-256
    `d1283f6b173eecf37d6ebbbb2d026e414d8e60b0dc7480a5505583075a888541`. **That upload fixed the new
    app's package for good.** No bundle goes up, this one or the next, until every artifact check in
    [`play-technical-compliance.md`](./play-technical-compliance.md) has been run on the exact files
    being uploaded: badging (which must show `com.nivorasr.app` and the versionCode going up),
    permissions, AD_ID, 16 KB alignment, sizes and
    signing. The versionCode 4 files passed those checks on 2026-09-13 (AAB SHA-256
    `a85e26c1469c09f5d41a1913343ef9834afe3f44f1776439c379e67507a975ba`). They were built for the
    abandoned listing, and they are not uploaded. versionCode 5, built at 15:47 IST on 2026-09-14
    (66,228,186 bytes, SHA-256 `ec552f06eb45d1f52daeeffdb2f69cfaa087bfab70c34a4f3acee90d491f186f`),
    was never uploaded either: versionCode 6 superseded it two days later. **If `dist/` has been
    rebuilt since, these numbers no longer apply: run the checks on the new files first.**
14. ~~**Add the app signing key fingerprint to `assetlinks.json`.**~~ **Retired with the TWA.** This
    step let the TWA prove it owned `hostelpro-three.vercel.app`, so it would open without an address
    bar. `com.nivorasr.app` is a native build and its manifest declares no `autoVerify` link, so it
    has nothing to prove there. `public/.well-known/assetlinks.json` is an empty list since 2026-10-14.

**Play Console — store listing and content**

**Steps 15 to 21 are done.** They were completed and submitted together on 2026-09-19 as one batch
of 13 changes, along with the app category and countries and regions (India only). They are kept
here as the sequence the next release repeats, and as the record of what was declared.

15. **Store listing:** on the new app, paste the text from `dist/store-listing/` (also tracked in
    `docs/store-listing/`), using `full-description-without-push.txt` until push is confirmed on a
    phone (step 6); upload `public/store/icon-512.png`, `dist/store-listing/apnivaas-feature-graphic.png`, the four
    phone screenshots and the four 10-inch tablet screenshots (§1.1); and set the category (Business)
    and a monitored support email.
16. **Privacy policy URL:** paste `https://apnivaas.vercel.app/legal/privacy` after the step 1
    check confirms the deployed page carries the current legal version. A 200 is necessary and not
    sufficient.
17. **App access (§6):** add the four per-account instruction sets from
    [App access — what to enter in Console](./play-console-submission.md#app-access--what-to-enter-in-console):
    Set 1 Warden, Set 2 Resident, Set 3 Manager and Set 4 Owner, with
    the demo owner's setup key in place of `SETUP KEY`. Type each username and password into
    Console's own fields. Online rent is switched off for the demo PG
    on purpose, and Set 2 explains the refusal a reviewer sees on tapping Pay. Never give
    a Super Admin account, and leave the pre-launch report's test credentials empty.
18. **Data safety (§2):** work from [`data-safety.md`](./data-safety.md), row by row, and submit it
    in the same release as versionCode 6, after the step 1 check. Take the extra minute on
    "shared" (§2.1 and §2.9), **Financial info** (§2.4 — Purchase history yes, **User payment info
    yes**, changed on 2026-09-13 from no), **Installed apps** (yes, for the same reason), **Device or
    other IDs** (the FCM registration token, App functionality) and the government-ID rows (§2.3).
    Where `data-safety.md` and §2 disagree, `data-safety.md` is the newer. Paste the deletion URL
    once step 1 has confirmed that the live page names `com.nivorasr.app`. For the 1.0.0 (6)
    submission that check passed and the URL went in with the form; re-run it before any later one.
19. **Content rating (§3):** complete the IARC questionnaire. Answer **yes** to users interacting,
    and **no** to purchasing digital goods — rent is a real-world service (§5).
20. **Target audience and content (§4):** 18 and over; not appealing to children.
21. **All remaining declarations (§5):** ads no, IAP no, government app no, **financial features
    none**, health none, news no. Read the Payments section of §5 first so the reasoning behind
    "financial features: none" is in your head if Console or a reviewer asks.
22. **Clear every warning on the Dashboard.** Console will not let you apply for production while any
    required item is incomplete.

**The closed test — on the new app**

**Steps 23 and 24 are done: 12 testers opted in on 2026-09-20**, so the 14-day continuous run ends
about 2026-10-04. Step 24's counting duty runs for all fourteen of those days, and step 25 runs
alongside it.

23. **Recruit 15 testers to hold 12.** Email list or Google Group. Send each the opt-in link *and*
    their sign-in details.
24. **Confirm all 12+ are opted in** to the new app's closed testing track, then start the 14-day clock. Check the count every few days —
    if it drops below 12, the clock restarts.
25. **Keep notes as it runs:** how testers were recruited, what they reported, what changed. The
    production-access application asks.

**Production**

**None of this has happened. Production is Inactive**, and "Apply for production" unlocks only when
the 14-day run completes, about 2026-10-04.

26. **Apply for production access** on day 15 or later. Answer the three sections from the notes in
    step 25. Review takes up to seven days.
27. **Create the production release by promoting the tested one.** In the closed-testing track, open
    the versionCode 6 release ("1.0.0 (6)") and use **Promote release → Production**; nothing is
    uploaded again. Upload a new bundle only if the code changed during the test, and raise the number
    after `+` in `apnivaas_app/pubspec.yaml` first (7 or higher) — Play rejects a re-upload of the same
    `versionCode`, and a number that has already been uploaded is burned even if that submission was
    rejected. This step
    used to point at `android/app/build.gradle.kts`, which is the retired TWA's build. Until
    2026-09-14 it named versionCode 4, "1.0.0 (4)", which was built for the abandoned listing.
28. **Roll out at a staged percentage** — 20% is a sensible first step — and watch Android Vitals and
    crash reports before going to 100%.
29. **After rollout, install the Play-delivered build on a real device** and sign in with each role.
    If push notifications arrive, switch the listing to `full-description.txt`. This step used to
    point at a §10 verification block in
    [`play-technical-compliance.md`](./play-technical-compliance.md), which has no §10, and ended
    with a "no address bar" check that was retired with the TWA.
30. **After review, remove the temporary demo-account trigger (§6.1) and tidy the abandoned
    listing's leftovers.** Run
    `drop trigger if exists users_zz_demo_review_email_verified on public.users;` and
    `drop function if exists app.demo_review_email_verified();`
    (`db/migrations/2026-09-13-demo-review-skip-email-verification.sql:35-36`). Accounts it has
    already stamped stay verified. Rotate the demo credentials (§6.2). In Supabase, remove the old
    `com.srnivora.app://verify-email` redirect if step 4 left it. In Firebase project `nivorapg`, the
    `com.srnivora.app` Android app may be deleted. **Never delete `com.nivorasr.app` there: it is the
    app.**

**Standing**

31. **Every August, Play raises the target API floor.** Raise `targetSdk`, rebuild, re-upload — or
    the listing stops accepting updates. In `apnivaas_app/android/app/build.gradle.kts`, `targetSdk`
    follows `flutter.targetSdkVersion` (line 113) and `compileSdk` is pinned to 37 (line 75). The
    current floor is API 36 from 31 August 2026; assume API 37 from around August 2027.

---

## 10. Corrections to `docs/play-store.md`

> **Historical: TWA era.** `play-store.md` was the build guide for the retired Trusted Web Activity
> (its TWA sections were removed on 2026-10-14), and the table below corrects that document. Its TWA sections do not
> describe `com.nivorasr.app` (its Console-obligations section is kept current for it); for the
> current build, see
> [`play-technical-compliance.md`](./play-technical-compliance.md) and
> [`play-console-submission.md`](./play-console-submission.md). §10.1 is not TWA-era.

That document is a good build guide, and its Data safety table has errors. Recorded here rather than
edited there, because it is another author's file.

| In `play-store.md` | Actual, from `db/schema.sql` |
|---|---|
| `students.name` | `students.full_name` |
| `students.address` | `students.permanent_address` |
| `users.name` | `users.full_name` |
| Table omits `students.email`, `students.id_proof_type`, `students.monthly_fee` | All three exist and all three are personal data |
| Table omits the `visitors` table entirely | `visitors.visitor_name` (NOT NULL) and `visitors.visitor_phone` are **third-party personal data** — a visitor has no account, no notice and no relationship with the app. Both must be declared under Name and Phone number |
| Table omits `audit_log.ip` / `user_agent` | Declared here under **Device or other IDs** (§2.5) |
| Declares only "Photos and videos › Photos" | **"Files and docs" must also be ticked** — `lib/storage.ts` accepts `application/pdf` in `student-docs` and `receipts`, so an ID proof or receipt can be a PDF (§2.3) |
| Says "no `/privacy` route at all" | **Now stale.** `app/legal/{privacy,terms,account-deletion}` exist, `PUBLIC_PATHS` includes `/legal`, and all three return HTTP 200 signed out (§7) |
| AAB "937 KB" | Correct — 959,564 bytes = 937.1 KiB |

Everything else in that document — the signing model, the keystore handling, the Digital Asset Links
mechanics, the middleware trap — was independently re-verified and holds up.
