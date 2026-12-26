-- Rent for every owner is collected through Apnivaas until Cashfree activates Easy Split.
--
-- The Super Admin turns this on in the app (sa_set_collect_for_all). It starts switched off, so applying
-- this file changes nothing for tenants. While it is on, a property without its own setting takes rent
-- through the Super Admin's Cashfree account (route 'platform'). The Super Admin then sends each owner the
-- full rent by bank transfer and records it here; the owner says that it arrived. Nothing in this file
-- moves money.
--
-- Three facts about such a rent are stored separately: Cashfree has it (captured_at), Cashfree paid it
-- into the bank (settled_on), and it was sent on to the owner (payout_id).
--
-- No row of online_payments or online_routes is changed: the file adds columns and allows more routes.
begin;

-- ───────────────────────── Tables ─────────────────────────

-- One row. With collect_for_all a property without its own row in online_routes uses 'platform'.
create table public.online_settings (
  id              boolean primary key default true check (id),
  collect_for_all boolean not null default false
);
insert into public.online_settings default values;

-- Bank transfers to owners that the Super Admin has made. They outlive the property and the people.
create table public.online_payouts (
  id           uuid primary key default gen_random_uuid(),
  hostel_id    uuid references public.hostels(id) on delete set null,
  owner_id     uuid references public.users(id) on delete set null,
  amount_paise bigint not null check (amount_paise > 0),
  bank_ref     text not null unique check (bank_ref ~ '^[A-Z0-9][A-Z0-9./_-]{5,63}$'),
  paid_on      date not null,
  recorded_by  uuid references public.users(id) on delete set null,
  received_at  timestamptz,
  created_at   timestamptz not null default now()
);

-- Where an owner wants their rent sent. It counts only while owner_id is the present owner, so a new
-- owner's rent never goes to the old one's UPI ID.
create table public.online_send_to (
  hostel_id  uuid primary key references public.hostels(id) on delete cascade,
  owner_id   uuid not null references public.users(id) on delete cascade,
  upi_id     text not null,
  payee_name text not null check (char_length(payee_name) between 2 and 80),
  set_at     timestamptz not null default now()
);

alter table public.online_routes drop constraint online_routes_route_check,
  add constraint online_routes_route_check check (route in ('owner', 'own', 'platform', 'off'));
comment on column public.online_routes.route is
  'owner = to the owner''s own account (Easy Split); own = the property of the account holder; platform = through Apnivaas, sent on by hand; off = no online rent. No row = the general setting.';

alter table public.online_payments drop constraint online_payments_route_check,
  add constraint online_payments_route_check check (route in ('owner', 'own', 'platform')),
  add column payout_id         uuid references public.online_payouts(id) on delete set null,
  -- What Cashfree paid into the bank for this payment, and its charge with tax.
  add column settled_paise     bigint check (settled_paise >= 0),
  add column settlement_ref    text,
  add column settled_on        date,
  add column fee_paise         bigint check (fee_paise >= 0),
  add column settle_checked_at timestamptz;
create index online_by_payout on public.online_payments (payout_id) where payout_id is not null;

alter table public.online_settings enable row level security;
alter table public.online_payouts  enable row level security;
alter table public.online_send_to  enable row level security;
-- No policies: people read these through the functions below, which check who is asking.
revoke all on public.online_settings, public.online_payouts, public.online_send_to from public, anon, authenticated, service_role;
grant select on public.online_settings, public.online_payouts, public.online_send_to to service_role;

-- ───────────────────────── Shared helpers ─────────────────────────

-- The route that counts now, or null. A row made for an earlier owner does not count.
create function app.online_route(p_hostel uuid)
returns text language sql stable security definer set search_path = '' as $fn$
  select coalesce(
    (select g.route from public.online_routes g join public.hostels h on h.id = g.hostel_id and h.owner_user_id = g.owner_id
      where g.hostel_id = p_hostel),
    (select 'platform' from public.online_settings where collect_for_all))
$fn$;

-- Rent that is held for an owner and still has to be sent: some of it left after refunds, and no open
-- dispute, because a bank can take disputed money back.
create function app.online_to_send(r public.online_payments)
returns boolean language sql immutable set search_path = '' as $fn$
  select r.purpose = 'rent' and r.route = 'platform' and r.state = 'captured' and r.posted_at is not null
     and r.payout_id is null and r.disputed_at is null
     and r.refund_state is distinct from 'requested' and r.refunded_paise < r.amount_paise
