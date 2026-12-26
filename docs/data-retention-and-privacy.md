# Data retention and privacy — Apnivaas

What personal data this application holds, on what basis, for how long, how a person gets a copy or
gets it erased, and who else touches it.

Companion documents: [`legal-consent.md`](./legal-consent.md) (the published documents, the in-app
consent gate and the record of who agreed — **the periods in §5.2 below are what that policy now
publishes to the world**), [`../THREAT-MODEL.md`](../THREAT-MODEL.md) §2 (assets),
[`access-control.md`](./access-control.md) (who can reach what),
[`logging-and-monitoring.md`](./logging-and-monitoring.md) §4 (log retention),
[`incident-response.md`](./incident-response.md) §6 (breach notification).

> **Not legal advice.** The statutory references below are the author's best understanding and must
> be confirmed with counsel before real residents' data is processed. What *is* authoritative here is
> the **data inventory in §4** — every column, table and bucket in it was read out of
> `db/schema.sql`, `db/migrations/2026-09-12-notifications-and-rent-due.sql` and
> `lib/storage.ts`.

---

## 1. Why this document exists now

This document was started to answer two open items in `SECURITY.md` §5. Neither is in §5 any more,
and this is where each of them went:

- *"No GDPR/DPDP erasure path — `students_delete` is service-role only and there is no tooling behind
  it."* Closed. `students_delete` is still service-role only (`db/rls-policies.sql`), but the erasure
  path no longer runs through a hard delete: a warden schedules a deferred erasure from the app and
  `app.erase_student()` carries it out — §6.3.
- *"No retention policy for `audit_log` IP/user-agent."* Closed as `SECURITY.md` §3.10 item 29.
  `app.apply_retention()` pseudonymises at 90 days and deletes at 365
  ([`logging-and-monitoring.md`](./logging-and-monitoring.md) §4).

`THREAT-MODEL.md` §8 still lists "data-subject deletion tooling (soft-delete only today)" as an
explicit non-goal at this stage. That line is out of date — the tooling shipped, and §6.3 describes
it. What this document adds is the part no code can carry: the lawful basis, what the job
deliberately does not touch, and what a person still has to do by hand around it.

---

## 2. Roles under the DPDP Act 2023

| Data set | Data Fiduciary | Data Processor | Data Principal |
|---|---|---|---|
| Resident (student) data, complaints, leaves, visitors, fee records | **The hostel / PG operator** — they decide to collect it and why | **Apnivaas** | The resident (and the guardian and visitor, for their own contact details) |
| Owner and platform-staff accounts | **Apnivaas** | Supabase / Vercel | The owner, manager, warden |
| `audit_log`, security telemetry | **Apnivaas** — collected for Apnivaas's own security purpose | Supabase / Vercel | Whoever the row is about |

**What follows from this split, and it is not cosmetic:**

1. The **consent notice, the lawful basis and the response to a resident's request are the hostel
   operator's obligations**, not Apnivaas's. Apnivaas's job is to make them possible.
2. Apnivaas must have a **written contract** with each tenant covering processing (DPDP requires a
   valid contract for a Fiduciary to engage a Processor). It should state: processing only on the
   Fiduciary's instructions; the breach-notification duty to notify the tenant immediately
   ([`incident-response.md`](./incident-response.md) §6.1); the sub-processors in §7; and what happens
   to data on termination.
3. There is **no tenant contract in this repository.** It is a prerequisite for onboarding a real
   tenant, and it is not a document an engineer should draft alone.

---

## 3. Children

`THREAT-MODEL.md` §2 flags resident data as "High (minors possible)". PG and hostel residents in
India routinely include people under 18.

DPDP §9 attaches specific duties for a child's data: **verifiable parental consent** before
processing, and a prohibition on tracking, behavioural monitoring and targeted advertising directed
at children.

**The application cannot currently tell whether a resident is a child.** There is no
`date_of_birth` or age column anywhere in `db/schema.sql` — verified. `students` records
`date_of_joining` and nothing about age.

That has two consequences, and they should be a conscious choice rather than an accident:

- The **positive**: Apnivaas does no tracking, no behavioural profiling, no advertising and no
  analytics of any kind (§7), so the §9 *prohibitions* are satisfied by construction and by the
  absence of an age field, not merely by policy.
- The **gap**: the §9 *consent* duty cannot be discharged through the product, because the product
  cannot identify which residents it applies to. The hostel operator must handle parental consent in
  their own registration paperwork.

**Decision required before real tenants:** either (a) leave age out of the system and make parental
consent a documented, out-of-band duty in the tenant contract — the current de facto position, and
the more privacy-preserving one because it avoids collecting a further identifier; or (b) add a
minor flag so the product can enforce §9 duties. Do not add a full date of birth to answer a
yes/no question. Record whichever is chosen, here, with a date.

---

## 4. Data inventory

