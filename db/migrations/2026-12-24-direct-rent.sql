-- Free rent: the tenant pays the owner's UPI ID in their own payment app, and the owner confirms it.
--
-- Apnivaas never touches this money and nothing a payment app returns proves a payment. So the
-- tenant's word is only a message to the owner: it never changes the rent book. A month is posted
-- only by ow_direct_rent_decide, after the owner has looked at their own bank account.
begin;

-- direct_on: tenants may pay this UPI ID. business: it is a shop's UPI ID, which a payment app may open
-- with the amount filled in; apps refuse that for a personal one.
alter table public.hostel_upi_settings
  add column direct_on boolean not null default false,
  add column business  boolean not null default false;

-- One message "I have paid" from a tenant. References to people are cleared when a person is erased.
create table public.direct_rents (
  id             uuid primary key default gen_random_uuid(),
  hostel_id      uuid references public.hostels(id) on delete set null,
  student_id     uuid references public.students(id) on delete set null,
  user_id        uuid references public.users(id) on delete set null,
  owner_id       uuid references public.users(id) on delete set null,
  period_month   text not null check (period_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  amount_paise   bigint not null check (amount_paise between 100 and 1000000000),
  -- As the tenant saw it. The owner may have changed it since.
  upi_id         text not null,
  payee_name     text not null,
  utr            text check (utr ~ '^[0-9]{12}$'),
  state          text not null default 'sent' check (state in ('sent', 'received', 'missing', 'withdrawn')),
  sent_at        timestamptz not null default now(),
  decided_at     timestamptz,
  decided_by     uuid references public.users(id) on delete set null,
  note           text check (char_length(note) <= 200),
  fee_payment_id uuid references public.fee_payments(id) on delete set null,
  constraint direct_rent_decided check ((state = 'sent') = (decided_at is null))
);
create unique index direct_rent_one_sent on public.direct_rents (student_id, period_month) where state = 'sent';
-- One bank transfer pays one month, also when two phones confirm at the same moment.
create unique index direct_rent_one_utr on public.direct_rents (owner_id, utr) where state = 'received' and utr is not null;
create index direct_rent_by_payer on public.direct_rents (user_id, sent_at desc);
create index direct_rent_by_owner on public.direct_rents (owner_id, sent_at desc);

alter table public.direct_rents enable row level security;
-- No policies: people read these through the functions below, which check who is asking.
revoke all on public.direct_rents from public, anon, authenticated, service_role;
grant select on public.direct_rents to service_role;

-- ───────────────────────── Tenant ─────────────────────────

-- The current stay of a tenant, found the same way as in public.payu_open_rent.
create function app.rent_stay(p_user_id uuid)
returns setof public.students language sql stable security definer set search_path = '' as $fn$
  select st.* from public.students st join public.users u on u.id = st.user_id
   where st.user_id = p_user_id and st.status <> 'vacated' and st.deleted_at is null and st.erased_at is null
     and u.role = 'student' and u.status = 'active' and u.deleted_at is null and u.hostel_id = st.hostel_id
   order by st.created_at desc limit 1
$fn$;

-- How this tenant can pay: payu, direct (the owner's UPI ID) or desk. The UPI ID counts only when the
-- present owner saved it, so a new owner's tenants never pay the old owner.
create function public.st_rent_way()
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare
  s        public.students%rowtype;
  x        public.hostel_upi_settings%rowtype;
  v_way    text := 'desk';
  v_claims jsonb := '[]';
begin
  select * into s from app.rent_stay(auth.uid());
  if found then
    if public.st_online_rent() then
      v_way := 'payu';
    else
      select u.* into x from public.hostel_upi_settings u join public.hostels h on h.id = u.hostel_id
       where u.hostel_id = s.hostel_id and u.direct_on and u.updated_by = h.owner_user_id and app.hostel_writable(h.id);
      if found then v_way := 'direct'; end if;
    end if;
    -- Only this stay: a message about another property says nothing about the months shown here.
    select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'month', c.period_month, 'amount_paise', c.amount_paise,
             'state', c.state, 'sent_at', c.sent_at, 'decided_at', c.decided_at, 'utr', c.utr, 'note', c.note, 'upi_id', c.upi_id)
             order by c.sent_at desc), '[]')
      into v_claims
      from (select d.* from public.direct_rents d
             where d.user_id = auth.uid() and d.student_id = s.id
               and (d.state = 'sent' or d.decided_at > now() - interval '60 days')
             order by (d.state = 'sent') desc, d.sent_at desc limit 30) c;
  end if;
  return jsonb_build_object('way', v_way, 'upi_id', x.upi_vpa, 'payee', x.payee_name,
                            'business', coalesce(x.business, false), 'claims', v_claims);
