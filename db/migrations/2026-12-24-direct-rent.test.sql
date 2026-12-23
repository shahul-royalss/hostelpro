-- TESTS FOR 2026-12-24-direct-rent.sql. Run with scripts/run-sql-test.sh after the migration: everything
-- is rolled back. A failure raises 'FAIL <section>'; success returns 'ALL DIRECT RENT TESTS PASSED'.

begin;

create function pg_temp.as_user(p_user uuid, p_aal text default 'aal2')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated', 'aal', p_aal)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.as_service()
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
end $$;
create function pg_temp.as_postgres()
returns void language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end $$;
create function pg_temp.ok(p_cond boolean, p_label text)
returns void language plpgsql as $$
begin
  if p_cond is distinct from true then raise exception 'FAIL %', p_label; end if;
end $$;
-- Runs a statement that must be refused, and returns the message.
create function pg_temp.refused(p_sql text)
returns text language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    return sqlstate || ' ' || sqlerrm;
  end;
  raise exception 'FAIL not refused: %', p_sql;
end $$;
grant execute on function pg_temp.as_user(uuid, text), pg_temp.as_service(), pg_temp.as_postgres(),
  pg_temp.ok(boolean, text), pg_temp.refused(text) to authenticated, service_role;

do $test$
declare
  v_tag  text := 'dr-' || left(gen_random_uuid()::text, 8);
  v_ownA uuid := gen_random_uuid();  v_ownB uuid := gen_random_uuid();
  t1 uuid := gen_random_uuid();  t2 uuid := gen_random_uuid();  t3 uuid := gen_random_uuid();
  t4 uuid := gen_random_uuid();  t5 uuid := gen_random_uuid();
  v_pgA  uuid := gen_random_uuid();  v_pgB uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid();  s2 uuid := gen_random_uuid();  s3 uuid := gen_random_uuid();
  s4 uuid := gen_random_uuid();  s5 uuid := gen_random_uuid();
  v_mon  text := to_char(app.today(), 'YYYY-MM');
  v_next text := to_char(app.today() + interval '1 month', 'YYYY-MM');
  v_day  int  := extract(day from app.today());
  v_label text := app.month_label(v_mon);
  v_dig  text := repeat('a', 64);
  v_upi  text := 'owner.a@okaxis';
  sent   text := 'select public.st_direct_rent_sent(%L, %s, %L, %L)';
  decide text := 'select public.ow_direct_rent_decide(%L, %L::boolean)';
  j jsonb; id1 uuid; id2 uuid; id3 uuid; v_txt text; v_tx text; v_n int; r record; v_sa uuid;
