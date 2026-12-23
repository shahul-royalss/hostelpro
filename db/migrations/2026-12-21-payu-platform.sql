-- A verified PayU capture, net settlement into the platform bank account,
-- transfer to the owner and confirmation by the owner are distinct events.
-- The two admin mutations record completed bank transactions. They never move money.
begin;

alter table public.payu_rent_orders
  add column collection_mode text not null default 'split'
    check (collection_mode in ('split','platform')),
  add column hostel_at_open text,
  add column owner_at_open text,
  add column tenant_at_open text,
  add column settled_paise bigint,
  add column settlement_ref text,
  add column settled_at timestamptz,
  add column settled_by uuid references public.users(id),
  add column payout_paise bigint,
  add column payout_ref text,
  add column paid_out_at timestamptz,
  add column paid_out_by uuid references public.users(id),
  add constraint payu_platform_snapshot check (collection_mode <> 'platform' or
    (hostel_at_open is not null and owner_at_open is not null and tenant_at_open is not null)),
  add constraint payu_platform_settled check (
    num_nonnulls(settled_paise,settlement_ref,settled_at,settled_by)=0 or
    (num_nonnulls(settled_paise,settlement_ref,settled_at,settled_by)=4
      and collection_mode='platform' and state in ('reported','paid')
      and settled_paise between 1 and amount_paise
      and settlement_ref ~ '^[A-Z0-9][A-Z0-9./_-]{5,63}$')),
  add constraint payu_platform_transferred check (
    num_nonnulls(payout_paise,payout_ref,paid_out_at,paid_out_by)=0 or
    (num_nonnulls(payout_paise,payout_ref,paid_out_at,paid_out_by)=4
      and settled_at is not null and payout_paise=amount_paise
      and payout_ref ~ '^[A-Z0-9][A-Z0-9./_-]{5,63}$'
      and payout_ref<>settlement_ref and payout_ref is distinct from upper(trim(bank_ref)))),
  -- Even an old owner client cannot post a platform rent payment before
  -- the owner has matched the exact outgoing bank transfer.
  add constraint payu_platform_confirmed check (collection_mode <> 'platform' or
    state <> 'paid' or (payout_ref is not null and credit_ref=payout_ref));

-- A PayU batch can cover several orders. Its allocated NET amount is entered
-- per order, but each separate GROSS owner transfer must have a unique UTR.
create unique index payu_one_owner_transfer on public.payu_rent_orders(payout_ref)
  where payout_ref is not null;
create index payu_platform_ledger on public.payu_rent_orders(captured_at desc, txn_id desc)
  where collection_mode='platform' and captured_at is not null;

-- A platform transaction must never reach the legacy split release path.
alter table public.payu_rent_orders add constraint payu_rent_mode_identity unique (txn_id,collection_mode);
alter table public.payu_rent_releases
  add column collection_mode text not null default 'split' check (collection_mode='split'),
  add constraint payu_release_only_split foreign key (txn_id,collection_mode)
    references public.payu_rent_orders(txn_id,collection_mode);

-- Keep the original reservation procedure and its tenant/month lock as the
-- single authoritative balance and duplicate check for both generations.
alter function public.payu_rent_order(uuid,uuid,uuid,text,text,boolean,bigint) set schema app;
alter function public.payu_capture_rent(uuid,text,bigint,text,text) set schema app;
revoke all on function app.payu_rent_order(uuid,uuid,uuid,text,text,boolean,bigint),
  app.payu_capture_rent(uuid,text,bigint,text,text) from public,anon,authenticated,service_role;

-- Historical split status only. Never allow an old client to reserve a new split.
create function public.payu_rent_order(
  p_user_id uuid,p_hostel_id uuid,p_owner_id uuid,p_month text,
  p_child_digest text,p_open boolean,p_expected_paise bigint default null
) returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare result jsonb;
begin
  if app.is_service_role() is not true then
    raise exception 'Service access required.' using errcode='42501';
  end if;
  if p_open is true then return jsonb_build_object('state','setup_pending'); end if;
  result := app.payu_rent_order(p_user_id,p_hostel_id,p_owner_id,p_month,p_child_digest,false,null);
  if result ? 'txn_id' and not exists (
    select 1 from public.payu_rent_orders where txn_id=result->>'txn_id' and collection_mode='split'
  ) then return jsonb_build_object('state','needs_review'); end if;
  return result;