Every location personal data is stored. Sources: `db/schema.sql`,
`db/migrations/2026-09-12-notifications-and-rent-due.sql` (the notification tables, which are not
in `db/schema.sql`), `lib/storage.ts`.
Sensitivity: **H** = identity-theft or safety risk if exposed; **M** = privacy or commercial harm;
**L** = limited.

### 4.1 Application tables

| Table | Personal data | Subject | Sens. | Retention (§5) |
|---|---|---|---|---|
| `students` | `full_name`, `phone`, `email`, `photo_url`, `guardian_name`, `guardian_phone`, `permanent_address`, `id_proof_type`, `id_proof_url`, `date_of_joining`, `monthly_fee`, `room_id`/`bed_id`, `status`, `vacated_at` | Resident + **guardian** (a third party who never uses the app) | **H** | 1 month after check-out, then erased (§6) |
| `users` | `full_name`, `email`, `phone`, `role`, `hostel_id`, `status`, timestamps. One row per human, residents included | Everyone | M | With the account; erase with the linked student |
| `fee_payments` | `student_id`, `period_month`, amounts, `mode`, `paid_on`, free-text `notes`, `recorded_by` | Resident | M | Financial record — see §5 |
| `complaints` | `student_id`, `title`, `description` (free text, may name other residents or staff), `photo_url`, `resolution_note`, `updated_by` | Resident + whoever is named | M | 2 months after it is raised, resolved or not |
| `complaint_events` | `actor_user_id`, `note`, status timeline | Resident + staff | M | With the complaint |
| `leaves` | `student_id`, dates, `reason` (free text — may reveal health or family circumstances), `decided_by`, `decision_note` | Resident | **H** — free-text reasons routinely contain sensitive context | With the resident record |
| `visitors` | `visitor_name`, `visitor_phone`, `relation`, `check_in_at`/`check_out_at`, `student_id`, `logged_by` | **The visitor** — a third party with no account, no notice and no relationship with Apnivaas — and, by inference, the resident's social contacts | **H** | With the resident record (§5) |
| `beds` | `student_id` — occupancy, i.e. where a named person sleeps | Resident | M | With the student |
| `announcements` | `author_user_id`, `title`, `body` (free text, may name people) | Staff + anyone named | L | 2 months |
| `tasks` | `assigned_to`, `created_by`, `title`, `description` | Staff | L | Life of the tenant |
| `expenses` / `revenues` | `note` (free text), `receipt_url`, `uploaded_by` | Staff + third parties named on receipts | M | Financial record — see §5 |
| `menus` | `updated_by` | Staff | L | Current only |
| `notifications` | `user_id`, `title`, `body` — bodies quote task and complaint text, so they carry copies of the above | Everyone | L | 90 days, once read |
| `push_devices` | `token` — an FCM registration token, a stable identifier for one physical handset — plus `user_id`, `platform`, `created_at`, `last_seen_at`. Created by `db/migrations/2026-09-12-notifications-and-rent-due.sql`, not `db/schema.sql`. The token is shared with Google on every send (§7), and it links a named person to a device | Everyone who signs in on a phone and allows notifications | M | **Released at sign-out** — `push_service.stop()` calls `unregister_push_device()`. Any row not seen for **90 days** is pruned by `app.send_rent_reminders()`, so an uninstalled or sold handset ages out without anyone acting |
| `hostels` | `address`, `owner_user_id`, `rules` | Owner / business | L | Life of the tenant |
| `subscriptions` | `owner_user_id`, `amount`, `notes` | Owner | M | Kept indefinitely — commercial record (§5) |
| `audit_log` | `actor_user_id`, `target_id`, **`ip`**, **`user_agent`**, `meta` | Everyone who signs in | M | 365 days; `ip`/`user_agent` nulled at 90 days ([`logging-and-monitoring.md`](./logging-and-monitoring.md) §4) |
| `app.rate_limits` | SHA-256 hashed keys only — never a clear IP or identifier (`lib/rate-limit.ts`) | Pseudonymous | L | 24 hours |
| `security_alerts` | `actor_user_id`, **`ip`**, `summary`, `details` — a detection references the person it fired on | Everyone who signs in | M | Acknowledged: 365 days. **Unacknowledged: retained indefinitely** — an open alert is an open investigation |
| `online_payments` | A link to the resident or owner, the property, the month or plan, `amount_paise`, Cashfree's and the bank's references, `mode`, the payment session, what Cashfree paid out and its fee, refund, split and dispute details. **No name, card number, payer UPI ID, CVV or bank account**: those are entered in the payment app or on Cashfree's own page and never reach this server | People who pay online | M | Kept indefinitely — it evidences a payment, so it follows the accounting retention in §5.2 rather than the shorter operational periods. The link to the person is removed when their record is erased |
| `online_payouts` | Each transfer of collected rent to an owner: the property, the owner, `amount_paise`, the bank reference, the date, who recorded it and when the owner confirmed it | Owner / business | M | Kept indefinitely, with the payments it covers (§5.2) |
| `online_send_to` | Where an owner wants their rent sent: a **UPI ID and the name on it**. Seen by that owner and the platform administrators only | Owner / business | M | Until the owner changes it, or the property or the owner's account is deleted. It stops counting as soon as the property has another owner |
| `online_settings` | None — one switch, whether rent is collected for all properties | n/a | — | Permanent |
| `online_routes` | For each property with its own setting: the owner, the route and the owner's Cashfree vendor ID. The PAN, KYC papers and bank details behind that ID are at Cashfree, not here | Owner / business | L | Life of the tenant |
| `legal_acceptances` | `user_id`, `version`, `accepted_at`, `surface`, `app_version` — who agreed to which published version of the Terms + Privacy pair, and when. **Deliberately no `ip` and no `user_agent`** | Everyone who signs in | L | **With the account.** `on delete cascade` from `users`, so erasing a person erases their consent in the same statement. **Must not be swept on a time basis** — it is the lawful basis for everything else in this table ([`legal-consent.md`](./legal-consent.md) §2.2) |
| `legal_versions` | None — published document text and URLs | n/a | — | Permanent. Target of a foreign key from every acceptance |
| `floors` | None — structural only (`hostel_id`, floor number) | n/a | — | Life of the tenant |
| `rooms` | None directly, but `room_id` links a resident to a physical location via `beds`/`students` | n/a (indirect) | L | Life of the tenant |

