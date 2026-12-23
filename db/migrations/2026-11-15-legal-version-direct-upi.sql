-- Apply with the direct-owner UPI migration and updated public Terms/Privacy pages,
-- before releasing any client that records consent for this version.
insert into public.legal_versions(version,effective_at,terms_url,privacy_url,summary)
values('2026-11-15','2026-11-14 18:30:00+00',
  'https://hostelpro-three.vercel.app/legal/terms',
  'https://hostelpro-three.vercel.app/legal/privacy',
  'Owners can receive rent directly to their own UPI ID. Tenants submit a payment reference and UTR; owners '
  'match it to a bank credit before rent is marked paid. Apnivaas records bank credit amounts, dates and '
  'statement references, plus refund or reversal records. Raw CSV statement files stay on the owner device. '
  'The receiving UPI ID is owner-entered and not independently verified.')
on conflict(version) do update set effective_at=excluded.effective_at,terms_url=excluded.terms_url,
  privacy_url=excluded.privacy_url,summary=excluded.summary;
