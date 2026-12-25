-- Cashfree is the only way to pay online. This file takes out PayU and the free rent to an owner's UPI
-- ID, which never held a payment, and keeps their design: one table for rent and for Apnivaas plans.
--
-- Two facts are stored separately:
--   * the payment: what Cashfree's own server says about it (open, captured, closed, review);
--   * the route: whose bank account the money goes to.
--
-- Rent is posted to the ledger when Cashfree's server reports the order as paid. A page return, a
-- webhook body or a value sent by the app never changes a payment; each one only asks the edge
-- functions to look the order up at Cashfree again.
begin;

-- ───────────────────────── What goes ─────────────────────────

lock table public.payu_payments, public.payu_payouts, public.direct_rents in access exclusive mode;
do $$
begin
  if exists (select 1 from public.payu_payments) or exists (select 1 from public.payu_payouts)
     or exists (select 1 from public.direct_rents) then
    raise exception 'PayU or free UPI rent holds payments. Move them before applying this file.';
  end if;
end $$;

select cron.unschedule('apnivaas-payu-tick');
drop trigger direct_rent_new_owner on public.hostels;

-- ow_set_upi_settings goes here because it reads payu_routes. The UPI IDs themselves stay until
-- 2026-12-26-retire-old-payments.sql.
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'app')
       and (p.proname like '%payu%' or p.proname like '%direct\_rent%'
         or p.proname in ('rent_stay', 'st_rent_way', 'st_online_rent', 'rent_refunds', 'ow_set_upi_settings'))
  loop
    execute 'drop function ' || f.sig;
  end loop;
end $$;

-- Without CASCADE: a use nobody listed stops the whole file.
drop table public.direct_rents, public.payu_payments, public.payu_payouts, public.payu_routes;

-- ───────────────────────── Tables ─────────────────────────

-- Whose bank account a property's rent goes to. No row means the property cannot take online rent.
--   owner  Cashfree sends the full rent to the owner's own account (Easy Split, vendor_id).
--   own    The property belongs to the business that holds the Cashfree account.
-- owner_id is the owner the route was checked for. If the property changes hands the route stops
-- matching and online rent stays off until a Super Admin sets it again.
create table public.online_routes (
  hostel_id uuid primary key references public.hostels(id) on delete cascade,
  owner_id  uuid not null references public.users(id) on delete cascade,
  route     text not null check (route in ('owner', 'own')),
  vendor_id text check (vendor_id ~ '^[A-Za-z0-9_-]{1,50}$'),
  set_by    uuid references public.users(id) on delete set null,
  set_at    timestamptz not null default now(),
  constraint online_route_vendor check ((route = 'owner') = (vendor_id is not null))
);

