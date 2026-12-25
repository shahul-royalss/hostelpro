-- UNDO 2026-12-25-cashfree-payments.sql. Only while no online payment has been made: a payment is a
-- money record, so the table is never dropped with one in it.
--
-- It leaves the database without any online payment. To have PayU and the free UPI rent back, apply
-- 2026-12-23-payu-payments.sql, 2026-12-24-direct-rent.sql and 2026-12-24-free-rent-first.sql after it,
-- in this order. That needs hostel_upi_settings, so it is not possible after
-- 2026-12-26-retire-old-payments.sql.
begin;

do $$ begin
  if exists (select 1 from public.online_payments) then
    raise exception 'Online payments exist. Keep the tables and take the property off online rent instead.';
  end if;
end $$;

select cron.unschedule('apnivaas-payments-tick');

do $$
declare v text := pg_get_functiondef('app.send_rent_reminders()'::regprocedure);
begin
  v := regexp_replace(v, '\s+?and not exists \(select 1 from public\.online_payments pp.*?interval ''1 day''\)', '');
  if v like '%online_payments%' then
    raise exception 'app.send_rent_reminders changed since this file was written; update it.';
  end if;
  execute v;
end $$;

drop function app.require_online_admin(), app.require_online_service(), app.rupees(bigint),
  app.online_alert(uuid, text, text, text), app.online_json(public.online_payments), app.online_post_rent(public.online_payments),
  app.online_start_plan(public.online_payments), app.online_needs_admin(public.online_payments),
  app.online_lock(public.online_payments), app.online_undecided(public.online_payments), app.online_returned(text, bigint, text, text), app.online_tick(),
  public.online_payer(uuid, text), public.online_open_rent(uuid, text, bigint, text),
  public.online_open_plan(uuid, uuid, text, text), public.online_captured(text, bigint, text, text, text),
  public.online_session(text, text), public.online_closed(text, text, boolean), public.online_review(text, text), public.online_split_result(text, boolean, text),
  public.online_disputed(text, text), public.online_claim_due(int),
  public.online_refund_begin(uuid, text, text), public.online_refund_result(text, text, bigint, text, text),
  public.sa_online_routes(), public.sa_set_online_route(uuid, text, text), public.sa_online_payments(text, int, int, text),
  public.sa_online_close(text, text, boolean), public.sa_online_overview(), public.ow_online_payments(uuid, int),
  public.st_online_payments(), public.rent_refunds(uuid, text),
  public.st_online_rent(), public.ow_online_status(uuid), public.st_rent_way();
drop table public.online_payments, public.online_routes;

-- 2026-12-24-direct-rent.sql adds these two again.
alter table if exists public.hostel_upi_settings drop column if exists direct_on, drop column if exists business;

commit;
