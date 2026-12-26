-- UNDO 2026-12-27-collect-for-owners.sql. Only while no rent was collected for an owner and no transfer
-- was recorded: those are money records. To stop collecting, use the switch in the app instead.
--
-- Every row of online_payments stays; what Cashfree said about settlements is lost and can be asked
-- again. A property set to 'platform' or 'off' has no online rent afterwards, as before.
--
-- Before you run it:
--   1. Deploy the pay-worker AND the pay-admin of 2026-12-25. The later ones call online_claim_unsettled()
--      and online_settled(), which this file removes.
--   2. Save the table online_send_to. The UPI IDs that owners entered are in it, and they are lost.
begin;

lock table public.online_payments, public.online_payouts in access exclusive mode;
do $$ begin
  if exists (select 1 from public.online_payments where route = 'platform') or exists (select 1 from public.online_payouts) then
    raise exception 'Rent was collected for owners. Keep the tables and switch the collecting off instead.';
  end if;
end $$;

drop function public.sa_online_routes(), public.sa_online_payments(text, int, int, text), public.ow_online_payments(uuid, int),
  public.online_claim_unsettled(int), public.online_settled(text, bigint, bigint, text, date), public.sa_set_collect_for_all(boolean),
  public.sa_online_payables(), public.sa_record_online_payout(text[], text, bigint, date), public.sa_undo_online_payout(uuid),
  public.sa_online_payouts(int, int), public.sa_home(), public.ow_set_send_to(uuid, text, text), public.ow_online_payout_received(uuid);

-- The functions as 2026-12-25-cashfree-payments.sql has them.
create or replace function public.online_open_rent(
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

create or replace function public.sa_online_routes()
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

create or replace function public.sa_online_payments(p_view text default 'all', p_limit int default 50, p_offset int default 0, p_txn_id text default null)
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

create or replace function public.sa_online_overview()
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

create or replace function public.ow_online_payments(p_hostel_id uuid, p_limit int default 100)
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

create or replace function public.st_online_rent()
returns boolean language sql stable security definer set search_path = '' as $fn$
  select exists (select 1 from public.students s
    join public.hostels h on h.id = s.hostel_id
    join public.online_routes g on g.hostel_id = h.id and g.owner_id = h.owner_user_id
   where s.user_id = auth.uid() and s.status <> 'vacated' and s.deleted_at is null and app.hostel_writable(h.id))
$fn$;

create or replace function public.ow_online_status(p_hostel_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  if app.owns_hostel(p_hostel_id) is not true then raise exception 'Property not found.' using errcode = '42501'; end if;
  return (select jsonb_build_object('route', g.route)
    from public.hostels h
    left join public.online_routes g on g.hostel_id = h.id and g.owner_id = h.owner_user_id
   where h.id = p_hostel_id);
end $fn$;

create or replace function app.online_tick()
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

do $$
declare v_old text; v_new text;
begin
  v_old := pg_get_functiondef('public.online_refund_begin(uuid, text, text)'::regprocedure);
  v_new := replace(v_old, '(r.split_state is not distinct from ''done'' or r.payout_id is not null)', 'r.split_state is not distinct from ''done''');
  if v_new = v_old then raise exception 'online_refund_begin changed; update this file.'; end if;
  execute v_new;
  v_old := pg_get_functiondef('public.sa_purge_account(uuid, text)'::regprocedure);
  v_new := replace(v_old, chr(10) || '  delete from public.online_send_to where owner_id = p_user;', '');
  if v_new = v_old then raise exception 'sa_purge_account changed; update this file.'; end if;
  v_old := v_new;
  v_new := replace(v_old, $add$  if app.online_owed(p_user) = 'send' then
    raise exception 'Rent for this owner is still to be sent. Send it first, then delete the account.' using errcode = 'P0001';
  elsif app.online_owed(p_user) = 'held' then
    raise exception 'Rent for this owner is held by a dispute or a refund. Settle that first, then delete the account.' using errcode = 'P0001';
  end if;
$add$, '');
  if v_new = v_old then raise exception 'sa_purge_account changed; update this file.'; end if;
  execute v_new;
  v_old := pg_get_functiondef('public.me_delete_account()'::regprocedure);
  v_new := replace(v_old, $add$    if app.online_owed(v_uid) is not null then
      raise exception 'Some of your rent has not been sent to you yet. Delete your account after it has arrived.' using errcode = 'P0001';
    end if;
$add$, '');
  if v_new = v_old then raise exception 'me_delete_account changed; update this file.'; end if;
  execute v_new;
end $$;

drop trigger users_online_keep_owner on public.users;
drop function app.online_keep_owner(), app.online_owed(uuid), app.online_route(uuid), app.online_to_send(public.online_payments), app.online_unsettled(public.online_payments);

delete from public.online_routes where route in ('platform', 'off');
alter table public.online_routes drop constraint online_routes_route_check,
  add constraint online_routes_route_check check (route in ('owner', 'own'));
comment on column public.online_routes.route is null;
alter table public.online_payments drop constraint online_payments_route_check,
  add constraint online_payments_route_check check (route in ('owner', 'own')),
  drop column payout_id, drop column settled_paise, drop column settlement_ref, drop column settled_on,
  drop column fee_paise, drop column settle_checked_at;
drop table public.online_payouts, public.online_send_to, public.online_settings;

revoke all on function public.sa_online_routes(), public.sa_online_payments(text, int, int, text), public.ow_online_payments(uuid, int)
  from public, anon, authenticated, service_role;
grant execute on function public.sa_online_routes(), public.sa_online_payments(text, int, int, text), public.ow_online_payments(uuid, int)
  to authenticated;

notify pgrst, 'reload schema';

commit;
