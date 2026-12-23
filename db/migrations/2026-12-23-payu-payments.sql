-- PayU is the only payment provider. This file replaces the first PayU tables, which never held a
-- payment, with one design for rent and for Apnivaas plans.
--
-- Two facts are stored separately:
--   * the payment: what PayU's own server says about it (open, captured, closed, review);
--   * the route: whose bank account the money goes to.
--
-- Rent is posted to the ledger when PayU's server reports the payment as captured. A page return, a
-- webhook body or a value sent by the app never changes a payment; each one only asks the edge
-- functions to look the payment up with PayU again.
begin;

do $$
declare v_rows bigint := 0;
begin
  if to_regclass('public.payu_rent_orders') is not null then
    execute 'select count(*) from public.payu_rent_orders' into v_rows;
  end if;
  if v_rows > 0 then
    raise exception 'payu_rent_orders holds % payment(s). Move them before applying this file.', v_rows;
  end if;
end $$;

drop function if exists public.sa_payu_ledger(int, int);
drop function if exists public.sa_record_payu_settlement(text, text, text, bigint);
drop function if exists public.sa_record_payu_payout(text, uuid, text, bigint);
drop function if exists public.ow_payu_pending();
drop function if exists public.ow_confirm_payu_rent(text, text, text, bigint);
drop function if exists public.payu_platform_order(uuid, uuid, uuid, text, text, boolean, bigint);
drop function if exists public.payu_platform_capture(uuid, text, bigint, text, text);
drop function if exists public.payu_rent_order(uuid, uuid, uuid, text, text, boolean, bigint);
drop function if exists public.payu_capture_rent(uuid, text, bigint, text, text);
drop function if exists public.payu_close_rent(uuid, text);
drop function if exists app.payu_rent_order(uuid, uuid, uuid, text, text, boolean, bigint);
drop function if exists app.payu_capture_rent(uuid, text, bigint, text, text);
do $$ begin
  if to_regclass('public.payu_rent_orders') is not null then
    drop function if exists app.payu_platform_state(public.payu_rent_orders);
  end if;
end $$;
drop table if exists public.payu_rent_releases;
drop table if exists public.payu_rent_orders;

-- ───────────────────────── Tables ─────────────────────────

-- Whose bank account a property's rent goes to. No row means the property cannot take online rent.
--   owner     PayU sends the full rent to the owner's own PayU account (Split Payments).
--   platform  PayU pays ShaReshi Tech, which sends the full rent to the owner. Needs PayU's written
--             approval, whose reference is stored here.
--   own       The property is run by the business that holds the PayU account.
-- owner_id is the owner the route was checked for. If the property changes hands the route stops
-- matching and online rent stays off until a Super Admin sets it again.
create table public.payu_routes (
  hostel_id    uuid primary key references public.hostels(id) on delete cascade,
  owner_id     uuid not null references public.users(id) on delete cascade,
  route        text not null check (route in ('owner', 'platform', 'own')),
  child_key    text check (child_key ~ '^[A-Za-z0-9]{4,32}$'),
  approval_ref text check (char_length(btrim(approval_ref)) between 4 and 80),
  set_by       uuid references public.users(id) on delete set null,
  set_at       timestamptz not null default now(),
  constraint payu_route_child    check ((route = 'owner') = (child_key is not null)),
  constraint payu_route_approval check ((route = 'platform') = (approval_ref is not null))
);

-- One bank transfer from ShaReshi Tech to an owner. It can cover several rent payments.
create table public.payu_payouts (
  id           uuid primary key default gen_random_uuid(),
  hostel_id    uuid references public.hostels(id) on delete set null,
  owner_id     uuid references public.users(id) on delete set null,
  amount_paise bigint not null check (amount_paise > 0),
  bank_ref     text not null unique check (bank_ref ~ '^[A-Z0-9][A-Z0-9./_-]{5,63}$'),
  paid_on      date not null,
  recorded_by  uuid references public.users(id) on delete set null,
  recorded_at  timestamptz not null default now(),
  received_at  timestamptz
);