end
$fn$;

create function public.payu_capture_rent(
  p_user_id uuid,p_txn_id text,p_amount_paise bigint,p_payu_id text,p_bank_ref text
) returns text language plpgsql security definer set search_path = '' as $fn$
begin
  if app.is_service_role() is not true or not exists (
    select 1 from public.payu_rent_orders where txn_id=p_txn_id and collection_mode='split'
  ) then raise exception 'A split order is required.' using errcode='42501'; end if;
  return app.payu_capture_rent(p_user_id,p_txn_id,p_amount_paise,p_payu_id,p_bank_ref);
end
$fn$;

-- Keep the storage state as 'reported' until owner confirmation. The tenant
-- sees the specific outstanding action and never sees 'paid' on capture.
create function app.payu_platform_state(p_order public.payu_rent_orders)
returns text language sql immutable set search_path = '' as $fn$
  select case when p_order.state <> 'reported' then p_order.state
              when p_order.settled_at is null then 'settling'
              when p_order.paid_out_at is null then 'payout_due'
              else 'reported' end
$fn$;
revoke all on function app.payu_platform_state(public.payu_rent_orders)
  from public,anon,authenticated,service_role;

-- p_child_digest is retained for RPC compatibility. For platform orders it binds
-- this reservation to the approved platform merchant, never to a child account.
create function public.payu_platform_order(
  p_user_id uuid,p_hostel_id uuid,p_owner_id uuid,p_month text,
  p_child_digest text,p_open boolean,p_expected_paise bigint default null
) returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare result jsonb;
begin
  if app.is_service_role() is not true then
    raise exception 'Service access required.' using errcode='42501';
  end if;
  result := app.payu_rent_order(p_user_id,p_hostel_id,p_owner_id,p_month,
    p_child_digest,p_open,p_expected_paise);
  if result->>'state'='ready' then
    -- Only the fresh reservation is tagged. It is invisible outside this
    -- transaction until its immutable source information is complete.
    update public.payu_rent_orders r
       set collection_mode='platform',hostel_at_open=h.name,
           owner_at_open=ow.full_name,tenant_at_open=s.full_name
      from public.hostels h, public.users ow, public.students s
     where r.txn_id=result->>'txn_id' and r.hostel_id=h.id and h.owner_user_id=ow.id
       and r.owner_id=ow.id and r.student_id=s.id and r.user_id=s.user_id
       and s.hostel_id=h.id and r.state='pending';
    if not found then raise exception 'The property or owner changed.' using errcode='22023'; end if;
  elsif result ? 'txn_id' and not exists (
    select 1 from public.payu_rent_orders r where r.txn_id=result->>'txn_id'
      and r.collection_mode='platform'
      and (r.state <> 'pending' or p_child_digest is null or r.child_digest=p_child_digest)
  ) then return jsonb_build_object('state','needs_review'); end if;
  if result->>'state'='reported' then
    select result || jsonb_build_object('state',app.payu_platform_state(r)) into result
      from public.payu_rent_orders r where r.txn_id=result->>'txn_id';
  end if;
  return result;
end
$fn$;

-- Only after a server-side PayU verification for this merchant. Capturing a
-- tenant payment never records a platform credit or sends an owner transfer.
create function public.payu_platform_capture(
  p_user_id uuid,p_txn_id text,p_amount_paise bigint,p_payu_id text,p_bank_ref text
) returns text language plpgsql security definer set search_path = '' as $fn$
declare r public.payu_rent_orders%rowtype;
begin
  if app.is_service_role() is not true then
    raise exception 'Service access required.' using errcode='42501';
  end if;
  select * into r from public.payu_rent_orders
    where txn_id=p_txn_id and user_id=p_user_id and collection_mode='platform' for update;
  if not found or r.state='closed' or r.amount_paise is distinct from p_amount_paise
    or p_payu_id is null or p_payu_id !~ '^[A-Za-z0-9_-]{1,64}$'
    or p_bank_ref is null or p_bank_ref !~ '^[A-Za-z0-9]{8,32}$'
    or (r.payu_id is not null and
      (r.payu_id is distinct from p_payu_id or r.bank_ref is distinct from p_bank_ref)) then
    raise exception 'PayU transaction does not match.' using errcode='22023';
  end if;
  if r.state in ('reported','paid') then return app.payu_platform_state(r); end if;
  update public.payu_rent_orders set state='reported',payu_id=p_payu_id,bank_ref=p_bank_ref,
    captured_at=now() where txn_id=p_txn_id;
  return 'settling';