### 4.2 Supabase Auth (`auth.users`, not an application table)

Email or synthetic email, phone, **bcrypt password hash** (never held by the application), TOTP
factors, sign-in timestamps, `app_metadata` (`must_change_password`, `hostel_id`). Managed by
Supabase; reachable only through the Auth Admin API with the service-role key. Deleting an auth user
cascades the `public.users` row (`id uuid primary key references auth.users(id) on delete cascade`).

Students authenticate by **phone**, mapped to a synthetic email (`THREAT-MODEL.md` §4) — so a
resident's phone number is also an authentication identifier, which is why changing it is an account
operation and not a profile edit.

### 4.3 Storage buckets — all private (`lib/storage.ts`)

| Bucket | Contents | Sens. | Signed-URL TTL |
|---|---|---|---|
| `student-docs` | **Resident photo and ID-proof scan** — the highest-value data in the system | **H** | 15 min |
| `receipts` | Expense receipts; may show third-party names and account details | M | 30 min |
| `complaint-photos` | Photos attached to complaints; may show people or interiors | M | 30 min |

Object keys are `<hostelId>/<folder>/<uuid>.<ext>`; `isPathInHostel()` refuses anything else, and
declared MIME types are ignored in favour of magic-byte sniffing. Documents are served
`Content-Disposition: attachment` so a PDF cannot render inside the viewer's origin
(`SECURITY.md` §3.3 item 6).

### 4.4 A specific warning about ID proofs

`students.id_proof_type` is an unconstrained `text` column, so nothing stops a warden uploading an
**Aadhaar** copy. Aadhaar is governed by its own statute and UIDAI guidance, which restricts storing
copies of the Aadhaar letter. Two recommendations, neither of which this document can implement on
its own:

1. Prefer a non-Aadhaar ID for residence verification, or a **masked** Aadhaar where one is
   unavoidable.
2. Consider verifying at registration and **storing only `id_proof_type` and the last four digits**,
   rather than the scan. It removes the single highest-consequence asset in the system. The schema
   already supports this — leave `id_proof_url` null.

Until that decision is taken, `student-docs` is the asset that sets the severity floor for any
incident touching a hostel ([`incident-response.md`](./incident-response.md) §1).

---

## 5. Lawful basis and retention

### 5.1 Lawful basis

DPDP §4 permits processing on **consent** or on one of the narrow "certain legitimate uses" in §7.
Unlike the GDPR, **there is no general "necessary for a contract" basis**, so the practical position
is:

- **Residents:** notice + consent at registration, taken by the hostel operator (§2). §7(a) — data
  voluntarily provided for a specified purpose — may cover part of it, but a resident handing details
  to a warden who types them in is a weaker fit than an explicit signed notice. Do not rely on it
  without advice.
- **Staff and owners:** employment / commercial relationship, again with notice.
- **Visitors:** the weakest link in the whole inventory. A visitor's name and phone are recorded by a
  warden; the visitor gets no notice and has no relationship with Apnivaas. **The tenant must display
  a visible notice at the visitor log point** saying what is recorded, why, and for how long. Add this
  to the onboarding checklist.
- **`audit_log`:** Apnivaas's own security purpose. It is retained for the shortest period that
  supports investigation and legal duty, and identifying columns age out first
  ([`logging-and-monitoring.md`](./logging-and-monitoring.md) §4).

