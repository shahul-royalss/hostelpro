-- Direct-to-owner UPI. Apply after 2026-11-04-cashfree-rent.sql.
-- No money passes through Apnivaas. A UPI app callback and a tenant's UTR are never proof.

alter table public.hostel_upi_settings
  add column if not exists ownership_verified boolean not null default false;

-- Keep the original validation and audit logic, but require an actual second factor for changes.
alter function public.ow_set_upi_settings(uuid,text,text) rename to ow_set_upi_settings_v1;
revoke all on function public.ow_set_upi_settings_v1(uuid,text,text) from public,anon,authenticated;
create function public.ow_set_upi_settings(p_hostel_id uuid,p_upi_vpa text,p_payee_name text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_result jsonb;
begin
  if coalesce(auth.jwt()->>'aal','') <> 'aal2' then
    raise exception 'Set up two-step verification before changing your receiving UPI ID.' using errcode='42501';
  end if;
  v_result := public.ow_set_upi_settings_v1(p_hostel_id,p_upi_vpa,p_payee_name);
  update public.direct_upi_attempts set status='EXPIRED' where hostel_id=p_hostel_id
    and status in ('CREATED','AWAITING_PAYMENT') and upi_vpa is distinct from v_result->>'upi_vpa';
  return v_result;
end $fn$;
revoke all on function public.ow_set_upi_settings(uuid,text,text) from public,anon;
grant execute on function public.ow_set_upi_settings(uuid,text,text) to authenticated,service_role;

create table public.direct_upi_attempts (
  id uuid primary key default gen_random_uuid(),
  hostel_id uuid not null references public.hostels(id),
  student_id uuid not null references public.students(id),
  user_id uuid not null references public.users(id),
  period_month text not null check (period_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  amount_paise bigint not null check (amount_paise > 0 and amount_paise <= 1000000000),
  upi_vpa text not null,
  payee_name text not null,
  reference text not null unique,
  status text not null default 'AWAITING_PAYMENT' check (status in
    ('CREATED','AWAITING_PAYMENT','PAYMENT_CLAIMED','PENDING_VERIFICATION',
     'VERIFIED_PAID','FAILED_OR_REJECTED','EXPIRED','UNDER_REVIEW','REFUNDED','REVERSED')),
  claim_id uuid unique references public.payment_claims(id),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '30 minutes'),
  verified_at timestamptz
);
create index direct_upi_attempts_student on public.direct_upi_attempts(user_id, created_at desc);
create unique index direct_upi_one_open on public.direct_upi_attempts(student_id, period_month)
  where status in ('CREATED','AWAITING_PAYMENT','PAYMENT_CLAIMED','PENDING_VERIFICATION','UNDER_REVIEW');

create table public.direct_upi_bank_credits (
  id uuid primary key default gen_random_uuid(),
  hostel_id uuid not null references public.hostels(id),
  utr text not null check (utr ~ '^[A-Z0-9]{10,22}$'),
  amount_paise bigint not null check (amount_paise > 0 and amount_paise <= 1000000000),
  receiving_vpa text not null,
  credited_on date not null,
  statement_reference text not null check (char_length(statement_reference) between 4 and 120),
  entered_by uuid not null references public.users(id),
  claim_id uuid unique references public.payment_claims(id),
  created_at timestamptz not null default now(),
  unique(hostel_id, utr),
  unique(hostel_id, statement_reference)
);
create index direct_upi_bank_credits_unmatched on public.direct_upi_bank_credits(hostel_id, created_at desc)
  where claim_id is null;

create table public.direct_upi_receipts (
  id uuid primary key default gen_random_uuid(),
  attempt_id uuid not null unique references public.direct_upi_attempts(id),
  claim_id uuid not null unique references public.payment_claims(id),
  hostel_id uuid not null references public.hostels(id),
  student_id uuid not null references public.students(id),
  user_id uuid not null references public.users(id),
  invoice_reference text not null,
  amount_paise bigint not null,
  payee_name text not null,
  upi_vpa text not null,
  utr text not null,
  paid_on date not null,
  verified_at timestamptz not null default now(),
  verification_method text not null default 'owner_bank_statement_match'
);

create table public.direct_upi_adjustments (
  id uuid primary key default gen_random_uuid(),
  attempt_id uuid not null unique references public.direct_upi_attempts(id),
  kind text not null check (kind in ('REFUNDED','REVERSED')),
  bank_reference text not null check (char_length(bank_reference) between 4 and 120),
  note text not null check (char_length(note) between 4 and 300),
  entered_by uuid not null references public.users(id),
  created_at timestamptz not null default now()
);

alter table public.direct_upi_attempts enable row level security;
alter table public.direct_upi_bank_credits enable row level security;
alter table public.direct_upi_receipts enable row level security;
alter table public.direct_upi_adjustments enable row level security;
revoke all on public.direct_upi_attempts, public.direct_upi_bank_credits, public.direct_upi_receipts,
  public.direct_upi_adjustments from public, anon, authenticated;
grant all on public.direct_upi_attempts, public.direct_upi_bank_credits, public.direct_upi_receipts,
  public.direct_upi_adjustments to service_role;

-- Return a URL-safe UPI URI without depending on a client-supplied payee or amount.
create or replace function app.upi_encode(p_value text)
returns text language plpgsql immutable set search_path = '' as $fn$
declare v_bytes bytea := convert_to(p_value, 'UTF8'); v_out text := ''; v_byte integer; v_i integer;
begin
  for v_i in 0..length(v_bytes)-1 loop
    v_byte := get_byte(v_bytes, v_i);
    if (v_byte between 65 and 90) or (v_byte between 97 and 122)
       or (v_byte between 48 and 57) or v_byte in (45,46,95,126) then
      v_out := v_out || chr(v_byte);
    else
      v_out := v_out || '%' || upper(lpad(to_hex(v_byte),2,'0'));
    end if;
  end loop;
  return v_out;
end $fn$;
create or replace function app.upi_uri(p_vpa text, p_name text, p_amount_paise bigint, p_reference text)
returns text language sql immutable set search_path = '' as $$
  select 'upi://pay?pa=' || app.upi_encode(p_vpa) || '&pn=' || app.upi_encode(p_name) ||
    '&am=' || to_char(p_amount_paise::numeric / 100, 'FM9999999990.00') ||
    '&cu=INR&tn=' || app.upi_encode('Rent ' || p_reference);
$$;

create or replace function public.st_begin_direct_upi(p_period_month text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_s public.students%rowtype;
  v_u public.hostel_upi_settings%rowtype;
  v_h public.hostels%rowtype;
  v_paid numeric;
  v_due numeric;
  v_amount bigint;
  v_a public.direct_upi_attempts%rowtype;
begin
  select * into v_s from public.students where id = app.current_student_id() and user_id = auth.uid()
    and status <> 'vacated';
  if v_s.id is null then raise exception 'Only a current tenant can pay rent.' using errcode = '42501'; end if;
  select * into v_h from public.hostels where id = v_s.hostel_id;
  if not app.hostel_writable(v_s.hostel_id) then raise exception 'This PG is read-only.' using errcode = '42501'; end if;
  if p_period_month is null or p_period_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
    or to_date(p_period_month || '-01', 'YYYY-MM-DD') < date_trunc('month', v_s.date_of_joining::timestamp)
    or to_date(p_period_month || '-01', 'YYYY-MM-DD') > date_trunc('month', app.today()::timestamp) + interval '1 month'
  then raise exception 'Choose a valid rent month.' using errcode = '22023'; end if;
  perform app.spend('direct_upi_begin', 12, 3600, 'Too many payment attempts. Try again later.');
  -- Serialise attempts and ledger reads for the same student/month.
  perform pg_advisory_xact_lock(hashtextextended(v_s.id::text || ':' || p_period_month, 0));
  update public.direct_upi_attempts set status = 'EXPIRED'
    where student_id = v_s.id and period_month = p_period_month
      and status in ('CREATED','AWAITING_PAYMENT') and expires_at < now();
  select * into v_a from public.direct_upi_attempts
    where student_id = v_s.id and period_month = p_period_month
      and status in ('CREATED','AWAITING_PAYMENT','PAYMENT_CLAIMED','PENDING_VERIFICATION','UNDER_REVIEW')
    order by created_at desc limit 1;
  if v_a.id is not null then
    if v_a.status not in ('CREATED','AWAITING_PAYMENT','UNDER_REVIEW') then
      raise exception 'A payment for this month is awaiting verification.' using errcode = 'P0001';
    end if;
    select amount_due, amount_paid into v_due, v_paid from public.fee_payments
      where student_id=v_s.id and period_month=p_period_month;
    if v_a.status='AWAITING_PAYMENT' and
       round((coalesce(v_due,v_s.monthly_fee)-coalesce(v_paid,0))*100)::bigint <> v_a.amount_paise then
      update public.direct_upi_attempts set status='UNDER_REVIEW' where id=v_a.id;
      v_a.status := 'UNDER_REVIEW';
      perform app.notify_hostel(v_s.hostel_id,false,true,'UPI amount changed',
        'A tenant has an open direct UPI instruction whose amount no longer matches the rent ledger. Review before confirming.',
        '/warden/payment-claims','/owner/payment-claims',auth.uid());
    end if;
  else
    select * into v_u from public.hostel_upi_settings where hostel_id = v_s.hostel_id;
    if v_u.hostel_id is null then raise exception 'This PG has no direct UPI account.' using errcode = 'P0001'; end if;
    select amount_due, amount_paid into v_due, v_paid from public.fee_payments
      where student_id = v_s.id and period_month = p_period_month;
    v_amount := round((coalesce(v_due, v_s.monthly_fee) - coalesce(v_paid, 0)) * 100)::bigint;
    if v_amount <= 0 then raise exception 'No rent remains due for this month.' using errcode = 'P0001'; end if;
    insert into public.direct_upi_attempts
      (hostel_id, student_id, user_id, period_month, amount_paise, upi_vpa, payee_name, reference)
    values (v_s.hostel_id, v_s.id, auth.uid(), p_period_month, v_amount, v_u.upi_vpa, v_u.payee_name,
            'AV' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 18)))
    returning * into v_a;
    insert into public.audit_log(actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
      values(auth.uid(), 'student', 'direct_upi.attempt.created', 'direct_upi_attempt', v_a.id::text,
             v_a.hostel_id, jsonb_build_object('amount_paise', v_amount, 'period_month', p_period_month));
    insert into public.notifications(hostel_id,user_id,type,title,body,link)
      values(v_a.hostel_id,auth.uid(),'fee','UPI payment initiated',
        'Check the owner UPI ID and amount before paying. Your rent remains due until the owner verifies the bank credit.',
        '/student');
  end if;
  return jsonb_build_object('attempt_id', v_a.id, 'hostel_id', v_a.hostel_id,
    'hostel_name', (select name from public.hostels where id = v_a.hostel_id),
    'tenant_name', v_s.full_name, 'period_month', v_a.period_month,
    'due_date', make_date(left(v_a.period_month,4)::int,right(v_a.period_month,2)::int,
      coalesce(v_s.rent_due_day,v_h.rent_due_day,5)),
    'amount_paise', v_a.amount_paise, 'upi_vpa', v_a.upi_vpa, 'payee_name', v_a.payee_name,
    'reference', v_a.reference, 'status', v_a.status, 'expires_at', v_a.expires_at,
    'ownership_verified', false,
    'uri', app.upi_uri(v_a.upi_vpa, v_a.payee_name, v_a.amount_paise, v_a.reference));
end
$fn$;

create or replace function public.st_direct_upi_status(p_attempt_id uuid)
returns text language sql stable security definer set search_path = '' as $$
  select a.status from public.direct_upi_attempts a
  where a.id=p_attempt_id and a.user_id=auth.uid();
$$;

create or replace function public.st_claim_direct_upi(p_attempt_id uuid, p_utr text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_a public.direct_upi_attempts%rowtype; v_utr text; v_id uuid;
begin
  v_utr := upper(regexp_replace(coalesce(p_utr,''), '\s', '', 'g'));
  if v_utr !~ '^[A-Z0-9]{10,22}$' then raise exception 'Enter the UTR from your UPI app.' using errcode = '22023'; end if;
  perform app.spend('payment_claim', 10, 3600, 'Too many payment reports. Try again later.');
  select * into v_a from public.direct_upi_attempts where id = p_attempt_id for update;
  if v_a.id is null or v_a.user_id <> auth.uid() then raise exception 'Payment attempt not found.' using errcode = '42501'; end if;
  if v_a.claim_id is not null then return app.claim_json(v_a.claim_id); end if;
  if v_a.status not in ('AWAITING_PAYMENT','UNDER_REVIEW') then
    raise exception 'This payment attempt is closed.' using errcode = 'P0001'; end if;
  -- An app may return after the URI expires; the bank credit may still exist, so allow a claim.
  insert into public.payment_claims(hostel_id,student_id,user_id,period_month,amount,utr,upi_vpa)
  values(v_a.hostel_id,v_a.student_id,v_a.user_id,v_a.period_month,v_a.amount_paise::numeric/100,v_utr,v_a.upi_vpa)
  returning id into v_id;
  update public.direct_upi_attempts set claim_id = v_id, status = 'PENDING_VERIFICATION' where id = v_a.id;
  perform app.notify_hostel(v_a.hostel_id, false, true, 'UPI payment needs bank check',
    'A tenant reported a direct UPI payment. Match the UTR and amount to your bank credit before confirming.',
    '/warden/payment-claims', '/owner/payment-claims', auth.uid());
  insert into public.audit_log(actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
    values(auth.uid(), 'student', 'direct_upi.claim.submitted', 'payment_claim', v_id::text,
      v_a.hostel_id, jsonb_build_object('attempt_id', v_a.id));
  return app.claim_json(v_id);
exception when unique_violation then
  raise exception 'This UTR has already been reported.' using errcode = '23505';
end
$fn$;

-- Owner transcription of a bank-statement credit. This is a human attestation, never an API result.
create or replace function public.ow_record_direct_upi_credit(
  p_hostel_id uuid, p_utr text, p_amount_paise bigint, p_receiving_vpa text,
  p_credited_on date, p_statement_reference text)
returns uuid language plpgsql security definer set search_path = '' as $fn$
declare v_id uuid; v_utr text := upper(regexp_replace(coalesce(p_utr,''), '\s', '', 'g'));
begin
  if not app.owns_hostel(p_hostel_id) or coalesce(auth.jwt()->>'aal','') <> 'aal2' then
    raise exception 'Owner second-factor authentication is required.' using errcode = '42501';
  end if;
  if v_utr !~ '^[A-Z0-9]{10,22}$' or p_amount_paise is null or p_amount_paise <= 0
    or p_amount_paise > 1000000000 or p_credited_on is null or p_credited_on > app.today() + 1
    or char_length(trim(coalesce(p_statement_reference,''))) not between 4 and 120 then
    raise exception 'Check the bank credit details.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.direct_upi_attempts a where a.hostel_id=p_hostel_id
      and a.upi_vpa=lower(trim(p_receiving_vpa))) then
    raise exception 'The receiving UPI ID does not match this PG.' using errcode = '22023';
  end if;
  perform app.spend('direct_upi_credit', 100, 3600, 'Too many credit entries.');
  insert into public.direct_upi_bank_credits(hostel_id,utr,amount_paise,receiving_vpa,credited_on,statement_reference,entered_by)
  values(p_hostel_id,v_utr,p_amount_paise,lower(trim(p_receiving_vpa)),p_credited_on,trim(p_statement_reference),auth.uid())
  returning id into v_id;
  insert into public.audit_log(actor_user_id,actor_role,action,target_type,target_id,hostel_id,meta)
    values(auth.uid(),'owner','direct_upi.bank_credit.recorded','direct_upi_bank_credit',v_id::text,p_hostel_id,
      jsonb_build_object('amount_paise',p_amount_paise,'statement_reference',p_statement_reference));
  return v_id;
end
$fn$;

create or replace function public.ow_reconcile_direct_upi(p_claim_id uuid, p_credit_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_c public.payment_claims%rowtype; v_b public.direct_upi_bank_credits%rowtype;
        v_a public.direct_upi_attempts%rowtype; v_fp public.fee_payments%rowtype;
begin
  select * into v_c from public.payment_claims where id=p_claim_id for update;
  if v_c.id is null or not app.owns_hostel(v_c.hostel_id) or coalesce(auth.jwt()->>'aal','') <> 'aal2' then
    raise exception 'Owner second-factor authentication is required.' using errcode = '42501';
  end if;
  if v_c.status <> 'pending' then raise exception 'Claim is already closed.' using errcode = 'P0001'; end if;
  select * into v_b from public.direct_upi_bank_credits where id=p_credit_id for update;
  if v_b.id is null or v_b.claim_id is not null or v_b.hostel_id <> v_c.hostel_id
    or v_b.utr <> v_c.utr or v_b.amount_paise <> round(v_c.amount*100)::bigint
    or v_b.receiving_vpa <> v_c.upi_vpa then
    raise exception 'Bank credit does not match this claim.' using errcode = '22023';
  end if;
  select * into v_a from public.direct_upi_attempts where claim_id=v_c.id for update;
  if v_a.id is null or v_a.student_id <> v_c.student_id or v_a.amount_paise <> v_b.amount_paise
    or v_a.upi_vpa <> v_b.receiving_vpa then
    raise exception 'The payment attempt does not match.' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_c.student_id::text || ':' || v_c.period_month, 0));
  -- Materialise and lock the month row before checking the balance. A concurrent desk or
  -- gateway upsert must wait on this row; checking without the lock can credit twice.
  insert into public.fee_payments(hostel_id,student_id,period_month,amount_due,amount_paid)
    values(v_c.hostel_id,v_c.student_id,v_c.period_month,
      (select monthly_fee from public.students where id=v_c.student_id),0)
    on conflict(student_id,period_month) do nothing;
  select * into v_fp from public.fee_payments
    where student_id=v_c.student_id and period_month=v_c.period_month for update;
  if v_fp.amount_paid + v_c.amount > v_fp.amount_due then
    raise exception 'Rent was already paid through another route. Review this credit manually.' using errcode='P0001';
  end if;
  perform app.spend('direct_upi_reconcile', 100, 3600, 'Too many reconciliations.');
  v_fp := public.wd_record_payment(v_c.student_id,v_c.period_month,v_c.amount,'upi'::public.payment_mode,
    v_b.credited_on,'Bank UTR ' || v_b.utr);
  update public.direct_upi_bank_credits set claim_id=v_c.id where id=v_b.id;
  update public.payment_claims set status='confirmed',decided_by=auth.uid(),decided_at=now(),
    decision_note='Matched to bank statement ' || v_b.statement_reference,fee_payment_id=v_fp.id where id=v_c.id;
  update public.direct_upi_attempts set status='VERIFIED_PAID',verified_at=now() where id=v_a.id;
  insert into public.direct_upi_receipts
    (attempt_id,claim_id,hostel_id,student_id,user_id,invoice_reference,amount_paise,
     payee_name,upi_vpa,utr,paid_on)
    values(v_a.id,v_c.id,v_c.hostel_id,v_c.student_id,v_c.user_id,v_a.reference,v_a.amount_paise,
      v_a.payee_name,v_a.upi_vpa,v_b.utr,v_b.credited_on);
  insert into public.notifications(hostel_id,user_id,type,title,body,link)
    values(v_c.hostel_id,v_c.user_id,'fee','Rent verified',
      app.inr(v_c.amount) || ' was matched to the owner bank credit.','/student');
  insert into public.notifications(hostel_id,user_id,type,title,body,link)
    select v_c.hostel_id,h.owner_user_id,'fee','Direct UPI rent verified',
      app.inr(v_c.amount) || ' was matched to your bank credit.','/owner'
      from public.hostels h where h.id=v_c.hostel_id and h.owner_user_id is not null;
  insert into public.audit_log(actor_user_id,actor_role,action,target_type,target_id,hostel_id,meta)
    values(auth.uid(),'owner','direct_upi.payment.verified','payment_claim',v_c.id::text,v_c.hostel_id,
      jsonb_build_object('credit_id',v_b.id,'fee_payment_id',v_fp.id));
  return app.claim_json(v_c.id);
end
$fn$;

create or replace function public.st_direct_upi_receipt(p_attempt_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('receipt_id',r.id,'invoice_reference',r.invoice_reference,
    'amount_paise',r.amount_paise,'payee_name',r.payee_name,'upi_vpa',r.upi_vpa,
    'utr',r.utr,'paid_on',r.paid_on,'verified_at',r.verified_at,
    'verification_method',r.verification_method,'tenant_name',s.full_name,'hostel_name',h.name)
  from public.direct_upi_receipts r
  join public.students s on s.id=r.student_id
  join public.hostels h on h.id=r.hostel_id
  where r.attempt_id=p_attempt_id and r.user_id=auth.uid()
    and (select status from public.direct_upi_attempts where id=r.attempt_id)='VERIFIED_PAID';
$$;

create or replace function public.ow_direct_upi_history(p_hostel_id uuid)
returns table(attempt_id uuid,tenant_name text,period_month text,amount_paise bigint,utr text,
  status text,created_at timestamptz)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not app.owns_hostel(p_hostel_id) then raise exception 'Not allowed.' using errcode='42501'; end if;
  return query select a.id,s.full_name,a.period_month,a.amount_paise,c.utr,a.status,a.created_at
    from public.direct_upi_attempts a join public.students s on s.id=a.student_id
    left join public.payment_claims c on c.id=a.claim_id
    where a.hostel_id=p_hostel_id order by a.created_at desc limit 200;
end $fn$;

-- An owner records a *bank-evidenced* full refund or reversal. The UPI transfer itself happens
-- outside Apnivaas; this function only corrects the ledger and marks the receipt superseded.
create or replace function public.ow_adjust_direct_upi(p_attempt_id uuid,p_kind text,
  p_bank_reference text,p_note text)
returns text language plpgsql security definer set search_path = '' as $fn$
declare v_a public.direct_upi_attempts%rowtype; v_old public.fee_payments%rowtype;
begin
  select * into v_a from public.direct_upi_attempts where id=p_attempt_id for update;
  if v_a.id is null or not app.owns_hostel(v_a.hostel_id)
    or coalesce(auth.jwt()->>'aal','') <> 'aal2' then
    raise exception 'Owner second-factor authentication is required.' using errcode='42501'; end if;
  if v_a.status <> 'VERIFIED_PAID' or p_kind not in ('REFUNDED','REVERSED')
    or char_length(trim(coalesce(p_bank_reference,''))) not between 4 and 120
    or char_length(trim(coalesce(p_note,''))) not between 4 and 300 then
    raise exception 'Enter a valid bank adjustment and reference.' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_a.student_id::text || ':' || v_a.period_month, 0));
  select * into v_old from public.fee_payments
    where student_id=v_a.student_id and period_month=v_a.period_month for update;
  if v_old.id is null or v_old.amount_paid < v_a.amount_paise::numeric/100 then
    raise exception 'Ledger balance needs manual review before adjustment.' using errcode='P0001'; end if;
  perform public.wd_correct_payment(v_a.student_id,v_a.period_month,
    v_old.amount_paid-v_a.amount_paise::numeric/100,null,null,
    p_kind || ' bank ref ' || trim(p_bank_reference));
  update public.direct_upi_attempts set status=p_kind where id=v_a.id;
  insert into public.direct_upi_adjustments(attempt_id,kind,bank_reference,note,entered_by)
    values(v_a.id,p_kind,trim(p_bank_reference),trim(p_note),auth.uid());
  insert into public.notifications(hostel_id,user_id,type,title,body,link)
    values(v_a.hostel_id,v_a.user_id,'fee','UPI rent ' || lower(p_kind),
      'Your rent ledger was adjusted after a bank ' || lower(p_kind) || '. Contact your PG owner if this differs from your bank record.',
      '/student');
  insert into public.audit_log(actor_user_id,actor_role,action,target_type,target_id,hostel_id,meta)
    values(auth.uid(),'owner','direct_upi.payment.' || lower(p_kind),'direct_upi_attempt',v_a.id::text,
      v_a.hostel_id,jsonb_build_object('bank_reference',p_bank_reference,'amount_paise',v_a.amount_paise,'note',p_note));
  return p_kind;