-- References to people are cleared when a person is erased; the payment itself stays.
create table public.payu_payments (
  txn_id            text primary key
    default ('PU' || left(replace(gen_random_uuid()::text, '-', ''), 22)) check (txn_id ~ '^PU[0-9a-f]{22}$'),
  purpose           text not null check (purpose in ('rent', 'plan')),
  hostel_id         uuid references public.hostels(id) on delete set null,
  student_id        uuid references public.students(id) on delete set null,
  user_id           uuid references public.users(id) on delete set null,
  owner_id          uuid references public.users(id) on delete set null,
  period_month      text check (period_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  plan_id           text references public.platform_plans(id),
  amount_paise      bigint not null check (amount_paise between 100 and 1000000000),
  merchant_digest   text not null check (merchant_digest ~ '^[0-9a-f]{64}$'),
  route             text not null check (route in ('owner', 'platform', 'own')),
  child_key         text,

  state             text not null default 'open' check (state in ('open', 'captured', 'closed', 'review')),
  note              text check (char_length(note) <= 200),
  opened_at         timestamptz not null default now(),
  closed_at         timestamptz,
  next_check_at     timestamptz default (now() + interval '3 minutes'),
  checks            int not null default 0,

  payu_id           text unique check (payu_id ~ '^[0-9]{5,30}$'),
  bank_ref          text,
  mode              text,
  captured_at       timestamptz,
  -- Null on a captured payment means the month was already paid: the money has to go back.
  posted_at         timestamptz,
  fee_payment_id    uuid references public.fee_payments(id) on delete set null,
  subscription_id   uuid references public.subscriptions(id) on delete set null,

  split_state       text check (split_state in ('pending', 'done', 'failed')),
  settled_paise     bigint check (settled_paise >= 0),
  settlement_ref    text,
  settled_on        date,
  payout_id         uuid references public.payu_payouts(id) on delete set null,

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

  constraint payu_captured_shape check ((state = 'captured') = (captured_at is not null)),
  constraint payu_captured_id    check (state <> 'captured' or payu_id is not null),
  constraint payu_refund_amount  check (refunded_paise between 0 and amount_paise),
  constraint payu_owner_child    check ((route = 'owner') = (child_key is not null))
);
create unique index payu_one_open_rent on public.payu_payments (student_id, period_month)
  where purpose = 'rent' and state in ('open', 'review');
create unique index payu_one_open_plan on public.payu_payments (hostel_id)
  where purpose = 'plan' and state in ('open', 'review');
create index payu_due       on public.payu_payments (next_check_at) where next_check_at is not null;
create index payu_by_hostel on public.payu_payments (hostel_id, captured_at desc);
create index payu_by_payer  on public.payu_payments (user_id, opened_at desc);
create index payu_by_payout on public.payu_payments (payout_id) where payout_id is not null;

alter table public.payu_routes   enable row level security;
alter table public.payu_payouts  enable row level security;
alter table public.payu_payments enable row level security;
-- No policies: people read these through the functions below, which check who is asking.
revoke all on public.payu_routes, public.payu_payouts, public.payu_payments from public, anon, authenticated, service_role;
grant select on public.payu_payments to service_role;

-- ───────────────────────── Shared helpers ─────────────────────────

create or replace function app.require_payu_admin()
returns void language plpgsql stable security definer set search_path = '' as $fn$
begin
  if auth.uid() is null or auth.jwt() ->> 'aal' is distinct from 'aal2'
    or app.is_super_admin() is not true or not exists (
      select 1 from public.users u where u.id = auth.uid()
         and u.role = 'super_admin' and u.status = 'active' and u.deleted_at is null) then
    raise exception 'Sign in with your two-step code to manage payments.' using errcode = '42501';
  end if;
end $fn$;

create function app.require_payu_service()
returns void language plpgsql stable set search_path = '' as $fn$
begin
  if app.is_service_role() is not true then
    raise exception 'Service access required.' using errcode = '42501';
  end if;
end $fn$;

create function app.rupees(p_paise bigint)
returns text language sql immutable set search_path = '' as $fn$
  select '₹' || trim(to_char(p_paise / 100.0,
    case when p_paise % 100 = 0 then 'FM99,99,99,990' else 'FM99,99,99,990D00' end))
$fn$;

create function app.payu_alert(p_hostel uuid, p_title text, p_body text, p_key text)
returns void language sql security definer set search_path = '' as $fn$
  insert into public.notifications (hostel_id, user_id, type, title, body, link, dedupe_key)
  select p_hostel, u.id, 'fee', p_title, p_body, '/super-admin/payments', p_key || ':' || u.id
    from public.users u where u.role = 'super_admin' and u.status = 'active' and u.deleted_at is null
  on conflict (dedupe_key) where dedupe_key is not null do nothing
$fn$;

create function app.payu_json(r public.payu_payments)
returns jsonb language sql stable set search_path = '' as $fn$
  select jsonb_build_object('state', r.state, 'txn_id', r.txn_id, 'purpose', r.purpose,
    'amount_paise', r.amount_paise, 'month', r.period_month, 'plan_id', r.plan_id, 'hostel_id', r.hostel_id,
    'route', r.route, 'child_key', r.child_key, 'opened_at', r.opened_at, 'payu_id', r.payu_id,
    'merchant_digest', r.merchant_digest, 'posted', r.posted_at is not null, 'split_state', r.split_state,
    'refund_state', r.refund_state, 'refund_token', r.refund_token, 'refund_at', r.refund_at,
    'refunded_paise', r.refunded_paise, 'captured_at', r.captured_at, 'note', r.note)
$fn$;

-- One lock for everything that changes a tenant's month or a property's plan. Taken before the row.
create function app.payu_lock(r public.payu_payments)
returns void language sql volatile set search_path = '' as $fn$
  select pg_advisory_xact_lock(hashtextextended(case r.purpose
    when 'plan' then 'subscription:' || r.hostel_id::text else r.student_id::text || ':' || r.period_month end, 0))
$fn$;

-- Money that arrived but is in no rent book and started no plan. A person returns it, or part of it.
-- Until then nobody is asked to pay that month or plan again.
create function app.payu_undecided(r public.payu_payments)
returns boolean language sql immutable set search_path = '' as $fn$
  select r.state = 'captured' and r.posted_at is null and r.refund_state is distinct from 'requested'
     and r.refunded_paise < r.amount_paise
$fn$;

-- Rent that ShaReshi Tech holds and still has to send: some of it left after refunds, and no open
-- dispute, because a bank can take disputed money back.
create function app.payu_to_send(r public.payu_payments)
returns boolean language sql immutable set search_path = '' as $fn$
  select r.purpose = 'rent' and r.route = 'platform' and r.state = 'captured' and r.posted_at is not null
     and r.payout_id is null and r.disputed_at is null
     and r.refund_state is distinct from 'requested' and r.refunded_paise < r.amount_paise
$fn$;

-- ───────────────────────── Opening a payment (edge functions only) ─────────────────────────

-- The payer's name, phone and e-mail for PayU's form. A tenant whose record has no e-mail types one
-- on the pay sheet; it is saved here so they are asked once.
create function public.payu_payer(p_user_id uuid, p_email text default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  u       public.users%rowtype;
  s       public.students%rowtype;
  v_email text := lower(nullif(btrim(p_email), ''));
begin
  perform app.require_payu_service();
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
create function public.payu_open_rent(
  p_user_id uuid, p_month text, p_expected_paise bigint, p_merchant_digest text
) returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  s       public.students%rowtype;
  h       public.hostels%rowtype;
  g       public.payu_routes%rowtype;
  r       public.payu_payments%rowtype;
  v_left  numeric;
  v_paise bigint;
begin
  perform app.require_payu_service();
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
  select * into r from public.payu_payments
   where student_id = s.id and period_month = p_month and purpose = 'rent' and state in ('open', 'review') for update;
  if found then return app.payu_json(r) || jsonb_build_object('due_paise', v_paise); end if;
  if v_paise < 100 then
    return jsonb_build_object('state', case when coalesce(s.monthly_fee, 0) <= 0 then 'no_rent' else 'paid' end);
  end if;
  if exists (select 1 from public.payu_payments p where p.student_id = s.id and p.period_month = p_month
               and p.purpose = 'rent' and app.payu_undecided(p)) then
    return jsonb_build_object('state', 'checking', 'amount_paise', v_paise);
  end if;
  select * into h from public.hostels where id = s.hostel_id;
  if app.hostel_writable(h.id) is not true then
    return jsonb_build_object('state', 'plan_ended', 'amount_paise', v_paise);
  end if;
  select * into g from public.payu_routes where hostel_id = h.id and owner_id = h.owner_user_id;
  if not found then return jsonb_build_object('state', 'not_ready', 'amount_paise', v_paise); end if;
  if p_expected_paise is null then return jsonb_build_object('state', 'none', 'amount_paise', v_paise); end if;
  if p_expected_paise <> v_paise then return jsonb_build_object('state', 'changed', 'amount_paise', v_paise); end if;

  insert into public.payu_payments (purpose, hostel_id, student_id, user_id, owner_id, period_month,
                                    amount_paise, merchant_digest, route, child_key)
  values ('rent', h.id, s.id, p_user_id, h.owner_user_id, p_month, v_paise, p_merchant_digest, g.route, g.child_key)
  returning * into r;
  return app.payu_json(r) || jsonb_build_object('state', 'ready', 'property', h.name);
end $fn$;

create function public.payu_open_plan(p_user_id uuid, p_hostel_id uuid, p_plan_id text, p_merchant_digest text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  h public.hostels%rowtype;
  p public.platform_plans%rowtype;
  r public.payu_payments%rowtype;
begin
  perform app.require_payu_service();
  select ho.* into h from public.hostels ho join public.users u on u.id = ho.owner_user_id
   where ho.id = p_hostel_id and ho.owner_user_id = p_user_id
     and u.role = 'owner' and u.status = 'active' and u.deleted_at is null;
  if not found then raise exception 'Property not found.' using errcode = '42501'; end if;
  if h.status = 'suspended' then return jsonb_build_object('state', 'suspended'); end if;
  perform pg_advisory_xact_lock(hashtextextended('subscription:' || h.id::text, 0));
  select * into r from public.payu_payments
   where hostel_id = h.id and purpose = 'plan' and state in ('open', 'review') for update;
  if found then return app.payu_json(r) || jsonb_build_object('due_paise', r.amount_paise); end if;
  if exists (select 1 from public.payu_payments x where x.hostel_id = h.id and x.purpose = 'plan' and app.payu_undecided(x)) then
    return jsonb_build_object('state', 'checking');
  end if;
  if p_plan_id is null then return jsonb_build_object('state', 'none'); end if;
  select * into p from public.platform_plans where id = p_plan_id and active;
  if not found then raise exception 'Choose a plan.' using errcode = '22023'; end if;
  insert into public.payu_payments (purpose, hostel_id, user_id, owner_id, plan_id, amount_paise, merchant_digest, route)
  values ('plan', h.id, p_user_id, p_user_id, p.id, p.amount_paise, p_merchant_digest, 'own') returning * into r;
  return app.payu_json(r) || jsonb_build_object('state', 'ready', 'property', h.name, 'plan', p.name);
end $fn$;

-- ───────────────────────── What PayU's server said (edge functions only) ─────────────────────────

create function app.payu_post_rent(r public.payu_payments)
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
      notes       = left(concat_ws(chr(10), nullif(notes, ''), 'Paid online · PayU ' || r.payu_id), 2000),
      recorded_by = null
    where id = f.id;
  return f.id;
end $fn$;

create function app.payu_start_plan(r public.payu_payments)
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
          format('%s plan, PayU %s', p.name, r.payu_id), 'paid') returning id into v_sub;
  select name into v_name from public.hostels where id = r.hostel_id;
  insert into public.notifications (hostel_id, user_id, type, title, body, link)
  values (r.hostel_id, r.owner_id, 'subscription', 'Plan active',
          format('%s is on the %s plan until %s.', v_name, p.name, to_char(v_end, 'DD Mon YYYY')), '/owner');
  return v_sub;
end $fn$;

-- Records a capture once. A payment that was closed and later turns out captured is recorded too.
create function public.payu_captured(
  p_txn_id text, p_amount_paise bigint, p_payu_id text, p_bank_ref text, p_mode text
) returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  r         public.payu_payments%rowtype;
  v_id      uuid;
  v_problem text;
begin
  perform app.require_payu_service();
  select * into r from public.payu_payments where txn_id = p_txn_id;
  if not found or r.amount_paise is distinct from p_amount_paise or p_payu_id is null then
    raise exception 'The payment does not match an order.' using errcode = '22023';
  end if;
  perform app.payu_lock(r);
  select * into strict r from public.payu_payments where txn_id = p_txn_id for update;
  if r.payu_id is not null and r.payu_id <> p_payu_id then
    raise exception 'Another PayU payment is recorded for this order.' using errcode = '22023';
  end if;
  if r.state = 'captured' then return app.payu_json(r); end if;

  update public.payu_payments set state = 'captured', payu_id = p_payu_id,
      bank_ref = left(nullif(btrim(p_bank_ref), ''), 64), mode = left(nullif(btrim(p_mode), ''), 20),
      captured_at = now(), closed_at = null, note = null, checks = 0,
      split_state   = case when route = 'owner' then 'pending' end,
      next_check_at = case when route = 'owner' then now() + interval '2 minutes' end
    where txn_id = p_txn_id returning * into r;

  -- PayU has the money whatever happens next, so a posting problem must not undo the record above.
  begin
    if r.purpose = 'plan' then
      v_id := app.payu_start_plan(r);
      update public.payu_payments set posted_at = now(), subscription_id = v_id where txn_id = p_txn_id returning * into r;
    else
      v_id := app.payu_post_rent(r);
      if v_id is not null then
        update public.payu_payments set posted_at = now(), fee_payment_id = v_id where txn_id = p_txn_id returning * into r;
      else
        v_problem := 'The month was already paid. Refund this payment.';
      end if;
    end if;
  exception when others then
    v_problem := 'Could not be posted: ' || sqlerrm;
  end;

  if v_problem is not null then
    update public.payu_payments set note = left(v_problem, 200) where txn_id = p_txn_id returning * into r;
    perform app.payu_alert(r.hostel_id, 'Check a payment',
      app.rupees(r.amount_paise) || ' was paid online but is not in the rent book. ' || left(v_problem, 120),
      'payu:unposted:' || r.txn_id);
    if r.user_id is not null then
      insert into public.notifications (hostel_id, user_id, type, title, body, link)
      values (r.hostel_id, r.user_id, 'fee', 'We are checking your payment',
        'We received ' || app.rupees(r.amount_paise) || ' and are checking it. Do not pay again. We will return any extra amount.',
        case when r.purpose = 'plan' then '/owner' else '/student' end);
    end if;
  end if;
  insert into public.audit_log (action, target_type, target_id, hostel_id, meta)
  values ('payu.captured', 'payu_payment', r.txn_id, r.hostel_id, jsonb_build_object(
    'purpose', r.purpose, 'amount_paise', r.amount_paise, 'payu_id', r.payu_id, 'posted', r.posted_at is not null));
  return app.payu_json(r);
end $fn$;

create function public.payu_closed(p_txn_id text, p_note text)
returns boolean language plpgsql security definer set search_path = '' as $fn$
begin
  perform app.require_payu_service();
  -- Checked again later, because a bank can confirm a payment after PayU gave up on it.
  update public.payu_payments set state = 'closed', closed_at = now(), note = left(p_note, 200),
      checks = 0, next_check_at = now() + interval '2 hours'
    where txn_id = p_txn_id and state in ('open', 'review');
  return found;
end $fn$;

create function public.payu_review(p_txn_id text, p_note text)
returns void language plpgsql security definer set search_path = '' as $fn$
declare r public.payu_payments%rowtype;
begin
  perform app.require_payu_service();
  update public.payu_payments set state = 'review', note = left(p_note, 200)
    where txn_id = p_txn_id and state = 'open' returning * into r;
  if found then
    perform app.payu_alert(r.hostel_id, 'Check a payment',
      app.rupees(r.amount_paise) || ' needs a look in PayU: ' || left(p_note, 140), 'payu:review:' || r.txn_id);
  end if;
end $fn$;

create function public.payu_split_result(p_txn_id text, p_ok boolean, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $fn$
declare r public.payu_payments%rowtype;
begin
  perform app.require_payu_service();
  update public.payu_payments set split_state = case when p_ok then 'done' else 'failed' end,
      note = case when p_ok then null else left(p_note, 200) end,
      next_check_at = case when refund_state = 'requested' then next_check_at end
    where txn_id = p_txn_id and state = 'captured' and route = 'owner' and split_state is distinct from 'done'
    returning * into r;
  if found and not p_ok then
    perform app.payu_alert(r.hostel_id, 'Rent did not reach an owner',
      app.rupees(r.amount_paise) || ' is still in your PayU account. ' || left(coalesce(p_note, ''), 120),
      'payu:split:' || r.txn_id);
  end if;
end $fn$;

create function public.payu_settled(p_payu_id text, p_net_paise bigint, p_ref text, p_on date)
returns boolean language plpgsql security definer set search_path = '' as $fn$
begin
  perform app.require_payu_service();
  update public.payu_payments set settled_paise = p_net_paise, settlement_ref = left(upper(btrim(p_ref)), 64), settled_on = p_on
    where payu_id = p_payu_id and state = 'captured' and route <> 'owner' and settled_on is null;
  return found;
end $fn$;

create function public.payu_disputed(p_payu_id text, p_note text)
returns boolean language plpgsql security definer set search_path = '' as $fn$
declare r public.payu_payments%rowtype;
begin
  perform app.require_payu_service();
  update public.payu_payments set disputed_at = coalesce(disputed_at, now()), dispute_note = left(p_note, 200)
    where payu_id = p_payu_id and state = 'captured' returning * into r;
  if not found then return false; end if;
  perform app.payu_alert(r.hostel_id, 'A payment is disputed',
    app.rupees(r.amount_paise) || ' was disputed with the bank. Reply in the PayU dashboard before the due date.',
    'payu:dispute:' || r.txn_id);
  return true;
end $fn$;

-- Rows the worker should look up now. The next time is set before the lookup, so two runs that
-- overlap do not take the same row.
create function public.payu_claim_due(p_limit int default 25)
returns setof jsonb language plpgsql security definer set search_path = '' as $fn$
begin
  perform app.require_payu_service();
  return query
  update public.payu_payments p set checks = p.checks + 1, next_check_at = case
      when p.state = 'closed' then case when p.checks = 0 then now() + interval '22 hours' end
      when p.state = 'review' then case when p.checks < 20 then now() + interval '6 hours' end
      when p.state = 'captured' and p.refund_state = 'requested' then now() + interval '2 hours'
      else case when p.checks < 40
                then now() + least(interval '6 hours', interval '5 minutes' * power(2, least(p.checks, 7))) end end
    where p.txn_id in (select d.txn_id from public.payu_payments d where d.next_check_at <= now()
                        order by d.next_check_at limit least(greatest(coalesce(p_limit, 25), 1), 50) for update skip locked)
    returning app.payu_json(p);
end $fn$;

-- ───────────────────────── Refunds ─────────────────────────

-- p_total_paise of this payment has gone back to the payer, by a refund or a lost dispute. The rent
-- book or the plan follows. Only what is new since the last call counts, so a repeat changes nothing.
create function app.payu_returned(p_txn_id text, p_total_paise bigint, p_request_id text, p_word text)
returns void language plpgsql security definer set search_path = '' as $fn$
declare
  r       public.payu_payments%rowtype;
  b       public.subscriptions%rowtype;
  v_extra bigint;
  v_all   boolean;
  v_days  int;
  v_id    uuid;
begin
  select * into strict r from public.payu_payments where txn_id = p_txn_id;
  perform app.payu_lock(r);
  select * into strict r from public.payu_payments where txn_id = p_txn_id for update;
  v_extra := least(greatest(p_total_paise, 0), r.amount_paise) - r.refunded_paise;
  if v_extra <= 0 then return; end if;
  v_all := r.refunded_paise + v_extra = r.amount_paise;
  update public.payu_payments set refund_state = 'done', refunded_paise = refunded_paise + v_extra,
      refund_request_id = coalesce(p_request_id, refund_request_id), refund_at = coalesce(refund_at, now()),
      refunded_at = now(), note = null,
      next_check_at = case when split_state = 'pending' and not v_all then now() + interval '10 minutes' end
    where txn_id = p_txn_id returning * into r;

  if r.fee_payment_id is not null then
    update public.fee_payments set amount_paid = greatest(amount_paid - v_extra / 100.0, 0),
        notes = left(concat_ws(chr(10), nullif(notes, ''), p_word || ' ' || app.rupees(v_extra) || ' · PayU ' || r.payu_id), 2000)
      where id = r.fee_payment_id;
  elsif r.purpose = 'rent' and r.posted_at is null and not v_all then
    -- The extra part went back, so what is left may fit the month now. If not, a person still decides.
    begin
      v_id := app.payu_post_rent(r);
      if v_id is not null then
        update public.payu_payments set posted_at = now(), fee_payment_id = v_id where txn_id = p_txn_id;
      end if;
    exception when others then
      update public.payu_payments set note = left('Could not be posted: ' || sqlerrm, 200) where txn_id = p_txn_id;
    end;
  end if;

  if v_all and r.subscription_id is not null then
    update public.subscriptions set cancelled_at = now(), cancelled_by = r.refund_by, cancel_reason = p_word || ' · PayU ' || r.payu_id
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
  values ('payu.refund.done', 'payu_payment', r.txn_id, r.hostel_id,
          jsonb_build_object('refunded_paise', v_extra, 'request_id', p_request_id, 'how', p_word));
end $fn$;

create function public.payu_refund_begin(p_actor uuid, p_txn_id text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare r public.payu_payments%rowtype;
begin
  perform app.require_payu_service();
  if not exists (select 1 from public.users u where u.id = p_actor and u.role = 'super_admin'
                    and u.status = 'active' and u.deleted_at is null) then
    raise exception 'Only the Super Admin can refund.' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_reason, ''))) not between 3 and 200 then
    raise exception 'Write a short reason for the refund.' using errcode = '22023';
  end if;
  update public.payu_payments set refund_state = 'requested', refund_reason = btrim(p_reason), refund_by = p_actor,
      refund_at = now(), refund_request_id = null, checks = 0, next_check_at = now() + interval '10 minutes',
      -- A new token for each try: PayU refuses the same token twice, which stops a double refund.
      refund_token = 'RF' || left(replace(gen_random_uuid()::text, '-', ''), 20)
    where txn_id = p_txn_id and state = 'captured' and refund_state is distinct from 'requested' and refunded_paise < amount_paise
    returning * into r;
  if not found then raise exception 'This payment cannot be refunded.' using errcode = '22023'; end if;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (p_actor, 'super_admin', 'payu.refund.requested', 'payu_payment', r.txn_id, r.hostel_id,
          jsonb_build_object('amount_paise', r.amount_paise - r.refunded_paise, 'reason', r.refund_reason, 'already_sent_to_owner', r.payout_id is not null));
  return app.payu_json(r);
end $fn$;

-- p_refunded_paise is the total PayU says it has returned so far.
create function public.payu_refund_result(
  p_txn_id text, p_state text, p_refunded_paise bigint default null, p_request_id text default null, p_note text default null
) returns void language plpgsql security definer set search_path = '' as $fn$
declare r public.payu_payments%rowtype;
begin
  perform app.require_payu_service();
  if p_state not in ('requested', 'done', 'failed') then raise exception 'Unknown refund state.' using errcode = '22023'; end if;
  if p_state = 'done' then
    if exists (select 1 from public.payu_payments where txn_id = p_txn_id and state = 'captured') then
      perform app.payu_returned(p_txn_id, coalesce(p_refunded_paise, (select amount_paise from public.payu_payments where txn_id = p_txn_id)),
                                p_request_id, 'Refunded');
    end if;
    return;
  end if;
  select * into r from public.payu_payments where txn_id = p_txn_id and state = 'captured' for update;
  if not found or r.refund_state = 'done' then return; end if;
  update public.payu_payments set refund_state = p_state, refund_request_id = coalesce(p_request_id, refund_request_id),
      note = case when p_state = 'failed' then left(p_note, 200) else note end,
      next_check_at = case when p_state = 'requested' then next_check_at
                           when split_state = 'pending' then now() + interval '10 minutes' end where txn_id = p_txn_id;
  if p_state = 'failed' and r.refund_state is distinct from 'failed' then
    perform app.payu_alert(r.hostel_id, 'A refund failed',
      app.rupees(r.amount_paise - r.refunded_paise) || ' was not returned. ' || left(coalesce(p_note, 'Try again from the payment.'), 120),
      'payu:refund-failed:' || coalesce(r.refund_token, r.txn_id));
  end if;
end $fn$;

-- ───────────────────────── Super Admin ─────────────────────────

create function public.sa_payu_routes()
returns table (hostel_id uuid, hostel_name text, owner_id uuid, owner_name text, route text, child_key text,
               approval_ref text, needs_review boolean, send_to_upi text, send_to_name text, tenants int)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_payu_admin();
  return query
  select h.id, h.name, h.owner_user_id, u.full_name, g.route, g.child_key, g.approval_ref,
         g.hostel_id is not null and g.owner_id <> h.owner_user_id, x.upi_vpa, x.payee_name,
         (select count(*)::int from public.students s where s.hostel_id = h.id and s.status <> 'vacated' and s.deleted_at is null)
    from public.hostels h join public.users u on u.id = h.owner_user_id
    left join public.payu_routes g on g.hostel_id = h.id
    left join public.hostel_upi_settings x on x.hostel_id = h.id
   where h.status <> 'suspended' order by (g.hostel_id is not null), h.name;
end $fn$;

-- p_route null switches online rent off for the property.
create function public.sa_set_payu_route(
  p_hostel_id uuid, p_route text, p_child_key text default null, p_approval_ref text default null
) returns void language plpgsql security definer set search_path = '' as $fn$
declare
  v_owner uuid;
  v_child text := nullif(btrim(p_child_key), '');
  v_ref   text := nullif(btrim(p_approval_ref), '');
begin
  perform app.require_payu_admin();
  select owner_user_id into v_owner from public.hostels where id = p_hostel_id for share;
  if not found then raise exception 'Property not found.' using errcode = '22023'; end if;
  if p_route is null then
    delete from public.payu_routes where hostel_id = p_hostel_id;
  elsif p_route not in ('owner', 'platform', 'own') then
    raise exception 'Choose where the rent goes.' using errcode = '22023';
  elsif p_route = 'owner' and (v_child is null or v_child !~ '^[A-Za-z0-9]{4,32}$') then
    raise exception 'Enter the owner''s PayU merchant key.' using errcode = '22023';
  elsif p_route = 'platform' and (v_ref is null or char_length(v_ref) not between 4 and 80) then
    raise exception 'Enter the reference of PayU''s written approval.' using errcode = '22023';
  else
    insert into public.payu_routes (hostel_id, owner_id, route, child_key, approval_ref, set_by)
    values (p_hostel_id, v_owner, p_route, case when p_route = 'owner' then v_child end,
            case when p_route = 'platform' then v_ref end, auth.uid())
    on conflict (hostel_id) do update set owner_id = excluded.owner_id, route = excluded.route,
      child_key = excluded.child_key, approval_ref = excluded.approval_ref, set_by = excluded.set_by, set_at = now();
  end if;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'super_admin', 'payu.route.set', 'hostel', p_hostel_id::text, p_hostel_id,
          jsonb_build_object('route', p_route, 'approval_ref', v_ref));