-- References to people are cleared when a person is erased; the payment itself stays.
create table public.online_payments (
  -- Also Cashfree's order_id.
  txn_id            text primary key
    default ('AP' || left(replace(gen_random_uuid()::text, '-', ''), 22)) check (txn_id ~ '^AP[0-9a-f]{22}$'),
  purpose           text not null check (purpose in ('rent', 'plan')),
  hostel_id         uuid references public.hostels(id) on delete set null,
  student_id        uuid references public.students(id) on delete set null,
  user_id           uuid references public.users(id) on delete set null,
  owner_id          uuid references public.users(id) on delete set null,
  period_month      text check (period_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  plan_id           text references public.platform_plans(id),
  amount_paise      bigint not null check (amount_paise between 100 and 1000000000),
  merchant_digest   text not null check (merchant_digest ~ '^[0-9a-f]{64}$'),
  route             text not null check (route in ('owner', 'own')),
  vendor_id         text,

  state             text not null default 'open' check (state in ('open', 'captured', 'closed', 'review')),
  note              text check (char_length(note) <= 200),
  opened_at         timestamptz not null default now(),
  closed_at         timestamptz,
  next_check_at     timestamptz default (now() + interval '3 minutes'),
  checks            int not null default 0,
  -- Cashfree's payment_session_id. It opens the payment page, so it is given to the payer only.
  session           text check (char_length(session) <= 1000),

  cf_payment_id     text unique check (cf_payment_id ~ '^[A-Za-z0-9_-]{3,40}$'),
  bank_ref          text,
  mode              text,
  captured_at       timestamptz,
  -- Null on a captured payment means the month was already paid: the money has to go back.
  posted_at         timestamptz,
  fee_payment_id    uuid references public.fee_payments(id) on delete set null,
  subscription_id   uuid references public.subscriptions(id) on delete set null,

  split_state       text check (split_state in ('pending', 'done', 'failed')),

  refund_state      text check (refund_state in ('requested', 'done', 'failed')),
  refund_token      text unique,
  refund_request_id text,
  refund_reason     text,
  refund_by         uuid references public.users(id) on delete set null,
  refund_at         timestamptz,
  refunded_paise    bigint not null default 0,
  refunded_at       timestamptz,
  disputed_at       timestamptz,
  dispute_note      text,

  constraint online_captured_shape check ((state = 'captured') = (captured_at is not null)),
  constraint online_captured_id    check (state <> 'captured' or cf_payment_id is not null),
  constraint online_refund_amount  check (refunded_paise between 0 and amount_paise),
  constraint online_owner_vendor   check ((route = 'owner') = (vendor_id is not null))
);
create unique index online_one_open_rent on public.online_payments (student_id, period_month)
  where purpose = 'rent' and state in ('open', 'review');
create unique index online_one_open_plan on public.online_payments (hostel_id)
  where purpose = 'plan' and state in ('open', 'review');
create index online_due       on public.online_payments (next_check_at) where next_check_at is not null;
create index online_by_hostel on public.online_payments (hostel_id, captured_at desc);
create index online_by_payer  on public.online_payments (user_id, opened_at desc);

alter table public.online_routes   enable row level security;
alter table public.online_payments enable row level security;
-- No policies: people read these through the functions below, which check who is asking.
revoke all on public.online_routes, public.online_payments from public, anon, authenticated, service_role;
grant select on public.online_routes, public.online_payments to service_role;

-- ───────────────────────── Shared helpers ─────────────────────────

create function app.require_online_admin()
returns void language plpgsql stable security definer set search_path = '' as $fn$
begin
  if auth.uid() is null or auth.jwt() ->> 'aal' is distinct from 'aal2'
    or app.is_super_admin() is not true or not exists (
      select 1 from public.users u where u.id = auth.uid()
         and u.role = 'super_admin' and u.status = 'active' and u.deleted_at is null) then
    raise exception 'Sign in with your two-step code to manage payments.' using errcode = '42501';
  end if;
end $fn$;

create function app.require_online_service()
returns void language plpgsql stable set search_path = '' as $fn$
begin
  if app.is_service_role() is not true then
    raise exception 'Service access required.' using errcode = '42501';
  end if;
end $fn$;

create or replace function app.rupees(p_paise bigint)
returns text language sql immutable set search_path = '' as $fn$
  select '₹' || trim(to_char(p_paise / 100.0,
    case when p_paise % 100 = 0 then 'FM99,99,99,990' else 'FM99,99,99,990D00' end))
$fn$;

create function app.online_alert(p_hostel uuid, p_title text, p_body text, p_key text)
returns void language sql security definer set search_path = '' as $fn$
  insert into public.notifications (hostel_id, user_id, type, title, body, link, dedupe_key)
  select p_hostel, u.id, 'fee', p_title, p_body, '/super-admin/payments', p_key || ':' || u.id
    from public.users u where u.role = 'super_admin' and u.status = 'active' and u.deleted_at is null
  on conflict (dedupe_key) where dedupe_key is not null do nothing
$fn$;

create function app.online_json(r public.online_payments)
returns jsonb language sql stable set search_path = '' as $fn$
  select jsonb_build_object('state', r.state, 'txn_id', r.txn_id, 'purpose', r.purpose,
    'amount_paise', r.amount_paise, 'month', r.period_month, 'plan_id', r.plan_id, 'hostel_id', r.hostel_id,
    'route', r.route, 'vendor_id', r.vendor_id, 'opened_at', r.opened_at, 'cf_payment_id', r.cf_payment_id,
    'merchant_digest', r.merchant_digest, 'posted', r.posted_at is not null, 'split_state', r.split_state,
    'refund_state', r.refund_state, 'refund_token', r.refund_token, 'refund_at', r.refund_at,
    'refunded_paise', r.refunded_paise, 'captured_at', r.captured_at, 'note', r.note)
$fn$;

-- One lock for everything that changes a tenant's month or a property's plan. Taken before the row.
create function app.online_lock(r public.online_payments)
returns void language sql volatile set search_path = '' as $fn$
  select pg_advisory_xact_lock(hashtextextended(case r.purpose
    when 'plan' then 'subscription:' || r.hostel_id::text else r.student_id::text || ':' || r.period_month end, 0))
$fn$;

-- Money that arrived but is in no rent book and started no plan. A person returns it, or part of it.
-- Until then nobody is asked to pay that month or plan again.
create function app.online_undecided(r public.online_payments)
returns boolean language sql immutable set search_path = '' as $fn$
  select r.state = 'captured' and r.posted_at is null and r.refund_state is distinct from 'requested'
     and r.refunded_paise < r.amount_paise
$fn$;

-- ───────────────────────── Opening a payment (edge functions only) ─────────────────────────

-- The payer's name, phone and e-mail for Cashfree's order. A tenant whose record has no e-mail types one
-- on the pay sheet; it is saved here so they are asked once.
create function public.online_payer(p_user_id uuid, p_email text default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  u       public.users%rowtype;
  s       public.students%rowtype;
  v_email text := lower(nullif(btrim(p_email), ''));
begin
  perform app.require_online_service();
  select * into u from public.users where id = p_user_id and status = 'active' and deleted_at is null;
  if not found then raise exception 'Account not found.' using errcode = '42501'; end if;
  select * into s from public.students st
   where st.user_id = u.id and st.status <> 'vacated' and st.deleted_at is null order by st.created_at desc limit 1;
  if coalesce(nullif(btrim(u.email), ''), nullif(btrim(s.email), '')) is null and v_email is not null
     and s.id is not null and char_length(v_email) <= 150 and v_email ~ '^[^|@\s]+@[^|@\s]+\.[^|@\s]+$' then
    update public.students set email = v_email where id = s.id returning * into s;
  end if;
  return jsonb_build_object('name', u.full_name,
    'email', coalesce(nullif(btrim(u.email), ''), nullif(btrim(s.email), '')),
    'phone', coalesce(nullif(btrim(u.phone), ''), nullif(btrim(s.phone), '')));
end $fn$;

-- With p_expected_paise null this only reports what is owed for the month, or the payment under way.
create function public.online_open_rent(
  p_user_id uuid, p_month text, p_expected_paise bigint, p_merchant_digest text
) returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  s       public.students%rowtype;
  h       public.hostels%rowtype;
  g       public.online_routes%rowtype;
  r       public.online_payments%rowtype;
  v_left  numeric;
  v_paise bigint;
begin
  perform app.require_online_service();
  select st.* into s from public.students st join public.users u on u.id = st.user_id
   where st.user_id = p_user_id and st.status <> 'vacated' and st.deleted_at is null and st.erased_at is null
     and u.role = 'student' and u.status = 'active' and u.deleted_at is null and u.hostel_id = st.hostel_id
   order by st.created_at desc limit 1;
  if not found then return jsonb_build_object('state', 'no_stay'); end if;
  if p_month is null or p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
     or p_month < to_char(s.date_of_joining, 'YYYY-MM')
     or p_month > to_char(app.today() + interval '1 month', 'YYYY-MM') then
    raise exception 'Choose a rent month from your stay.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(s.id::text || ':' || p_month, 0));
  select f.amount_due - f.amount_paid into v_left from public.fee_payments f
   where f.student_id = s.id and f.period_month = p_month;
  if not found then v_left := s.monthly_fee; end if;
  v_paise := round(coalesce(v_left, 0) * 100)::bigint;
  select * into r from public.online_payments
   where student_id = s.id and period_month = p_month and purpose = 'rent' and state in ('open', 'review') for update;
  if found then
    -- route_current: false when the rent would now go to another account than the open order's.
    return app.online_json(r) || jsonb_build_object('due_paise', v_paise, 'route_current', exists (
      select 1 from public.online_routes x join public.hostels ho on ho.id = x.hostel_id and ho.owner_user_id = x.owner_id
       where x.hostel_id = r.hostel_id and x.owner_id = r.owner_id and x.route = r.route
         and x.vendor_id is not distinct from r.vendor_id));
  end if;
  if v_paise < 100 then
    return jsonb_build_object('state', case when coalesce(s.monthly_fee, 0) <= 0 then 'no_rent' else 'paid' end);
  end if;
  if exists (select 1 from public.online_payments p where p.student_id = s.id and p.period_month = p_month
               and p.purpose = 'rent' and app.online_undecided(p)) then
    return jsonb_build_object('state', 'checking', 'amount_paise', v_paise);
  end if;
  select * into h from public.hostels where id = s.hostel_id;
  if app.hostel_writable(h.id) is not true then
    return jsonb_build_object('state', 'plan_ended', 'amount_paise', v_paise);
  end if;
  select * into g from public.online_routes where hostel_id = h.id and owner_id = h.owner_user_id;
  if not found then return jsonb_build_object('state', 'not_ready', 'amount_paise', v_paise); end if;
  if p_expected_paise is null then return jsonb_build_object('state', 'none', 'amount_paise', v_paise); end if;
  if p_expected_paise <> v_paise then return jsonb_build_object('state', 'changed', 'amount_paise', v_paise); end if;

  insert into public.online_payments (purpose, hostel_id, student_id, user_id, owner_id, period_month,
                                    amount_paise, merchant_digest, route, vendor_id)
  values ('rent', h.id, s.id, p_user_id, h.owner_user_id, p_month, v_paise, p_merchant_digest, g.route, g.vendor_id)
  returning * into r;
  return app.online_json(r) || jsonb_build_object('state', 'ready', 'property', h.name);
end $fn$;

create function public.online_open_plan(p_user_id uuid, p_hostel_id uuid, p_plan_id text, p_merchant_digest text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  h public.hostels%rowtype;
  p public.platform_plans%rowtype;
  r public.online_payments%rowtype;
begin
  perform app.require_online_service();
  select ho.* into h from public.hostels ho join public.users u on u.id = ho.owner_user_id
   where ho.id = p_hostel_id and ho.owner_user_id = p_user_id
     and u.role = 'owner' and u.status = 'active' and u.deleted_at is null;
  if not found then raise exception 'Property not found.' using errcode = '42501'; end if;
  if h.status = 'suspended' then return jsonb_build_object('state', 'suspended'); end if;
  perform pg_advisory_xact_lock(hashtextextended('subscription:' || h.id::text, 0));
  select * into r from public.online_payments
   where hostel_id = h.id and purpose = 'plan' and state in ('open', 'review') for update;
  if found then return app.online_json(r) || jsonb_build_object('due_paise', r.amount_paise); end if;
  if exists (select 1 from public.online_payments x where x.hostel_id = h.id and x.purpose = 'plan' and app.online_undecided(x)) then
    return jsonb_build_object('state', 'checking');
  end if;
  if p_plan_id is null then return jsonb_build_object('state', 'none'); end if;
  select * into p from public.platform_plans where id = p_plan_id and active;
  if not found then raise exception 'Choose a plan.' using errcode = '22023'; end if;
  insert into public.online_payments (purpose, hostel_id, user_id, owner_id, plan_id, amount_paise, merchant_digest, route)
  values ('plan', h.id, p_user_id, p_user_id, p.id, p.amount_paise, p_merchant_digest, 'own') returning * into r;
  return app.online_json(r) || jsonb_build_object('state', 'ready', 'property', h.name, 'plan', p.name);
end $fn$;

-- Keeps the session of an order that Cashfree has just opened.
create function public.online_session(p_txn_id text, p_session text)
returns boolean language plpgsql security definer set search_path = '' as $fn$
begin
  perform app.require_online_service();
  update public.online_payments set session = p_session where txn_id = p_txn_id and state = 'open';
  return found;
end $fn$;

-- ───────────────────────── What Cashfree's server said (edge functions only) ─────────────────────────

create function app.online_post_rent(r public.online_payments)
returns uuid language plpgsql security definer set search_path = '' as $fn$
declare
  f     public.fee_payments%rowtype;
  v_fee numeric;
  v_in  bigint := r.amount_paise - r.refunded_paise;
begin
  select s.monthly_fee into v_fee from public.students s where s.id = r.student_id;
  if not found then return null; end if;
  insert into public.fee_payments (hostel_id, student_id, period_month, amount_due, amount_paid)
  values (r.hostel_id, r.student_id, r.period_month, v_fee, 0) on conflict (student_id, period_month) do nothing;
  select * into strict f from public.fee_payments
   where student_id = r.student_id and period_month = r.period_month for update;
  if round((f.amount_due - f.amount_paid) * 100)::bigint < v_in then return null; end if;
  -- The ledger's own trigger tells the tenant and the owner.
  update public.fee_payments set
      amount_paid = amount_paid + v_in / 100.0,
      paid_on     = app.today(),
      mode        = (case when coalesce(r.mode, 'UPI') ~* 'upi|qr' then 'upi' else 'bank' end)::public.payment_mode,
      notes       = left(concat_ws(chr(10), nullif(notes, ''), 'Paid online · Cashfree ' || r.cf_payment_id), 2000),
      recorded_by = null
    where id = f.id;
  return f.id;
end $fn$;

create function app.online_start_plan(r public.online_payments)
returns uuid language plpgsql security definer set search_path = '' as $fn$
declare
  p       public.platform_plans%rowtype;
  v_today date := app.today();
  v_last  date;
  v_start date;
  v_end   date;
  v_sub   uuid;
  v_name  text;
begin
  select * into strict p from public.platform_plans where id = r.plan_id;
  select max(s.end_date) into v_last from public.subscriptions s
   where s.hostel_id = r.hostel_id and s.cancelled_at is null;
  v_start := case when v_last >= v_today then v_last + 1 else v_today end;
  v_end   := (greatest(coalesce(v_last, v_today), v_today) + make_interval(months => p.months + p.bonus_months))::date;
  insert into public.subscriptions (hostel_id, owner_user_id, start_date, end_date, amount, created_by, notes, kind)
  values (r.hostel_id, r.owner_id, v_start, v_end, round(r.amount_paise / 100.0, 2), null,
          format('%s plan, Cashfree %s', p.name, r.cf_payment_id), 'paid') returning id into v_sub;
  select name into v_name from public.hostels where id = r.hostel_id;
  insert into public.notifications (hostel_id, user_id, type, title, body, link)
  values (r.hostel_id, r.owner_id, 'subscription', 'Plan active',
          format('%s is on the %s plan until %s.', v_name, p.name, to_char(v_end, 'DD Mon YYYY')), '/owner');
  return v_sub;
end $fn$;

-- Records a capture once. A payment that was closed and later turns out captured is recorded too.
create function public.online_captured(
  p_txn_id text, p_amount_paise bigint, p_cf_payment_id text, p_bank_ref text, p_mode text
) returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  r         public.online_payments%rowtype;
  v_id      uuid;
  v_problem text;
begin
  perform app.require_online_service();
  select * into r from public.online_payments where txn_id = p_txn_id;
  if not found or r.amount_paise is distinct from p_amount_paise or p_cf_payment_id is null then
    raise exception 'The payment does not match an order.' using errcode = '22023';
  end if;
  perform app.online_lock(r);
  select * into strict r from public.online_payments where txn_id = p_txn_id for update;
  if r.cf_payment_id is not null and r.cf_payment_id <> p_cf_payment_id then
    raise exception 'Another Cashfree payment is recorded for this order.' using errcode = '22023';
  end if;
  if r.state = 'captured' then return app.online_json(r); end if;

  update public.online_payments set state = 'captured', cf_payment_id = p_cf_payment_id,
      bank_ref = left(nullif(btrim(p_bank_ref), ''), 64), mode = left(nullif(btrim(p_mode), ''), 20),
      captured_at = now(), closed_at = null, note = null, checks = 0, session = null,
      split_state   = case when route = 'owner' then 'pending' end,
      next_check_at = case when route = 'owner' then now() + interval '2 minutes' end
    where txn_id = p_txn_id returning * into r;

  -- Cashfree has the money whatever happens next, so a posting problem must not undo the record above.
  begin
    if r.purpose = 'plan' then
      v_id := app.online_start_plan(r);
      update public.online_payments set posted_at = now(), subscription_id = v_id where txn_id = p_txn_id returning * into r;
    else
      v_id := app.online_post_rent(r);
      if v_id is not null then
        update public.online_payments set posted_at = now(), fee_payment_id = v_id where txn_id = p_txn_id returning * into r;
      else
        v_problem := 'The month was already paid. Refund this payment.';
      end if;
    end if;
  exception when others then
    v_problem := 'Could not be posted: ' || sqlerrm;
  end;

  if v_problem is not null then
    update public.online_payments set note = left(v_problem, 200) where txn_id = p_txn_id returning * into r;
    perform app.online_alert(r.hostel_id, 'Check a payment',
      app.rupees(r.amount_paise) || ' was paid online but is not in the rent book. ' || left(v_problem, 120),
      'online:unposted:' || r.txn_id);
    if r.user_id is not null then
      insert into public.notifications (hostel_id, user_id, type, title, body, link)
      values (r.hostel_id, r.user_id, 'fee', 'We are checking your payment',
        'We received ' || app.rupees(r.amount_paise) || ' and are checking it. Do not pay again. We will return any extra amount.',
        case when r.purpose = 'plan' then '/owner' else '/student' end);
    end if;
  end if;
  insert into public.audit_log (action, target_type, target_id, hostel_id, meta)
  values ('online.captured', 'online_payment', r.txn_id, r.hostel_id, jsonb_build_object(
    'purpose', r.purpose, 'amount_paise', r.amount_paise, 'cf_payment_id', r.cf_payment_id, 'posted', r.posted_at is not null));
  return app.online_json(r);
end $fn$;

-- p_alert: Cashfree refused to open the order, for example because the owner's vendor is not active.
create function public.online_closed(p_txn_id text, p_note text, p_alert boolean default false)
returns boolean language plpgsql security definer set search_path = '' as $fn$
declare r public.online_payments%rowtype;
begin
  perform app.require_online_service();
  -- Checked again later, because a bank can confirm a payment after the order ended.
  update public.online_payments set state = 'closed', closed_at = now(), note = left(p_note, 200), session = null,
      checks = 0, next_check_at = now() + interval '2 hours'
    where txn_id = p_txn_id and state in ('open', 'review') returning * into r;
  if not found then return false; end if;
  if p_alert then
    perform app.online_alert(r.hostel_id, 'Online payment could not start',
      coalesce((select name from public.hostels where id = r.hostel_id), 'A property') || ': ' || left(p_note, 140)
        || case when r.route = 'owner' then ' Check the owner''s vendor in Cashfree.' else '' end,
      'online:refused:' || coalesce(r.hostel_id::text, r.txn_id) || ':' || app.today());
  end if;
  return true;
end $fn$;

create function public.online_review(p_txn_id text, p_note text)
returns void language plpgsql security definer set search_path = '' as $fn$
declare r public.online_payments%rowtype;
begin
  perform app.require_online_service();
  update public.online_payments set state = 'review', note = left(p_note, 200), session = null
    where txn_id = p_txn_id and state = 'open' returning * into r;
  if found then
    perform app.online_alert(r.hostel_id, 'Check a payment',
      app.rupees(r.amount_paise) || ' needs a look in Cashfree: ' || left(p_note, 140), 'online:review:' || r.txn_id);
  end if;
end $fn$;

create function public.online_split_result(p_txn_id text, p_ok boolean, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $fn$
declare r public.online_payments%rowtype;
begin
  perform app.require_online_service();
  update public.online_payments set split_state = case when p_ok then 'done' else 'failed' end,
      note = case when p_ok then null else left(p_note, 200) end,
      next_check_at = case when refund_state = 'requested' then next_check_at end
    where txn_id = p_txn_id and state = 'captured' and route = 'owner' and split_state is distinct from 'done'
    returning * into r;
  if found and not p_ok then
    perform app.online_alert(r.hostel_id, 'Rent did not reach an owner',
      app.rupees(r.amount_paise) || ' is still in your Cashfree account. ' || left(coalesce(p_note, ''), 120),
      'online:split:' || r.txn_id);
  end if;
end $fn$;

create function public.online_disputed(p_cf_payment_id text, p_note text)
returns boolean language plpgsql security definer set search_path = '' as $fn$
declare r public.online_payments%rowtype;
begin
  perform app.require_online_service();
  update public.online_payments set disputed_at = coalesce(disputed_at, now()), dispute_note = left(p_note, 200)
    where cf_payment_id = p_cf_payment_id and state = 'captured' returning * into r;
  if not found then return false; end if;
  perform app.online_alert(r.hostel_id, 'A payment is disputed',
    app.rupees(r.amount_paise) || ' was disputed with the bank. ' || left(coalesce(p_note, ''), 120) || ' Open it in the Cashfree dashboard.',
    'online:dispute:' || r.txn_id || ':' || md5(coalesce(p_note, '')));
  return true;
end $fn$;

-- Rows the worker should look up now. The next time is set before the lookup, so two runs that
-- overlap do not take the same row.
create function public.online_claim_due(p_limit int default 25)
returns setof jsonb language plpgsql security definer set search_path = '' as $fn$
begin
  perform app.require_online_service();
  return query
  update public.online_payments p set checks = p.checks + 1, next_check_at = case
      when p.state = 'closed' then case when p.checks = 0 then now() + interval '22 hours' end
      when p.state = 'review' then case when p.checks < 20 then now() + interval '6 hours' end
      when p.state = 'captured' and p.refund_state = 'requested' then now() + interval '2 hours'
      else case when p.checks < 40
                then now() + least(interval '6 hours', interval '5 minutes' * power(2, least(p.checks, 7))) end end
    where p.txn_id in (select d.txn_id from public.online_payments d where d.next_check_at <= now()
                        order by d.next_check_at limit least(greatest(coalesce(p_limit, 25), 1), 50) for update skip locked)
    returning app.online_json(p);
end $fn$;

-- ───────────────────────── Refunds ─────────────────────────

-- p_total_paise of this payment has gone back to the payer, by a refund or a lost dispute. The rent
-- book or the plan follows. Only what is new since the last call counts, so a repeat changes nothing.
create function app.online_returned(p_txn_id text, p_total_paise bigint, p_request_id text, p_word text)
returns void language plpgsql security definer set search_path = '' as $fn$
declare
  r       public.online_payments%rowtype;
  b       public.subscriptions%rowtype;
  v_extra bigint;
  v_all   boolean;
  v_days  int;
  v_id    uuid;
begin
  select * into strict r from public.online_payments where txn_id = p_txn_id;
  perform app.online_lock(r);
  select * into strict r from public.online_payments where txn_id = p_txn_id for update;
  v_extra := least(greatest(p_total_paise, 0), r.amount_paise) - r.refunded_paise;
  if v_extra <= 0 then return; end if;
  v_all := r.refunded_paise + v_extra = r.amount_paise;
  update public.online_payments set refund_state = 'done', refunded_paise = refunded_paise + v_extra,
      refund_request_id = coalesce(p_request_id, refund_request_id), refund_at = coalesce(refund_at, now()),
      refunded_at = now(), note = null,
      next_check_at = case when split_state = 'pending' and not v_all then now() + interval '10 minutes' end
    where txn_id = p_txn_id returning * into r;

  if r.fee_payment_id is not null then
    update public.fee_payments set amount_paid = greatest(amount_paid - v_extra / 100.0, 0),
        notes = left(concat_ws(chr(10), nullif(notes, ''), p_word || ' ' || app.rupees(v_extra) || ' · Cashfree ' || r.cf_payment_id), 2000)
      where id = r.fee_payment_id;
  elsif r.purpose = 'rent' and r.posted_at is null and not v_all then
    -- The extra part went back, so what is left may fit the month now. If not, a person still decides.
    begin
      v_id := app.online_post_rent(r);
      if v_id is not null then
        update public.online_payments set posted_at = now(), fee_payment_id = v_id where txn_id = p_txn_id;
      end if;
    exception when others then
      update public.online_payments set note = left('Could not be posted: ' || sqlerrm, 200) where txn_id = p_txn_id;
    end;
  end if;

  if v_all and r.subscription_id is not null then
    update public.subscriptions set cancelled_at = now(), cancelled_by = r.refund_by, cancel_reason = p_word || ' · Cashfree ' || r.cf_payment_id
      where id = r.subscription_id and cancelled_at is null returning * into b;
    -- A plan bought after this one starts that much earlier: its owner paid for one period, not two.
    v_days := b.end_date + 1 - greatest(app.today(), b.start_date);
    if v_days > 0 then
      update public.subscriptions set start_date = start_date - v_days, end_date = end_date - v_days
        where hostel_id = r.hostel_id and cancelled_at is null and start_date > b.end_date;
    end if;
    update public.hostels set status = 'readonly', updated_at = now()
      where id = r.hostel_id and status = 'active' and app.subscription_state(r.hostel_id) = 'expired';
  end if;

  insert into public.notifications (hostel_id, user_id, type, title, body, link)
  select r.hostel_id, t.id, 'fee', 'Refund sent', app.rupees(v_extra) || t.body, t.link from (values
    (r.user_id, ' was returned to the account you paid from. It can take up to 7 working days to show.',
      case when r.purpose = 'plan' then '/owner' else '/student' end),
    (case when r.fee_payment_id is not null then r.owner_id end,
      ' of rent was returned to the tenant for ' || coalesce(app.month_label(r.period_month), 'a month') || '.', '/owner')
  ) t(id, body, link) where t.id is not null;
  insert into public.audit_log (action, target_type, target_id, hostel_id, meta)
  values ('online.refund.done', 'online_payment', r.txn_id, r.hostel_id,
          jsonb_build_object('refunded_paise', v_extra, 'request_id', p_request_id, 'how', p_word));
end $fn$;

create function public.online_refund_begin(p_actor uuid, p_txn_id text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare r public.online_payments%rowtype;
begin
  perform app.require_online_service();
  if not exists (select 1 from public.users u where u.id = p_actor and u.role = 'super_admin'
                    and u.status = 'active' and u.deleted_at is null) then
    raise exception 'Only the Super Admin can refund.' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_reason, ''))) not between 3 and 200 then
    raise exception 'Write a short reason for the refund.' using errcode = '22023';
  end if;
  update public.online_payments set refund_state = 'requested', refund_reason = btrim(p_reason), refund_by = p_actor,
      refund_at = now(), refund_request_id = null, checks = 0, next_check_at = now() + interval '10 minutes',
      -- A new token for each try: Cashfree refuses the same refund ID twice, which stops a double refund.
      refund_token = 'RF' || left(replace(gen_random_uuid()::text, '-', ''), 20)
    where txn_id = p_txn_id and state = 'captured' and refund_state is distinct from 'requested' and refunded_paise < amount_paise
    returning * into r;
  if not found then raise exception 'This payment cannot be refunded.' using errcode = '22023'; end if;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (p_actor, 'super_admin', 'online.refund.requested', 'online_payment', r.txn_id, r.hostel_id,
          jsonb_build_object('amount_paise', r.amount_paise - r.refunded_paise, 'reason', r.refund_reason, 'already_sent_to_owner', r.split_state is not distinct from 'done'));
  return app.online_json(r);
end $fn$;

-- p_refunded_paise is the total Cashfree says it has returned so far.
create function public.online_refund_result(
  p_txn_id text, p_state text, p_refunded_paise bigint default null, p_request_id text default null, p_note text default null
) returns void language plpgsql security definer set search_path = '' as $fn$
declare r public.online_payments%rowtype;
begin
  perform app.require_online_service();
  if p_state not in ('requested', 'done', 'failed') then raise exception 'Unknown refund state.' using errcode = '22023'; end if;
  if p_state = 'done' then
    if exists (select 1 from public.online_payments where txn_id = p_txn_id and state = 'captured') then
      perform app.online_returned(p_txn_id, coalesce(p_refunded_paise, (select amount_paise from public.online_payments where txn_id = p_txn_id)),
                                p_request_id, 'Refunded');
    end if;
    return;
  end if;
  select * into r from public.online_payments where txn_id = p_txn_id and state = 'captured' for update;
  if not found or r.refund_state = 'done' then return; end if;
  update public.online_payments set refund_state = p_state, refund_request_id = coalesce(p_request_id, refund_request_id),
      note = case when p_state = 'failed' then left(p_note, 200) else note end,
      next_check_at = case when p_state = 'requested' then next_check_at
                           when split_state = 'pending' then now() + interval '10 minutes' end where txn_id = p_txn_id;
  if p_state = 'failed' and r.refund_state is distinct from 'failed' then
    perform app.online_alert(r.hostel_id, 'A refund failed',
      app.rupees(r.amount_paise - r.refunded_paise) || ' was not returned. ' || left(coalesce(p_note, 'Try again from the payment.'), 120),
      'online:refund-failed:' || coalesce(r.refund_token, r.txn_id));
  end if;
end $fn$;

-- ───────────────────────── Super Admin ─────────────────────────

create function public.sa_online_routes()
returns table (hostel_id uuid, hostel_name text, owner_id uuid, owner_name text, route text, vendor_id text,
               needs_review boolean, tenants int)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_online_admin();
  return query
  select h.id, h.name, h.owner_user_id, u.full_name, g.route, g.vendor_id,
         g.hostel_id is not null and g.owner_id <> h.owner_user_id,
         (select count(*)::int from public.students s where s.hostel_id = h.id and s.status <> 'vacated' and s.deleted_at is null)
    from public.hostels h join public.users u on u.id = h.owner_user_id
    left join public.online_routes g on g.hostel_id = h.id
   where h.status <> 'suspended' order by (g.hostel_id is not null), h.name;
end $fn$;

-- p_route null switches online rent off for the property.
create function public.sa_set_online_route(p_hostel_id uuid, p_route text, p_vendor_id text default null)
returns void language plpgsql security definer set search_path = '' as $fn$
declare
  v_owner  uuid;
  v_vendor text := nullif(btrim(p_vendor_id), '');
begin
  perform app.require_online_admin();
  select owner_user_id into v_owner from public.hostels where id = p_hostel_id for share;
  if not found then raise exception 'Property not found.' using errcode = '22023'; end if;
  if p_route is null then
    delete from public.online_routes where hostel_id = p_hostel_id;
  elsif p_route not in ('owner', 'own') then
    raise exception 'Choose where the rent goes.' using errcode = '22023';
  elsif p_route = 'owner' and (v_vendor is null or v_vendor !~ '^[A-Za-z0-9_-]{1,50}$') then
    raise exception 'Enter the owner''s vendor ID from Cashfree.' using errcode = '22023';
  else
    insert into public.online_routes (hostel_id, owner_id, route, vendor_id, set_by)
    values (p_hostel_id, v_owner, p_route, case when p_route = 'owner' then v_vendor end, auth.uid())
    on conflict (hostel_id) do update set owner_id = excluded.owner_id, route = excluded.route,
      vendor_id = excluded.vendor_id, set_by = excluded.set_by, set_at = now();
  end if;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'super_admin', 'online.route.set', 'hostel', p_hostel_id::text, p_hostel_id,
          jsonb_build_object('route', p_route, 'vendor_id', case when p_route = 'owner' then v_vendor end));
end $fn$;

create function app.online_needs_admin(r public.online_payments)
returns boolean language sql immutable set search_path = '' as $fn$
  select r.state = 'review' or app.online_undecided(r) or r.refund_state is not distinct from 'failed'
      or (r.refund_state is distinct from 'requested' and r.refunded_paise < r.amount_paise
          and (r.split_state is not distinct from 'failed' or r.disputed_at is not null))
$fn$;

-- p_txn_id asks for one payment, whatever its state.
create function public.sa_online_payments(p_view text default 'all', p_limit int default 50, p_offset int default 0, p_txn_id text default null)
returns table (txn_id text, purpose text, hostel_id uuid, hostel_name text, owner_name text, payer_name text,
               period_month text, plan_id text, amount_paise bigint, state text, note text, needs_admin boolean, route text,
               opened_at timestamptz, captured_at timestamptz, cf_payment_id text, bank_ref text, mode text, posted boolean,
               split_state text, refund_state text, refunded_paise bigint, disputed_at timestamptz)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_online_admin();
  return query
  select r.txn_id, r.purpose, r.hostel_id, h.name, o.full_name, coalesce(s.full_name, p.full_name), r.period_month,
         r.plan_id, r.amount_paise, r.state, r.note, app.online_needs_admin(r), r.route, r.opened_at, r.captured_at,
         r.cf_payment_id, r.bank_ref, r.mode, r.posted_at is not null, r.split_state,
         r.refund_state, r.refunded_paise, r.disputed_at
    from public.online_payments r
    left join public.hostels h on h.id = r.hostel_id
    left join public.users o on o.id = r.owner_id
    left join public.users p on p.id = r.user_id
    left join public.students s on s.id = r.student_id
   where case when p_txn_id is not null then r.txn_id = p_txn_id else case coalesce(p_view, 'all')
           when 'attention' then app.online_needs_admin(r)
           when 'waiting'   then r.state = 'open' or r.refund_state = 'requested' or r.split_state = 'pending'
           else r.state <> 'closed' end end
   order by coalesce(r.captured_at, r.opened_at) desc, r.txn_id
   limit least(greatest(coalesce(p_limit, 50), 1), 500) offset greatest(coalesce(p_offset, 0), 0);
end $fn$;

-- A person has looked in Cashfree: an unclear payment was not paid, or a dispute is over. p_lost says that
-- the bank gave a disputed payment back to the payer, so the month or plan is not paid any more.
create function public.sa_online_close(p_txn_id text, p_note text, p_lost boolean default false)
returns void language plpgsql security definer set search_path = '' as $fn$
declare r public.online_payments%rowtype;
begin
  perform app.require_online_admin();
  if char_length(btrim(coalesce(p_note, ''))) not between 3 and 200 then
    raise exception 'Write what you found in Cashfree.' using errcode = '22023';
  end if;
  select * into r from public.online_payments where txn_id = p_txn_id;
  if found then perform app.online_lock(r); end if;
  update public.online_payments set
      state         = case when state = 'review' then 'closed' else state end,
      closed_at     = case when state = 'review' then now() else closed_at end,
      next_check_at = case when state = 'review' then null else next_check_at end,
      disputed_at   = null,
      refund_by     = case when p_lost and state = 'captured' then auth.uid() else refund_by end
    where txn_id = p_txn_id and (state = 'review' or disputed_at is not null) returning * into r;
  if not found then raise exception 'This payment does not need a decision.' using errcode = '22023'; end if;
  if p_lost and r.state = 'captured' then
    perform app.online_returned(p_txn_id, r.amount_paise, null, 'Taken back by the bank');
  end if;
  update public.online_payments set note = btrim(p_note) where txn_id = p_txn_id;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, meta)
  values (auth.uid(), 'super_admin', 'online.review.closed', 'online_payment', p_txn_id,
          jsonb_build_object('note', btrim(p_note), 'lost', coalesce(p_lost, false)));
