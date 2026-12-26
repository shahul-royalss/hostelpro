-- UNDO 2026-12-27-legal-version-collect.sql. Only while nobody has accepted 2026-12-27.
delete from public.legal_versions v
 where v.version = '2026-12-27'
   and not exists (select 1 from public.legal_acceptances a where a.version = v.version);