$fn$;

-- Rent paid for this owner that they do not have yet: 'send' when some of it can be sent now, 'held' when a
-- dispute or an open refund holds all of it, null when there is none.
create function app.online_owed(p_owner uuid)
returns text language sql stable security definer set search_path = '' as $fn$
  select case when bool_or(app.online_to_send(r)) then 'send' when count(*) > 0 then 'held' end
    from public.online_payments r
   where r.owner_id = p_owner and r.purpose = 'rent' and r.route = 'platform' and r.state = 'captured'
     and r.posted_at is not null and r.payout_id is null and r.refunded_paise < r.amount_paise
$fn$;

-- No login is deleted while its rent is still here, whoever deletes it: the payment would forget its owner.
-- The error is the one app.erase_student() already handles, so the nightly clean-up keeps that login,
-- raises an alert and goes on with the next person.
create function app.online_keep_owner()
returns trigger language plpgsql security definer set search_path = '' as $fn$
begin
  if app.online_owed(old.id) is not null then
    raise exception 'Rent for this owner has not been sent yet.' using errcode = '23503';
  end if;
  return old;
end $fn$;
create trigger users_online_keep_owner before delete on public.users
  for each row execute function app.online_keep_owner();

-- Whether to ask Cashfree now if it has paid this payment into the bank: from half a day after the
-- payment, at most three times a day, for ten days. Money split to an owner never comes to our bank.
create function app.online_unsettled(r public.online_payments)
returns boolean language sql stable set search_path = '' as $fn$
  select r.state = 'captured' and r.route <> 'owner' and r.settled_on is null and r.refunded_paise < r.amount_paise
     and r.captured_at between now() - interval '10 days' and now() - interval '12 hours'
     and (r.settle_checked_at is null or r.settle_checked_at < now() - interval '8 hours')
$fn$;

-- ───────────────────────── Paying rent ─────────────────────────

create or replace function public.online_open_rent(
  p_user_id uuid, p_month text, p_expected_paise bigint, p_merchant_digest text
) returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  s       public.students%rowtype;
  h       public.hostels%rowtype;
  v_route text;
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
      select 1 from public.hostels ho left join public.online_routes x on x.hostel_id = ho.id and r.route = 'owner'
       where ho.id = r.hostel_id and ho.owner_user_id = r.owner_id and app.online_route(ho.id) = r.route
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
  v_route := app.online_route(h.id);
  if v_route is null or v_route = 'off' then return jsonb_build_object('state', 'not_ready', 'amount_paise', v_paise); end if;
  if p_expected_paise is null then return jsonb_build_object('state', 'none', 'amount_paise', v_paise); end if;
  if p_expected_paise <> v_paise then return jsonb_build_object('state', 'changed', 'amount_paise', v_paise); end if;

  insert into public.online_payments (purpose, hostel_id, student_id, user_id, owner_id, period_month,
                                    amount_paise, merchant_digest, route, vendor_id)
  values ('rent', h.id, s.id, p_user_id, h.owner_user_id, p_month, v_paise, p_merchant_digest, v_route,
          case when v_route = 'owner' then (select x.vendor_id from public.online_routes x where x.hostel_id = h.id) end)
  returning * into r;
  return app.online_json(r) || jsonb_build_object('state', 'ready', 'property', h.name);
end $fn$;

-- Whether the tenant's property takes rent online. Only a hint for the screen: online_open_rent decides.
create or replace function public.st_online_rent()
returns boolean language sql stable security definer set search_path = '' as $fn$
  select exists (select 1 from public.students s
    join public.hostels h on h.id = s.hostel_id
   where s.user_id = auth.uid() and s.status <> 'vacated' and s.deleted_at is null and app.hostel_writable(h.id)
     and app.online_route(h.id) in ('owner', 'own', 'platform'))
$fn$;

-- ───────────────────────── Settlements (edge functions only) ─────────────────────────

-- Payments whose settlement the worker should look up now. The time is set before the lookup, so two
-- runs that overlap do not take the same row.
create function public.online_claim_unsettled(p_limit int default 5)
returns setof jsonb language plpgsql security definer set search_path = '' as $fn$
begin
  perform app.require_online_service();
  return query
  update public.online_payments p set settle_checked_at = now()
    where p.txn_id in (select d.txn_id from public.online_payments d where app.online_unsettled(d)
                        order by d.settle_checked_at nulls first, d.captured_at
                        limit least(greatest(coalesce(p_limit, 5), 1), 20) for update skip locked)
    returning app.online_json(p);