end $fn$;

create function app.payu_needs_admin(r public.payu_payments)
returns boolean language sql immutable set search_path = '' as $fn$
  select r.state = 'review' or app.payu_undecided(r) or r.refund_state is not distinct from 'failed'
      or (r.refund_state is distinct from 'requested' and r.refunded_paise < r.amount_paise
          and (r.split_state is not distinct from 'failed' or r.disputed_at is not null))
$fn$;

-- p_txn_id asks for one payment, whatever its state.
create function public.sa_payu_payments(p_view text default 'all', p_limit int default 50, p_offset int default 0, p_txn_id text default null)
returns table (txn_id text, purpose text, hostel_id uuid, hostel_name text, owner_name text, payer_name text,
               period_month text, plan_id text, amount_paise bigint, state text, note text, needs_admin boolean, route text,
               opened_at timestamptz, captured_at timestamptz, payu_id text, bank_ref text, mode text, posted boolean,
               split_state text, settled_paise bigint, settlement_ref text, settled_on date, payout_id uuid,
               payout_ref text, payout_on date, refund_state text, refunded_paise bigint, disputed_at timestamptz)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_payu_admin();
  return query
  select r.txn_id, r.purpose, r.hostel_id, h.name, o.full_name, coalesce(s.full_name, p.full_name), r.period_month,
         r.plan_id, r.amount_paise, r.state, r.note, app.payu_needs_admin(r), r.route, r.opened_at, r.captured_at,
         r.payu_id, r.bank_ref, r.mode, r.posted_at is not null, r.split_state, r.settled_paise, r.settlement_ref,
         r.settled_on, r.payout_id, t.bank_ref, t.paid_on, r.refund_state, r.refunded_paise, r.disputed_at
    from public.payu_payments r
    left join public.hostels h on h.id = r.hostel_id
    left join public.users o on o.id = r.owner_id
    left join public.users p on p.id = r.user_id
    left join public.students s on s.id = r.student_id
    left join public.payu_payouts t on t.id = r.payout_id
   where case when p_txn_id is not null then r.txn_id = p_txn_id else case coalesce(p_view, 'all')
           when 'attention' then app.payu_needs_admin(r)
           when 'waiting'   then r.state = 'open' or r.refund_state = 'requested' or r.split_state = 'pending'
           else r.state <> 'closed' end end
   order by coalesce(r.captured_at, r.opened_at) desc, r.txn_id
   limit least(greatest(coalesce(p_limit, 50), 1), 500) offset greatest(coalesce(p_offset, 0), 0);