### 5.2 Retention periods

> **RESOLVED 2026-09-04 — the table below, the code and the published policy now agree.**
>
> Four rows used to diverge from the published privacy policy at `/legal/privacy` §7. They were
> settled in the code's direction: `app.apply_retention()` was written to the shorter periods, the
> policy page was rewritten to publish exactly those, and this table was brought to the same numbers.
>
> | Data | What this table used to say | What the code enforces and the policy publishes |
> |---|---|---|
> | Vacated resident record (+ photo and ID scan) | 12 months | **1 month after check-out**, deferred and cancellable |
> | Complaints + `complaint_events` | 12 months after resolution | **2 months after they are raised**, resolved or not |
> | `announcements` | 24 months | **2 months** |
> | `fee_payments` and the other financial records | 8 years | **Kept indefinitely** |
>
> Complaints age from `created_at` and not from `resolved_at` deliberately: ageing from resolution
> would let a hostel defeat the policy by never pressing "Resolved", and the rows a resident most
> wants gone are exactly the ones nobody closed. The comment above `app.apply_retention()` in
> `db/schema.sql` says so in those terms.
>
> **The policy is the promise the world can read, so it is the one that binds**, and a published
> policy that overstates what is deleted is precisely the violation
> [`play-submission-pack.md`](./play-submission-pack.md) §7.1 warns about. That is why the rule from
> here is symmetrical: anything added to the job must be added to the policy page in the same change,
> and anything the page promises must be in the job. Background in
> [`legal-consent.md`](./legal-consent.md) §7 item 1.

Storage limitation means keeping data no longer than the purpose needs. These are defaults; a tenant's
own statutory duties override them upward, never downward.

| Data | Default | Reasoning |
|---|---|---|
| Active resident record | Life of the residency | Purpose is live |
| Vacated resident (`students` + linked `users` + child rows) | **1 month after check-out**, then erased by `app.erase_student()` (§6) | Check-out sets `erasure_due_at` to a month out. That month covers a deposit dispute and the ordinary case of a resident who comes back; a re-admission inside it cancels the erasure |
| **ID-proof scan and photo** (`student-docs`) | Retired with the record, at the same one-month mark | Highest consequence, lowest ongoing purpose. `app.erase_student()` enqueues both keys in `app.storage_erasures` *before* it empties the row, because dropping the row first loses the key |
| `visitors` | With the resident record — 1 month after check-out | Safety and dispute purpose is short-lived, and it is a movement log about third parties. It runs on no clock of its own: `app.erase_student()` deletes it |
| `leaves` | With the resident record — 1 month after check-out | Free-text reasons carry sensitive context. Deleted by `app.erase_student()` alongside that resident's complaints and visitors |
| `complaints` + `complaint_events` | **2 months after they are raised**, resolved or not | Pattern detection and dispute. Ageing from resolution would let an unclosed complaint outlive the policy |
| `fee_payments`, `expenses`, `revenues`, `subscriptions` | **Kept indefinitely** | Indian tax and company-law record-keeping periods differ by entity type and are longer than any privacy-driven period. `fee_payments` is deliberately absent from `app.apply_retention()`. **Do not delete financial records on a privacy schedule** — where a former resident must be removed, anonymise the student and leave the ledger (§6.4) |
| `notifications` | 90 days, once read | Transient UI state that quotes other records. An unread notification is not swept — it has not done its job yet |
| `announcements` | 2 months | "Notices", in the owner's words. Soft-deleted ones go too: `deleted_at` was a retraction from the feed, not an erasure |
| `tasks`, `menus` | Life of the tenant | Deliberately not aged. A task names the staff member it was assigned to, and deleting it while that person still works there erases the hostel's own operating history |
| `app.rate_limits` | 24 hours | Hashed counters with no identifier in them; they stop being useful the moment their window closes |
| `audit_log` | 365 days; `ip`/`user_agent` nulled at 90 days | [`logging-and-monitoring.md`](./logging-and-monitoring.md) §4 — and note the CERT-In 180-day floor discussed there |

**These are automated.** `app.apply_retention()` (`db/schema.sql`) is scheduled as the pg_cron job
`hostelpro-retention` and runs nightly at **03:15 UTC**. One pass does all of it: pseudonymises
`audit_log` rows older than 90 days and deletes them at 365; deletes acknowledged `security_alerts`
at 365 days; sweeps `app.rate_limits` at 24 hours; deletes read `notifications` at 90 days; queues
complaint photos and then deletes `complaint_events`, `complaints` and `announcements` at 2 months
from creation; and erases every departed resident whose `erasure_due_at` has passed, up to 500 a
night, by calling `app.erase_student()`. It returns one row per step with a count, so a run is
readable rather than silent.