end $fn$;

create function public.online_settled(p_cf_payment_id text, p_net_paise bigint, p_fee_paise bigint, p_ref text, p_on date)
returns boolean language plpgsql security definer set search_path = '' as $fn$
begin
  perform app.require_online_service();
  if p_on is null then return false; end if;
  update public.online_payments set settled_paise = p_net_paise, fee_paise = p_fee_paise,
      settlement_ref = left(upper(btrim(p_ref)), 64), settled_on = p_on
    where cf_payment_id = p_cf_payment_id and state = 'captured' and route <> 'owner' and settled_on is null;
  return found;
end $fn$;

-- Calls the worker only when something is due, so a quiet day costs nothing.
create or replace function app.online_tick()
returns void language plpgsql security definer set search_path = '' as $fn$
declare v_cfg app.push_config%rowtype;
begin
  if not exists (select 1 from public.online_payments p where p.next_check_at <= now() or app.online_unsettled(p)) then return; end if;
  select * into v_cfg from app.push_config where id;
  if not found or v_cfg.function_url is null then return; end if;
  perform net.http_post(
    url     := replace(v_cfg.function_url, '/push-send', '/pay-worker'),
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_cfg.anon_key),
    body    := '{}'::jsonb, timeout_milliseconds := 8000);
end $fn$;

-- ───────────────────────── Super Admin ─────────────────────────

drop function public.sa_online_routes(), public.sa_online_payments(text, int, int, text), public.ow_online_payments(uuid, int);

create function public.sa_online_routes()
returns table (hostel_id uuid, hostel_name text, owner_id uuid, owner_name text, route text, vendor_id text,
               needs_review boolean, tenants int, setting text)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_online_admin();
  return query
  select h.id, h.name, h.owner_user_id, u.full_name, app.online_route(h.id),
         case when g.owner_id = h.owner_user_id then g.vendor_id end,
         g.hostel_id is not null and g.owner_id <> h.owner_user_id,
         (select count(*)::int from public.students s where s.hostel_id = h.id and s.status <> 'vacated' and s.deleted_at is null),
         case when g.owner_id = h.owner_user_id then 'own setting' else 'general' end
    from public.hostels h join public.users u on u.id = h.owner_user_id
    left join public.online_routes g on g.hostel_id = h.id
   where h.status <> 'suspended' order by h.name, h.id;
end $fn$;

-- p_route null: the property follows the general setting again.
create or replace function public.sa_set_online_route(p_hostel_id uuid, p_route text, p_vendor_id text default null)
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
  elsif p_route not in ('owner', 'own', 'platform', 'off') then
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

create function public.sa_set_collect_for_all(p_on boolean)
returns void language plpgsql security definer set search_path = '' as $fn$
begin
  perform app.require_online_admin();
  if p_on is null then raise exception 'Choose on or off.' using errcode = '22023'; end if;
  update public.online_settings set collect_for_all = p_on where id and collect_for_all is distinct from p_on;
  if not found then return; end if;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, meta)
  values (auth.uid(), 'super_admin', 'online.collect_for_all.set', 'online_settings', 'general', jsonb_build_object('on', p_on));
end $fn$;

