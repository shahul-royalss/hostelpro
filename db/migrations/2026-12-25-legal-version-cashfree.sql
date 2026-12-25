-- THE LEGAL VERSION FOR PAYMENTS THROUGH CASHFREE ONLY (2026-12-25).
--
-- WHY A ROW AND NOT JUST NEW TEXT. The app's consent gate records an acceptance against
-- kLegalVersion through accept_legal_terms(), which refuses a version this table does not hold.
-- So this must be live before any app build that carries '2026-12-25' reaches anybody, and the
-- website pages at these addresses should show the new text by then.
--
-- ADDITIVE: one row. Everybody is asked once more, by builds that carry the new version only.
begin;
insert into public.legal_versions (version, effective_at, terms_url, privacy_url, summary)
values (
  '2026-12-25', '2026-12-24 18:30:00+00',
  'https://apnivaas.vercel.app/legal/terms',
  'https://apnivaas.vercel.app/legal/privacy',
  'Online payments now go through one company only: Cashfree Payments India Private Limited. It receives '
  'the payer''s name, phone number, e-mail address, the amount and the payment details, so that it can take '
  'the payment. Rent goes to the owner''s own account, or to the business that runs the property. A month is '
  'marked paid only when Cashfree confirms the payment to our server. The free way to pay an owner''s UPI ID '
  'and the earlier payment companies are no longer used.')
on conflict (version) do nothing;
commit;
