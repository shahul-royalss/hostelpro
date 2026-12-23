-- UNDO 2026-12-23-payu-payments.sql. Only while no online payment has been made: a payment is a money
-- record, so the tables are never dropped with one in them.
--
-- Kept on purpose, because they do not need the payment tables: app.require_payu_admin, the two-step
-- rule in ow_set_upi_settings, the corrected rent reminder and the hourly limit. The first PayU
-- functions (2026-12-20 and 2026-12-21) never took a payment and are not put back.
begin;

do $$ begin
  if exists (select 1 from public.payu_payments) then
    raise exception 'Online payments exist. Keep the tables and take the property off online rent instead.';
  end if;
end $$;

select cron.unschedule('apnivaas-payu-tick');

do $$
declare
  v_reminders text := pg_get_functiondef('app.send_rent_reminders()'::regprocedure);
  v_upi       text := pg_get_functiondef('public.ow_set_upi_settings(uuid, text, text)'::regprocedure);
begin
  v_reminders := regexp_replace(v_reminders, '\s+and not exists \(select 1 from public\.payu_payments pp.*?interval ''1 day''\)', '');
  v_upi := regexp_replace(v_upi, '\s+if v_old is distinct from v_vpa and exists \(select 1 from public\.payu_routes.*?end if;', '');
  if v_reminders like '%payu_payments%' or v_upi like '%payu_routes%' then
    raise exception 'A function changed since this file was written; update it.';
  end if;
  execute v_reminders;
  execute v_upi;
end $$;

drop function
  public.payu_payer(uuid, text), public.payu_open_rent(uuid, text, bigint, text),
  public.payu_open_plan(uuid, uuid, text, text), public.payu_captured(text, bigint, text, text, text),
  public.payu_closed(text, text), public.payu_review(text, text), public.payu_split_result(text, boolean, text),
  public.payu_settled(text, bigint, text, date), public.payu_disputed(text, text), public.payu_claim_due(int),
  public.payu_refund_begin(uuid, text, text), public.payu_refund_result(text, text, bigint, text, text),
  public.sa_payu_routes(), public.sa_set_payu_route(uuid, text, text, text), public.sa_payu_payments(text, int, int, text),
  public.sa_payu_payables(), public.sa_record_payu_payout(text[], text, bigint, date), public.sa_undo_payu_payout(uuid),
  public.sa_payu_close(text, text, boolean), public.sa_payu_overview(), public.ow_payu_payments(uuid, int),
  public.ow_payu_payout_received(uuid), public.st_payu_payments(), public.rent_refunds(uuid, text),
  public.st_online_rent(), public.ow_payu_status(uuid),
  app.payu_tick(), app.payu_needs_admin(public.payu_payments), app.payu_to_send(public.payu_payments), app.payu_returned(text, bigint, text, text),
  app.payu_undecided(public.payu_payments), app.payu_lock(public.payu_payments),
  app.payu_start_plan(public.payu_payments),
  app.payu_post_rent(public.payu_payments), app.payu_json(public.payu_payments),
  app.payu_alert(uuid, text, text, text), app.rupees(bigint), app.require_payu_service();

drop table public.payu_payments;
drop table public.payu_payouts;
drop table public.payu_routes;

commit;