**What is not automatic is the files.** Supabase installs `storage.protect_delete()` as a trigger on
`storage.objects`, so SQL cannot delete an object at all — Postgres can only record the obligation.
Every key the job or an erasure retires is enqueued in `app.storage_erasures`, and the job's last
step reports the undrained depth instead of deleting anything. Draining needs the service role, which
is why it lives in the `storage-erasure` Edge Function
(`supabase/functions/storage-erasure/index.ts`) rather than in the database: a permanently readable
service-role key sitting where any `security definer` function can reach it would be a worse privacy
problem than the one it solves. **Nothing in this repository schedules that function.**
The live `cron.job` table has an `apnivaas-drain-storage-erasures` job, which is not the same thing as a job
in version control. Confirm it is
running, and watch the queue-depth number: a count that climbs every night means erasures are half
done — the records gone and the ID scans still in the bucket.

**A conflict you will hit, but only on the hard-delete fallback:** a former resident's fee ledger
must survive for the accounting period, while their guardian's phone and permanent address should
not. `fee_payments` references `student_id` with `on delete cascade`, so deleting the student
**deletes the fee history too**. That is the `delete from public.students` in §6.3 step 4, not the
shipped warden-initiated path: `app.erase_student()` empties the `students` row and stamps
`erased_at` rather than deleting it, precisely so the ledger keeps hanging off the id. Where a row
really must be deleted and a financial record must survive, the resolution is §6.4 — anonymise
rather than delete.

---

## 6. Data-subject requests and erasure

DPDP gives a Data Principal rights to information about processing, correction and completion, and
erasure. Requests come to the **hostel operator** (the Fiduciary); Apnivaas executes them.

Log every request in an ops record with: who asked, how identity was verified, what was done, when.
Acknowledge within **72 hours** and complete within **30 days** as an operating standard, and confirm
the statutory period against the current DPDP Rules.

**Verify identity before acting**, and do it out of band — an "erase my data" request is also a
denial-of-service against the requester if someone else sends it. For a resident, the warden knows
them by sight; use that.

### 6.1 Access — give a copy

Run as the service role in the SQL editor. Redact `recorded_by` / `decided_by` / `logged_by` before
sending: those identify staff members, who are separate Data Principals.

```sql
-- Resolve the person first, and check there is exactly one
select id, hostel_id, user_id, full_name, phone, status, vacated_at
from public.students where phone = '<phone>';

-- The record itself
select full_name, phone, email, guardian_name, guardian_phone, permanent_address,
       id_proof_type, date_of_joining, monthly_fee, status, vacated_at
from public.students where id = '<student-uuid>';

select period_month, amount_due, amount_paid, status, paid_on, mode, notes
from public.fee_payments where student_id = '<student-uuid>' order by period_month;

select created_at, category, title, description, status, resolved_at, resolution_note
from public.complaints where student_id = '<student-uuid>' order by created_at;

select from_date, to_date, reason, status, decided_at, decision_note
from public.leaves where student_id = '<student-uuid>' order by from_date;

select check_in_at, check_out_at, visitor_name, visitor_phone, relation
from public.visitors where student_id = '<student-uuid>' order by check_in_at;

-- Their own account activity (not other people's)
select at, action, target_type, ip, user_agent
from public.audit_log where actor_user_id = '<their users.id>' order by at;
```

Files: download `students.photo_url` and `students.id_proof_url` from `student-docs`, plus any
`complaints.photo_url` from `complaint-photos`.

### 6.2 Correction

Do it **through the app**, not by SQL: Warden → the student's record. The write is validated, tenancy
guards fire, and it is audited. A direct `update` leaves no trail and bypasses
`students_identity_guard`.

### 6.3 Erasure — the runbook