end $fn$;

create function public.sa_online_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_online_admin();
  return (select jsonb_build_object(
      'attention',        count(*) filter (where app.online_needs_admin(r)),
      'waiting',          count(*) filter (where r.state = 'open'),
      'month_paise',      coalesce(sum(r.amount_paise - r.refunded_paise) filter (where r.state = 'captured'
                            and (r.captured_at at time zone 'Asia/Kolkata')::date >= date_trunc('month', app.today())::date), 0),
      'routes_ready',     (select count(*) from public.online_routes g join public.hostels h on h.id = g.hostel_id and h.owner_user_id = g.owner_id
                            where h.status <> 'suspended'),
      'properties',       (select count(*) from public.hostels where status <> 'suspended'),
      'last_captured_at', max(r.captured_at)) from public.online_payments r);
end $fn$;

-- ───────────────────────── Owner and tenant ─────────────────────────

-- money: own | direct_waiting | direct | refunded
create function public.ow_online_payments(p_hostel_id uuid, p_limit int default 100)
returns table (txn_id text, tenant_name text, period_month text, amount_paise bigint, paid_at timestamptz, money text)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if app.owns_hostel(p_hostel_id) is not true then raise exception 'Property not found.' using errcode = '42501'; end if;
  return query
  select r.txn_id, coalesce(s.full_name, 'Former tenant'), r.period_month,
         case when r.refunded_paise < r.amount_paise then r.amount_paise - r.refunded_paise else r.amount_paise end, r.captured_at,
         case when r.refunded_paise = r.amount_paise then 'refunded'
              when r.route = 'own' then 'own'
              when r.split_state = 'done' then 'direct' else 'direct_waiting' end
    from public.online_payments r
    left join public.students s on s.id = r.student_id
   where r.hostel_id = p_hostel_id and r.owner_id = auth.uid() and r.purpose = 'rent' and r.state = 'captured'
     and r.posted_at is not null
   order by r.captured_at desc limit least(greatest(coalesce(p_limit, 100), 1), 200);