end $fn$;

-- The tenant says they paid. It changes nothing in the rent book; it asks the owner to look.
create function public.st_direct_rent_sent(p_month text, p_amount_paise bigint, p_upi_id text, p_utr text default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  s       public.students%rowtype;
  r       public.direct_rents%rowtype;
  v_upi   text := lower(regexp_replace(coalesce(p_upi_id, ''), '\s', '', 'g'));
  v_utr   text := nullif(regexp_replace(coalesce(p_utr, ''), '\s', '', 'g'), '');
  v_payee text;
  v_owner uuid;
  v_left  numeric;
  v_paise bigint;
begin
  select * into s from app.rent_stay(auth.uid());
  if not found then raise exception 'Only a current tenant can do this.' using errcode = '42501'; end if;
  if p_month is null or p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
     or p_month < to_char(s.date_of_joining, 'YYYY-MM')
     or p_month > to_char(app.today() + interval '1 month', 'YYYY-MM') then
    raise exception 'Choose a rent month from your stay.' using errcode = '22023';
  end if;
  if v_upi !~ '^[a-z0-9][a-z0-9._-]{1,254}@[a-z][a-z0-9.-]{1,63}$' then
    raise exception 'This UPI ID is not valid. Refresh and try again.' using errcode = '22023';
  end if;
  if v_utr !~ '^[0-9]{12}$' then
    raise exception 'The UPI reference has 12 digits. You can also leave it empty.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(s.id::text || ':' || p_month, 0));
  update public.direct_rents set utr = coalesce(utr, v_utr)
    where student_id = s.id and period_month = p_month and state = 'sent' returning * into r;
  if found then return jsonb_build_object('state', 'sent', 'id', r.id); end if;

  -- An ID that was switched off a minute ago is fine: the money may already be on its way. The lock
  -- lets a change of owner see this row, so it never waits for an owner who has left.
  select x.payee_name, h.owner_user_id into v_payee, v_owner
    from public.hostel_upi_settings x join public.hostels h on h.id = x.hostel_id where x.hostel_id = s.hostel_id
     for share of h;
  if not found then
    raise exception 'This property does not take rent on a UPI ID.' using errcode = '42501';
  end if;

  select f.amount_due - f.amount_paid into v_left from public.fee_payments f
   where f.student_id = s.id and f.period_month = p_month;
  if not found then v_left := s.monthly_fee; end if;
  v_paise := round(coalesce(v_left, 0) * 100)::bigint;
  if v_paise < 100 then return jsonb_build_object('state', 'paid'); end if;
  if exists (select 1 from public.payu_payments p where p.student_id = s.id and p.period_month = p_month
               and p.purpose = 'rent' and (p.state in ('open', 'review') or app.payu_undecided(p))) then
    return jsonb_build_object('state', 'checking');
  end if;
  if p_amount_paise is distinct from v_paise then
    return jsonb_build_object('state', 'changed', 'amount_paise', v_paise);
  end if;
  if (select count(*) from public.direct_rents d where d.user_id = auth.uid() and d.sent_at > now() - interval '1 day') >= 10 then
    raise exception 'That is a lot for one day. Try again tomorrow, or talk to the owner.' using errcode = 'P0001';
  end if;

  insert into public.direct_rents (hostel_id, student_id, user_id, owner_id, period_month, amount_paise, upi_id, payee_name, utr)
  values (s.hostel_id, s.id, auth.uid(), v_owner, p_month, v_paise, v_upi, v_payee, v_utr) returning * into r;
  insert into public.notifications (hostel_id, user_id, type, title, body, link, dedupe_key)
  values (r.hostel_id, v_owner, 'fee', 'Check your bank',
          s.full_name || ' says they paid ' || app.rupees(v_paise) || ' for ' || app.month_label(p_month) || '.',
          '/owner/payments', 'direct:' || r.id)
  on conflict (dedupe_key) where dedupe_key is not null do nothing;
  return jsonb_build_object('state', 'sent', 'id', r.id);
end $fn$;

create function public.st_direct_rent_withdraw(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $fn$
declare v_state text;
begin
  update public.direct_rents set state = 'withdrawn', decided_at = now(), decided_by = auth.uid()
    where id = p_id and user_id = auth.uid() and state = 'sent';
  if found then return; end if;
  select d.state into v_state from public.direct_rents d where d.id = p_id and d.user_id = auth.uid();
  if not found then raise exception 'Payment not found.' using errcode = '42501'; end if;
  if v_state <> 'withdrawn' then
    raise exception 'The owner has already answered this one.' using errcode = '22023';
  end if;
end $fn$;

-- ───────────────────────── Owner ─────────────────────────

create function public.ow_direct_rents()
returns table (id uuid, hostel_id uuid, hostel_name text, tenant_name text, period_month text, amount_paise bigint,
               upi_id text, utr text, state text, sent_at timestamptz, decided_at timestamptz, note text)
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if app.user_role() is distinct from 'owner'::public.user_role then
    raise exception 'Not allowed.' using errcode = '42501';
  end if;
  if app.mfa_satisfied() is not true then
    raise exception 'Sign in with your two-step code to see payments.' using errcode = '42501';
  end if;
  return query
  select d.id, d.hostel_id, h.name, coalesce(s.full_name, 'Former tenant'), d.period_month, d.amount_paise,
         d.upi_id, d.utr, d.state, d.sent_at, d.decided_at, d.note
    from public.direct_rents d
    join public.hostels h on h.id = d.hostel_id and h.owner_user_id = auth.uid()
    left join public.students s on s.id = d.student_id
   where d.owner_id = auth.uid()
     and (d.state = 'sent' or (d.state in ('received', 'missing') and d.decided_at > now() - interval '60 days'))
   order by (d.state = 'sent') desc, case when d.state = 'sent' then d.sent_at end, d.decided_at desc, d.id
   limit 100;
end $fn$;

-- The owner looked at their bank. Received puts the money in the rent book; not received tells the tenant.
create function public.ow_direct_rent_decide(p_id uuid, p_received boolean, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $fn$
declare
  r       public.direct_rents%rowtype;
  f       public.fee_payments%rowtype;
  v_fee   numeric;
  v_dup   text;
  v_month text;
  v_open  bigint;
begin
  if app.mfa_satisfied() is not true then
    raise exception 'Sign in with your two-step code to confirm rent.' using errcode = '42501';
  end if;
  if p_received is null then
    raise exception 'Choose Received or Not received.' using errcode = '22023';
  end if;
  select d.* into r from public.direct_rents d
   where d.id = p_id and d.owner_id = auth.uid() and app.owns_hostel(d.hostel_id);
  if not found then raise exception 'Payment not found.' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(r.student_id::text || ':' || r.period_month, 0));
  select * into strict r from public.direct_rents where id = p_id for update;
  if r.state <> 'sent' then raise exception 'This one is already decided.' using errcode = '22023'; end if;
  v_month := app.month_label(r.period_month);

  if p_received then
    select coalesce(s.full_name, 'a former tenant') || ', ' || app.month_label(d.period_month) into v_dup
      from public.direct_rents d left join public.students s on s.id = d.student_id
     where d.owner_id = r.owner_id and d.state = 'received' and d.utr = r.utr limit 1;
    if found then
      raise exception 'This UPI reference was already used for %.', v_dup using errcode = '22023';
    end if;
    select s.monthly_fee into v_fee from public.students s where s.id = r.student_id;
    if not found then
      raise exception 'This tenant was removed, so there is no rent book for this payment. Choose Not received.' using errcode = '22023';
    end if;
    insert into public.fee_payments (hostel_id, student_id, period_month, amount_due, amount_paid)
    values (r.hostel_id, r.student_id, r.period_month, v_fee, 0) on conflict (student_id, period_month) do nothing;
    select * into strict f from public.fee_payments
     where student_id = r.student_id and period_month = r.period_month for update;
    v_open := round((f.amount_due - f.amount_paid) * 100)::bigint;
    if v_open >= 100 and v_open < r.amount_paise then
      raise exception '% has only % open in the rent book, but this payment is %. Have % entered by hand, choose Not received, and return the rest to the tenant.',
        v_month, app.rupees(v_open), app.rupees(r.amount_paise), app.rupees(v_open) using errcode = '22023';
    elsif v_open < 100 then
      raise exception '% has no room for % in the rent book. If this payment was already entered by hand, choose Not received. Return the money only if it came twice.',
        v_month, app.rupees(r.amount_paise) using errcode = '22023';
    end if;
    -- The ledger's own trigger tells the tenant and the owner.
    update public.fee_payments set
        amount_paid = amount_paid + r.amount_paise / 100.0,
        paid_on     = (r.sent_at at time zone 'Asia/Kolkata')::date,
        mode        = 'upi',
        notes       = left(concat_ws(chr(10), nullif(notes, ''), 'Paid to your UPI ID' || coalesce(' · UTR ' || r.utr, '')), 2000),
        recorded_by = auth.uid()
      where id = f.id;
  end if;

  update public.direct_rents set state = case when p_received then 'received' else 'missing' end, decided_at = now(),
      decided_by = auth.uid(), note = left(app.clean_line(p_note), 200), fee_payment_id = f.id
    where id = r.id;
  if not p_received and r.user_id is not null then
    -- Somebody may have entered this payment, or a part of it, by hand: "not found" would make the
    -- tenant pay twice.
    select round((x.amount_due - x.amount_paid) * 100)::bigint into v_open from public.fee_payments x
     where x.student_id = r.student_id and x.period_month = r.period_month;
    insert into public.notifications (hostel_id, user_id, type, title, body, link, dedupe_key)
    values (r.hostel_id, r.user_id, 'fee',
            case when v_open < 100 then 'Rent already in the book' when v_open < r.amount_paise then 'Check your rent' else 'Rent not found' end,
            case when v_open < 100 then v_month || ' is already settled in the rent book. You do not need to do anything.'
            when v_open < r.amount_paise then v_month || ' has other entries in the rent book, so this payment was not added. '
              || app.rupees(v_open) || ' is still open. If the money left your account, do not pay again. Talk to the owner.'
            else 'The owner did not find ' || app.rupees(r.amount_paise) || ' for ' || v_month || '. Check your payment app. '
              || 'If the money left your account, do not pay again. Tap I have paid and add the UPI reference.' end,
            '/student', 'direct:missing:' || r.id)
    on conflict (dedupe_key) where dedupe_key is not null do nothing;
  end if;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'owner', case when p_received then 'owner.direct_rent.received' else 'owner.direct_rent.missing' end,
          'direct_rent', r.id::text, r.hostel_id,
          jsonb_build_object('amount_paise', r.amount_paise, 'month', r.period_month, 'student_id', r.student_id, 'utr', r.utr));
end $fn$;

create function public.ow_set_direct_rent(p_hostel_id uuid, p_on boolean, p_business boolean)
returns void language plpgsql security definer set search_path = '' as $fn$
begin
  if app.mfa_satisfied() is not true then
    raise exception 'Sign in with your two-step code to change this.' using errcode = '42501';
  end if;
  if app.owns_hostel(p_hostel_id) is not true then raise exception 'Property not found.' using errcode = '42501'; end if;
  update public.hostel_upi_settings set direct_on = coalesce(p_on, false), business = coalesce(p_business, false)
    where hostel_id = p_hostel_id and updated_by = auth.uid();
  if not found then raise exception 'Add your UPI ID first.' using errcode = 'P0001'; end if;
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (auth.uid(), 'owner', 'owner.direct_rent.set', 'hostel', p_hostel_id::text, p_hostel_id,
          jsonb_build_object('on', coalesce(p_on, false), 'business', coalesce(p_business, false)));
end $fn$;

-- Only the owner who got the money can find it, so nobody is left to answer after a change of owner.
create function app.direct_rent_new_owner()
returns trigger language plpgsql security definer set search_path = '' as $fn$
begin
  with gone as (
    update public.direct_rents set state = 'withdrawn', decided_at = now(), note = 'The property has a new owner.'
      where hostel_id = new.id and state = 'sent' returning *)
  insert into public.notifications (hostel_id, user_id, type, title, body, link, dedupe_key)
  select g.hostel_id, g.user_id, 'fee', 'Ask the earlier owner',
         'The property has a new owner, so ' || app.rupees(g.amount_paise) || ' for ' || app.month_label(g.period_month)
         || ' cannot be confirmed here. If the money left your account, ask the earlier owner.',
         '/student', 'direct:owner:' || g.id
    from gone g where g.user_id is not null
  on conflict (dedupe_key) where dedupe_key is not null do nothing;
  return null;
end $fn$;
create trigger direct_rent_new_owner after update of owner_user_id on public.hostels
  for each row when (old.owner_user_id is distinct from new.owner_user_id) execute function app.direct_rent_new_owner();

-- ───────────────────────── Existing objects that change ─────────────────────────

-- A new owner never sees the old owner's UPI ID as their own.
create or replace function public.ow_payu_status(p_hostel_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  if app.owns_hostel(p_hostel_id) is not true then raise exception 'Property not found.' using errcode = '42501'; end if;
  return (select jsonb_build_object('route', g.route, 'send_to_upi', x.upi_vpa, 'send_to_name', x.payee_name,
      'direct_on', coalesce(x.direct_on, false), 'business', coalesce(x.business, false))
    from public.hostels h
    left join public.payu_routes g on g.hostel_id = h.id and g.owner_id = h.owner_user_id
    left join public.hostel_upi_settings x on x.hostel_id = h.id and x.updated_by = h.owner_user_id
   where h.id = p_hostel_id);
end $fn$;

-- The down file takes out exactly these texts again.
--   payu_open_rent       a month the tenant says is already paid cannot be paid a second time online.
--   send_rent_reminders  no reminder for such a month for 3 days, the time the owner has to look.
--   ow_set_upi_settings  the switches belong to the owner and the ID they were set for: another owner
--                        starts with both off, and another ID is a personal one until the owner says.
--   sa_payu_payables     rent collected for one owner is never sent to the UPI ID of another one,
--   sa_payu_routes       before or after them.
do $$
declare
  p     record;
  v_src text;
begin
  for p in select * from (values
    ('public.payu_open_rent(uuid, text, bigint, text)',
     'and p.purpose = ''rent'' and app.payu_undecided(p))',
     ' or exists (select 1 from public.direct_rents d where d.student_id = s.id and d.period_month = p_month and d.state = ''sent'')'),
    ('app.send_rent_reminders()',
     'and h.status = ''active''',
     ' and not exists (select 1 from public.direct_rents d where d.student_id = s.id and d.period_month = v_month and d.state = ''sent'' and d.sent_at > now() - interval ''3 days'')'),
    ('public.ow_set_upi_settings(uuid, text, text)',
     'set upi_vpa = excluded.upi_vpa,',
     ' direct_on = hostel_upi_settings.direct_on and hostel_upi_settings.updated_by is not distinct from excluded.updated_by,'
     || ' business = hostel_upi_settings.business and hostel_upi_settings.updated_by is not distinct from excluded.updated_by and hostel_upi_settings.upi_vpa = excluded.upi_vpa,'),
    ('public.sa_payu_payables()', 'public.hostel_upi_settings x on x.hostel_id = r.hostel_id', ' and x.updated_by = r.owner_id'),
    ('public.sa_payu_routes()', 'public.hostel_upi_settings x on x.hostel_id = h.id', ' and x.updated_by = h.owner_user_id')
  ) t(sig, anchor, added) loop
    v_src := pg_get_functiondef(p.sig::regprocedure);
    if cardinality(string_to_array(v_src, p.anchor)) <> 2 then
      raise exception '% changed; update this file.', p.sig;
    end if;
    execute replace(v_src, p.anchor, p.anchor || p.added);
  end loop;
end $$;

-- ───────────────────────── Who may call what ─────────────────────────

revoke all on function app.rent_stay(uuid), app.direct_rent_new_owner(), public.st_rent_way(), public.st_direct_rent_sent(text, bigint, text, text),
  public.st_direct_rent_withdraw(uuid), public.ow_direct_rents(), public.ow_direct_rent_decide(uuid, boolean, text),
  public.ow_set_direct_rent(uuid, boolean, boolean) from public, anon, authenticated, service_role;
grant execute on function public.st_rent_way(), public.st_direct_rent_sent(text, bigint, text, text),
  public.st_direct_rent_withdraw(uuid), public.ow_direct_rents(), public.ow_direct_rent_decide(uuid, boolean, text),
  public.ow_set_direct_rent(uuid, boolean, boolean) to authenticated;

commit;