> **Status: erasure ships in the app. The SQL below is the fallback, and it has never been run.**
>
> **The shipped path.** A warden or owner schedules an erasure from the Flutter app, not by SQL.
> `public.wd_request_student_erasure(uuid)` and `public.wd_cancel_student_erasure(uuid)` are
> `security definer`, gated on `app.has_role_in(hostel, 'warden', 'owner')`, and granted to
> `authenticated` (`db/schema.sql`); `WardenRepository.requestErasure` and `.cancelErasure`
> (`apnivaas_app/lib/features/warden/data/warden_repository.dart`) call them. In the ordinary case
> nobody has to remember: `public.wd_vacate_student()` raises the request in the same statement as
> the check-out, so checking a resident out schedules their erasure.
>
> **One month, and cancellable.** Two functions can put the date there: `wd_vacate_student()`
> does it as part of checking somebody out, and `wd_request_student_erasure()` is the way to do
> it on its own afterwards. Both write
> `erasure_requested_at`, `erasure_due_at` — `now() + interval '1 month'` — and
> `erasure_requested_by` through a `coalesce()`, so a second call leaves a clock that is already
> running alone and returns the date the row already carries rather than pushing the deadline out.
> `wd_request_student_erasure()` additionally refuses a resident who is not yet `'vacated'` — the
> other one is what vacates them — and both refuse a row that has already been erased.
> `wd_cancel_student_erasure()` does the opposite: it withdraws a pending request, nulling all three
> of those columns, and refuses if nothing is scheduled or the record has already been erased.
> Both write an `audit_log` row. Re-admitting the resident inside that month withdraws the request
> automatically — the `app.students_erasure_guard` trigger clears those columns when a vacated
> row moves off `'vacated'` — which is the case the deferral exists for. Once `erased_at` is set
> the same guard refuses to bring the row back into service at all. The nightly job then calls
> `app.erase_student()` on whatever has come due (§5.2), which deletes that resident's complaints,
> leaves and visitors, queues their photo and ID scan for erasure from storage, empties the
> `students` row rather than deleting it, and deletes the login.
>
> **When the SQL below is still the answer.** `students_delete` is service-role only
> (`db/rls-policies.sql`), so a hard delete cannot be done from the app — by design (`CLAUDE_2.md`
> §4.10, no hard deletes). Reach for these steps only where the shipped path cannot: a request that
> must be honoured before the month is up; a hostel whose subscription has lapsed, since
> `wd_request_student_erasure` is gated on `app.hostel_writable()` and the cancel deliberately is
> not; or a staff or owner account, which the resident path does not cover. This procedure has
> **not** been run against the production database — dry-run it on a Supabase branch or a seeded copy
> and record the result here before using it on a real person's data.

**Step 0 — decide erase vs. anonymise.** If any financial record must survive its statutory period
(§5.2), go to §6.4 instead. Deleting the student cascades the fee ledger with it.

**Step 1 — vacate through the app first.** Warden → Vacate. This sets `students.status = 'vacated'`,
deactivates the linked account, frees the bed correctly through the `students_bed_guard` /
`students_bed_sync` triggers, and — in the same `update` — raises the erasure request:
`wd_vacate_student()` writes `erasure_requested_at`, `erasure_due_at` a month out and
`erasure_requested_by` through a `coalesce()`, so a second check-out does not reset a clock that is
already running, and a row already carrying `erased_at` is left alone. A deletion is therefore
scheduled from this point on whether or not you go on with the steps below. Doing it by SQL risks
leaving `beds` inconsistent.

**Step 2 — capture the storage paths before the rows are gone.**

```sql
select s.id, s.user_id, s.photo_url, s.id_proof_url,
       (select array_agg(c.photo_url) from public.complaints c
         where c.student_id = s.id and c.photo_url is not null) as complaint_photos
from public.students s where s.id = '<student-uuid>';
```

**Step 3 — delete the objects** from `student-docs` and `complaint-photos` (Supabase Dashboard →
Storage, or `removeFromBucket()` in `lib/storage.ts`). Do this **before** the rows, or the keys are
lost and the files become unreferenced and immortal.

**Step 4 — delete the student row.** In a transaction, and check the counts before committing:

```sql
begin;
delete from public.students where id = '<student-uuid>';
-- Cascades: fee_payments, complaints (-> complaint_events), leaves, visitors.
-- Sets beds.student_id to null.
commit;
```

**Step 5 — delete the login.** Use the Auth Admin API (`auth.admin.deleteUser(userId)`); the
`public.users` row cascades from `auth.users`. If a foreign key blocks it — the `users` row is
referenced without cascade by `created_by`, `recorded_by`, `decided_by`, `logged_by`, `uploaded_by`,
`updated_by`, `actor_user_id`, `author_user_id`, `assigned_to` — **do not force it.** Anonymise the
`users` row instead (§6.4). A former resident is unlikely to be referenced by those columns; a former
staff member always is.

**Step 6 — leave `audit_log` alone.** `actor_user_id` carries **no foreign key** to `users`
(verified in `db/schema.sql`), so the trail survives erasure intact. This is deliberate: the audit
record is held on a separate legal basis (security, and a legal duty to be able to investigate), it
identifies a UUID rather than a name once the account is gone, and its own retention clock (§4.1)
disposes of it. Deleting audit rows to satisfy an erasure request destroys the evidence needed for
the next breach notification.

**Step 7 — record it** in the request log: what was deleted, what was retained and on what basis,
who ran it, when.

### 6.4 Anonymisation — when erasure would destroy a required record

Keep the row, remove the person from it:

```sql
begin;
update public.students set
  full_name         = 'Erased resident',
  phone             = 'erased-' || left(md5(id::text), 12),  -- unique: a partial index covers phone
  email             = null,
  photo_url         = null,
  guardian_name     = null,
  guardian_phone    = null,
  permanent_address = null,
  id_proof_type     = null,
  id_proof_url      = null
where id = '<student-uuid>';

update public.users set
  full_name = 'Erased user', email = null, phone = null
where id = '<their users.id>';
commit;
```

