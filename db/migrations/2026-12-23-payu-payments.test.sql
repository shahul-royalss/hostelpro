-- TESTS FOR 2026-12-23-payu-payments.sql. One batch, as postgres, inside BEGIN ... ROLLBACK.
-- Before applying: run the migration (without its BEGIN/COMMIT) and this file (without its BEGIN) as
-- one batch that ends in ROLLBACK; scripts/run-sql-test.sh does that. Everything is made with fresh
-- ids. A failure raises 'FAIL <section>'; success returns 'ALL PAYU TESTS PASSED'.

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
  v_tag  text := 'pu-' || left(gen_random_uuid()::text, 8);
  v_sa   uuid;
  v_ownA uuid := gen_random_uuid();  v_ownB uuid := gen_random_uuid();
  t1     uuid := gen_random_uuid();  t2 uuid := gen_random_uuid();  t3 uuid := gen_random_uuid();
  v_pgA  uuid := gen_random_uuid();  v_pgB uuid := gen_random_uuid();
  s1     uuid := gen_random_uuid();  s2 uuid := gen_random_uuid();  s3 uuid := gen_random_uuid();
  v_mon  text := to_char(app.today(), 'YYYY-MM');
  v_next text := to_char(app.today() + interval '1 month', 'YYYY-MM');
  v_dig  text := repeat('a', 64);
  v_day  int  := extract(day from app.today());
  j jsonb; tx1 text; tx2 text; tx3 text; tx4 text; tx5 text; txp text; txq text; v_txt text; v_pay uuid; v_n int; v_end date; r record;
