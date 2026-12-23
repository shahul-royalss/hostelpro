-- The edge function checks the approved owner binding and PayU's verify_payment
-- response. Only the owner can post the matched bank credit to the rent ledger.
begin;

create table public.payu_rent_orders (
  txn_id text primary key default ('PU' || left(replace(gen_random_uuid()::text, '-', ''), 22))
    check (txn_id ~ '^[a-zA-Z0-9]{1,25}$'),
  hostel_id uuid not null references public.hostels(id),
  student_id uuid not null references public.students(id),
  user_id uuid not null references public.users(id),
  owner_id uuid not null references public.users(id),
  child_digest text not null check (child_digest ~ '^[0-9a-f]{64}$'),
  period_month text not null check (period_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  amount_paise bigint not null check (amount_paise between 100 and 1000000000),
  state text not null default 'pending' check (state in ('pending','reported','paid','closed')),
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  payu_id text unique check (payu_id ~ '^[a-zA-Z0-9_-]{1,64}$'),
  bank_ref text check (char_length(bank_ref) between 1 and 100),
  captured_at timestamptz,
  credit_ref text check (credit_ref ~ '^[A-Z0-9][A-Z0-9./_-]{5,63}$'),
  confirmed_at timestamptz,
  fee_payment_id uuid references public.fee_payments(id),
  unique (owner_id, credit_ref),
  check ((state = 'closed') = (closed_at is not null)),
  check ((state in ('reported','paid')) = (payu_id is not null)),
  check ((state in ('reported','paid')) = (captured_at is not null)),
  check ((state = 'paid') = (credit_ref is not null)),
  check ((state = 'paid') = (confirmed_at is not null)),
  check ((state = 'paid') = (fee_payment_id is not null))
);
create unique index payu_rent_one_active on public.payu_rent_orders(student_id, period_month)
  where state <> 'closed';
create index payu_rent_owner_queue on public.payu_rent_orders(owner_id, captured_at)
  where state = 'reported';
alter table public.payu_rent_orders enable row level security;
revoke all on public.payu_rent_orders from public, anon, authenticated, service_role;
-- Only definer RPCs write the table, including on the service path.
grant select on public.payu_rent_orders to service_role;

create function public.payu_rent_order(
  p_user_id uuid, p_hostel_id uuid, p_owner_id uuid, p_month text,
  p_child_digest text, p_open boolean, p_expected_paise bigint default null
) returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  s public.students%rowtype;
  r public.payu_rent_orders%rowtype;
  balance bigint;
  blocked boolean;
  can_open boolean;
begin
  if app.is_service_role() is not true then
    raise exception 'Service access required.' using errcode = '42501';
  end if;
  select st.* into s from public.students st
    join public.users u on u.id = st.user_id and u.hostel_id = st.hostel_id
    join public.hostels h on h.id = st.hostel_id
    join public.users ow on ow.id = h.owner_user_id
    where st.user_id = p_user_id and st.hostel_id = p_hostel_id and st.status <> 'vacated'
      and u.role = 'student' and u.status = 'active' and u.deleted_at is null
      and h.owner_user_id = p_owner_id and ow.role = 'owner'
      and ow.status = 'active' and ow.deleted_at is null
    for share of st, u, h, ow;
  if not found then
    raise exception 'Check the current tenant and owner.' using errcode = '42501';
  end if;
  if p_month is null or p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
     or p_month < to_char(s.date_of_joining, 'YYYY-MM')
     or p_month > to_char(app.today() + interval '1 month', 'YYYY-MM') then
    raise exception 'Choose a valid rent month.' using errcode = '22023';
  end if;

  -- Share the tenant/month lock with bank reconciliation of previous payments.
  perform pg_advisory_xact_lock(hashtextextended(s.id::text || ':' || p_month, 0));
  select * into r from public.payu_rent_orders
    where student_id = s.id and period_month = p_month
    order by (state <> 'closed') desc, created_at desc limit 1 for update;
  if found then
    if r.user_id <> p_user_id or r.owner_id <> p_owner_id or r.hostel_id <> p_hostel_id then
      return jsonb_build_object('state','needs_review');
    end if;
    if r.state in ('reported','paid') or p_open is not true then
      return jsonb_build_object('state',r.state,'txn_id',r.txn_id,
                                'amount_paise',r.amount_paise,'resumable',false);
    end if;
  end if;

  select exists (select 1 from public.payment_claims c where c.student_id=s.id
                   and c.period_month=p_month and c.status='pending')
    or exists (select 1 from public.collect_upi_orders c where c.user_id=p_user_id
                   and c.period_month=p_month and c.closed_at is null and c.utr is null)
    or exists (select 1 from public.direct_upi_attempts a where a.student_id=s.id
                   and a.period_month=p_month and (a.status in ('PAYMENT_CLAIMED','PENDING_VERIFICATION','UNDER_REVIEW')
                     or (a.status in ('CREATED','AWAITING_PAYMENT') and a.expires_at > now())))
    or exists (select 1 from public.rent_payments p where p.tenant_id=s.id and p.period_month=p_month
                   and (p.closed_at is null or (p.payment_status='SUCCESS' and p.credited_at is null)))
    or exists (select 1 from public.payment_intents i where i.student_id=s.id and i.period_month=p_month
                   and i.status in ('created','captured') and i.credited_at is null)
    into blocked;

  select round((f.amount_due - f.amount_paid)*100)::bigint into balance from public.fee_payments f
    where f.student_id=s.id and f.period_month=p_month for update;
  if not found then balance := round(s.monthly_fee*100)::bigint; end if;
  can_open := p_open is true and not blocked and app.hostel_writable(s.hostel_id) is true
    and p_child_digest is not null and p_child_digest ~ '^[0-9a-f]{64}$'
    and balance between 100 and 1000000000 and p_expected_paise is not distinct from balance;

  -- An abandoned WebView is ambiguous. It can only resume under its original
  -- transaction ID after an independent "not found" verification on the server.
  if r.state = 'pending' then
    return jsonb_build_object('state','pending','txn_id',r.txn_id,'amount_paise',r.amount_paise,
      'resumable',coalesce(can_open and r.amount_paise=balance and r.child_digest=p_child_digest,false));
  end if;
  if blocked then return jsonb_build_object('state','needs_review'); end if;
  if p_open is not true then return jsonb_build_object('state','not_started'); end if;
  if can_open is not true then
    raise exception 'Check the balance and owner settlement account.' using errcode = '22023';
  end if;
  insert into public.payu_rent_orders (hostel_id,student_id,user_id,owner_id,child_digest,period_month,amount_paise)
    values (s.hostel_id,s.id,p_user_id,p_owner_id,p_child_digest,p_month,balance) returning * into r;
  return jsonb_build_object('state','ready','txn_id',r.txn_id,'amount_paise',balance);
end
$fn$;

-- Never accept a client callback as the basis for a capture. The service checks
-- amount, transaction ID, UPI mode and captured status directly with PayU.
create function public.payu_capture_rent(
  p_user_id uuid,p_txn_id text,p_amount_paise bigint,p_payu_id text,p_bank_ref text
) returns text language plpgsql security definer set search_path = '' as $fn$
declare r public.payu_rent_orders%rowtype;
begin
  if app.is_service_role() is not true then
    raise exception 'Service access required.' using errcode='42501';
  end if;
  select * into r from public.payu_rent_orders where txn_id=p_txn_id and user_id=p_user_id for update;
  if not found or r.amount_paise is distinct from p_amount_paise or r.state='closed'
     or p_payu_id is null or p_payu_id !~ '^[a-zA-Z0-9_-]{1,64}$'
     or (r.payu_id is not null and r.payu_id <> p_payu_id) then
    raise exception 'PayU transaction does not match.' using errcode='22023';
  end if;
  if r.state in ('reported','paid') then return r.state; end if;
  update public.payu_rent_orders set state='reported',payu_id=p_payu_id,
    bank_ref=nullif(trim(p_bank_ref),''),captured_at=now() where txn_id=p_txn_id;
  insert into public.notifications(hostel_id,user_id,type,title,body,link)
    values(r.hostel_id,r.owner_id,'fee','PayU payment received',
      'Match the rent payment to your settlement and bank credit before confirming.','/owner');
  return 'reported';
end
$fn$;

-- Only for a verified terminal failure, never cancellation in the client,
-- "not found", unconfirmed status, or an expired HTTP request.
create function public.payu_close_rent(p_user_id uuid,p_txn_id text)
returns boolean language plpgsql security definer set search_path = '' as $fn$
begin
  if app.is_service_role() is not true then
    raise exception 'Service access required.' using errcode='42501';
  end if;
  update public.payu_rent_orders set state='closed',closed_at=now()
    where txn_id=p_txn_id and user_id=p_user_id and state='pending';
  return found;
end
$fn$;

create function public.ow_payu_pending()
returns table(txn_id text,payu_id text,bank_ref text,tenant_name text,hostel_name text,
              amount_paise bigint,period_month text,captured_at timestamptz)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if auth.uid() is null or auth.jwt()->>'aal' is distinct from 'aal2' then
    raise exception 'Owner second-factor authentication required.' using errcode='42501';
  end if;
  return query select r.txn_id,r.payu_id,r.bank_ref,s.full_name,h.name,r.amount_paise,r.period_month,r.captured_at
    from public.payu_rent_orders r join public.hostels h on h.id=r.hostel_id
    join public.students s on s.id=r.student_id and s.hostel_id=r.hostel_id
    where r.owner_id=auth.uid() and app.owns_hostel(r.hostel_id)
      and r.state='reported'
    order by r.captured_at;
end
$fn$;

create function public.ow_confirm_payu_rent(
  p_txn_id text,p_payu_id text,p_credit_ref text,p_amount_paise bigint
) returns boolean language plpgsql security definer set search_path = '' as $fn$
declare
  r public.payu_rent_orders%rowtype;
  f public.fee_payments%rowtype;
  fee numeric;
  ref text := upper(trim(p_credit_ref));
begin
  if auth.uid() is null or auth.jwt()->>'aal' is distinct from 'aal2' then
    raise exception 'Owner second-factor authentication required.' using errcode='42501';
  end if;
  select * into r from public.payu_rent_orders where txn_id=p_txn_id and owner_id=auth.uid();
  if not found or app.owns_hostel(r.hostel_id) is not true then
    raise exception 'Only the current owner can confirm this payment.' using errcode='42501';
  end if;
  select s.monthly_fee into fee from public.students s join public.hostels h on h.id=s.hostel_id
    where s.id=r.student_id and s.hostel_id=r.hostel_id and s.user_id=r.user_id
      and s.status <> 'vacated' and h.owner_user_id=auth.uid() for share of s,h;
  if not found then raise exception 'Check tenant and owner before confirming.' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(r.student_id::text || ':' || r.period_month,0));
  select * into strict r from public.payu_rent_orders where txn_id=p_txn_id and owner_id=auth.uid() for update;
  if r.state not in ('reported','paid') or r.payu_id is distinct from p_payu_id
     or r.amount_paise is distinct from p_amount_paise or ref is null
     or ref !~ '^[A-Z0-9][A-Z0-9./_-]{5,63}$' then
    raise exception 'Check the PayU payment, amount and bank statement reference.' using errcode='22023';
  end if;
  if r.state='paid' then return r.credit_ref=ref; end if;
  perform app.spend('payu_reconcile',100,3600,'Too many confirmations. Try again later.');
  insert into public.fee_payments(hostel_id,student_id,period_month,amount_due,amount_paid)
    values(r.hostel_id,r.student_id,r.period_month,fee,0)
    on conflict(student_id,period_month) do nothing;
  select * into strict f from public.fee_payments where student_id=r.student_id and period_month=r.period_month for update;
  if f.hostel_id <> r.hostel_id or round((f.amount_due-f.amount_paid)*100)::bigint <> r.amount_paise then
    raise exception 'The balance changed. Review the credit manually.' using errcode='P0001';
  end if;
  f := public.wd_record_payment(r.student_id,r.period_month,r.amount_paise::numeric/100,
     'upi'::public.payment_mode,(r.captured_at at time zone 'Asia/Kolkata')::date,'PayU ' || r.payu_id);
  update public.payu_rent_orders set state='paid',confirmed_at=now(),credit_ref=ref,fee_payment_id=f.id
    where txn_id=r.txn_id;
  insert into public.audit_log(actor_user_id,actor_role,action,target_type,target_id,hostel_id,meta)
    values(auth.uid(),'owner','payu.rent.confirmed','payu_rent_order',r.txn_id,r.hostel_id,
           jsonb_build_object('fee_payment_id',f.id,'amount_paise',r.amount_paise));
  insert into public.notifications(hostel_id,user_id,type,title,body,link)
    values(r.hostel_id,r.user_id,'fee','Rent confirmed',
           'Your owner confirmed the PayU rent payment for ' || r.period_month || '.','/student');
  return true;
end
$fn$;

revoke all on function public.payu_rent_order(uuid,uuid,uuid,text,text,boolean,bigint),
  public.payu_capture_rent(uuid,text,bigint,text,text), public.payu_close_rent(uuid,text),
  public.ow_payu_pending(),public.ow_confirm_payu_rent(text,text,text,bigint)
  from public,anon,authenticated,service_role;
grant execute on function public.payu_rent_order(uuid,uuid,uuid,text,text,boolean,bigint),
  public.payu_capture_rent(uuid,text,bigint,text,text), public.payu_close_rent(uuid,text)
  to service_role;
grant execute on function public.ow_payu_pending(),public.ow_confirm_payu_rent(text,text,text,bigint)
  to authenticated;
commit;