end
$fn$;

create function app.require_payu_admin()
returns void language plpgsql stable security definer set search_path = '' as $fn$
begin
  if auth.uid() is null or auth.jwt()->>'aal' is distinct from 'aal2'
    or app.is_super_admin() is not true or not exists (
      select 1 from public.users u where u.id=auth.uid()
        and u.role='super_admin' and u.status='active' and u.deleted_at is null
    ) then
    raise exception 'Super Admin two-step verification required.' using errcode='42501';
  end if;
end
$fn$;
revoke all on function app.require_payu_admin() from public,anon,authenticated,service_role;

create function public.sa_payu_ledger(p_limit int default 100,p_offset int default 0)
returns table(txn_id text,payu_id text,bank_ref text,hostel_id uuid,hostel_name text,owner_id uuid,
  owner_name text,tenant_name text,period_month text,amount_paise bigint,captured_at timestamptz,
  settled_paise bigint,settlement_ref text,settled_at timestamptz,payout_ref text,
  paid_out_at timestamptz,confirmed_at timestamptz,state text)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  perform app.require_payu_admin();
  return query
    select r.txn_id,r.payu_id,r.bank_ref,r.hostel_id,r.hostel_at_open,r.owner_id,
      r.owner_at_open,r.tenant_at_open,r.period_month,r.amount_paise,r.captured_at,
      r.settled_paise,r.settlement_ref,r.settled_at,r.payout_ref,r.paid_out_at,r.confirmed_at,
      case when r.state='paid' then 'confirmed' when r.paid_out_at is not null then 'transferred'
           when r.settled_at is not null then 'settled' else 'captured' end
    from public.payu_rent_orders r
    where r.collection_mode='platform' and r.captured_at is not null
    order by r.captured_at desc,r.txn_id desc
    limit least(100,greatest(1,coalesce(p_limit,100))) offset greatest(0,coalesce(p_offset,0));
end
$fn$;

create function public.sa_record_payu_settlement(
  p_txn_id text,p_payu_id text,p_settlement_ref text,p_settled_paise bigint
) returns boolean language plpgsql security definer set search_path = '' as $fn$
declare
  r public.payu_rent_orders%rowtype;
  ref text := upper(trim(p_settlement_ref));
begin
  perform app.require_payu_admin();
  select * into r from public.payu_rent_orders
    where txn_id=p_txn_id and collection_mode='platform' for update;
  if not found or r.state not in ('reported','paid') or r.payu_id is distinct from p_payu_id
    or ref is null or ref !~ '^[A-Z0-9][A-Z0-9./_-]{5,63}$'
    or p_settled_paise is null or p_settled_paise not between 1 and r.amount_paise then
    raise exception 'Check the captured payment and allocated bank credit.' using errcode='22023';
  end if;
  if r.settled_at is not null then
    if (r.settlement_ref,r.settled_paise) is not distinct from (ref,p_settled_paise) then return true; end if;
    raise exception 'Settlement has already been recorded.' using errcode='23505';
  end if;
  perform app.spend('payu_settlement',300,3600,'Too many settlement entries. Try again later.');
  update public.payu_rent_orders set settled_at=now(),settled_by=auth.uid(),
    settlement_ref=ref,settled_paise=p_settled_paise where txn_id=r.txn_id;
  insert into public.audit_log(actor_user_id,actor_role,action,target_type,target_id,hostel_id,meta)
    values(auth.uid(),'super_admin','payu.platform.settled','payu_rent_order',r.txn_id,r.hostel_id,
      jsonb_build_object('owner_id',r.owner_id,'gross_paise',r.amount_paise,'net_paise',p_settled_paise));
  return true;
end
$fn$;

create function public.sa_record_payu_payout(
  p_txn_id text,p_owner_id uuid,p_payout_ref text,p_amount_paise bigint
) returns boolean language plpgsql security definer set search_path = '' as $fn$
declare
  r public.payu_rent_orders%rowtype;
  ref text := upper(trim(p_payout_ref));