-- p_txn_id asks for one payment, whatever its state.
create function public.sa_online_payments(p_view text default 'all', p_limit int default 50, p_offset int default 0, p_txn_id text default null)
returns table (txn_id text, purpose text, hostel_id uuid, hostel_name text, owner_name text, payer_name text,
               period_month text, plan_id text, amount_paise bigint, state text, note text, needs_admin boolean, route text,
               opened_at timestamptz, captured_at timestamptz, cf_payment_id text, bank_ref text, mode text, posted boolean,
               split_state text, refund_state text, refunded_paise bigint, disputed_at timestamptz,
               payout_id uuid, payout_ref text, payout_on date, settled_paise bigint, settlement_ref text, settled_on date,
               fee_paise bigint)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_online_admin();
  return query
  select r.txn_id, r.purpose, r.hostel_id, h.name, o.full_name, coalesce(s.full_name, p.full_name), r.period_month,
         r.plan_id, r.amount_paise, r.state, r.note, app.online_needs_admin(r), r.route, r.opened_at, r.captured_at,
         r.cf_payment_id, r.bank_ref, r.mode, r.posted_at is not null, r.split_state,
         r.refund_state, r.refunded_paise, r.disputed_at,
         r.payout_id, t.bank_ref, t.paid_on, r.settled_paise, r.settlement_ref, r.settled_on, r.fee_paise
    from public.online_payments r
    left join public.hostels h on h.id = r.hostel_id
    left join public.users o on o.id = r.owner_id
    left join public.users p on p.id = r.user_id
    left join public.students s on s.id = r.student_id
    left join public.online_payouts t on t.id = r.payout_id
   where case when p_txn_id is not null then r.txn_id = p_txn_id else case coalesce(p_view, 'all')
           when 'attention' then app.online_needs_admin(r)
           when 'waiting'   then r.state = 'open' or r.refund_state = 'requested' or r.split_state = 'pending'
           else r.state <> 'closed' end end
   order by coalesce(r.captured_at, r.opened_at) desc, r.txn_id
   limit least(greatest(coalesce(p_limit, 50), 1), 500) offset greatest(coalesce(p_offset, 0), 0);
end $fn$;

create or replace function public.sa_online_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_online_admin();
  return (select jsonb_build_object(
      'attention',        count(*) filter (where app.online_needs_admin(r)),
      'waiting',          count(*) filter (where r.state = 'open'),
      'month_paise',      coalesce(sum(r.amount_paise - r.refunded_paise) filter (where r.state = 'captured'
                            and (r.captured_at at time zone 'Asia/Kolkata')::date >= date_trunc('month', app.today())::date), 0),
      'routes_ready',     (select count(*) from public.hostels h
                            where h.status <> 'suspended' and app.online_route(h.id) in ('owner', 'own', 'platform')),
      'properties',       (select count(*) from public.hostels where status <> 'suspended'),
      'to_send_paise',    coalesce(sum(r.amount_paise - r.refunded_paise) filter (where app.online_to_send(r)), 0),
      'to_send_owners',   count(distinct coalesce(r.owner_id::text, '')) filter (where app.online_to_send(r)),
      'in_bank_paise',    coalesce(sum(r.amount_paise - r.refunded_paise) filter (where app.online_to_send(r) and r.settled_on is not null), 0),
      'collect_for_all',  (select collect_for_all from public.online_settings where id),
      'last_captured_at', max(r.captured_at)) from public.online_payments r);
end $fn$;

-- What still has to be sent, one line for each property and the owner the rent was paid for.
create function public.sa_online_payables()
returns table (hostel_id uuid, hostel_name text, owner_id uuid, owner_name text, owner_phone text,
               send_to_upi text, send_to_name text, payments int, amount_paise bigint, in_bank_paise bigint, items jsonb)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_online_admin();
  return query
  select r.hostel_id, min(h.name), r.owner_id, min(o.full_name), min(o.phone), min(x.upi_id), min(x.payee_name),
         count(*)::int, sum(r.amount_paise - r.refunded_paise)::bigint,
         coalesce(sum(r.amount_paise - r.refunded_paise) filter (where r.settled_on is not null), 0)::bigint,
         jsonb_agg(jsonb_build_object('txn_id', r.txn_id, 'tenant', coalesce(s.full_name, 'Former tenant'),
           'month', r.period_month, 'amount_paise', r.amount_paise - r.refunded_paise, 'paid_at', r.captured_at, 'settled_on', r.settled_on)
           order by r.captured_at)
    from public.online_payments r
    left join public.hostels h on h.id = r.hostel_id
    left join public.users o on o.id = r.owner_id
    left join public.students s on s.id = r.student_id
    left join public.online_send_to x on x.hostel_id = r.hostel_id and x.owner_id = r.owner_id and x.owner_id = h.owner_user_id
   where app.online_to_send(r)
   group by r.hostel_id, r.owner_id order by min(r.captured_at);
end $fn$;

-- Records a transfer the Super Admin has already made in their bank. It never moves money.
create function public.sa_record_online_payout(
  p_txn_ids text[], p_bank_ref text, p_amount_paise bigint, p_paid_on date default null
) returns uuid language plpgsql security definer set search_path = '' as $fn$
declare
  v_ref    text := upper(btrim(p_bank_ref));
  v_ids    text[] := array(select distinct unnest(p_txn_ids));
  v_count  int; v_sum bigint; v_places int; v_hostel uuid; v_owner uuid; v_id uuid; v_why text; v_part boolean;
