-- THE LEGAL VERSION FOR PAYU (2026-12-23). Every online payment goes through PayU.
--
-- WHY A ROW AND NOT JUST NEW TEXT. The app's consent gate records an acceptance against
-- kLegalVersion through accept_legal_terms(), which refuses a version this table does not hold.
-- So this must be live before any app build that carries '2026-12-23' reaches anybody, and the
-- website pages at these addresses should show the new text by then.
--
-- ADDITIVE: one row. Everybody is asked once more, by builds that carry the new version only.
begin;
insert into public.legal_versions (version, effective_at, terms_url, privacy_url, summary)
values (
  '2026-12-23', '2026-12-22 18:30:00+00',
  'https://apnivaas.vercel.app/legal/terms',
  'https://apnivaas.vercel.app/legal/privacy',
  'Online payments go through PayU. A month is marked paid once PayU confirms the payment to our '
  'server, and the full rent goes to the owner: into the owner''s own PayU account or, where PayU has '
  'approved it, through ShaReshi Tech to the owner''s UPI ID. A payment made twice is returned. '
  'Apnivaas is also for flats and houses, shops and offices, and societies and groups, and asks one '
  'question when somebody joins one. Tenants no longer enter payment references.')
on conflict (version) do nothing;
commit;