end $fn$;

-- What ShaReshi Tech still has to send, one line for each property and owner.
create function public.sa_payu_payables()
returns table (hostel_id uuid, hostel_name text, owner_id uuid, owner_name text, owner_phone text,
               send_to_upi text, send_to_name text, payments int, amount_paise bigint, in_bank_paise bigint, items jsonb)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_payu_admin();
  return query
  select r.hostel_id, min(h.name), r.owner_id, min(o.full_name), min(o.phone), min(x.upi_vpa), min(x.payee_name),
         count(*)::int, sum(r.amount_paise - r.refunded_paise)::bigint,
         coalesce(sum(r.amount_paise - r.refunded_paise) filter (where r.settled_on is not null), 0)::bigint,
         jsonb_agg(jsonb_build_object('txn_id', r.txn_id, 'tenant', coalesce(s.full_name, 'Former tenant'),
           'month', r.period_month, 'amount_paise', r.amount_paise - r.refunded_paise, 'paid_at', r.captured_at, 'settled_on', r.settled_on)
           order by r.captured_at)
    from public.payu_payments r
    left join public.hostels h on h.id = r.hostel_id
    left join public.users o on o.id = r.owner_id
    left join public.students s on s.id = r.student_id
    left join public.hostel_upi_settings x on x.hostel_id = r.hostel_id
   where app.payu_to_send(r)
   group by r.hostel_id, r.owner_id order by min(r.captured_at);