begin
  perform app.require_online_admin();
  perform 1 from public.online_payments r where r.txn_id = any (v_ids) order by r.txn_id for update;
  select count(*), sum(r.amount_paise - r.refunded_paise), count(distinct (r.hostel_id, r.owner_id)), min(r.hostel_id::text)::uuid, min(r.owner_id::text)::uuid,
         bool_or(r.refunded_paise > 0)
    into v_count, v_sum, v_places, v_hostel, v_owner, v_part
    from public.online_payments r
   where r.txn_id = any (v_ids) and app.online_to_send(r);
  if v_count = 0 or v_count <> cardinality(v_ids) then
    select case when bool_or(r.payout_id is not null) then 'One of these payments was already sent.'
                when bool_or(r.disputed_at is not null) then 'One of these payments is disputed now, so its rent has to wait.'
                when bool_or(r.refund_state = 'requested' or r.refunded_paise > 0) then 'One of these payments was refunded, or its refund has started.'
                else 'Some of these payments cannot be sent.' end
      into v_why from public.online_payments r where r.txn_id = any (v_ids) and not app.online_to_send(r);
    raise exception '% Refresh and choose again.', v_why using errcode = '22023';
  end if;
  if v_places <> 1 then
    raise exception 'Make a separate transfer for each property.' using errcode = '22023';
  end if;
  if p_amount_paise is distinct from v_sum then
    if v_part then
      raise exception 'Part of this rent was refunded. These payments now add up to %. Refresh and check.', app.rupees(v_sum) using errcode = '22023';
    end if;
    raise exception 'These payments add up to %. Send and record that amount.', app.rupees(v_sum) using errcode = '22023';
  end if;
  if v_ref is null or v_ref !~ '^[A-Z0-9][A-Z0-9./_-]{5,63}$' then
    raise exception 'Enter the bank reference (UTR) of the transfer.' using errcode = '22023';
  end if;
  if coalesce(p_paid_on, app.today()) > app.today() then
    raise exception 'The transfer date cannot be in the future.' using errcode = '22023';
  end if;
  begin
    insert into public.online_payouts (hostel_id, owner_id, amount_paise, bank_ref, paid_on, recorded_by)
    values (v_hostel, v_owner, v_sum, v_ref, coalesce(p_paid_on, app.today()), auth.uid()) returning id into v_id;
  exception when unique_violation then
    raise exception 'That bank reference is already recorded for another transfer.' using errcode = '22023';
  end;
  update public.online_payments set payout_id = v_id where txn_id = any (v_ids);
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'super_admin', 'online.payout.recorded', 'online_payout', v_id::text, v_hostel,
          jsonb_build_object('amount_paise', v_sum, 'payments', v_count, 'bank_ref', v_ref, 'txn_ids', to_jsonb(v_ids)));
  if v_owner is not null then
    insert into public.notifications (hostel_id, user_id, type, title, body, link)
    values (v_hostel, v_owner, 'fee', 'Rent sent to you',
      format('%s for %s payment%s. Bank reference %s.', app.rupees(v_sum), v_count, case when v_count = 1 then '' else 's' end, v_ref),
      '/owner/payments');
  end if;
  return v_id;
end $fn$;

-- To correct a wrong entry: undo it, then record it again. Not possible once the owner says it arrived, nor
-- when a payment was refunded or disputed after the transfer: the list would then ask for less than was sent.
create function public.sa_undo_online_payout(p_payout_id uuid)
returns void language plpgsql security definer set search_path = '' as $fn$
declare
  t      public.online_payouts%rowtype;
  v_ids  jsonb;
  v_left bigint;
  v_held boolean;