Note the `phone` value: `students_phone_active_key` is a unique index on `phone` where
`status <> 'vacated'`, so a constant would collide across multiple erasures. Delete the storage
objects (§6.3 step 3) separately — nulling the URL does not remove the file.

Then check the free-text fields for names the structured columns do not cover: `fee_payments.notes`,
`complaints.description` and `resolution_note`, `leaves.reason`, `expenses.note`. **Free text is where
anonymisation quietly fails.**

### 6.5 What Apnivaas cannot do

- **Delete from backups.** Backups are point-in-time snapshots and are not selectively editable. The
  honest position, which should be in the tenant notice: erased data disappears from backups when
  those backups age out; it is not restored into live systems; and **any restore must be followed by
  re-running the erasure**, because a restore resurrects deleted rows. **The retention period is 90
  days**: the nightly encrypted dump is kept as a GitHub Actions artifact for 90 days
  ([`backup-and-dr.md`](./backup-and-dr.md)), and 90 days is what the published privacy policy
  already tells residents (`app/legal/privacy/page.tsx`, and the account-deletion page).
- **Erase from vendor platform logs.** Supabase Auth logs and Vercel access logs are outside our
  control; they age out on the vendors' schedules (§7).
- **Un-send a notification, or erase one from a phone.** A push notification's **title and body**
  are sent to Google's Firebase Cloud Messaging and delivered into the device's notification tray,
  where a copy sits outside the application and outside this database until the person dismisses
  it. Deleting the `notifications` row removes it from the in-app list and changes nothing on the
  lock screen. Account email — a confirmation link, a password reset — leaves by the same kind of
  route, through Google's mail service. There is still no SMS channel and no marketing message of
  any kind, but the design is no longer in-app only: write notification titles and bodies on the
  assumption that they will be read on a locked phone by whoever is holding it.

---

## 7. Sub-processors and data location

| Sub-processor | Purpose | Data | Notes |
|---|---|---|---|
| **Supabase** | Postgres, Auth, private Storage | Everything in §4 | Project `nimxvgzscbanhtvgnjll`. Holds the bcrypt password hashes; the app never does |
| **Vercel** | Application hosting, edge, runtime and access logs | Requests, IPs, user-agents; the runtime `console.error` output in [`logging-and-monitoring.md`](./logging-and-monitoring.md) §3.4 | Project `dhrishta/hostelpro`. Holds `SUPABASE_SERVICE_ROLE_KEY` as an encrypted env var |
| **GitHub** | Source and CI | Source code only — no resident data | `.github/workflows/security.yml` runs without secrets |
| **Cashfree Payments India Private Limited** | Online rent and plan payments, only when a person chooses to pay online | The payer's name, email and phone, the amount and an order reference, plus the payment details they enter with it. Its library in the Android app also sends the phone's model, system version and network type, the steps of the payment and its own errors. For an owner with a vendor account: name, contact, PAN, KYC and bank details | We receive back only the result, Cashfree's and the bank's references, the method and the state of the split. A resident who pays cash at the desk is never sent to Cashfree at all |
| **Google** | Two separate jobs: **account email** through the SMTP sender behind Supabase Auth, and **push notification delivery** through Firebase Cloud Messaging | For email: the address, and the contents of a confirmation link or a password reset. For FCM: the `push_devices.token` of each target handset, plus the **title and body** of every notification — which name the hostel and quote the amount or the subject | The only sub-processor that receives notification *content*, and the reason §6.5 says a delivered notification cannot be recalled. `supabase/functions/push-send/index.ts` mints a service-account access token and posts one message per device. No marketing email is ever sent |

**That is the complete list — five.** It is verifiable rather than asserted: Google is the only
messaging provider, and it carries nothing but account email and notification content; there is no
analytics vendor, no AI/LLM integration and no second backend; and the production dependencies in
`package.json` contain **no analytics, telemetry, error-reporting or session-replay package** —
verified by reading the list.

Six outbound HTTP destinations exist, none of them built from user input. One is from the Next.js
server: `app/api/health/route.ts` → the Supabase health URL. One is from the Edge Functions:
`_shared/cashfree.ts` → Cashfree's API, which is asked about orders, payments, refunds and splits. One is from Postgres and carries no data: the `hostelpro-keepwarm` cron job → our own
`/api/health` on Vercel. **The remaining three are the notification path, and they are the ones
that move personal data:** `app.notifications_dispatch_push()` → the `push-send` Edge Function over
`pg_net`, then, inside that function, → `https://oauth2.googleapis.com/token` for a service-account
access token and → `https://fcm.googleapis.com/v1/projects/<id>/messages:send` carrying the device
token together with the notification's title and body. To pay on the website, the payer's browser
leaves for Cashfree's own page. Cashfree's checkout script opens it. It is loaded from
`sdk.cashfree.com` when the payer presses Pay, and `lib/security-headers.ts` allows forms and
frames to `cashfree.com` only.