end $fn$;

-- Records a transfer the Super Admin has already made in their bank. It never moves money.
create function public.sa_record_payu_payout(
  p_txn_ids text[], p_bank_ref text, p_amount_paise bigint, p_paid_on date default null
) returns uuid language plpgsql security definer set search_path = '' as $fn$
declare
  v_ref    text := upper(btrim(p_bank_ref));
  v_ids    text[] := array(select distinct unnest(p_txn_ids));
  v_count  int; v_sum bigint; v_places int; v_hostel uuid; v_owner uuid; v_id uuid;
begin
  perform app.require_payu_admin();
  perform 1 from public.payu_payments r where r.txn_id = any (v_ids) order by r.txn_id for update;
  select count(*), sum(r.amount_paise - r.refunded_paise), count(distinct (r.hostel_id, r.owner_id)), min(r.hostel_id::text)::uuid, min(r.owner_id::text)::uuid
    into v_count, v_sum, v_places, v_hostel, v_owner
    from public.payu_payments r
   where r.txn_id = any (v_ids) and app.payu_to_send(r);
  if v_count = 0 or v_count <> cardinality(v_ids) or v_places <> 1 then
    raise exception 'Some of these payments were already sent or refunded. Refresh and choose again.' using errcode = '22023';
  end if;
  if p_amount_paise is distinct from v_sum then
    raise exception 'These payments add up to %. Send and record that amount.', app.rupees(v_sum) using errcode = '22023';
  end if;
  if v_ref is null or v_ref !~ '^[A-Z0-9][A-Z0-9./_-]{5,63}$' then
    raise exception 'Enter the bank reference (UTR) of the transfer.' using errcode = '22023';
  end if;
  if coalesce(p_paid_on, app.today()) > app.today() then
    raise exception 'The transfer date cannot be in the future.' using errcode = '22023';
  end if;
  begin
    insert into public.payu_payouts (hostel_id, owner_id, amount_paise, bank_ref, paid_on, recorded_by)
    values (v_hostel, v_owner, v_sum, v_ref, coalesce(p_paid_on, app.today()), auth.uid()) returning id into v_id;
  exception when unique_violation then
    raise exception 'That bank reference is already recorded for another transfer.' using errcode = '22023';
  end;
  update public.payu_payments set payout_id = v_id where txn_id = any (v_ids);
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'super_admin', 'payu.payout.recorded', 'payu_payout', v_id::text, v_hostel,
          jsonb_build_object('amount_paise', v_sum, 'payments', v_count, 'bank_ref', v_ref));
  if v_owner is not null then
    insert into public.notifications (hostel_id, user_id, type, title, body, link)
    values (v_hostel, v_owner, 'fee', 'Rent sent to you',
      format('%s for %s payment%s. Bank reference %s.', app.rupees(v_sum), v_count, case when v_count = 1 then '' else 's' end, v_ref),
      '/owner/payments');
  end if;
  return v_id;
