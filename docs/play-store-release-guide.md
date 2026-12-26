# Releasing Apnivaas 1.12.0 on Google Play: step by step

The file to upload is **`dist/APNIVAAS-1.12.0.aab`** (version 1.12.0, version code 37, signed with the upload key).
Do the steps in order. Each one says where to click: first a test on your own phone (A), then the forms (B, C), then
everybody (D).

**Payments in the app work only when it was installed from Google Play.** In an app installed from a file, Cashfree closes
its page at once. That is why the test in section A comes first.

---

## Before you start (5 minutes)
1. **Check that everything on our side is live**: the database, the functions and the website of 1.12.0, in the order of
   `docs/payments.md`, "Putting version 1.12.0 live". Open https://apnivaas.vercel.app/legal/privacy and confirm it says
   **27 December 2026**. If it still shows an older date, open vercel.com → project → Deployments and wait for the newest
   deployment to turn green.
2. **Check Cashfree**: the keys are saved and the webhook is set (`docs/payments.md`, "Switching it on"). In that file,
   the switch "Collect rent for all properties" stays off for now.
3. **Prepare the test payment**: a property you own with the route "My own property", and a tenant in it whose monthly rent is
   small, for example ₹10. You need that tenant's sign-in.
4. **Keep the reviewer logins ready**: one owner account and one tenant account that work, with their email or phone and password.
   You enter them in step B2. Never put passwords in a document or a screenshot.

---

## A. Internal testing first
Only the people on your list get this version. It is normally there within minutes, without Google's review.

**On the computer: who may test**
1. Go to **play.google.com/console** → choose the **ShaReshi Tech** account → open **Apnivaas**.
2. Left menu: **Test and release → Testing → Internal testing**. Open the tab **Testers**.
3. If there is no list yet: **Create email list**, name it `Apnivaas testers`, type the Google address that is signed in to the
   **Play Store on your phone**, press Enter, then **Save changes** and **Create**. If the list is there, open it and check
   that this address is on it.
4. **Tick the box in front of the list.** Creating a list is not enough.
5. Enter your email address as the place for feedback. Press **Save changes**.

**On the computer: the release**

6. On the same page press **Create new release** (top right).
7. **App bundles → Upload** → choose `dist/APNIVAAS-1.12.0.aab`. Wait until "37 (1.12.0)" is in the list.
8. **Release name:** `1.12.0 (37)`.
9. **Release notes:** paste this block with its two tags. It is the one from `docs/play-release-notes.md`; Google allows 500
   characters. The tag is always `<en-US>`, the language of this listing.
   ```
   <en-US>
   • Pay rent online with any UPI app through Cashfree, confirmed automatically
   • Owners see where every rent payment is and when it is sent to them
   • Simpler payments: one tap opens Cashfree's secure page
   • Now also for flats and houses, shops and offices, and societies and groups
   • Simpler home screens for every role, in six languages
   </en-US>
   ```
10. Press **Next**. Yellow warnings are fine; red errors must be fixed. Then publish it with the button at the bottom right
    (**Publish**, **Save and publish** or **Start rollout**, whichever Play shows) and confirm. If Play shows only **Save**, open
    **Publishing overview** and press **Send for review**.
11. Go back to the tab **Testers** and copy the join link (**Copy link**). It appears only after the release is published.
    The first link of an app can take a few hours to work.

**On the phone**

12. Send the link to yourself and open it on the phone, in a browser signed in with the **same Google address**. Accept
    the invitation to become a tester.
13. **Delete the Apnivaas app that was installed from a file**: hold its icon, then **Uninstall**. Google Play cannot update that
    one. Your data is on the server, so you only sign in again.
14. Open the join link again, follow it to **Google Play** and press **Install**. If Play does not find the app yet, wait
    some minutes and try again.
15. The sign-in screen of Apnivaas shows the version at the bottom. Check that it says **1.12.0**.
16. **Pay a small real amount**: sign in as the tenant from "Before you start", press the pay button and pay with a UPI app.
    Check three things: the month turns to paid, you see the payment as Super Admin under **Money, Payments**, and the
    refund works when you press **Refund** there. The refund can take some days to arrive.
17. Also try Google sign-in, and what you use every day. If something is wrong, stop here and ask for a new build. A new
    build needs version code 38, because Google takes each number only once.

---

## B. App content (left menu → **Monitor and improve → Policy and programs → App content**)
Open each item below with **Manage** (**Start declaration** when it is new) and press **Save** in each one. Finished items are
under the tab **Actioned**.

1. **Privacy policy:** `https://apnivaas.vercel.app/legal/privacy`
2. **Sign-in details** (also called App access): choose that all or some of the app is restricted → **Add new instructions**:
   - Name: `Owner login`, with the owner username and password, and the note "Sign in with email or phone and password on the first screen."
   - Add another set for the **tenant** login.