begin
  perform app.require_online_admin();
  perform 1 from public.online_payments where payout_id = p_payout_id order by txn_id for update;
  select jsonb_agg(txn_id), sum(amount_paise - refunded_paise), bool_or(disputed_at is not null or refund_state is not distinct from 'requested')
    into v_ids, v_left, v_held from public.online_payments where payout_id = p_payout_id;
  delete from public.online_payouts where id = p_payout_id and received_at is null returning * into t;
  if not found then
    raise exception 'The owner has confirmed this transfer, or it was undone already. Refresh the list.' using errcode = '22023';
  end if;
  if v_held or v_left <> t.amount_paise then
    raise exception 'A payment in this transfer was refunded or disputed after you sent the money, so the entry stays.' using errcode = '22023';
  end if;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'super_admin', 'online.payout.undone', 'online_payout', t.id::text, t.hostel_id,
          jsonb_build_object('amount_paise', t.amount_paise, 'bank_ref', t.bank_ref, 'txn_ids', v_ids));
  if t.owner_id is not null then
    insert into public.notifications (hostel_id, user_id, type, title, body, link)
    values (t.hostel_id, t.owner_id, 'fee', 'A transfer was corrected',
      format('The entry of %s with bank reference %s was taken back.', app.rupees(t.amount_paise), t.bank_ref), '/owner/payments');
  end if;
end $fn$;

create function public.sa_online_payouts(p_limit int default 50, p_offset int default 0)
returns table (id uuid, hostel_name text, owner_name text, amount_paise bigint, bank_ref text, paid_on date,
               received_at timestamptz, payments int)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_online_admin();
  return query
  select t.id, h.name, o.full_name, t.amount_paise, t.bank_ref, t.paid_on, t.received_at,
         (select count(*)::int from public.online_payments r where r.payout_id = t.id)
    from public.online_payouts t
    left join public.hostels h on h.id = t.hostel_id
    left join public.users o on o.id = t.owner_id
   order by t.paid_on desc, t.created_at desc, t.id
   limit least(greatest(coalesce(p_limit, 50), 1), 500) offset greatest(coalesce(p_offset, 0), 0);
end $fn$;

-- Everything on the Super Admin's home. The rules are those of the lists it opens:
--   signups_waiting     sa_signups('no_pg'): signed up, but has no property yet
--   demo_requests_open  sa_demo_requests('requested')
--   deletions_waiting   sa_deleted_accounts('self_request') that can still be deleted for good
--   plans_*             app.subscription_state; suspended properties are left out, while one whose plan
--                       ended is read-only by itself and counts
-- plan_income_month is in rupees, as in rpc_sa_dashboard.
create function public.sa_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare
  v_today date := app.today();
  v_month timestamptz := date_trunc('month', app.today()::timestamp) at time zone 'Asia/Kolkata';
  v jsonb;
begin
  perform app.require_online_admin();
  select jsonb_build_object(
      'payments_attention', count(*) filter (where app.online_needs_admin(r)),
      'to_send_paise',      coalesce(sum(r.amount_paise - r.refunded_paise) filter (where app.online_to_send(r)), 0),
      'to_send_owners',     count(distinct coalesce(r.owner_id::text, '')) filter (where app.online_to_send(r)),
      'rent_month_paise',   coalesce(sum(r.amount_paise - r.refunded_paise) filter (
                              where r.purpose = 'rent' and r.state = 'captured' and r.captured_at >= v_month), 0))
    into v from public.online_payments r;
  v := v || (select jsonb_build_object(
      'properties_active', count(*) filter (where h.status = 'active'),
      'properties_total',  count(*),
      'plans_ending',      count(*) filter (where h.status <> 'suspended' and s.last between v_today and v_today + 14),
      'plans_ended',       count(*) filter (where h.status <> 'suspended' and (s.last is null or s.last < v_today)))
    from public.hostels h
    left join lateral (select max(b.end_date) as last from public.subscriptions b
                        where b.hostel_id = h.id and b.cancelled_at is null) s on true);
  return v || jsonb_build_object(
    'owners',               (select count(*) from public.users u where u.role = 'owner' and u.deleted_at is null),
    'tenants',              (select count(*) from public.students s where s.status <> 'vacated'),
    'plan_income_month',    (select coalesce(sum(b.amount), 0) from public.subscriptions b where b.created_at >= v_month and b.cancelled_at is null),
    'signups_waiting',      (select count(*) from public.users u where u.role = 'owner' and u.signup_source <> 'admin' and u.deleted_at is null
                               and not exists (select 1 from public.hostels h where h.owner_user_id = u.id)),
    'demo_requests_open',   (select count(*) from public.demo_requests d where d.status = 'requested'),
    'deletions_waiting',    (select count(distinct d.user_id) from public.account_deletions d join public.users u on u.id = d.user_id and u.role <> 'super_admin'
                              where d.kind = 'self_request' and not exists (
                                select 1 from public.account_deletions p where p.user_id = d.user_id and p.purged_at is not null)),
    'security_alerts_open', (select count(*) from public.security_alerts a where a.acknowledged_at is null));