end $fn$;

-- To correct a wrong entry: undo it, then record it again. Not possible once the owner says it arrived.
create function public.sa_undo_payu_payout(p_payout_id uuid)
returns void language plpgsql security definer set search_path = '' as $fn$
declare t public.payu_payouts%rowtype;
begin
  perform app.require_payu_admin();
  delete from public.payu_payouts where id = p_payout_id and received_at is null returning * into t;
  if not found then raise exception 'The owner has confirmed this transfer, so it cannot be changed.' using errcode = '22023'; end if;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'super_admin', 'payu.payout.undone', 'payu_payout', t.id::text, t.hostel_id,
          jsonb_build_object('amount_paise', t.amount_paise, 'bank_ref', t.bank_ref));
end $fn$;

-- A person has looked in PayU: an unclear payment was not paid, or a dispute is over. p_lost says that
-- the bank gave a disputed payment back to the payer, so the month or plan is not paid any more.
create function public.sa_payu_close(p_txn_id text, p_note text, p_lost boolean default false)
returns void language plpgsql security definer set search_path = '' as $fn$
declare r public.payu_payments%rowtype;
begin
  perform app.require_payu_admin();
  if char_length(btrim(coalesce(p_note, ''))) not between 3 and 200 then
    raise exception 'Write what you found in PayU.' using errcode = '22023';
  end if;
  select * into r from public.payu_payments where txn_id = p_txn_id;
  if found then perform app.payu_lock(r); end if;
  update public.payu_payments set
      state         = case when state = 'review' then 'closed' else state end,
      closed_at     = case when state = 'review' then now() else closed_at end,
      next_check_at = case when state = 'review' then null else next_check_at end,
      disputed_at   = null,
      refund_by     = case when p_lost and state = 'captured' then auth.uid() else refund_by end
    where txn_id = p_txn_id and (state = 'review' or disputed_at is not null) returning * into r;
  if not found then raise exception 'This payment does not need a decision.' using errcode = '22023'; end if;
  if p_lost and r.state = 'captured' then
    perform app.payu_returned(p_txn_id, r.amount_paise, null, 'Taken back by the bank');
  end if;
  update public.payu_payments set note = btrim(p_note) where txn_id = p_txn_id;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, meta)
  values (auth.uid(), 'super_admin', 'payu.review.closed', 'payu_payment', p_txn_id,
          jsonb_build_object('note', btrim(p_note), 'lost', coalesce(p_lost, false)));