begin
  -- ─── Fixtures: two owners; Asha, Bala, Chitra and Esha live in A, Deepa in B ───
  insert into auth.users (id, email) values (v_ownA, v_tag || '-a@example.com'), (v_ownB, v_tag || '-b@example.com'),
    (t1, v_tag || '-1@example.com'), (t2, v_tag || '-2@example.com'), (t3, v_tag || '-3@example.com'),
    (t4, v_tag || '-4@example.com'), (t5, v_tag || '-5@example.com');
  insert into public.users (id, role, full_name, email, status, must_change_password) values
    (v_ownA, 'owner', v_tag || ' Owner A', v_tag || '-a@example.com', 'active', false),
    (v_ownB, 'owner', v_tag || ' Owner B', v_tag || '-b@example.com', 'active', false);
  insert into public.hostels (id, name, owner_user_id, total_floors, total_rooms, city, locality, pincode, address, status, rent_due_day)
  values (v_pgA, v_tag || ' A PG', v_ownA, 1, 1, 'Pune', 'Sector 5', '411001', '5 Test Road', 'active', least(v_day, 28)),
         (v_pgB, v_tag || ' B PG', v_ownB, 1, 1, 'Pune', 'Sector 6', '411001', '6 Test Road', 'active', 1);
  insert into public.subscriptions (hostel_id, owner_user_id, start_date, end_date, amount) values
    (v_pgA, v_ownA, app.today() - 10, app.today() + 100, 0), (v_pgB, v_ownB, app.today() - 10, app.today() + 100, 0);
  insert into public.users (id, role, full_name, email, hostel_id, status, must_change_password) values
    (t1, 'student', 'Asha One', null, v_pgA, 'active', false), (t2, 'student', 'Bala Two', null, v_pgA, 'active', false),
    (t3, 'student', 'Chitra Three', null, v_pgA, 'active', false), (t4, 'student', 'Deepa Four', null, v_pgB, 'active', false),
    (t5, 'student', 'Esha Five', null, v_pgA, 'active', false);
  insert into public.students (id, hostel_id, user_id, full_name, phone, date_of_joining, monthly_fee)
  select x.id, x.pg, x.uid, x.name, '9' || lpad((random() * 999999999)::bigint::text, 9, '0'), app.today() - 60, x.fee
    from (values (s1, v_pgA, t1, 'Asha One', 5000), (s2, v_pgA, t2, 'Bala Two', 3000), (s3, v_pgA, t3, 'Chitra Three', 4000),
                 (s4, v_pgB, t4, 'Deepa Four', 3500), (s5, v_pgA, t5, 'Esha Five', 0)) x(id, pg, uid, name, fee);

  -- ─── 1. Who may do what ───
  perform pg_temp.ok(not has_function_privilege('anon', 'public.st_rent_way()', 'execute')
    and not has_function_privilege('anon', 'public.st_direct_rent_sent(text, bigint, text, text)', 'execute')
    and not has_function_privilege('anon', 'public.st_direct_rent_withdraw(uuid)', 'execute')
    and not has_function_privilege('anon', 'public.ow_direct_rents()', 'execute')
    and not has_function_privilege('anon', 'public.ow_direct_rent_decide(uuid, boolean, text)', 'execute')
    and not has_function_privilege('anon', 'public.ow_set_direct_rent(uuid, boolean, boolean)', 'execute'), '1 nobody without a login');
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(pg_temp.refused('select count(*) from public.direct_rents') like '42501%', '1 a tenant reads the table');
  perform pg_temp.ok(pg_temp.refused(format('update public.direct_rents set state = %L', 'received')) like '42501%', '1 a tenant changes the table');
  perform pg_temp.ok(not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) who
    where has_function_privilege(who, 'app.direct_rent_new_owner()', 'execute')), '1 nobody calls the trigger');
  perform pg_temp.ok(pg_temp.refused(format('select app.rent_stay(%L)', t2)) like '42501%', '1 a tenant looks up another stay');
  perform pg_temp.ok(pg_temp.refused('select * from public.ow_direct_rents()') like '42501%', '1 a tenant lists an owner''s payments');
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_direct_rent(%L, true, false)', v_pgA)) like '42501%', '1 a tenant switches it on');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(pg_temp.refused(format(sent, v_mon, 500000, v_upi, null)) like '42501 Only a current tenant%', '1 an owner reports rent');
  perform pg_temp.ok(public.st_rent_way() = '{"way":"desk","upi_id":null,"payee":null,"business":false,"claims":[]}'::jsonb, '1 an owner has no rent to pay');
  perform pg_temp.as_service();
  perform pg_temp.ok((select count(*) >= 0 from public.direct_rents), '1 the backup can read');
  perform pg_temp.ok(pg_temp.refused('delete from public.direct_rents') like '42501%', '1 and only read');

  -- ─── 2. Switching it on ───
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(public.st_rent_way() = '{"way":"desk","upi_id":null,"payee":null,"business":false,"claims":[]}'::jsonb, '2 nothing set up: ' || public.st_rent_way()::text);
  perform pg_temp.ok(pg_temp.refused(format(sent, v_mon, 500000, v_upi, null)) like '42501 This property does not%', '2 no UPI ID was ever set');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_direct_rent(%L, true, false)', v_pgA)) = 'P0001 Add your UPI ID first.', '2 the UPI ID comes first');
  perform public.ow_set_upi_settings(v_pgA, 'Owner.A@OKAXIS', 'Owner A');
  j := public.ow_payu_status(v_pgA);
  perform pg_temp.ok(j = jsonb_build_object('route', null, 'send_to_upi', v_upi, 'send_to_name', 'Owner A', 'direct_on', false, 'business', false), '2 off at first: ' || j::text);
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(public.st_rent_way() ->> 'way' = 'desk' and public.st_rent_way() ->> 'upi_id' is null, '2 a saved UPI ID alone is not shown');
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_direct_rent(%L, true, false)', v_pgA)) = '42501 Property not found.', '2 another owner');
  perform pg_temp.as_user(v_ownA);
  perform public.ow_set_direct_rent(v_pgA, true, true);
  j := public.ow_payu_status(v_pgA);
  perform pg_temp.ok((j ->> 'direct_on')::boolean and (j ->> 'business')::boolean, '2 on: ' || j::text);
  perform pg_temp.as_user(t1);
  j := public.st_rent_way();
  perform pg_temp.ok(j = jsonb_build_object('way', 'direct', 'upi_id', v_upi, 'payee', 'Owner A', 'business', true, 'claims', '[]'::jsonb), '2 the tenant sees it: ' || j::text);
  perform pg_temp.as_user(t4);
  perform pg_temp.ok(public.st_rent_way() ->> 'way' = 'desk', '2 another property is not changed');
  perform pg_temp.as_user(v_ownA);
  perform public.ow_set_upi_settings(v_pgA, v_upi, 'Owner A');
  perform pg_temp.ok((public.ow_payu_status(v_pgA) ->> 'business')::boolean, '2 saving the same ID keeps the switches');
  perform public.ow_set_upi_settings(v_pgA, 'other.a@okaxis', 'Owner A');
  j := public.ow_payu_status(v_pgA);
  perform pg_temp.ok((j ->> 'direct_on')::boolean and not (j ->> 'business')::boolean, '2 a new ID is not a business one until the owner says so: ' || j::text);
  perform public.ow_set_upi_settings(v_pgA, v_upi, 'Owner A');
  perform public.ow_set_direct_rent(v_pgA, null, null);
  perform pg_temp.ok(not (public.ow_payu_status(v_pgA) ->> 'direct_on')::boolean, '2 no answer means off');
  perform public.ow_set_direct_rent(v_pgA, true, false);
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select count(*) from public.audit_log where action = 'owner.direct_rent.set' and hostel_id = v_pgA and actor_user_id = v_ownA) = 3, '2 written down');

  -- ─── 3. The tenant says they paid ───
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(pg_temp.refused(format(sent, '2020-01', 500000, v_upi, null)) like '22023 Choose a rent month%', '3 a month before the stay');
  perform pg_temp.ok(pg_temp.refused(format(sent, to_char(app.today() + interval '2 months', 'YYYY-MM'), 500000, v_upi, null)) like '22023 Choose a rent month%', '3 a month too far ahead');
  perform pg_temp.ok(pg_temp.refused(format(sent, 'soon', 500000, v_upi, null)) like '22023 Choose a rent month%', '3 not a month');
  perform pg_temp.ok(pg_temp.refused(format(sent, null, 500000, v_upi, null)) like '22023 Choose a rent month%', '3 no month');
  perform pg_temp.ok(pg_temp.refused(format(sent, v_mon, 500000, 'my friend', null)) like '22023 This UPI ID%', '3 not a UPI ID');
  perform pg_temp.ok(pg_temp.refused(format(sent, v_mon, 500000, null, null)) like '22023 This UPI ID%', '3 no UPI ID');
  foreach v_txt in array array['12345678901', '1234567890123', '12345678901a'] loop
    perform pg_temp.ok(pg_temp.refused(format(sent, v_mon, 500000, v_upi, v_txt)) = '22023 The UPI reference has 12 digits. You can also leave it empty.', '3 a bad reference ' || v_txt);
  end loop;
  j := public.st_direct_rent_sent(v_mon, 499900, v_upi);
  perform pg_temp.ok(j = '{"state":"changed","amount_paise":500000}'::jsonb, '3 another amount: ' || j::text);
  perform pg_temp.ok(public.st_direct_rent_sent(v_mon, null, v_upi) ->> 'state' = 'changed', '3 no amount');
  j := public.st_direct_rent_sent(v_mon, 500000, ' Owner.A@okaxis ', '  ');  id1 := (j ->> 'id')::uuid;
  perform pg_temp.ok(j = jsonb_build_object('state', 'sent', 'id', id1) and id1 is not null, '3 sent: ' || j::text);
  j := public.st_direct_rent_sent(v_mon, 500000, v_upi);
  perform pg_temp.ok(j ->> 'state' = 'sent' and j ->> 'id' = id1::text, '3 a second tap finds the first');
  j := public.st_direct_rent_sent(v_mon, 1, 'someone.else@ybl', '1111 2222 3333');
  perform pg_temp.ok(j ->> 'id' = id1::text, '3 the reference can be added later');
  perform public.st_direct_rent_sent(v_mon, 500000, v_upi, '999999999999');
  j := public.st_rent_way() -> 'claims';
  perform pg_temp.ok(jsonb_array_length(j) = 1 and j -> 0 ->> 'id' = id1::text and j -> 0 ->> 'month' = v_mon and j -> 0 ->> 'amount_paise' = '500000'
    and j -> 0 ->> 'state' = 'sent' and j -> 0 ->> 'utr' = '111122223333' and j -> 0 ->> 'sent_at' is not null and j -> 0 ? 'decided_at' and j -> 0 ? 'note' and j -> 0 ->> 'upi_id' = v_upi, '3 the tenant''s list: ' || j::text);
  perform pg_temp.as_postgres();
  select * into r from public.direct_rents where id = id1;
  perform pg_temp.ok((select count(*) from public.direct_rents where student_id = s1) = 1 and r.upi_id = v_upi and r.payee_name = 'Owner A'
    and r.owner_id = v_ownA and r.user_id = t1 and r.hostel_id = v_pgA and r.amount_paise = 500000, '3 the row: ' || row_to_json(r)::text);
  perform pg_temp.ok(not exists (select 1 from public.fee_payments where student_id = s1 and period_month = v_mon), '3 the rent book is not touched');
  select count(*) as n, min(title) as title, min(body) as body, min(link) as link, min(type::text) as type into r
    from public.notifications where user_id = v_ownA and dedupe_key = 'direct:' || id1;
  perform pg_temp.ok(r.n = 1 and r.title = 'Check your bank' and r.type = 'fee' and r.link = '/owner/payments'
    and r.body = 'Asha One says they paid ₹5,000 for ' || v_label || '.', '3 the owner is told once: ' || row_to_json(r)::text);
  perform pg_temp.as_user(t2);
  perform pg_temp.ok(public.st_rent_way() -> 'claims' = '[]'::jsonb, '3 another tenant sees nothing');
  perform pg_temp.ok(pg_temp.refused(format('select public.st_direct_rent_withdraw(%L)', id1)) = '42501 Payment not found.', '3 and cannot take it back');
  perform pg_temp.as_user(t5);
  perform pg_temp.ok(public.st_direct_rent_sent(v_mon, 100, v_upi) = '{"state":"paid"}'::jsonb, '3 nobody owes a rent of zero');

  -- ─── 4. PayU waits while the owner looks ───
  perform pg_temp.as_postgres();
  insert into public.payu_routes (hostel_id, owner_id, route) values (v_pgA, v_ownA, 'own');
  perform pg_temp.as_service();
  j := public.payu_open_rent(t1, v_mon, 500000, v_dig);
  perform pg_temp.ok(j ->> 'state' = 'checking' and public.payu_open_rent(t1, v_mon, null, v_dig) ->> 'state' = 'checking', '4 not paid twice: ' || j::text);
  perform pg_temp.ok(public.payu_open_rent(t1, v_next, null, v_dig) ->> 'state' = 'none', '4 another month is free');
  perform pg_temp.as_user(t3);
  j := public.st_rent_way();
  -- Needs 2026-12-24-free-rent-first.sql.
  perform pg_temp.ok(j ->> 'way' = 'direct' and j ->> 'upi_id' = v_upi, '4 free UPI comes first when it is on: ' || j::text);
  perform pg_temp.as_postgres();
  update public.hostel_upi_settings set direct_on = false where hostel_id = v_pgA;
  perform pg_temp.as_user(t3);
  j := public.st_rent_way();
  perform pg_temp.ok(j ->> 'way' = 'payu' and j ->> 'upi_id' is null and j ->> 'payee' is null and not (j ->> 'business')::boolean, '4 and PayU when it is off: ' || j::text);
  perform pg_temp.as_postgres();
  update public.hostel_upi_settings set direct_on = true where hostel_id = v_pgA;
  perform pg_temp.as_service();
  v_tx := public.payu_open_rent(t3, v_mon, 400000, v_dig) ->> 'txn_id';
  perform pg_temp.as_user(t3);
  perform pg_temp.ok(public.st_direct_rent_sent(v_mon, 400000, v_upi) = '{"state":"checking"}'::jsonb, '4 a PayU payment is open');
  perform pg_temp.as_postgres();
  update public.payu_payments set state = 'review' where txn_id = v_tx;
  perform pg_temp.as_user(t3);
  perform pg_temp.ok(public.st_direct_rent_sent(v_mon, 400000, v_upi) = '{"state":"checking"}'::jsonb, '4 or in review');
  perform pg_temp.as_postgres();
  update public.payu_payments set state = 'captured', payu_id = '9' || lpad((random() * 999999999)::bigint::text, 9, '0'), captured_at = now() where txn_id = v_tx;
  perform pg_temp.as_user(t3);
  perform pg_temp.ok(public.st_direct_rent_sent(v_mon, 400000, v_upi) = '{"state":"checking"}'::jsonb, '4 or arrived and not in the rent book');
  perform pg_temp.as_postgres();
  update public.payu_payments set state = 'closed', captured_at = null, closed_at = now() where txn_id = v_tx;
  delete from public.payu_routes where hostel_id = v_pgA;

  -- ─── 5. Received ───
  -- 19:00 in UTC is already the next day in India.
  update public.direct_rents set sent_at = ((app.today() - 3)::text || ' 19:00+00')::timestamptz where id = id1;
  insert into auth.mfa_factors (id, user_id, friendly_name, factor_type, status, secret, created_at, updated_at)
  values (gen_random_uuid(), v_ownA, v_tag, 'totp', 'verified', 'TEST', now(), now());
  perform pg_temp.as_user(v_ownA, 'aal1');
  perform pg_temp.ok(pg_temp.refused(format(decide, id1, true)) like '42501 Sign in with your two-step code%', '5 deciding needs the two-step code');
  perform pg_temp.ok(pg_temp.refused('select * from public.ow_direct_rents()') like '42501 Sign in with your two-step code%', '5 so does the list');
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_direct_rent(%L, false, false)', v_pgA)) like '42501 Sign in with your two-step code%', '5 and the switch');
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok(pg_temp.refused(format(decide, id1, true)) = '42501 Payment not found.' and (select count(*) from public.ow_direct_rents()) = 0, '5 another owner');
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(pg_temp.refused(format(decide, id1, true)) = '42501 Payment not found.', '5 a tenant confirms their own payment');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(pg_temp.refused(format(decide, gen_random_uuid(), true)) = '42501 Payment not found.', '5 an unknown payment');
  perform pg_temp.ok(pg_temp.refused(format(decide, id1, null)) = '22023 Choose Received or Not received.', '5 no answer');
  select * into r from public.ow_direct_rents();
  perform pg_temp.ok(r.id = id1 and r.hostel_id = v_pgA and r.hostel_name = v_tag || ' A PG' and r.tenant_name = 'Asha One' and r.period_month = v_mon
    and r.amount_paise = 500000 and r.upi_id = v_upi and r.utr = '111122223333' and r.state = 'sent' and r.decided_at is null, '5 the owner''s list: ' || row_to_json(r)::text);
  perform public.ow_direct_rent_decide(id1, true, E'  Seen in\n my bank ');
  perform pg_temp.ok(pg_temp.refused(format(decide, id1, true)) = '22023 This one is already decided.', '5 a second tap');
  perform pg_temp.ok(pg_temp.refused(format(decide, id1, false)) = '22023 This one is already decided.', '5 a change of mind');
  perform pg_temp.as_postgres();
  select * into r from public.fee_payments where student_id = s1 and period_month = v_mon;
  perform pg_temp.ok(r.amount_due = 5000 and r.amount_paid = 5000 and r.status = 'paid' and r.mode = 'upi' and r.paid_on = app.today() - 2
    and r.recorded_by = v_ownA and r.notes = 'Paid to your UPI ID · UTR 111122223333', '5 the rent book: ' || row_to_json(r)::text);
  perform pg_temp.ok((select d.state = 'received' and d.decided_by = v_ownA and d.decided_at is not null and d.note = 'Seen in my bank' and d.fee_payment_id = r.id
    from public.direct_rents d where d.id = id1), '5 the row is closed');
  perform pg_temp.ok((select count(*) from public.notifications where user_id = t1 and type = 'fee') = 1
    and (select count(*) from public.notifications where user_id = t1 and title = 'Rent cleared') = 1
    and (select count(*) from public.notifications where user_id = v_ownA and title = 'Payment received') = 1, '5 one message each');
  perform pg_temp.ok((select count(*) from public.audit_log where action = 'owner.direct_rent.received' and target_id = id1::text and actor_user_id = v_ownA) = 1, '5 written down');
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(public.st_direct_rent_sent(v_mon, 500000, v_upi) = '{"state":"paid"}'::jsonb, '5 nothing owed any more');
  perform pg_temp.ok(pg_temp.refused(format('select public.st_direct_rent_withdraw(%L)', id1)) like '22023%', '5 too late to take it back');
  perform pg_temp.ok(public.st_rent_way() -> 'claims' -> 0 ->> 'state' = 'received', '5 the tenant sees the answer');

  -- ─── 6. The desk took money meanwhile; not received; one reference for one month ───
  perform pg_temp.as_postgres();
  insert into public.fee_payments (hostel_id, student_id, period_month, amount_due, amount_paid, paid_on, mode, notes)
  values (v_pgA, s2, v_mon, 3000, 1000, app.today(), 'cash', 'Cash at the desk');
  perform pg_temp.as_user(t2);
  perform pg_temp.ok(public.st_direct_rent_sent(v_mon, 300000, v_upi) = '{"state":"changed","amount_paise":200000}'::jsonb, '6 only the rest is owed');
  id2 := (public.st_direct_rent_sent(v_mon, 200000, v_upi) ->> 'id')::uuid;
  perform pg_temp.as_postgres();
  update public.fee_payments set amount_paid = 1500 where student_id = s2 and period_month = v_mon;
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(pg_temp.refused(format(decide, id2, true)) = '22023 ' || v_label || ' has only ₹1,500 open in the rent book, but this payment is ₹2,000. Have ₹1,500 entered by hand, choose Not received, and return the rest to the tenant.', '6 more than the month needs');
  -- The whole month was entered by hand. Undone again below.
  begin
    perform pg_temp.as_postgres();
    update public.fee_payments set amount_paid = 3000 where student_id = s2 and period_month = v_mon;
    perform pg_temp.as_user(v_ownA);
    perform pg_temp.ok(pg_temp.refused(format(decide, id2, true)) = '22023 ' || v_label || ' has no room for ₹2,000 in the rent book. If this payment was already entered by hand, choose Not received. Return the money only if it came twice.', '6 nothing open');
    perform public.ow_direct_rent_decide(id2, false);
    perform pg_temp.as_postgres();
    select n.title, n.body into r from public.notifications n where n.user_id = t2 and n.dedupe_key = 'direct:missing:' || id2;
    perform pg_temp.ok(r.title = 'Rent already in the book' and r.body = v_label
      || ' is already settled in the rent book. You do not need to do anything.', '6 entered by hand, so nothing is missing: ' || row_to_json(r)::text);
    raise exception 'undo';
  exception when others then
    if sqlerrm <> 'undo' then raise; end if;
  end;
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select state from public.direct_rents where id = id2) = 'sent' and (select amount_paid from public.fee_payments where student_id = s2 and period_month = v_mon) = 1500, '6 nothing changed');
  perform pg_temp.as_user(v_ownA);
  perform public.ow_direct_rent_decide(id2, false, repeat('x', 300));
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select state = 'missing' and char_length(note) = 200 and fee_payment_id is null from public.direct_rents where id = id2)
    and (select amount_paid from public.fee_payments where student_id = s2 and period_month = v_mon) = 1500, '6 not received');
  select n.title, n.body, n.link into r from public.notifications n where n.user_id = t2 and n.dedupe_key = 'direct:missing:' || id2;
  perform pg_temp.ok(r.title = 'Check your rent' and r.link = '/student' and r.body = v_label
    || ' has other entries in the rent book, so this payment was not added. ₹1,500 is still open. If the money left your account, do not pay again. Talk to the owner.', '6 a part was entered by hand: ' || row_to_json(r)::text);
  perform pg_temp.ok((select count(*) from public.audit_log where action = 'owner.direct_rent.missing' and target_id = id2::text) = 1, '6 written down');
  perform pg_temp.as_user(t2);
  id3 := (public.st_direct_rent_sent(v_mon, 150000, v_upi, '111122223333') ->> 'id')::uuid;
  perform pg_temp.ok(id3 <> id2 and jsonb_array_length(public.st_rent_way() -> 'claims') = 2, '6 sent again');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(pg_temp.refused(format(decide, id3, true)) = '22023 This UPI reference was already used for Asha One, ' || v_label || '.', '6 somebody else''s reference');
  perform public.ow_direct_rent_decide(id3, false);
  perform pg_temp.as_postgres();
  select n.title, n.body, n.link into r from public.notifications n where n.user_id = t2 and n.dedupe_key = 'direct:missing:' || id3;
  perform pg_temp.ok(r.title = 'Rent not found' and r.link = '/student' and r.body = 'The owner did not find ₹1,500 for ' || v_label
    || '. Check your payment app. If the money left your account, do not pay again. Tap I have paid and add the UPI reference.', '6 the tenant is told: ' || row_to_json(r)::text);
  perform pg_temp.as_user(t2);
  id3 := (public.st_direct_rent_sent(v_mon, 150000, v_upi) ->> 'id')::uuid;
  perform pg_temp.as_user(v_ownA);
  perform public.ow_direct_rent_decide(id3, true);
  perform pg_temp.as_postgres();
  select * into r from public.fee_payments where student_id = s2 and period_month = v_mon;
  perform pg_temp.ok(r.amount_paid = 3000 and r.status = 'paid' and r.paid_on = app.today() and r.notes = E'Cash at the desk\nPaid to your UPI ID', '6 added to what was there: ' || row_to_json(r)::text);

  -- ─── 7. Taking it back, and the daily limit ───
  perform pg_temp.as_user(t3);
  id3 := (public.st_direct_rent_sent(v_mon, 400000, v_upi) ->> 'id')::uuid;
  perform public.st_direct_rent_withdraw(id3);
  perform public.st_direct_rent_withdraw(id3);
  perform pg_temp.ok(public.st_rent_way() -> 'claims' -> 0 ->> 'state' = 'withdrawn', '7 taken back, also with two taps');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(not exists (select 1 from public.ow_direct_rents() d where d.id = id3), '7 it leaves the owner''s list');
  perform pg_temp.ok(pg_temp.refused(format(decide, id3, true)) = '22023 This one is already decided.', '7 and cannot be confirmed');
  perform pg_temp.as_user(t3);
  for v_n in 2..10 loop
    perform public.st_direct_rent_withdraw((public.st_direct_rent_sent(v_mon, 400000, v_upi) ->> 'id')::uuid);
  end loop;
  perform pg_temp.ok(pg_temp.refused(format(sent, v_mon, 400000, v_upi, null)) like 'P0001 That is a lot for one day%', '7 ten a day');
  perform pg_temp.as_postgres();
  update public.direct_rents set sent_at = now() - interval '61 days' where student_id = s3;
  perform pg_temp.as_user(t3);
  perform pg_temp.ok(jsonb_array_length(public.st_rent_way() -> 'claims') = 10, '7 a late answer is still shown');
  perform pg_temp.as_postgres();
  update public.direct_rents set decided_at = now() - interval '61 days' where student_id = s3;
  perform pg_temp.as_user(t3);
  perform pg_temp.ok(public.st_rent_way() -> 'claims' = '[]'::jsonb, '7 old ones leave the tenant''s list');
  id3 := (public.st_direct_rent_sent(v_mon, 400000, v_upi) ->> 'id')::uuid;

  -- ─── 8. The owner's list: waiting first, oldest first, then the answers ───
  perform pg_temp.as_postgres();
  update public.direct_rents set sent_at = now() - interval '61 days' where id = id3;
  update public.direct_rents set decided_at = now() - interval '5 days' where id = id1;
  update public.direct_rents set decided_at = now() - interval '61 days' where id = id2;
  perform pg_temp.as_user(t1);
  id2 := (public.st_direct_rent_sent(v_next, 500000, v_upi) ->> 'id')::uuid;
  perform pg_temp.as_user(v_ownA);
  select array_agg(d.id order by d.n)::text as ids, count(*) as n into r from (select x.id, row_number() over () as n from public.ow_direct_rents() x) d;
  perform pg_temp.ok(r.n = 5 and r.ids like '{' || id3 || ',' || id2 || ',%' and r.ids like '%,' || id1 || '}', '8 order: ' || r.ids);
  perform pg_temp.as_user(t3);
  perform pg_temp.ok(jsonb_array_length(public.st_rent_way() -> 'claims') = 1, '8 one that still waits stays however old');

  -- ─── 9. Switched off, plan ended: the money is already on its way, so it can still be reported and confirmed ───
  perform pg_temp.as_user(v_ownA);
  perform public.ow_direct_rent_decide(id2, false);
  perform public.ow_set_direct_rent(v_pgA, false, false);
  perform pg_temp.as_user(t1);
  j := public.st_rent_way();
  perform pg_temp.ok(j ->> 'way' = 'desk' and j ->> 'upi_id' is null and exists (select 1 from jsonb_array_elements(j -> 'claims') c
    where c ->> 'month' = v_next and c ->> 'state' = 'missing' and c ->> 'upi_id' = v_upi), '9 switched off, and the answer still names the UPI ID: ' || j::text);
  id2 := (public.st_direct_rent_sent(v_next, 500000, v_upi) ->> 'id')::uuid;
  perform pg_temp.ok(id2 is not null, '9 still told to the owner');
  perform pg_temp.as_user(v_ownA);
  perform public.ow_set_direct_rent(v_pgA, true, true);
  perform pg_temp.as_postgres();
  update public.subscriptions set start_date = app.today() - 40, end_date = app.today() - 5 where hostel_id = v_pgA;
  perform pg_temp.ok(not app.hostel_writable(v_pgA), '9 the plan has ended');
  perform pg_temp.as_user(t1);
  j := public.st_rent_way();
  perform pg_temp.ok(j ->> 'way' = 'desk' and j ->> 'upi_id' is null and jsonb_array_length(j -> 'claims') > 0, '9 no new payments: ' || j::text);
  perform pg_temp.as_user(v_ownA);
  perform public.ow_direct_rent_decide(id2, true);
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select status from public.fee_payments where student_id = s1 and period_month = v_next) = 'paid', '9 confirmed all the same');
  update public.subscriptions set end_date = app.today() + 100 where hostel_id = v_pgA;
  perform pg_temp.ok(app.hostel_writable(v_pgA), '9 the plan runs again');

  -- ─── 10. A new owner ───
  -- Rent PayU collected for owner A, not yet sent on.
  select id into v_sa from public.users where role = 'super_admin' and status = 'active' and deleted_at is null limit 1;
  insert into public.payu_payments (purpose, hostel_id, student_id, user_id, owner_id, period_month, amount_paise, merchant_digest, route, state, payu_id, captured_at, posted_at)
  values ('rent', v_pgA, s2, t2, v_ownA, v_mon, 100000, v_dig, 'platform', 'captured', '8' || lpad((random() * 999999999)::bigint::text, 9, '0'), now(), now());
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select x.send_to_upi = v_upi and x.send_to_name = 'Owner A' from public.sa_payu_payables() x where x.hostel_id = v_pgA)
    and (select x.send_to_upi = v_upi and x.send_to_name = 'Owner A' from public.sa_payu_routes() x where x.hostel_id = v_pgA), '10 the admin sends to the owner''s UPI ID');
  perform pg_temp.as_postgres();
  update public.hostels set owner_user_id = v_ownA where id = v_pgA;
  perform pg_temp.ok((select state from public.direct_rents where id = id3) = 'sent', '10 the same owner again changes nothing');
  update public.hostels set owner_user_id = v_ownB where id = v_pgA;
  perform pg_temp.ok((select d.state = 'withdrawn' and d.decided_at is not null and d.decided_by is null and d.note = 'The property has a new owner.'
    from public.direct_rents d where d.id = id3) and (select state from public.direct_rents where id = id1) = 'received', '10 what still waited is taken back, answers stay');
  select count(*) as n, min(title) as title, min(body) as body, min(link) as link into r from public.notifications where user_id = t3 and dedupe_key like 'direct:owner:%';
  perform pg_temp.ok(r.n = 1 and r.title = 'Ask the earlier owner' and r.link = '/student' and r.body = 'The property has a new owner, so ₹4,000 for ' || v_label
    || ' cannot be confirmed here. If the money left your account, ask the earlier owner.', '10 the tenant is told: ' || row_to_json(r)::text);
  perform pg_temp.ok((select count(*) from public.notifications where hostel_id = v_pgA and dedupe_key like 'direct:owner:%') = 1, '10 and nobody else');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select x.send_to_upi = v_upi from public.sa_payu_payables() x where x.hostel_id = v_pgA)
    and (select x.send_to_upi is null and x.send_to_name is null from public.sa_payu_routes() x where x.hostel_id = v_pgA), '10 the old owner''s rent still goes to the old owner, the new one has no UPI ID yet');
  perform pg_temp.as_user(t3);
  j := public.st_rent_way();
  perform pg_temp.ok(j ->> 'way' = 'desk' and j ->> 'upi_id' is null, '10 the old owner''s UPI ID does not count: ' || j::text);
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok((select count(*) from public.ow_direct_rents()) = 0 and pg_temp.refused(format(decide, id3, true)) = '42501 Payment not found.', '10 the old owner is out');
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok((select count(*) from public.ow_direct_rents()) = 0 and pg_temp.refused(format(decide, id3, true)) = '42501 Payment not found.', '10 the new owner cannot answer for the old one');
  j := public.ow_payu_status(v_pgA);
  perform pg_temp.ok(j = '{"route":null,"send_to_upi":null,"send_to_name":null,"direct_on":false,"business":false}'::jsonb, '10 the new owner starts with nothing: ' || j::text);
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_direct_rent(%L, true, false)', v_pgA)) = 'P0001 Add your UPI ID first.', '10 who needs an ID of their own');
  perform public.ow_set_upi_settings(v_pgA, 'owner.b@okaxis', 'Owner B');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select x.send_to_upi is null and x.owner_id = v_ownA from public.sa_payu_payables() x where x.hostel_id = v_pgA)
    and (select x.send_to_upi = 'owner.b@okaxis' from public.sa_payu_routes() x where x.hostel_id = v_pgA), '10 owner A''s rent never goes to owner B');
  perform pg_temp.as_user(t3);
  perform pg_temp.ok(public.st_rent_way() ->> 'way' = 'desk', '10 saving it does not switch it on');
  perform pg_temp.as_user(v_ownB);
  perform public.ow_set_direct_rent(v_pgA, true, false);
  perform pg_temp.as_user(t3);
  j := public.st_rent_way();
  perform pg_temp.ok(j ->> 'way' = 'direct' and j ->> 'upi_id' = 'owner.b@okaxis', '10 now it counts: ' || j::text);
  id3 := (public.st_direct_rent_sent(v_mon, 400000, 'owner.b@okaxis') ->> 'id')::uuid;
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok((select count(*) = 1 and min(d.id::text) = id3::text from public.ow_direct_rents() d), '10 the new owner gets the new one');

  -- ─── 11. A tenant who left, one who was removed, one whose login is gone ───
  perform pg_temp.as_postgres();
  update public.students set status = 'vacated', vacated_at = now() where id = s3;
  perform pg_temp.as_user(t3);
  perform pg_temp.ok(public.st_rent_way() = '{"way":"desk","upi_id":null,"payee":null,"business":false,"claims":[]}'::jsonb, '11 no stay');
  perform pg_temp.ok(pg_temp.refused(format(sent, v_mon, 400000, v_upi, null)) like '42501 Only a current tenant%', '11 a former tenant');
  perform pg_temp.as_postgres();
  update public.direct_rents set student_id = null where id = id3;
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok((select d.tenant_name from public.ow_direct_rents() d) = 'Former tenant' and pg_temp.refused(format(decide, id3, true)) like '22023 This tenant was removed%', '11 no rent book left');
  perform pg_temp.as_postgres();
  update public.direct_rents set student_id = s3 where id = id3;
  delete from auth.users where id = t3;
  perform pg_temp.ok((select user_id is null and state = 'sent' from public.direct_rents where id = id3), '11 the row outlives the login');
  perform pg_temp.as_user(v_ownB);
  perform public.ow_direct_rent_decide(id3, true);
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select status from public.fee_payments where student_id = s3 and period_month = v_mon) = 'paid', '11 the owner can still confirm');

  -- ─── 12. Rent reminders ───
  if v_day <= 28 then
    update public.students set monthly_fee = 2500 where id = s5;
    perform pg_temp.as_user(t5);
    id1 := (public.st_direct_rent_sent(v_mon, 250000, 'owner.b@okaxis') ->> 'id')::uuid;
    perform pg_temp.as_postgres();
    perform app.send_rent_reminders();
    perform pg_temp.ok(not exists (select 1 from public.notifications where user_id = t5 and dedupe_key like 'rent:%'), '12 not while the owner looks');
    update public.direct_rents set sent_at = now() - interval '73 hours' where id = id1;
    perform app.send_rent_reminders();
    perform pg_temp.ok((select count(*) from public.notifications where user_id = t5 and dedupe_key like 'rent:%') = 1, '12 but after 3 days');
  end if;

  -- ─── 13. The table's own guards ───
  perform pg_temp.ok(pg_temp.refused(format('insert into public.direct_rents (student_id, period_month, amount_paise, upi_id, payee_name) values (%L, %L, 100, %L, %L), (%1$L, %2$L, 100, %3$L, %4$L)', s1, '2026-01', v_upi, 'x')) like '23505%', '13 one waiting row a month');
  perform pg_temp.ok(pg_temp.refused(format('insert into public.direct_rents (owner_id, period_month, amount_paise, upi_id, payee_name, utr, state, decided_at) values (%L, %L, 100, %L, %L, %L, %L, now())', v_ownA, '2026-01', v_upi, 'x', '111122223333', 'received')) like '23505%', '13 one received row a reference');
end $test$;

select 'ALL DIRECT RENT TESTS PASSED' as result;

rollback;