begin
  perform app.require_payu_admin();
  select * into r from public.payu_rent_orders
    where txn_id=p_txn_id and collection_mode='platform' for update;
  if not found or r.settled_at is null or r.owner_id is distinct from p_owner_id
    or r.amount_paise is distinct from p_amount_paise or ref is null
    or ref !~ '^[A-Z0-9][A-Z0-9./_-]{5,63}$' or ref=r.settlement_ref or ref=upper(trim(r.bank_ref)) then
    raise exception 'Check settlement, owner, full rent and outgoing transfer UTR.' using errcode='22023';
  end if;
  if r.paid_out_at is not null then
    if r.payout_ref=ref then return true; end if;
    raise exception 'This payout has already been recorded.' using errcode='23505';
  end if;
  -- The recipient is the owner of record at checkout. A later change cannot
  -- silently redirect that obligation to the property's replacement owner.
  perform 1 from public.hostels h join public.users u on h.owner_user_id=u.id
    where h.id=r.hostel_id and u.id=r.owner_id and u.role='owner' and u.status='active'
      and u.deleted_at is null for share of h,u;
  if not found then
    raise exception 'The property owner changed. Review the transfer manually.' using errcode='P0001';
  end if;
  perform app.spend('payu_owner_transfer',300,3600,'Too many transfer entries. Try again later.');
  update public.payu_rent_orders set paid_out_at=now(),paid_out_by=auth.uid(),
    payout_ref=ref,payout_paise=p_amount_paise where txn_id=r.txn_id;
  insert into public.audit_log(actor_user_id,actor_role,action,target_type,target_id,hostel_id,meta)
    values(auth.uid(),'super_admin','payu.platform.transferred','payu_rent_order',r.txn_id,r.hostel_id,
      jsonb_build_object('owner_id',r.owner_id,'payout_paise',p_amount_paise));
  insert into public.notifications(hostel_id,user_id,type,title,body,link)
    values(r.hostel_id,r.owner_id,'fee','Rent transfer recorded',
      'Check the transfer for ' || r.period_month || ' against your bank credit before confirming rent.','/owner');
  return true;
end
$fn$;

-- For platform transactions the owner's bank statement will show the transfer
-- UTR, not the original tenant's UPI reference. Keep legacy receipts available.
drop function public.ow_payu_pending();
create function public.ow_payu_pending()
returns table(txn_id text,payu_id text,bank_ref text,tenant_name text,hostel_name text,
              amount_paise bigint,period_month text,captured_at timestamptz,collection_mode text)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if auth.uid() is null or auth.jwt()->>'aal' is distinct from 'aal2' then
    raise exception 'Owner second-factor authentication required.' using errcode='42501';
  end if;
  return query
    select r.txn_id,r.payu_id,coalesce(r.payout_ref,r.bank_ref),
      coalesce(r.tenant_at_open,s.full_name),coalesce(r.hostel_at_open,h.name),
      r.amount_paise,r.period_month,r.captured_at,r.collection_mode
    from public.payu_rent_orders r join public.hostels h on h.id=r.hostel_id
    join public.students s on s.id=r.student_id and s.hostel_id=r.hostel_id
    where r.owner_id=auth.uid() and app.owns_hostel(r.hostel_id) and r.state='reported'
      and (r.collection_mode='split' or r.paid_out_at is not null)
    order by r.captured_at,r.txn_id;
end
$fn$;

revoke all on function public.payu_rent_order(uuid,uuid,uuid,text,text,boolean,bigint),
  public.payu_capture_rent(uuid,text,bigint,text,text),
  public.payu_platform_order(uuid,uuid,uuid,text,text,boolean,bigint),
  public.payu_platform_capture(uuid,text,bigint,text,text),
  public.sa_payu_ledger(int,int), public.sa_record_payu_settlement(text,text,text,bigint),
  public.sa_record_payu_payout(text,uuid,text,bigint),public.ow_payu_pending()
  from public,anon,authenticated,service_role;
grant execute on function public.payu_rent_order(uuid,uuid,uuid,text,text,boolean,bigint),
  public.payu_capture_rent(uuid,text,bigint,text,text),
  public.payu_platform_order(uuid,uuid,uuid,text,text,boolean,bigint),
  public.payu_platform_capture(uuid,text,bigint,text,text) to service_role;
grant execute on function public.sa_payu_ledger(int,int),
  public.sa_record_payu_settlement(text,text,text,bigint),public.sa_record_payu_payout(text,uuid,text,bigint),
  public.ow_payu_pending() to authenticated;
commit;