end $fn$;

create function public.sa_payu_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_payu_admin();
  return (select jsonb_build_object(
      'attention',        count(*) filter (where app.payu_needs_admin(r)),
      'waiting',          count(*) filter (where r.state = 'open'),
      'to_send_paise',    coalesce(sum(r.amount_paise - r.refunded_paise) filter (where app.payu_to_send(r)), 0),
      'month_paise',      coalesce(sum(r.amount_paise - r.refunded_paise) filter (where r.state = 'captured'
                            and (r.captured_at at time zone 'Asia/Kolkata')::date >= date_trunc('month', app.today())::date), 0),
      'routes_ready',     (select count(*) from public.payu_routes g join public.hostels h on h.id = g.hostel_id and h.owner_user_id = g.owner_id
                            where h.status <> 'suspended'),
      'properties',       (select count(*) from public.hostels where status <> 'suspended'),
      'last_captured_at', max(r.captured_at)) from public.payu_payments r);
end $fn$;

-- ───────────────────────── Owner and tenant ─────────────────────────

-- money: with_payu | in_transit | sent | received | direct_waiting | direct | own | refunded
create function public.ow_payu_payments(p_hostel_id uuid, p_limit int default 100)
returns table (txn_id text, tenant_name text, period_month text, amount_paise bigint, paid_at timestamptz,
               money text, payout_id uuid, bank_ref text, sent_on date, sent_paise bigint, sent_open boolean)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if app.owns_hostel(p_hostel_id) is not true then raise exception 'Property not found.' using errcode = '42501'; end if;
  return query
  select r.txn_id, coalesce(s.full_name, 'Former tenant'), r.period_month,
         case when r.refunded_paise < r.amount_paise then r.amount_paise - r.refunded_paise else r.amount_paise end, r.captured_at,
         case when r.refunded_paise = r.amount_paise then 'refunded'
              when r.route = 'own' then 'own'
              when r.route = 'owner' then case r.split_state when 'done' then 'direct' else 'direct_waiting' end
              when t.received_at is not null then 'received'
              when t.id is not null then 'sent'
              when r.settled_on is not null then 'in_transit' else 'with_payu' end,
         t.id, t.bank_ref, t.paid_on, t.amount_paise, t.id is not null and t.received_at is null
    from public.payu_payments r
    left join public.students s on s.id = r.student_id
    left join public.payu_payouts t on t.id = r.payout_id
   where r.hostel_id = p_hostel_id and r.owner_id = auth.uid() and r.purpose = 'rent' and r.state = 'captured'
     and r.posted_at is not null
   order by r.captured_at desc limit least(greatest(coalesce(p_limit, 100), 1), 200);
end $fn$;

create function public.ow_payu_payout_received(p_payout_id uuid)
returns void language plpgsql security definer set search_path = '' as $fn$
begin
  if app.user_role() is distinct from 'owner'::public.user_role or app.mfa_satisfied() is not true then
    raise exception 'Not allowed.' using errcode = '42501';
  end if;
  update public.payu_payouts set received_at = coalesce(received_at, now())
    where id = p_payout_id and owner_id = auth.uid();
  if not found then raise exception 'Transfer not found.' using errcode = '22023'; end if;
end $fn$;

create function public.st_payu_payments()
returns table (txn_id text, period_month text, amount_paise bigint, opened_at timestamptz, paid_at timestamptz,
               state text, posted boolean, payu_id text, refund_state text, refunded_paise bigint)
language sql stable security definer set search_path = '' as $fn$
  select r.txn_id, r.period_month, r.amount_paise, r.opened_at, r.captured_at, r.state, r.posted_at is not null,
         r.payu_id, r.refund_state, r.refunded_paise
    from public.payu_payments r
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
    from public.payu_payments r
   where r.purpose = 'rent' and r.posted_at is not null and r.student_id is not null
     and (r.refunded_paise > 0 or r.refund_state = 'requested') and (p_month is null or r.period_month = p_month)
     and case when p_hostel_id is null then r.user_id = auth.uid() else r.hostel_id = p_hostel_id end
   order by r.refund_at desc limit 500;
end $fn$;

-- Whether the tenant's property takes rent online. Only a hint for the screen: payu_open_rent decides.
create function public.st_online_rent()
returns boolean language sql stable security definer set search_path = '' as $fn$
  select exists (select 1 from public.students s
    join public.hostels h on h.id = s.hostel_id
    join public.payu_routes g on g.hostel_id = h.id and g.owner_id = h.owner_user_id
   where s.user_id = auth.uid() and s.status <> 'vacated' and s.deleted_at is null and app.hostel_writable(h.id))
$fn$;

