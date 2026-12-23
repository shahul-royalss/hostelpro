-- The nightly backup (scripts/backup-db.mjs) reads tables as the service role. Without this it leaves
-- out where each property's rent goes and every transfer to an owner. Read only: these tables still
-- change only through the sa_payu_* and ow_payu_* functions.
begin;
grant select on public.payu_routes, public.payu_payouts to service_role;
commit;