end $fn$;

create function public.st_online_payments()
returns table (txn_id text, period_month text, amount_paise bigint, opened_at timestamptz, paid_at timestamptz,
               state text, posted boolean, cf_payment_id text, refund_state text, refunded_paise bigint)
language sql stable security definer set search_path = '' as $fn$
  select r.txn_id, r.period_month, r.amount_paise, r.opened_at, r.captured_at, r.state, r.posted_at is not null,
         r.cf_payment_id, r.refund_state, r.refunded_paise
    from public.online_payments r
   where r.user_id = auth.uid() and r.purpose = 'rent' and (r.state <> 'closed' or r.opened_at > now() - interval '7 days')
   order by r.opened_at desc limit 60
$fn$;

-- Refunds of rent, so a month that goes back to "part paid" can say why. Without a property: the
-- caller's own. A payment that never reached the rent book changed no month and is left out.
create function public.rent_refunds(p_hostel_id uuid default null, p_month text default null)
returns table (id text, student_id uuid, period_month text, amount_paise bigint, status text,
               created_at timestamptz, processed_at timestamptz)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if p_hostel_id is not null and app.has_role_in(p_hostel_id, 'owner', 'warden') is not true then
    raise exception 'Not allowed.' using errcode = '42501';
  end if;
  return query
  select r.txn_id, r.student_id, r.period_month,
         case when r.refunded_paise > 0 then r.refunded_paise else r.amount_paise end,
         case when r.refunded_paise > 0 then 'processed' else 'pending' end, r.refund_at, r.refunded_at
    from public.online_payments r
   where r.purpose = 'rent' and r.posted_at is not null and r.student_id is not null
     and (r.refunded_paise > 0 or r.refund_state = 'requested') and (p_month is null or r.period_month = p_month)
     and case when p_hostel_id is null then r.user_id = auth.uid() else r.hostel_id = p_hostel_id end
   order by r.refund_at desc limit 500;