end $fn$;

-- ───────────────────────── Owner ─────────────────────────

-- money: with_cashfree | in_transit | held | sent | received | own | direct_waiting | direct | refunded
-- held: a refund was started or the bank disputes it, so sa_online_payables() leaves it out too.
create function public.ow_online_payments(p_hostel_id uuid, p_limit int default 100)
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
              when not app.online_to_send(r) then 'held'
              when r.settled_on is not null then 'in_transit' else 'with_cashfree' end,
         t.id, t.bank_ref, t.paid_on, t.amount_paise, t.id is not null and t.received_at is null
    from public.online_payments r
    left join public.students s on s.id = r.student_id
    left join public.online_payouts t on t.id = r.payout_id
   where r.hostel_id = p_hostel_id and r.owner_id = auth.uid() and r.purpose = 'rent' and r.state = 'captured'
     and r.posted_at is not null
   order by r.captured_at desc limit least(greatest(coalesce(p_limit, 100), 1), 200);
end $fn$;

create or replace function public.ow_online_status(p_hostel_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  if app.owns_hostel(p_hostel_id) is not true then raise exception 'Property not found.' using errcode = '42501'; end if;
  return (select jsonb_build_object('route', app.online_route(h.id), 'send_to_upi', x.upi_id, 'send_to_name', x.payee_name)
    from public.hostels h
    left join public.online_send_to x on x.hostel_id = h.id and x.owner_id = h.owner_user_id
   where h.id = p_hostel_id);
end $fn$;

-- Changing it needs a two-step login, and the Super Admin is told, because someone who takes over an
-- owner's account would change exactly this.
create function public.ow_set_send_to(p_hostel_id uuid, p_upi_id text, p_payee_name text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_upi   text := lower(regexp_replace(coalesce(p_upi_id, ''), '\s', '', 'g'));
  v_payee text := app.clean_line(p_payee_name);
  v_old   public.online_send_to%rowtype;
begin
  if auth.jwt() ->> 'aal' is distinct from 'aal2' then
    raise exception 'Set up two-step verification before changing where your rent is sent.' using errcode = '42501';
  end if;
  if app.owns_hostel(p_hostel_id) is not true then
    raise exception 'You can only change your own PG.' using errcode = '42501';
  end if;
  perform app.spend('send_to', 20, 3600, 'Too many changes in a short time. Try again in a few minutes.');
  if v_upi !~ '^[a-z0-9][a-z0-9._-]{1,254}@[a-z][a-z0-9.-]{1,63}$' then
    raise exception 'Enter a valid UPI ID, like name@okhdfcbank.' using errcode = 'P0001', hint = 'upi_id';
  end if;
  if v_payee is null or char_length(v_payee) not between 2 and 80 then
    raise exception 'Enter the payee name as your UPI app shows it.' using errcode = 'P0001', hint = 'payee_name';
  end if;
  select * into v_old from public.online_send_to where hostel_id = p_hostel_id for update;
  insert into public.online_send_to (hostel_id, owner_id, upi_id, payee_name) values (p_hostel_id, auth.uid(), v_upi, v_payee)
  on conflict (hostel_id) do update
    set owner_id = excluded.owner_id, upi_id = excluded.upi_id, payee_name = excluded.payee_name, set_at = now();
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'owner', 'owner.send_to.set', 'hostel', p_hostel_id::text, p_hostel_id,
          jsonb_build_object('handle', split_part(v_upi, '@', 2), 'changed', v_old.upi_id is distinct from v_upi));
  if (v_old.owner_id, v_old.upi_id, v_old.payee_name) is distinct from (auth.uid(), v_upi, v_payee) then
    perform app.online_alert(p_hostel_id, 'An owner changed where rent is sent',
      -- Without the UPI ID: push messages pass through Google.
      'See Money, To send for ' || (select name from public.hostels where id = p_hostel_id) || '. Call the owner before you send money.',
      'online:send-to:' || p_hostel_id || ':' || gen_random_uuid());
  end if;
  return jsonb_build_object('send_to_upi', v_upi, 'send_to_name', v_payee);
end $fn$;

create function public.ow_online_payout_received(p_payout_id uuid)
returns void language plpgsql security definer set search_path = '' as $fn$
declare t public.online_payouts%rowtype;
begin
  if app.user_role() is distinct from 'owner'::public.user_role or app.mfa_satisfied() is not true then
    raise exception 'Not allowed.' using errcode = '42501';
  end if;
  select * into t from public.online_payouts where id = p_payout_id and owner_id = auth.uid() for update;
  if not found then raise exception 'Transfer not found.' using errcode = '22023'; end if;
  if t.received_at is not null then return; end if;
  update public.online_payouts set received_at = now() where id = p_payout_id;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'owner', 'online.payout.received', 'online_payout', t.id::text, t.hostel_id,
          jsonb_build_object('amount_paise', t.amount_paise, 'bank_ref', t.bank_ref));