3. **Ads:** No, the app does not contain ads.
4. **Content rating:** open the questionnaire. Nothing changed, so submit it again if Play asks.
5. **Target audience and content:** **18 and over**. The Terms say sign-up is for adults.
6. **Data safety** (the most important part). Click **Manage**, go through the form and set exactly this:

   | Section | Data type | Collected? | Shared? | Required or optional | Why (purposes) |
   |---|---|---|---|---|---|
   | **Location** | **Precise location** | Yes | No | Optional | App functionality. The PG's map pin, and tenant "PGs near you", used once and not stored |
   | Location | Approximate location | Yes | No | Optional | App functionality |
   | **Personal info** | Name, Email address, Phone number, Address, User IDs | Yes | No | Required (name, phone); optional (address) | App functionality, Account management |
   | Personal info | Other info (date of birth, gender, emergency contact) | Yes | No | Optional | App functionality |
   | **Financial info** | User payment info (what a payer enters with Cashfree inside the app) | Yes | No | Optional | App functionality |
   | Financial info | Purchase history (plans, rent payments) | Yes | No | Required | App functionality |
   | **Photos and videos** | Photos (profile photo, PG photos) | Yes | No | Optional | App functionality |
   | **Files and docs** | Files and docs (ID document images) | Yes | No | Optional | App functionality, Fraud prevention |
   | **App activity** | Other user-generated content (reviews, complaints, requests) | Yes | No | Optional | App functionality |
   | App activity | App interactions (security log; steps of the payment screen) | Yes | No | Required | App functionality, Fraud prevention |
   | App activity | Installed apps (which payment apps are on the phone) | Yes | No | Optional | App functionality |
   | **App info and performance** | Crash logs and Diagnostics (only what Cashfree's payment library reports) | Yes | No | Optional | App functionality |
   | **Device or other IDs** | Device or other IDs (push notification token) | Yes | No | Required | App functionality |

   Then answer:
   - "Is all of the user data collected by your app encrypted in transit?" **Yes**
   - "Do you provide a way for users to request that their data is deleted?" **Yes**, with the URL
     `https://apnivaas.vercel.app/legal/account-deletion`
   - "Biometric": do **not** tick it. The fingerprint check happens on the phone and nothing is collected.

   Press **Next** until **Submit**. The full list, with reasons, is in `docs/data-safety.md` §2.
7. **Financial features:** declare that the app lets tenants pay rent to their PG owner through Cashfree Payments, a licensed payment company. For some properties ShaReshi Tech receives the rent from Cashfree first and sends all of it on to the owner. It offers no loans, no credit and no crypto.
8. **Government apps, News, Health, COVID-19:** answer **No** or "not applicable" to each.
9. **Permissions:** the app uses **foreground** location only (no background location), the camera and biometric, and no SMS
   or call-log access. If Play asks about a location foreground service, the answer is **No**; it was removed.

---

## C. Store listing (left menu: **Grow users → Store presence → Store listings**)
1. Keep the name **Apnivaas** and the short and full descriptions. Add one line about "create your account
   and pay rent by UPI" if you like.
2. **Phone screenshots:** replace them with new ones of the redesigned app, at least 4: sign-in, owner home,
   tenant home and payments. Take them on your phone with build 37 installed. Use portrait, 1080×1920 or larger.
3. **Save**.

---

## D. The same release for everybody (Production)
Do this when the test in section A went well and sections B and C are saved. You do not upload the file again.

1. Left menu: **Test and release → Production**. If a draft release is already open there, open it and press **Discard draft
   release**.
2. Press **Create new release** → **Add from library** → tick **37 (1.12.0)** → add it. (Shorter, if Play shows it: **Internal testing →
   Promote release → Production**.)
3. **Release name** `1.12.0 (37)` and the same **release notes** as in step A9. **Copy from a previous release** brings them over.
4. Press **Next** and read the page. If Play asks for a rollout percentage, enter **20%**. A first Production release has no
   percentage and goes to everybody.
5. Press **Save** (or **Start rollout**), then left menu: **Publishing overview** → **Send for review** → confirm. The forms from B and C
   go with it.
6. Google's review usually takes some days. You get an email. With **Managed publishing** off, the release goes live by itself; with
   it on, press **Publish changes** on the same page.
7. If you started with 20%: watch the crashes for a day (**Monitor and improve → Android vitals**), then **Production → Releases →
   Manage rollout → Update rollout**, enter **100%** and confirm.

---

## E. After it is live
- Install it from Google Play on a second phone. If that phone has the app from a file, uninstall it first.
  Check Google sign-in. It works because the Play signing key's fingerprint is registered with Google.
- **Facebook** signs in through the Facebook app on the phone, so test it on a phone that has it.
- **Truecaller** works once Truecaller has approved the app in its developer console
  (developer.truecaller.com → your app) with package `com.nivorasr.app` and the SHA-1 fingerprints of
  BOTH keys: the upload key and the Play app signing key (in Play Console on the page **App signing**).
  Until then the button answers "Truecaller could not sign you in".
- **Update popup.** The app shows "Update available" when Play has a newer version and opens the Play Store app.
- **Collecting rent for all owners** is a separate step, later: `docs/payments.md`, "When to turn the switch on".

## If something goes wrong
- **"Version code 37 has already been used"**: the file is already in Play. Use **Add from library** instead of **Upload**.
- **The payment page closes at once**: the app was not installed from Google Play. Repeat steps A13 and A14.
- **The join link says the app is not available**: the phone uses another Google address, the list is not ticked (step A4),
  or the release is not published yet.
- **Data safety rejected**: Play's email names the field. Compare it with the table above and `docs/data-safety.md`.
- **Sign-in details rejected**: the reviewer couldn't sign in. Check that the login you gave works on a fresh phone.
