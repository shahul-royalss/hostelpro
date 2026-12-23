-- THE LEGAL VERSION FOR FREE RENT TO THE OWNER'S UPI ID (2026-12-24).
--
-- WHY A ROW AND NOT JUST NEW TEXT. The app's consent gate records an acceptance against
-- kLegalVersion through accept_legal_terms(), which refuses a version this table does not hold.
-- So this must be live before any app build that carries '2026-12-24' reaches anybody, and the
-- website pages at these addresses should show the new text by then.
--
-- ADDITIVE: one row. Everybody is asked once more, by builds that carry the new version only.
begin;
insert into public.legal_versions (version, effective_at, terms_url, privacy_url, summary)
values (
  '2026-12-24', '2026-12-23 18:30:00+00',
  'https://apnivaas.vercel.app/legal/terms',
  'https://apnivaas.vercel.app/legal/privacy',
  'An owner can let tenants pay rent straight to the owner''s UPI ID, without a fee. The money goes from '
  'the tenant to the owner: Apnivaas does not receive, hold or return it. The month is marked paid only '
  'when the owner confirms the payment. We store the amount, the month, the UPI ID shown, the UPI '
  'reference if the tenant types one, the times and the owner''s answer. The app shows the payment apps '
  'on the phone; that list stays on the phone. Payments through PayU stay as they are.')
on conflict (version) do nothing;
commit;