Supabase and Vercel are the trust root: a compromise of either is total, and the mitigations are
least-privilege keys and the ability to rotate (`THREAT-MODEL.md` §6D).

### 7.1 Data location — Supabase answered, Vercel still open

**Supabase runs in `ap-southeast-1` — Singapore.** [`server-health.md`](./server-health.md) records
it for project `nimxvgzscbanhtvgnjll`, and it is already published to the world: the privacy policy's
sub-processor table names the region (`app/legal/privacy/page.tsx` §6). So the database, Auth and all
three private buckets — every resident record, every ID-proof scan, every password hash — sit in
Singapore, outside India.

**Where the Vercel functions run is still unrecorded**, and it is the only half of this question left
open. Find it out and write it here:

```
Vercel Dashboard -> Project Settings -> Functions -> Region: ____________
```

It matters for two separate reasons:

1. **CERT-In** directions require ICT system logs to be maintained within Indian jurisdiction for a
   rolling 180 days ([`incident-response.md`](./incident-response.md) §6.4). The logs that carry IP
   and user-agent are in both places — `audit_log` in Singapore, request logs wherever Vercel runs —
   so neither answer on its own settles it. Whether the directions bind an operation of this size,
   and whether Singapore satisfies them, needs legal input.
2. **Tenant expectation.** Indian hostel operators will ask where residents' ID proofs are stored.
   That one now has a fact for an answer: Singapore.

DPDP permits cross-border transfer except to countries the Central Government restricts. Check the
current restricted list against Singapore, and against the Vercel region once it is filled in.

---

## 8. Data minimisation already in place

Worth recording, because these are the decisions that reduce how much §6 ever has to do.

| Decision | Where | Effect |
|---|---|---|
| No date of birth or age collected | `db/schema.sql` — verified absent | One fewer identifier; §3 discusses the trade-off |
| Roommates expose **name and phone only** | `st_my_roommates()` (`photo_url` removed — `SECURITY.md` §3.7 item 18) | A resident cannot build a photo directory of the hostel |
| Students see only their own room's beds | `beds_select` (`SECURITY.md` §3.7 item 17) | No mapping of occupied beds to other residents' account UUIDs |
| The Manager cannot read resident data at all | `db/rls-policies.sql` ([`access-control.md`](./access-control.md) §3.1) | An entire role removed from the resident-PII blast radius |
| Login identifiers hashed in logs and rate-limit keys | `hashIdentifier()`, `hashKey()` | Emails and phones are not stored in security telemetry |
| Password hashes never touch the application | Supabase Auth | Database compromise does not yield credentials (`THREAT-MODEL.md` §6C) |
| No analytics, telemetry or error reporter | `package.json` — verified | Nothing leaves the five sub-processors in §7 |
| Private buckets + short-lived signed URLs | `lib/storage.ts` | No durable public link to an ID proof can exist |

**Known counter-example, recorded honestly:** `select("*")` is used in roughly 20 queries. All are
RLS-scoped and none of these tables hold secrets, but it over-fetches columns into the RSC payload —
an open Low in `SECURITY.md` §5, to be narrowed when those queries are next touched. Over-fetching is
a minimisation failure even when it is not an access-control failure.

---

## 9. Before onboarding a real tenant

A checklist, not a wish list. Each item has a home in this document or a companion.

1. **Tenant data-processing contract** in place (§2). Blocking.
2. **Resident consent notice** drafted by the hostel operator, and a **visitor notice** displayed at
   the log point (§5.1). Blocking.
3. **Children decision** taken and recorded (§3).
4. **ID-proof policy** decided — store the scan, or type + last four only (§4.4).
5. **Vercel function region** established and written into §7.1 — Supabase is already recorded there
   as `ap-southeast-1`, Singapore — with the CERT-In question answered.
6. **`audit_log` retention job** verified as running
   ([`logging-and-monitoring.md`](./logging-and-monitoring.md) §4).
7. **Erasure runbook dry-run** on a branch, and §6.3 updated with the result.
8. **`app.storage_erasures` drain** confirmed to be running and its queue depth on somebody's screen
   (§5.2), with a named owner. The nightly job schedules the records; nothing in this repository
   deletes the files.
9. **Service-role key rotated** ([`incident-response.md`](./incident-response.md) §4.5, which
   carries both the procedure and the reason this is on the list — the key has been used from a
   developer workstation throughout the build. Read the login-outage warning first).
10. **Leaked-password protection enabled** and `MFA_REQUIRED_ROLES` set
    ([`access-control.md`](./access-control.md) §5.2).
11. **Incident contact table filled in** ([`incident-response.md`](./incident-response.md) §2).
12. **Independent penetration test** commissioned — `SECURITY.md` §6 is explicit that a green suite
    is not proof of absence.
