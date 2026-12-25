-- Removes Razorpay, the first Cashfree tables of November, KaroPay, Collect UPI, the direct-UPI claims and
-- the owners' UPI IDs from the database. Apply last, on its own, after 2026-12-25-cashfree-payments.sql.
-- There is no down file: restore from the export taken before.
--
-- What stays: fee_payments (the rent book, which already holds every payment that was credited),
-- subscriptions and platform_plans.
begin;

do $$
begin
  if to_regclass('public.online_payments') is null then
    raise exception 'Apply 2026-12-25-cashfree-payments.sql first.';
  end if;
  -- Nothing may be dropped while it still holds money that the rent book does not know about.
  if exists (select 1 from public.payment_intents where status = 'captured' and credited_at is null)
     or exists (select 1 from public.payment_refunds where status <> 'failed')
     or exists (select 1 from public.subscription_payments where status = 'paid')
     or exists (select 1 from public.rent_payments)
     or exists (select 1 from public.owner_settlements)
     or exists (select 1 from public.payment_claims)
     or exists (select 1 from public.direct_upi_receipts)
     or exists (select 1 from public.direct_upi_bank_credits) then
    raise exception 'An old payment table holds money that still has to be settled. Nothing was removed.';
  end if;
end $$;

-- ───────────────────────── Functions that read the old tables ─────────────────────────

do $$
declare v text;
begin
  v := pg_get_functiondef('public.me_delete_account()'::regprocedure);
  v := regexp_replace(v, '\n[^\n]*update public\.payment_intents[^\n]*', '');
  execute v;

  v := pg_get_functiondef('app.erase_student(uuid)'::regprocedure);
  v := regexp_replace(v, '\n[^\n]*if to_regclass\(''public\.payment_intents''\)[^\n]*\n[^\n]*\n[^\n]*end if;', '');
  execute v;

  v := pg_get_functiondef('app.mfa_satisfied()'::regprocedure);
  execute replace(v, 'Edge Functions and the Razorpay', 'Edge Functions and the Cashfree');

  v := pg_get_functiondef('public.st_timeline(uuid)'::regprocedure);
  v := regexp_replace(v, '\n    union all\n[^\n]*''upi_claim''.*?from public\.payment_claims[^\n]*', '');
  execute v;
end $$;

create or replace function public.ow_plan_status(p_hostel_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare
  v_hostel public.hostels%rowtype;
  v_sub    public.subscriptions%rowtype;
  v_today  date := app.today();
begin
  if not coalesce(app.owns_hostel(p_hostel_id) or app.is_super_admin(), false) then
    raise exception 'Hostel not found.' using errcode = '42501';
  end if;
  select * into v_hostel from public.hostels h where h.id = p_hostel_id;
  select * into v_sub from public.subscriptions s
   where s.hostel_id = p_hostel_id and s.cancelled_at is null
   order by s.end_date desc, s.created_at desc limit 1;
  return jsonb_build_object(
    'hostel_id',     p_hostel_id,
    'hostel_name',   v_hostel.name,
    'hostel_status', v_hostel.status,
    'state',         case when v_sub.id is null or v_sub.end_date < v_today then 'expired'
                          when v_sub.kind = 'trial' then 'trial'
                          when v_sub.end_date - v_today <= 15 then 'expiring' else 'active' end,
    'plan_kind',     v_sub.kind,
    'start_date',    v_sub.start_date,
    'end_date',      v_sub.end_date,
    'days_left',     case when v_sub.id is null then null else greatest(v_sub.end_date - v_today, 0) end,
    'writable',      coalesce(app.hostel_writable(p_hostel_id), false),
    'last_payment',  (select jsonb_build_object('plan_id', r.plan_id, 'amount_paise', r.amount_paise, 'paid_at', r.captured_at,
                                                'period_start', s.start_date, 'period_end', s.end_date)
                        from public.online_payments r left join public.subscriptions s on s.id = r.subscription_id
                       where r.hostel_id = p_hostel_id and r.purpose = 'plan' and r.posted_at is not null
                         and r.refund_state is distinct from 'done'
                       order by r.captured_at desc limit 1));
end $fn$;

-- ───────────────────────── What goes ─────────────────────────

do $$
begin
  if exists (select 1 from cron.job where jobname = 'apnivaas-cashfree-tick') then
    perform cron.unschedule('apnivaas-cashfree-tick');
  end if;
end $$;

-- Without CASCADE anywhere: a use nobody listed stops the whole file.
drop table public.rent_refunds, public.owner_settlements, public.rent_payments, public.owner_payment_accounts,
  public.payment_webhook_events, public.payment_refunds, public.payment_intents, public.subscription_payments,
  public.direct_upi_adjustments, public.direct_upi_receipts, public.direct_upi_bank_credits, public.direct_upi_attempts,
  public.collect_upi_orders, public.payment_claims, public.hostel_upi_settings;

do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
     where (n.nspname = 'app' and p.proname in ('cashfree_tick', 'claim_json', 'upi_encode', 'upi_uri'))
        or (n.nspname = 'app' and p.proname like 'cf\_%')
        or (n.nspname = 'public' and (p.proname like 'rz\_%' or p.proname like 'svc\_cf\_%' or p.proname like 'cf\_%'
            or p.proname like '%\_direct\_upi%' or p.proname like '%payment\_claim%'
            or p.proname in ('close_unpaid_rent_order', 'hostel_upi_settings', 'ow_set_upi_settings', 'ow_rent_payment_summary', 'sa_set_hostel_payout_account',
                             'st_rent_gateway', 'svc_activate_subscription_payment', 'svc_mark_subscription_payment_failed',
                             'svc_open_subscription_order')))
  loop
    execute 'drop function ' || f.sig;
  end loop;
end $$;

drop type public.payment_intent_status, public.payment_refund_status;

alter table public.hostels
  drop column razorpay_account_id, drop column razorpay_account_linked_at, drop column razorpay_direct_for_owner, drop column rent_gateway;
comment on column public.subscriptions.kind is
  'manual = entered by the Super Admin; trial = the free month from ow_create_first_hostel; paid = a plan bought online.';

commit;