end $fn$;

-- ───────────────────────── Existing objects that change ─────────────────────────

do $$
declare v_old text; v_new text;
begin
  -- The record of a refund says whether the owner already has the money.
  v_old := pg_get_functiondef('public.online_refund_begin(uuid, text, text)'::regprocedure);
  v_new := replace(v_old, 'r.split_state is not distinct from ''done''', '(r.split_state is not distinct from ''done'' or r.payout_id is not null)');
  if v_new = v_old then raise exception 'online_refund_begin changed; update this file.'; end if;
  execute v_new;
  -- Deleting an account for good also deletes the UPI ID the rent was sent to.
  v_old := pg_get_functiondef('public.sa_purge_account(uuid, text)'::regprocedure);
  v_new := replace(v_old, '  delete from public.demo_requests where owner_user_id = p_user;',
    '  delete from public.demo_requests where owner_user_id = p_user;' || chr(10) || '  delete from public.online_send_to where owner_id = p_user;');
  if v_new = v_old then raise exception 'sa_purge_account changed; update this file.'; end if;
  -- But not while rent for that owner is still here.
  v_old := v_new;
  v_new := replace(v_old, '  perform app.spend(''sa_purge''', $add$  if app.online_owed(p_user) = 'send' then
    raise exception 'Rent for this owner is still to be sent. Send it first, then delete the account.' using errcode = 'P0001';
  elsif app.online_owed(p_user) = 'held' then
    raise exception 'Rent for this owner is held by a dispute or a refund. Settle that first, then delete the account.' using errcode = 'P0001';
  end if;
$add$ || '  perform app.spend(''sa_purge''');
  if v_new = v_old then raise exception 'sa_purge_account changed; update this file.'; end if;
  execute v_new;
  -- The same for somebody who deletes their own account, in words meant for them.
  v_old := pg_get_functiondef('public.me_delete_account()'::regprocedure);
  v_new := replace(v_old, '    delete from auth.users where id = v_uid;', $add$    if app.online_owed(v_uid) is not null then
      raise exception 'Some of your rent has not been sent to you yet. Delete your account after it has arrived.' using errcode = 'P0001';
    end if;
$add$ || '    delete from auth.users where id = v_uid;');
  if v_new = v_old then raise exception 'me_delete_account changed; update this file.'; end if;
  execute v_new;
end $$;

-- ───────────────────────── Who may call what ─────────────────────────

revoke all on function app.online_route(uuid), app.online_to_send(public.online_payments), app.online_unsettled(public.online_payments),
  app.online_owed(uuid), app.online_keep_owner(),
  public.online_claim_unsettled(int), public.online_settled(text, bigint, bigint, text, date),
  public.sa_online_routes(), public.sa_set_collect_for_all(boolean), public.sa_online_payments(text, int, int, text),
  public.sa_online_payables(), public.sa_record_online_payout(text[], text, bigint, date), public.sa_undo_online_payout(uuid),
  public.sa_online_payouts(int, int), public.sa_home(), public.ow_online_payments(uuid, int),
  public.ow_set_send_to(uuid, text, text), public.ow_online_payout_received(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.online_claim_unsettled(int), public.online_settled(text, bigint, bigint, text, date) to service_role;
grant execute on function
  public.sa_online_routes(), public.sa_set_collect_for_all(boolean), public.sa_online_payments(text, int, int, text),
  public.sa_online_payables(), public.sa_record_online_payout(text[], text, bigint, date), public.sa_undo_online_payout(uuid),
  public.sa_online_payouts(int, int), public.sa_home(), public.ow_online_payments(uuid, int),
  public.ow_set_send_to(uuid, text, text), public.ow_online_payout_received(uuid) to authenticated;

notify pgrst, 'reload schema';

commit;