create function public.ow_payu_status(p_hostel_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  if app.owns_hostel(p_hostel_id) is not true then raise exception 'Property not found.' using errcode = '42501'; end if;
  return (select jsonb_build_object('route', g.route, 'send_to_upi', x.upi_vpa, 'send_to_name', x.payee_name)
    from public.hostels h
    left join public.payu_routes g on g.hostel_id = h.id and g.owner_id = h.owner_user_id
    left join public.hostel_upi_settings x on x.hostel_id = h.id
   where h.id = p_hostel_id);
end $fn$;

-- The UPI ID an owner's rent is sent to. Changing it needs a two-step login, and the Super Admin is
-- told, because someone who takes over an owner's account would change exactly this.
create or replace function public.ow_set_upi_settings(p_hostel_id uuid, p_upi_vpa text, p_payee_name text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_vpa   text := lower(regexp_replace(coalesce(p_upi_vpa, ''), '\s', '', 'g'));
  v_payee text := app.clean_line(p_payee_name);
  v_old   text;
begin
  if auth.jwt() ->> 'aal' is distinct from 'aal2' then
    raise exception 'Set up two-step verification before changing where your rent is sent.' using errcode = '42501';
  end if;
  if app.owns_hostel(p_hostel_id) is not true then
    raise exception 'You can only change your own PG.' using errcode = '42501';
  end if;
  perform app.spend('upi_settings', 20, 3600, 'Too many changes in a short time. Try again in a few minutes.');
  if v_vpa !~ '^[a-z0-9][a-z0-9._-]{1,254}@[a-z][a-z0-9.-]{1,63}$' then
    raise exception 'Enter a valid UPI ID, like name@okhdfcbank.' using errcode = 'P0001', hint = 'upi_vpa';
  end if;
  if v_payee is null or char_length(v_payee) not between 2 and 80 then
    raise exception 'Enter the payee name as your UPI app shows it.' using errcode = 'P0001', hint = 'payee_name';
  end if;
  select upi_vpa into v_old from public.hostel_upi_settings where hostel_id = p_hostel_id for update;
  insert into public.hostel_upi_settings (hostel_id, upi_vpa, payee_name, updated_by, updated_at)
  values (p_hostel_id, v_vpa, v_payee, auth.uid(), now())
  on conflict (hostel_id) do update
    set upi_vpa = excluded.upi_vpa, payee_name = excluded.payee_name, updated_by = excluded.updated_by, updated_at = now();
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'owner', 'owner.upi.set', 'hostel', p_hostel_id::text, p_hostel_id,
          jsonb_build_object('handle', split_part(v_vpa, '@', 2), 'changed', v_old is distinct from v_vpa));
  if v_old is distinct from v_vpa and exists (select 1 from public.payu_routes where hostel_id = p_hostel_id and route = 'platform') then
    perform app.payu_alert(p_hostel_id, 'An owner changed where rent is sent',
      (select name from public.hostels where id = p_hostel_id) || ' now asks for rent on ' || v_vpa || '. Call the owner before you send money.',
      'payu:upi:' || p_hostel_id || ':' || extract(epoch from clock_timestamp())::bigint);
  end if;
  return jsonb_build_object('hostel_id', p_hostel_id, 'upi_vpa', v_vpa, 'payee_name', v_payee);
end $fn$;
drop function if exists public.ow_set_upi_settings_v1(uuid, text, text);

-- ───────────────────────── Existing objects that change ─────────────────────────

-- The hourly limit is for people typing payments. Payments posted by the server do not count.
create or replace function app.rl_fee_payment()
returns trigger language plpgsql security definer set search_path = 'app', 'public' as $fn$
begin
  if app.is_service_role() then return new; end if;
  perform app.spend('fee_payment', 150, 3600,
    'That is a lot of payments in one hour. Take a short break and carry on in a few minutes — '
    'nothing already recorded has been lost.');
  return new;
end $fn$;

-- Rent reminders have never gone out: the unique index on dedupe_key is partial, so the insert was
-- refused on every day a reminder was due. The conflict target now names the index's condition. A
-- tenant with an online payment that the bank has not answered yet is not reminded that day.
do $$
declare
  v_src  text := pg_get_functiondef('app.send_rent_reminders()'::regprocedure);
  v_new  text;
begin
  v_new := replace(v_src, 'on conflict (dedupe_key) do nothing', 'on conflict (dedupe_key) where dedupe_key is not null do nothing');
  if v_new not like '%payu_payments%' then
    v_new := replace(v_new, 'and h.status = ''active''', 'and h.status = ''active''
       and not exists (select 1 from public.payu_payments pp where pp.student_id = s.id and pp.period_month = v_month
                          and pp.state in (''open'', ''review'') and pp.opened_at > now() - interval ''1 day'')');
  end if;
  if v_new not like '%where dedupe_key is not null%' or v_new not like '%payu_payments%' then
    raise exception 'app.send_rent_reminders changed; update this file.';
  end if;
  execute v_new;
end $$;

-- Calls the worker only when something is due, so a quiet day costs nothing. Settlements change once
-- a day at PayU, so those are looked up once an hour.
create function app.payu_tick()
returns void language plpgsql security definer set search_path = '' as $fn$
declare v_cfg app.push_config%rowtype;
begin
  if not exists (select 1 from public.payu_payments where next_check_at <= now())
     and not (extract(minute from now()) < 5 and exists (
       select 1 from public.payu_payments where state = 'captured' and route <> 'owner' and settled_on is null
          and captured_at between now() - interval '10 days' and now() - interval '12 hours')) then
    return;
  end if;
  select * into v_cfg from app.push_config where id;
  if not found or v_cfg.function_url is null then return; end if;
  perform net.http_post(
    url     := replace(v_cfg.function_url, '/push-send', '/payu-worker'),
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_cfg.anon_key),
    body    := '{}'::jsonb, timeout_milliseconds := 8000);
end $fn$;

-- ───────────────────────── Who may call what ─────────────────────────

revoke all on function app.require_payu_admin(), app.require_payu_service(), app.rupees(bigint),
  app.payu_alert(uuid, text, text, text), app.payu_json(public.payu_payments), app.payu_post_rent(public.payu_payments),
  app.payu_start_plan(public.payu_payments), app.payu_needs_admin(public.payu_payments), app.payu_to_send(public.payu_payments),
  app.payu_lock(public.payu_payments), app.payu_undecided(public.payu_payments), app.payu_returned(text, bigint, text, text), app.payu_tick(),
  public.payu_payer(uuid, text), public.payu_open_rent(uuid, text, bigint, text),
  public.payu_open_plan(uuid, uuid, text, text), public.payu_captured(text, bigint, text, text, text),
  public.payu_closed(text, text), public.payu_review(text, text), public.payu_split_result(text, boolean, text),
  public.payu_settled(text, bigint, text, date), public.payu_disputed(text, text), public.payu_claim_due(int),
  public.payu_refund_begin(uuid, text, text), public.payu_refund_result(text, text, bigint, text, text),
  public.sa_payu_routes(), public.sa_set_payu_route(uuid, text, text, text), public.sa_payu_payments(text, int, int, text),
  public.sa_payu_payables(), public.sa_record_payu_payout(text[], text, bigint, date), public.sa_undo_payu_payout(uuid),
  public.sa_payu_close(text, text, boolean), public.sa_payu_overview(), public.ow_payu_payments(uuid, int),
  public.ow_payu_payout_received(uuid), public.st_payu_payments(), public.rent_refunds(uuid, text),
  public.st_online_rent(), public.ow_payu_status(uuid), public.ow_set_upi_settings(uuid, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.payu_payer(uuid, text), public.payu_open_rent(uuid, text, bigint, text),
  public.payu_open_plan(uuid, uuid, text, text), public.payu_captured(text, bigint, text, text, text),
  public.payu_closed(text, text), public.payu_review(text, text), public.payu_split_result(text, boolean, text),
  public.payu_settled(text, bigint, text, date), public.payu_disputed(text, text), public.payu_claim_due(int),
  public.payu_refund_begin(uuid, text, text), public.payu_refund_result(text, text, bigint, text, text) to service_role;
grant execute on function public.sa_payu_routes(), public.sa_set_payu_route(uuid, text, text, text),
  public.sa_payu_payments(text, int, int, text), public.sa_payu_payables(),
  public.sa_record_payu_payout(text[], text, bigint, date), public.sa_undo_payu_payout(uuid),
  public.sa_payu_close(text, text, boolean), public.sa_payu_overview(), public.ow_payu_payments(uuid, int),
  public.ow_payu_payout_received(uuid), public.st_payu_payments(), public.rent_refunds(uuid, text),
  public.st_online_rent(), public.ow_payu_status(uuid), public.ow_set_upi_settings(uuid, text, text) to authenticated;

select cron.schedule('apnivaas-payu-tick', '*/5 * * * *', 'select app.payu_tick()');

commit;