end $fn$;

-- Remove the legacy path that minted a paid receipt from a yes/no tap without a bank record.
create or replace function public.ow_verify_direct_upi_claim(
  p_claim_id uuid, p_bank_utr text, p_bank_amount_paise bigint, p_bank_vpa text,
  p_credited_on date, p_statement_reference text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_c public.payment_claims%rowtype; v_credit uuid;
begin
  select * into v_c from public.payment_claims where id=p_claim_id;
  if v_c.id is null or not app.owns_hostel(v_c.hostel_id) then
    raise exception 'Claim not found.' using errcode='42501'; end if;
  v_credit := public.ow_record_direct_upi_credit(v_c.hostel_id,p_bank_utr,p_bank_amount_paise,
    p_bank_vpa,p_credited_on,p_statement_reference);
  return public.ow_reconcile_direct_upi(p_claim_id,v_credit);
end
$fn$;

-- Remove the legacy path that minted a paid receipt from a yes/no tap without a bank record.
create or replace function public.wd_decide_payment_claim(p_claim_id uuid, p_confirm boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_c public.payment_claims%rowtype; v_note text := app.clean_line(p_note);
begin
  select * into v_c from public.payment_claims where id=p_claim_id for update;
  if v_c.id is null or not app.has_role_in(v_c.hostel_id,'owner','warden') then
    raise exception 'Claim not found.' using errcode='42501'; end if;
  if p_confirm then raise exception 'Match a bank credit before confirming a direct UPI payment.' using errcode='42501'; end if;
  if v_c.status <> 'pending' or v_note is null or char_length(v_note) not between 3 and 300 then
    raise exception 'Add a reason for rejecting this pending claim.' using errcode='22023'; end if;
  update public.payment_claims set status='rejected',decided_by=auth.uid(),decided_at=now(),decision_note=v_note where id=v_c.id;
  update public.direct_upi_attempts set status='FAILED_OR_REJECTED' where claim_id=v_c.id;
  insert into public.audit_log(actor_user_id,actor_role,action,target_type,target_id,hostel_id,meta)
    values(auth.uid(),app.user_role(),'direct_upi.claim.rejected','payment_claim',v_c.id::text,v_c.hostel_id,
      jsonb_build_object('reason',v_note));
  insert into public.notifications(hostel_id,user_id,type,title,body,link)
    values(v_c.hostel_id,v_c.user_id,'fee','UPI payment needs attention',v_note,'/student');
  return app.claim_json(v_c.id);
end
$fn$;

-- Old clients cannot create free-form claims that bypass an authoritative attempt.
create or replace function public.st_submit_payment_claim(p_amount numeric,p_period_month text,p_utr text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'Update Apnivaas to pay rent by direct UPI.' using errcode='P0001';
end $$;

revoke all on function app.upi_encode(text), app.upi_uri(text,text,bigint,text) from public,anon,authenticated;
grant execute on function app.upi_encode(text), app.upi_uri(text,text,bigint,text) to service_role;
revoke all on function public.st_begin_direct_upi(text), public.st_claim_direct_upi(uuid,text),
  public.st_direct_upi_status(uuid), public.st_direct_upi_receipt(uuid),
  public.ow_direct_upi_history(uuid), public.ow_adjust_direct_upi(uuid,text,text,text),
  public.ow_record_direct_upi_credit(uuid,text,bigint,text,date,text), public.ow_reconcile_direct_upi(uuid,uuid),
  public.ow_verify_direct_upi_claim(uuid,text,bigint,text,date,text)
  from public,anon;
grant execute on function public.st_begin_direct_upi(text), public.st_claim_direct_upi(uuid,text),
  public.st_direct_upi_status(uuid), public.st_direct_upi_receipt(uuid),
  public.ow_direct_upi_history(uuid), public.ow_adjust_direct_upi(uuid,text,text,text),
  public.ow_record_direct_upi_credit(uuid,text,bigint,text,date,text), public.ow_reconcile_direct_upi(uuid,uuid),
  public.ow_verify_direct_upi_claim(uuid,text,bigint,text,date,text)
  to authenticated,service_role;