end $fn$;

-- Whether the tenant's property takes rent online. Only a hint for the screen: online_open_rent decides.
create function public.st_online_rent()
returns boolean language sql stable security definer set search_path = '' as $fn$
  select exists (select 1 from public.students s
    join public.hostels h on h.id = s.hostel_id
    join public.online_routes g on g.hostel_id = h.id and g.owner_id = h.owner_user_id
   where s.user_id = auth.uid() and s.status <> 'vacated' and s.deleted_at is null and app.hostel_writable(h.id))
$fn$;

create function public.ow_online_status(p_hostel_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  if app.owns_hostel(p_hostel_id) is not true then raise exception 'Property not found.' using errcode = '42501'; end if;
  return (select jsonb_build_object('route', g.route)
    from public.hostels h
    left join public.online_routes g on g.hostel_id = h.id and g.owner_id = h.owner_user_id
   where h.id = p_hostel_id);
end $fn$;

-- ───────────────────────── Existing objects that change ─────────────────────────

-- A tenant with an online payment under way is not reminded that day.
do $$
declare
  v_src  text := pg_get_functiondef('app.send_rent_reminders()'::regprocedure);
  v_free text := ' and not exists (select 1 from public.direct_rents d where d.student_id = s.id and d.period_month = v_month'
    || ' and d.state = ''sent'' and d.sent_at > now() - interval ''3 days'')';
  v_new  text := replace(replace(v_src, v_free, ''), 'public.payu_payments pp', 'public.online_payments pp');
begin
  if v_new like '%direct_rents%' or v_new like '%payu_payments%' or v_new not like '%public.online_payments pp%' then
    raise exception 'app.send_rent_reminders changed; update this file.';
  end if;
  execute v_new;
end $$;

-- Only for installed apps of version 1.10, which ask this and then say "Pay at the desk".
create function public.st_rent_way()
returns jsonb language sql immutable set search_path = '' as $fn$
  select '{"way": "desk", "claims": []}'::jsonb
$fn$;

-- Calls the worker only when something is due, so a quiet day costs nothing.
create function app.online_tick()
returns void language plpgsql security definer set search_path = '' as $fn$
declare v_cfg app.push_config%rowtype;
begin
  if not exists (select 1 from public.online_payments where next_check_at <= now()) then return; end if;
  select * into v_cfg from app.push_config where id;
  if not found or v_cfg.function_url is null then return; end if;
  perform net.http_post(
    url     := replace(v_cfg.function_url, '/push-send', '/pay-worker'),
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_cfg.anon_key),
    body    := '{}'::jsonb, timeout_milliseconds := 8000);