begin
  -- ─── Fixtures ───
  select id into v_sa from public.users where role = 'super_admin' and status = 'active' and deleted_at is null limit 1;
  insert into auth.users (id, email) values (v_ownA, v_tag || '-a@example.com'), (v_ownB, v_tag || '-b@example.com'),
    (t1, v_tag || '-1@example.com'), (t2, v_tag || '-2@example.com'), (t3, v_tag || '-3@example.com');
  insert into public.users (id, role, full_name, email, status, must_change_password) values
    (v_ownA, 'owner', v_tag || ' Owner A', v_tag || '-a@example.com', 'active', false),
    (v_ownB, 'owner', v_tag || ' Owner B', v_tag || '-b@example.com', 'active', false);
  insert into public.hostels (id, name, owner_user_id, total_floors, total_rooms, city, locality, pincode, address, status, rent_due_day)
  values (v_pgA, v_tag || ' A PG', v_ownA, 1, 1, 'Pune', 'Sector 5', '411001', '5 Test Road', 'active', least(v_day, 28)),
         (v_pgB, v_tag || ' B PG', v_ownB, 1, 1, 'Pune', 'Sector 6', '411001', '6 Test Road', 'active', 1);
  insert into public.subscriptions (hostel_id, owner_user_id, start_date, end_date, amount) values
    (v_pgA, v_ownA, app.today() - 10, app.today() + 100, 0), (v_pgB, v_ownB, app.today() - 40, app.today() - 5, 0);
  insert into public.users (id, role, full_name, email, hostel_id, status, must_change_password) values
    (t1, 'student', 'Asha One', v_tag || '-1@example.com', v_pgA, 'active', false),
    (t2, 'student', 'Bala Two', null, v_pgA, 'active', false),
    (t3, 'student', 'Chitra Three', null, v_pgA, 'active', false);
  insert into public.students (id, hostel_id, user_id, full_name, phone, date_of_joining, monthly_fee) values
    (s1, v_pgA, t1, 'Asha One', '9' || lpad((random() * 999999999)::bigint::text, 9, '0'), app.today() - 60, 5000),
    (s2, v_pgA, t2, 'Bala Two', '8' || lpad((random() * 999999999)::bigint::text, 9, '0'), app.today() - 60, 3000),
    (s3, v_pgA, t3, 'Chitra Three', '7' || lpad((random() * 999999999)::bigint::text, 9, '0'), app.today() - 60, 4000);

  -- ─── 1. Who may do what ───
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(pg_temp.refused('select count(*) from public.payu_payments') like '42501%', '1 tenant reads the table');
  perform pg_temp.ok(pg_temp.refused(format('select public.payu_captured(%L, 1, %L, null, null)', 'PU', '12345')) like '42501%', '1 tenant records a capture');
  perform pg_temp.ok(pg_temp.refused(format('select public.payu_open_rent(%L, %L, 1, %L)', t1, v_mon, v_dig)) like '42501%', '1 tenant opens directly');
  perform pg_temp.ok(pg_temp.refused('select * from public.sa_payu_routes()') like '42501%', '1 tenant lists routes');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_set_payu_route(%L, %L)', v_pgA, 'own')) like '42501%', '1 owner sets a route');
  perform pg_temp.as_user(v_sa, 'aal1');
  perform pg_temp.ok(pg_temp.refused('select * from public.sa_payu_routes()') like '42501%', '1 admin without a two-step code');

  -- ─── 2. Routes ───
  perform pg_temp.as_service();
  j := public.payu_open_rent(t1, v_mon, null, v_dig);
  perform pg_temp.ok(j ->> 'state' = 'not_ready' and (j ->> 'amount_paise')::int = 500000, '2 no route yet: ' || j::text);
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_set_payu_route(%L, %L)', v_pgA, 'owner')) like '22023%', '2 owner route needs a key');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_set_payu_route(%L, %L)', v_pgA, 'platform')) like '22023%', '2 platform route needs an approval');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_set_payu_route(%L, %L)', v_pgA, 'bank')) like '22023%', '2 unknown route');
  perform public.sa_set_payu_route(v_pgA, 'platform', null, 'PayU mail 23 Dec');
  select * into r from public.sa_payu_routes() where hostel_id = v_pgA;
  perform pg_temp.ok(r.route = 'platform' and r.approval_ref = 'PayU mail 23 Dec' and not r.needs_review and r.tenants = 3, '2 route saved');
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(public.st_online_rent(), '2 the tenant''s screen knows');
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok(not public.st_online_rent(), '2 an owner has no rent to pay');
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_payu_status(%L)', v_pgA)) like '42501%', '2 another owner''s status');
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_upi_settings(%L, %L, %L)', v_pgA, 'x@okaxis', 'Not Mine')) like '42501%', '2 another owner''s UPI ID');
  perform pg_temp.as_user(v_ownA, 'aal1');
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_upi_settings(%L, %L, %L)', v_pgA, 'a@okaxis', 'Owner A')) like '42501%', '2 the UPI ID needs a two-step login');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_upi_settings(%L, %L, %L)', v_pgA, 'not a upi', 'Owner A')) like 'P0001%', '2 a bad UPI ID');
  perform public.ow_set_upi_settings(v_pgA, 'Owner.A@OKAXIS', 'Owner A');
  j := public.ow_payu_status(v_pgA);
  perform pg_temp.ok(j - 'direct_on' - 'business' = jsonb_build_object('route', 'platform', 'send_to_upi', 'owner.a@okaxis', 'send_to_name', 'Owner A'), '2 the owner''s status: ' || j::text);
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select count(*) from public.notifications where user_id = v_sa and dedupe_key like 'payu:upi:' || v_pgA || '%') = 1, '2 the admin is told about the UPI ID');

  -- ─── 3. Opening ───
  perform pg_temp.as_service();
  j := public.payu_open_rent(t1, v_mon, null, v_dig);
  perform pg_temp.ok(j ->> 'state' = 'none', '3 nothing started');
  j := public.payu_open_rent(t1, v_mon, 499900, v_dig);
  perform pg_temp.ok(j ->> 'state' = 'changed' and (j ->> 'amount_paise')::int = 500000, '3 amount changed');
  j := public.payu_open_rent(t1, v_mon, 500000, v_dig);  tx1 := j ->> 'txn_id';
  perform pg_temp.ok(j ->> 'state' = 'ready' and tx1 ~ '^PU[0-9a-f]{22}$' and j ->> 'route' = 'platform', '3 opened: ' || j::text);
  j := public.payu_open_rent(t1, v_mon, 500000, v_dig);
  perform pg_temp.ok(j ->> 'state' = 'open' and j ->> 'txn_id' = tx1 and (j ->> 'due_paise')::int = 500000, '3 a second try finds the first');
  perform pg_temp.ok(pg_temp.refused(format('select public.payu_open_rent(%L, %L, 1, %L)', t1, '2020-01', v_dig)) like '22023%', '3 a month before the stay');
  perform pg_temp.ok((public.payu_open_rent(v_ownA, v_mon, null, v_dig)) ->> 'state' = 'no_stay', '3 an owner has no rent');

  j := public.payu_payer(t2, 'not an email');
  perform pg_temp.ok(j ->> 'email' is null and j ->> 'phone' is not null, '3 a bad e-mail is not saved');
  j := public.payu_payer(t2, ' Bala@Example.com ');
  perform pg_temp.ok(j ->> 'email' = 'bala@example.com', '3 the e-mail is saved once');
  perform pg_temp.ok((public.payu_payer(t2, 'other@example.com')) ->> 'email' = 'bala@example.com', '3 and is not replaced');
  perform pg_temp.ok((public.payu_payer(t1, 'other@example.com')) ->> 'email' = v_tag || '-1@example.com', '3 the login e-mail wins');

  -- ─── 4. A captured payment reaches the rent book, once ───
  perform pg_temp.ok(pg_temp.refused(format('select public.payu_captured(%L, 499900, %L, null, null)', tx1, '1234567890')) like '22023%', '4 wrong amount');
  j := public.payu_captured(tx1, 500000, '1234567890', 'BANK1', 'UPI');
  perform pg_temp.ok(j ->> 'state' = 'captured' and (j ->> 'posted')::boolean, '4 captured: ' || j::text);
  j := public.payu_captured(tx1, 500000, '1234567890', 'BANK1', 'UPI');
  perform pg_temp.ok(pg_temp.refused(format('select public.payu_captured(%L, 500000, %L, null, null)', tx1, '999999999')) like '22023%', '4 another PayU id for the same order');
  perform pg_temp.as_postgres();
  select * into r from public.fee_payments where student_id = s1 and period_month = v_mon;
  perform pg_temp.ok(r.amount_paid = 5000 and r.status = 'paid' and r.mode = 'upi' and r.paid_on = app.today() and r.notes like '%PayU 1234567890%', '4 rent book: ' || row_to_json(r)::text);
  perform pg_temp.ok((select count(*) from public.notifications where user_id = t1 and title = 'Rent cleared') = 1, '4 tenant told once');
  perform pg_temp.ok((select count(*) from public.notifications where user_id = v_ownA and title = 'Payment received') = 1, '4 owner told once');
  perform pg_temp.ok((select payment.split_state is null and payment.next_check_at is null from public.payu_payments payment where txn_id = tx1), '4 nothing left to check');
  perform pg_temp.as_service();
  perform pg_temp.ok((public.payu_open_rent(t1, v_mon, null, v_dig)) ->> 'state' = 'paid', '4 the month is paid');

  -- ─── 5. A late bank answer for a payment that was replaced ───
  tx2 := (public.payu_open_rent(t2, v_mon, 300000, v_dig)) ->> 'txn_id';
  perform pg_temp.ok(public.payu_closed(tx2, 'Replaced by a new try.'), '5 closed');
  perform pg_temp.ok(not public.payu_closed(tx2, 'again'), '5 closing twice does nothing');
  tx3 := (public.payu_open_rent(t2, v_mon, 300000, v_dig)) ->> 'txn_id';
  perform pg_temp.ok(tx3 <> tx2, '5 a new order');
  perform public.payu_captured(tx3, 300000, '2234567890', 'BANK3', 'UPI');
  j := public.payu_captured(tx2, 300000, '2234567891', 'BANK2', 'SBQR');
  perform pg_temp.ok(j ->> 'state' = 'captured' and not (j ->> 'posted')::boolean, '5 the late one is kept but not posted');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select amount_paid from public.fee_payments where student_id = s2 and period_month = v_mon) = 3000, '5 the month is not overpaid');
  perform pg_temp.ok(exists (select 1 from public.notifications where user_id = v_sa and dedupe_key = 'payu:unposted:' || tx2 || ':' || v_sa), '5 the admin is told');
  perform pg_temp.ok(exists (select 1 from public.notifications where user_id = t2 and title = 'We are checking your payment'), '5 the tenant is told');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select count(*) from public.sa_payu_payments('attention') p where p.txn_id = tx2) = 1, '5 it is on the admin list');

  -- ─── 6. Refunds ───
  perform pg_temp.as_service();
  perform pg_temp.ok(pg_temp.refused(format('select public.payu_refund_begin(%L, %L, %L)', v_ownA, tx2, 'paid twice')) like '42501%', '6 an owner cannot refund');
  perform pg_temp.ok(pg_temp.refused(format('select public.payu_refund_begin(%L, %L, %L)', v_sa, tx2, '')) like '22023%', '6 a reason is needed');
  j := public.payu_refund_begin(v_sa, tx2, 'Paid twice');  v_txt := j ->> 'refund_token';
  perform pg_temp.ok(j ->> 'refund_state' = 'requested' and v_txt ~ '^RF[0-9a-f]{20}$', '6 started');
  perform pg_temp.ok(pg_temp.refused(format('select public.payu_refund_begin(%L, %L, %L)', v_sa, tx2, 'again')) like '22023%', '6 not twice at once');
  perform public.payu_refund_result(tx2, 'failed', null, null, 'Low balance');
  j := public.payu_refund_begin(v_sa, tx2, 'Paid twice');
  perform pg_temp.ok(j ->> 'refund_token' <> v_txt, '6 a new try has a new token');
  perform public.payu_refund_result(tx2, 'done', 100000, '776');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select count(*) from public.sa_payu_payments('attention') p where p.txn_id = tx2) = 1, '6 after part of an extra payment went back, the rest still needs a decision');
  perform pg_temp.as_service();
  j := public.payu_refund_begin(v_sa, tx2, 'The rest');
  perform pg_temp.ok((j ->> 'refunded_paise')::int = 100000 and j ->> 'refund_state' = 'requested', '6 the rest can be refunded: ' || j::text);
  perform public.payu_refund_result(tx2, 'done', 100000, '777');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select refund_state = 'requested' and next_check_at is not null from public.payu_payments where txn_id = tx2), '6 old news does not end the new refund');
  perform pg_temp.as_service();
  perform public.payu_refund_result(tx2, 'done', 300000, '777');
  perform pg_temp.ok(pg_temp.refused(format('select public.payu_refund_begin(%L, %L, %L)', v_sa, tx2, 'more')) like '22023%', '6 nothing left to refund');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select count(*) from public.sa_payu_payments('attention') p where p.txn_id = tx2) = 0, '6 and it leaves the list');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select amount_paid from public.fee_payments where student_id = s2 and period_month = v_mon) = 3000, '6 refunding the extra leaves the month paid');
  perform pg_temp.as_service();
  -- Part of a posted payment is returned from the PayU dashboard, then the rest.
  perform public.payu_refund_result(tx3, 'done', 100000, '778');
  perform public.payu_refund_result(tx3, 'done', 100000, '778');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select amount_paid from public.fee_payments where student_id = s2 and period_month = v_mon) = 2000, '6 part refund, counted once');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select i ->> 'amount_paise' from public.sa_payu_payables() x, jsonb_array_elements(x.items) i where i ->> 'txn_id' = tx3) = '200000', '6 the rest still goes to the owner');
  perform pg_temp.as_service();
  perform public.payu_disputed((select p.payu_id from public.payu_payments p where p.txn_id = tx3), 'Chargeback');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(not exists (select 1 from public.sa_payu_payables() x, jsonb_array_elements(x.items) i where i ->> 'txn_id' = tx3), '6 disputed rent is held back');
  perform public.sa_payu_close(tx3, 'We won the dispute');
  perform pg_temp.ok(exists (select 1 from public.sa_payu_payables() x, jsonb_array_elements(x.items) i where i ->> 'txn_id' = tx3), '6 and listed again when the dispute is over');
  perform pg_temp.as_user(t2);
  perform pg_temp.ok((select count(*) = 1 and min(amount_paise) = 100000 and min(status) = 'processed' and min(period_month) = v_mon and min(processed_at) is not null
    from public.rent_refunds()), '6 the tenant sees the refund that changed the month, not the extra one');
  perform pg_temp.ok(pg_temp.refused(format('select * from public.rent_refunds(%L)', v_pgA)) like '42501%', '6 a tenant cannot list the property''s refunds');
  perform pg_temp.as_user(t1);
  perform pg_temp.ok((select count(*) from public.rent_refunds()) = 0, '6 nor another tenant''s');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok((select count(*) from public.rent_refunds(v_pgA, v_mon)) = 1 and (select count(*) from public.rent_refunds(v_pgA, v_next)) = 0, '6 the owner sees it');
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok(pg_temp.refused(format('select * from public.rent_refunds(%L)', v_pgA)) like '42501%', '6 another owner does not');
  perform pg_temp.as_service();
  perform public.payu_refund_result(tx3, 'done', 300000, '779');
  perform pg_temp.as_postgres();
  select * into r from public.fee_payments where student_id = s2 and period_month = v_mon;
  perform pg_temp.ok(r.amount_paid = 0 and r.status <> 'paid', '6 full refund opens the month again');
  perform pg_temp.ok((select count(*) from public.notifications where user_id = t2 and title = 'Refund sent') = 4, '6 the tenant is told of each refund');
  perform pg_temp.as_service();
  perform pg_temp.ok((public.payu_open_rent(t2, v_mon, null, v_dig)) ->> 'state' = 'none', '6 the tenant can pay again');

  -- ─── 7. Sending rent on to the owner ───
  perform pg_temp.as_user(v_sa);
  select * into r from public.sa_payu_payables() where hostel_id = v_pgA;
  perform pg_temp.ok(r.payments = 1 and r.amount_paise = 500000 and r.in_bank_paise = 0 and r.items -> 0 ->> 'txn_id' = tx1, '7 one payment to send: ' || row_to_json(r)::text);
  perform pg_temp.as_service();
  perform pg_temp.ok(public.payu_settled('1234567890', 488200, 'utr-in-1', app.today()) and not public.payu_settled('1234567890', 1, 'utr-in-2', app.today()), '7 settled once');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok((select money from public.ow_payu_payments(v_pgA) p where p.txn_id = tx1) = 'in_transit', '7 the owner sees it on the way');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_payu_payout(array[%L], %L, 488200)', tx1, 'UTRTEST0001')) like '22023%', '7 less than the rent');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_payu_payout(array[%L], %L, 500000)', tx1, 'x')) like '22023%', '7 a bad bank reference');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_payu_payout(array[%L, %L], %L, 800000)', tx1, tx3, 'UTRTEST0001')) like '22023%', '7 a refunded payment in the list');
  v_pay := public.sa_record_payu_payout(array[tx1, tx1], ' utrtest0001 ', 500000);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_payu_payout(array[%L], %L, 500000)', tx1, 'UTRTEST0002')) like '22023%', '7 not sent twice');
  perform public.sa_undo_payu_payout(v_pay);
  v_pay := public.sa_record_payu_payout(array[tx1], 'UTRTEST0003', 500000);
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok(pg_temp.refused(format('select * from public.ow_payu_payments(%L)', v_pgA)) like '42501%', '7 another owner cannot look');
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_payu_payout_received(%L)', v_pay)) like '22023%', '7 another owner cannot confirm');
  perform pg_temp.as_user(v_ownA);
  select * into r from public.ow_payu_payments(v_pgA) p where p.txn_id = tx1;
  perform pg_temp.ok(r.money = 'sent' and r.bank_ref = 'UTRTEST0003' and r.tenant_name = 'Asha One' and r.sent_open and r.sent_paise = 500000, '7 the owner sees it was sent');
  perform public.ow_payu_payout_received(v_pay);
  perform pg_temp.ok((select money = 'received' and not sent_open from public.ow_payu_payments(v_pgA) p where p.txn_id = tx1), '7 received');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_undo_payu_payout(%L)', v_pay)) like '22023%', '7 a confirmed transfer stays');
  perform pg_temp.ok(not exists (select 1 from public.sa_payu_payables() where hostel_id = v_pgA), '7 nothing left to send');

  -- ─── 8. Rent straight to the owner ───
  perform public.sa_set_payu_route(v_pgA, 'owner', 'ChildKey1');
  perform pg_temp.as_service();
  j := public.payu_open_rent(t3, v_mon, 400000, v_dig);  tx4 := j ->> 'txn_id';
  perform pg_temp.ok(j ->> 'route' = 'owner' and j ->> 'child_key' = 'ChildKey1', '8 the order carries the owner''s key');
  j := public.payu_captured(tx4, 400000, '3234567890', 'BANK4', 'UPI');
  perform pg_temp.ok(j ->> 'split_state' = 'pending' and (j ->> 'posted')::boolean, '8 waiting for PayU to split');
  perform public.payu_refund_begin(v_sa, tx4, 'Wrong month');
  perform public.payu_refund_result(tx4, 'failed', null, null, 'Low balance');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select next_check_at is not null from public.payu_payments where txn_id = tx4), '8 a failed refund does not stop the split check');
  perform pg_temp.as_service();
  perform public.payu_refund_begin(v_sa, tx4, 'Wrong month');
  perform public.payu_split_result(tx4, false, 'Child account is on hold');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select next_check_at is not null from public.payu_payments where txn_id = tx4), '8 a failed split does not stop the refund check');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select count(*) from public.sa_payu_payments('attention') p where p.txn_id = tx4) = 0, '8 while the refund runs there is nothing to decide');
  perform pg_temp.as_service();
  perform public.payu_refund_result(tx4, 'failed', null, null, 'Low balance');
  perform pg_temp.as_postgres();
  perform pg_temp.ok(exists (select 1 from public.notifications where dedupe_key = 'payu:split:' || tx4 || ':' || v_sa), '8 the admin is told');
  perform pg_temp.as_service();
  perform public.payu_split_result(tx4, true);
  perform public.payu_split_result(tx4, false, 'late news');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok((select money from public.ow_payu_payments(v_pgA) p where p.txn_id = tx4) = 'direct', '8 with the owner, and stays so');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(not exists (select 1 from public.sa_payu_payables() where hostel_id = v_pgA), '8 nothing to send by hand');

  -- ─── 9. The worker's list ───
  perform pg_temp.as_service();
  tx5 := (public.payu_open_rent(t3, v_next, 400000, v_dig)) ->> 'txn_id';
  perform pg_temp.ok(not exists (select 1 from public.payu_claim_due(50) c where c ->> 'txn_id' = tx5), '9 not due yet');
  perform pg_temp.as_postgres();
  update public.payu_payments set next_check_at = now() - interval '1 minute' where txn_id = tx5;
  perform pg_temp.as_service();
  perform pg_temp.ok(exists (select 1 from public.payu_claim_due(50) c where c ->> 'txn_id' = tx5), '9 due');
  perform pg_temp.ok(not exists (select 1 from public.payu_claim_due(50) c where c ->> 'txn_id' = tx5), '9 not claimed twice');
  perform public.payu_closed(tx5, 'The payment page was closed.');
  perform pg_temp.as_postgres();
  for v_n in 1..3 loop
    update public.payu_payments set next_check_at = now() - interval '1 minute' where txn_id = tx5 and next_check_at is not null;
    perform pg_temp.as_service();
    perform count(*) from public.payu_claim_due(50);
    perform pg_temp.as_postgres();
  end loop;
  perform pg_temp.ok((select next_check_at is null from public.payu_payments where txn_id = tx5), '9 a closed payment is checked twice, then left');

  -- ─── 10. A payment for a person to decide ───
  perform pg_temp.as_service();
  tx5 := (public.payu_open_rent(t3, v_next, 400000, v_dig)) ->> 'txn_id';
  perform public.payu_review(tx5, 'PayU shows a different amount for this order.');
  perform pg_temp.ok((public.payu_open_rent(t3, v_next, 400000, v_dig)) ->> 'state' = 'review', '10 the tenant cannot start another');
  perform pg_temp.as_user(v_sa);
  perform public.sa_payu_close(tx5, 'Nothing in PayU');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_payu_close(%L, %L)', tx5, 'again')) like '22023%', '10 decided once');
  perform pg_temp.ok((select p.state = 'closed' and p.note = 'Nothing in PayU' from public.sa_payu_payments('all', 50, 0, tx5) p), '10 one payment can be read whatever its state');
  j := public.sa_payu_overview();
  perform pg_temp.ok((j ->> 'routes_ready')::int >= 1 and (j ->> 'month_paise')::bigint >= 900000 and j ? 'attention', '10 overview: ' || j::text);
  perform pg_temp.as_service();
  perform pg_temp.ok(public.payu_disputed('3234567890', 'Chargeback, reply by 30 Dec') and not public.payu_disputed('1', 'x'), '10 dispute');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select amount_paid from public.fee_payments where student_id = s3 and period_month = v_mon) = 4000, '10 paid until the bank decides');
  perform pg_temp.as_user(v_sa);
  perform public.sa_payu_close(tx4, 'The bank decided for the tenant', true);
  select * into r from public.sa_payu_payments('all', 50, 0, tx4);
  perform pg_temp.ok(r.refund_state = 'done' and r.refunded_paise = 400000 and r.disputed_at is null and not r.needs_admin
    and r.note = 'The bank decided for the tenant', '10 a lost dispute counts as money returned: ' || row_to_json(r)::text);
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select amount_paid from public.fee_payments where student_id = s3 and period_month = v_mon) = 0, '10 and the month is open again');
  perform pg_temp.as_service();

  -- ─── 11. Plans ───
  perform pg_temp.ok((public.payu_open_plan(v_ownB, v_pgB, null, v_dig)) ->> 'state' = 'none', '11 nothing started');
  perform pg_temp.ok(pg_temp.refused(format('select public.payu_open_plan(%L, %L, %L, %L)', v_ownA, v_pgB, 'monthly', v_dig)) like '42501%', '11 not your property');
  select id into v_txt from public.platform_plans where active order by months limit 1;
  j := public.payu_open_plan(v_ownB, v_pgB, v_txt, v_dig);  txp := j ->> 'txn_id';
  perform pg_temp.ok(j ->> 'state' = 'ready' and (j ->> 'amount_paise')::bigint = (select amount_paise from public.platform_plans where id = v_txt), '11 opened: ' || j::text);
  perform public.payu_captured(txp, (j ->> 'amount_paise')::bigint, '4234567890', 'BANK5', 'CC');
  perform pg_temp.as_postgres();
  select max(end_date) into v_end from public.subscriptions where hostel_id = v_pgB;
  perform pg_temp.ok(v_end = (select (app.today() + make_interval(months => months + bonus_months))::date from public.platform_plans where id = v_txt), '11 the plan runs from today: ' || v_end);
  perform pg_temp.ok(app.hostel_writable(v_pgB), '11 the property works again');
  perform pg_temp.ok((select subscription_id is not null from public.payu_payments where txn_id = txp), '11 linked');
  perform pg_temp.as_service();
  -- The owner paid twice. The first one goes back, and the second one then starts today.
  j := public.payu_open_plan(v_ownB, v_pgB, v_txt, v_dig);  txq := j ->> 'txn_id';
  perform public.payu_captured(txq, (j ->> 'amount_paise')::bigint, '4234567891', 'BANK6', 'CC');
  j := public.payu_refund_begin(v_sa, txp, 'Bought by mistake');
  perform pg_temp.ok(j ->> 'refund_at' is not null, '11 the worker can tell how old a refund is');
  perform public.payu_refund_result(txp, 'done');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select b.cancelled_at is not null and b.cancelled_by = v_sa from public.subscriptions b
    join public.payu_payments p on p.subscription_id = b.id where p.txn_id = txp) and app.hostel_writable(v_pgB), '11 a refunded plan ends');
  select b.start_date, b.end_date into r from public.subscriptions b join public.payu_payments p on p.subscription_id = b.id where p.txn_id = txq;
  perform pg_temp.ok(r.start_date = app.today() and abs(r.end_date - v_end) <= 3, '11 the later plan moves up to today: ' || row_to_json(r)::text);
  perform pg_temp.as_service();
  perform public.payu_refund_begin(v_sa, txq, 'That one too');
  perform public.payu_refund_result(txq, 'done');
  perform pg_temp.as_postgres();
  perform pg_temp.ok(not app.hostel_writable(v_pgB), '11 without any plan the property is read-only');
  -- A plan that was paid for but could not be started is not sold a second time.
  perform pg_temp.as_service();
  j := public.payu_open_plan(v_ownB, v_pgB, v_txt, v_dig);
  perform public.payu_captured(j ->> 'txn_id', (j ->> 'amount_paise')::bigint, '4234567892', 'BANK7', 'CC');
  perform pg_temp.as_postgres();
  update public.payu_payments set posted_at = null where txn_id = j ->> 'txn_id';
  perform pg_temp.as_service();
  perform pg_temp.ok((public.payu_open_plan(v_ownB, v_pgB, v_txt, v_dig)) ->> 'state' = 'checking', '11 not sold twice');

  -- ─── 11b. The desk takes cash while an online payment is under way ───
  perform pg_temp.as_user(v_sa);
  perform public.sa_set_payu_route(v_pgA, 'own');
  perform pg_temp.as_service();
  txq := (public.payu_open_rent(t2, v_next, 300000, v_dig)) ->> 'txn_id';
  perform pg_temp.as_postgres();
  insert into public.fee_payments (hostel_id, student_id, period_month, amount_due, amount_paid, paid_on, mode) values (v_pgA, s2, v_next, 3000, 1000, app.today(), 'cash');
  perform pg_temp.as_service();
  j := public.payu_captured(txq, 300000, '5234567890', 'BANK8', 'UPI');
  perform pg_temp.ok(not (j ->> 'posted')::boolean, '11b more than the month needs');
  perform pg_temp.ok((public.payu_open_rent(t2, v_next, null, v_dig)) ->> 'state' = 'checking'
    and (public.payu_open_rent(t2, v_next, 200000, v_dig)) ->> 'state' = 'checking', '11b the tenant is not asked for more');
  perform public.payu_refund_result(txq, 'done', 100000, '780');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select f.amount_paid = 3000 and f.status = 'paid' from public.fee_payments f where f.student_id = s2 and f.period_month = v_next)
    and (select posted_at is not null from public.payu_payments where txn_id = txq), '11b once the extra went back, the rest is posted by itself');
  perform pg_temp.as_service();
  perform pg_temp.ok((public.payu_open_rent(t2, v_next, null, v_dig)) ->> 'state' = 'paid', '11b and the month is paid');
  perform pg_temp.as_postgres();

  -- ─── 12. A new owner does not inherit the route; an erased tenant leaves the payment ───
  update public.hostels set owner_user_id = v_ownB where id = v_pgA;
  perform pg_temp.as_service();
  perform pg_temp.ok((public.payu_open_rent(t2, v_mon, null, v_dig)) ->> 'state' = 'not_ready', '12 the route was for the old owner');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select needs_review from public.sa_payu_routes() x where x.hostel_id = v_pgA), '12 the admin sees it');
  perform pg_temp.as_postgres();
  update public.hostels set owner_user_id = v_ownA where id = v_pgA;
  perform pg_temp.as_user(t1);
  perform pg_temp.ok((select count(*) from public.st_payu_payments()) = 1, '12 a tenant sees only their own');
  perform pg_temp.as_postgres();
  delete from auth.users where id = t1;
  perform pg_temp.ok((select user_id is null and amount_paise = 500000 from public.payu_payments where txn_id = tx1), '12 the payment outlives the login');

  -- ─── 13. Rent reminders ───
  if v_day <= 28 then
    perform app.send_rent_reminders();
    perform pg_temp.ok((select count(*) from public.notifications where user_id = t2 and dedupe_key = 'rent:' || s2 || ':' || v_mon || ':today') = 1, '13 a reminder goes out');
    perform app.send_rent_reminders();
    perform pg_temp.ok((select count(*) from public.notifications where user_id = t2 and dedupe_key like 'rent:%') = 1, '13 only once');
    delete from public.notifications where user_id = t2 and dedupe_key like 'rent:%';
    perform pg_temp.as_user(v_sa);
    perform public.sa_set_payu_route(v_pgA, 'own');
    perform pg_temp.as_service();
    perform public.payu_open_rent(t2, v_mon, 300000, v_dig);
    perform pg_temp.as_postgres();
    perform app.send_rent_reminders();
    perform pg_temp.ok(not exists (select 1 from public.notifications where user_id = t2 and dedupe_key like 'rent:%'), '13 not while a payment is under way');
  end if;
  perform app.payu_tick();
  perform pg_temp.ok(app.rupees(500000) = '₹5,000' and app.rupees(12345650) = '₹1,23,456.50' and app.rupees(100) = '₹1', '13 money text ' || app.rupees(12345650));
end $test$;

select 'ALL PAYU TESTS PASSED' as result;

rollback;
