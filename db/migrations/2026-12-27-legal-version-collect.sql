-- THE LEGAL VERSION FOR RENT COLLECTED THROUGH APNIVAAS (2026-12-27).
--
-- WHY A ROW AND NOT JUST NEW TEXT. The app's consent gate records an acceptance against
-- kLegalVersion through accept_legal_terms(), which refuses a version this table does not hold.
-- So this must be live before any app build that carries '2026-12-27' reaches anybody, and the
-- website pages at these addresses should show the new text by then.
--
-- ADDITIVE: one row. Everybody is asked once more, by builds that carry the new version only.
begin;
insert into public.legal_versions (version, effective_at, terms_url, privacy_url, summary)
values (
  '2026-12-27', '2026-12-26 18:30:00+00',
  'https://apnivaas.vercel.app/legal/terms',
  'https://apnivaas.vercel.app/legal/privacy',
  'Until Cashfree can send rent straight to a property''s owner, ShaReshi Tech receives rent paid in the app '
  'through Cashfree on the owner''s behalf and sends the full rent on to the owner''s UPI ID or bank account, '
  'normally within 2 working days after Cashfree has paid it out. For the tenant a rent counts as paid as soon '
  'as Cashfree confirms it. We store where the owner wants the rent sent, and each transfer with its amount, '
  'date and bank reference.')
on conflict (version) do nothing;
commit;