end $fn$;

-- ───────────────────────── Who may call what ─────────────────────────

revoke all on function app.require_online_admin(), app.require_online_service(), app.rupees(bigint),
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
  public.st_online_rent(), public.ow_online_status(uuid), public.st_rent_way()
  from public, anon, authenticated, service_role;
grant execute on function public.online_payer(uuid, text), public.online_open_rent(uuid, text, bigint, text),
  public.online_open_plan(uuid, uuid, text, text), public.online_captured(text, bigint, text, text, text),
  public.online_session(text, text), public.online_closed(text, text, boolean), public.online_review(text, text), public.online_split_result(text, boolean, text),
  public.online_disputed(text, text), public.online_claim_due(int),
  public.online_refund_begin(uuid, text, text), public.online_refund_result(text, text, bigint, text, text) to service_role;
grant execute on function public.sa_online_routes(), public.sa_set_online_route(uuid, text, text),
  public.sa_online_payments(text, int, int, text),
  public.sa_online_close(text, text, boolean), public.sa_online_overview(), public.ow_online_payments(uuid, int),
  public.st_online_payments(), public.rent_refunds(uuid, text),
  public.st_online_rent(), public.ow_online_status(uuid), public.st_rent_way() to authenticated;

select cron.schedule('apnivaas-payments-tick', '*/5 * * * *', 'select app.online_tick()');

commit;
