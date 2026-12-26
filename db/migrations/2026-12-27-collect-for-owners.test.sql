-- TESTS FOR 2026-12-27-collect-for-owners.sql. Run through scripts/run-sql-test.sh after
-- 2026-12-27-collect-for-owners.before.test.sql and the migration, always rolled back. Everything is made
-- with fresh ids. A failure raises 'FAIL <section>'; success returns 'ALL COLLECT TESTS PASSED'.

begin;

-- ─── 0. Nothing that was there is lost ───
select pg_temp.check_kept();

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
  v_tag  text := 'co-' || left(gen_random_uuid()::text, 8);
  v_dig  text := repeat('a', 64);
  v_mon  text := to_char(app.today(), 'YYYY-MM');
  v_next text := to_char(app.today() + interval '1 month', 'YYYY-MM');
  v_sa   uuid;
  v_ownA uuid := gen_random_uuid();  v_ownB uuid := gen_random_uuid();  v_ownC uuid := gen_random_uuid();
  t1     uuid := gen_random_uuid();  t2 uuid := gen_random_uuid();  t3 uuid := gen_random_uuid();
  v_pgA  uuid := gen_random_uuid();  v_pgB uuid := gen_random_uuid();
  s1     uuid := gen_random_uuid();  s2 uuid := gen_random_uuid();  s3 uuid := gen_random_uuid();
  kpg    uuid := (select id from kept_people where what = 'pg');  kt uuid := (select id from kept_people where what = 'tenant');
  j jsonb; j0 jsonb; o0 jsonb; tx1 text; tx2 text; tx3 text; tx4 text; txo text; v_txt text; v_pay uuid; v_pay2 uuid; v_n int; r record;
begin
  select id into v_sa from public.users where role = 'super_admin' and status = 'active' and deleted_at is null limit 1;
  perform pg_temp.as_user(v_sa);
  j0 := public.sa_home();
  o0 := public.sa_online_overview();
  perform pg_temp.as_postgres();

  -- ─── Fixtures: owner A has a property with three tenants, owner B one with a plan that ended, C signed up only ───
  insert into auth.users (id, email) values (v_ownA, v_tag || '-a@example.com'), (v_ownB, v_tag || '-b@example.com'), (v_ownC, v_tag || '-c@example.com'),
    (t1, v_tag || '-1@example.com'), (t2, v_tag || '-2@example.com'), (t3, v_tag || '-3@example.com');
  insert into public.users (id, role, full_name, email, status, must_change_password) values
    (v_ownA, 'owner', v_tag || ' Owner A', v_tag || '-a@example.com', 'active', false),
    (v_ownB, 'owner', v_tag || ' Owner B', v_tag || '-b@example.com', 'active', false);
  insert into public.hostels (id, name, owner_user_id, total_floors, total_rooms, city, locality, pincode, address, status, rent_due_day)
  values (v_pgA, v_tag || ' A PG', v_ownA, 1, 1, 'Pune', 'Sector 5', '411001', '5 Test Road', 'active', 1),
         (v_pgB, v_tag || ' B PG', v_ownB, 1, 1, 'Pune', 'Sector 6', '411001', '6 Test Road', 'active', 1);
  insert into public.subscriptions (hostel_id, owner_user_id, start_date, end_date, amount) values
    (v_pgA, v_ownA, app.today() - 10, app.today() + 14, 700), (v_pgB, v_ownB, app.today() - 40, app.today() - 5, 0);
  insert into public.users (id, role, full_name, email, hostel_id, status, must_change_password) values
    (t1, 'student', 'Asha One', v_tag || '-1@example.com', v_pgA, 'active', false),
    (t2, 'student', 'Bala Two', v_tag || '-2@example.com', v_pgA, 'active', false),
    (t3, 'student', 'Chitra Three', v_tag || '-3@example.com', v_pgA, 'active', false);
  insert into public.students (id, hostel_id, user_id, full_name, phone, date_of_joining, monthly_fee) values
    (s1, v_pgA, t1, 'Asha One', '9' || lpad((random() * 999999999)::bigint::text, 9, '0'), app.today() - 60, 5000),
    (s2, v_pgA, t2, 'Bala Two', '8' || lpad((random() * 999999999)::bigint::text, 9, '0'), app.today() - 60, 3000),
    (s3, v_pgA, t3, 'Chitra Three', '7' || lpad((random() * 999999999)::bigint::text, 9, '0'), app.today() - 60, 4000);

  -- ─── 1. Who may do what ───
  foreach v_txt in array array['select public.sa_home()', 'select * from public.sa_online_payables()', 'select * from public.sa_online_payouts()',
      'select public.sa_online_overview()', 'select * from public.sa_online_routes()', 'select * from public.sa_online_payments()', 'select public.sa_set_collect_for_all(false)',
      format('select public.sa_set_online_route(%L, null)', v_pgA), format('select public.sa_undo_online_payout(%L)', v_pgA), $$select public.sa_record_online_payout(array['x'], 'UTRTEST0001', 1)$$] loop
    perform pg_temp.as_user(v_ownA);
    perform pg_temp.ok(pg_temp.refused(v_txt) like '42501%', '1 an owner: ' || v_txt);
    perform pg_temp.as_user(v_sa, 'aal1');
    perform pg_temp.ok(pg_temp.refused(v_txt) like '42501%', '1 without a two-step code: ' || v_txt);
  end loop;
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(pg_temp.refused('select * from public.online_payouts') like '42501%' and pg_temp.refused('select * from public.online_send_to') like '42501%'
    and pg_temp.refused('select * from public.online_settings') like '42501%', '1 nobody reads the tables');
  perform pg_temp.ok(pg_temp.refused(format('select public.online_settled(%L, 1, 0, %L, %L)', '1', 'x', app.today())) like '42501%'
    and pg_temp.refused('select * from public.online_claim_unsettled()') like '42501%', '1 only the server records settlements');
  perform pg_temp.as_postgres();
  select string_agg(p.oid::regprocedure::text, ', ') into v_txt from pg_proc p
   where p.pronamespace in ('public'::regnamespace, 'app'::regnamespace) and p.proname ~ '(online_|sa_home|ow_set_send_to)'
     and has_function_privilege('anon', p.oid, 'execute');
  perform pg_temp.ok(v_txt is null, '1 people who are not signed in can call ' || v_txt);
  perform pg_temp.ok(has_table_privilege('service_role', 'public.online_payouts', 'select') and has_table_privilege('service_role', 'public.online_send_to', 'select')
    and has_table_privilege('service_role', 'public.online_settings', 'select') and not has_table_privilege('service_role', 'public.online_payouts', 'insert'), '1 the backup may read, nobody may write');

  -- ─── 2. The route that counts ───
  -- It starts switched off: a property without its own setting takes no online rent, one with its own does.
  perform pg_temp.ok((select count(*) = 1 and not bool_or(collect_for_all) from public.online_settings), '2 collecting starts switched off');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(not (public.sa_online_overview() ->> 'collect_for_all')::boolean, '2 the overview says off');
  perform pg_temp.ok((select x.route is null and x.setting = 'general' from public.sa_online_routes() x where x.hostel_id = v_pgA), '2 off: no route');
  perform pg_temp.ok((select x.route = 'own' and x.setting = 'own setting' from public.sa_online_routes() x where x.hostel_id = kpg), '2 off: its own route counts');
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(not public.st_online_rent(), '2 off: the tenant is not asked to pay online');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(public.ow_online_status(v_pgA) -> 'route' = 'null'::jsonb, '2 off: the owner sees no route');
  perform pg_temp.as_user(kt);
  perform pg_temp.ok(public.st_online_rent(), '2 off: the tenant of the other property can pay');
  perform pg_temp.as_service();
  perform pg_temp.ok((public.online_open_rent(t1, v_mon, 500000, v_dig)) ->> 'state' = 'not_ready', '2 off: no payment is opened');
  j := public.online_open_rent(kt, v_next, 500000, v_dig);
  perform pg_temp.ok(j ->> 'state' = 'ready' and j ->> 'route' = 'own', '2 off: the other property as before: ' || j::text);
  perform pg_temp.as_user(v_sa);
  perform public.sa_set_collect_for_all(true);
  select * into r from public.sa_online_routes() where hostel_id = v_pgA;
  perform pg_temp.ok(r.route = 'platform' and r.setting = 'general' and r.vendor_id is null and not r.needs_review and r.tenants = 3, '2 a new property needs no hand: ' || row_to_json(r)::text);
  perform pg_temp.ok((select x.route = 'own' and x.setting = 'own setting' from public.sa_online_routes() x where x.hostel_id = kpg), '2 a route set before still counts');
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(public.st_online_rent(), '2 the tenant can pay');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(public.ow_online_status(v_pgA) = '{"route": "platform", "send_to_upi": null, "send_to_name": null}'::jsonb, '2 the owner sees it');
  perform pg_temp.as_user(v_sa);
  perform public.sa_set_online_route(v_pgA, 'off');
  perform pg_temp.ok((select x.route = 'off' and x.setting = 'own setting' from public.sa_online_routes() x where x.hostel_id = v_pgA), '2 off for one property');
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(not public.st_online_rent(), '2 off: the tenant''s screen knows');
  perform pg_temp.as_service();
  perform pg_temp.ok((public.online_open_rent(t1, v_mon, 500000, v_dig)) ->> 'state' = 'not_ready', '2 off: no payment');
  perform pg_temp.as_user(v_sa);
  perform public.sa_set_online_route(v_pgA, null);
  perform pg_temp.ok((select x.route = 'platform' and x.setting = 'general' from public.sa_online_routes() x where x.hostel_id = v_pgA), '2 back to the general setting');
  j := public.sa_online_overview();
  perform public.sa_set_collect_for_all(false);
  perform public.sa_set_collect_for_all(false);
  perform pg_temp.ok((select x.route is null and x.setting = 'general' from public.sa_online_routes() x where x.hostel_id = v_pgA), '2 general switch off');
  perform pg_temp.ok((select x.route = 'own' from public.sa_online_routes() x where x.hostel_id = kpg), '2 it leaves a property''s own setting alone');
  perform pg_temp.ok((j ->> 'collect_for_all')::boolean and not (public.sa_online_overview() ->> 'collect_for_all')::boolean
    and (j ->> 'routes_ready')::int > (public.sa_online_overview() ->> 'routes_ready')::int, '2 the overview follows');
  perform pg_temp.as_service();
  perform pg_temp.ok((public.online_open_rent(t1, v_mon, 500000, v_dig)) ->> 'state' = 'not_ready', '2 general switch off: no payment');
  perform pg_temp.as_user(v_sa);
  perform public.sa_set_online_route(v_pgA, 'platform');
  perform pg_temp.ok((select x.route = 'platform' from public.sa_online_routes() x where x.hostel_id = v_pgA), '2 one property alone can be collected');
  perform public.sa_set_online_route(v_pgA, null);
  perform public.sa_set_collect_for_all(true);
  perform pg_temp.ok(pg_temp.refused('select public.sa_set_collect_for_all(null)') like '22023%', '2 on or off');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_set_online_route(%L, %L)', v_pgA, 'somewhere')) like '22023%', '2 unknown route');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select count(*) from public.audit_log where action = 'online.collect_for_all.set' and at >= now()) = 3, '2 each change is logged once');

  -- An order opened for one account is not used after the route changed.
  perform pg_temp.as_service();
  j := public.online_open_rent(t1, v_mon, 500000, v_dig);  tx1 := j ->> 'txn_id';
  perform pg_temp.ok(j ->> 'state' = 'ready' and j ->> 'route' = 'platform' and j ->> 'vendor_id' is null, '2 opened: ' || j::text);
  perform pg_temp.ok(((public.online_open_rent(t1, v_mon, null, v_dig)) ->> 'route_current')::boolean, '2 the order fits the route');
  perform pg_temp.as_user(v_sa);
  perform public.sa_set_online_route(v_pgA, 'owner', 'vendor_1');
  perform pg_temp.as_service();
  perform pg_temp.ok(not ((public.online_open_rent(t1, v_mon, null, v_dig)) ->> 'route_current')::boolean, '2 the order is for another account now');
  -- Easy Split, as before: vendor, and no transfer by hand.
  txo := (public.online_open_rent(t3, v_next, 400000, v_dig)) ->> 'txn_id';
  perform pg_temp.ok((select x.route = 'owner' and x.vendor_id = 'vendor_1' from public.online_payments x where x.txn_id = txo), '2 Easy Split still works');
  perform pg_temp.ok(((public.online_open_rent(t3, v_next, null, v_dig)) ->> 'route_current')::boolean, '2 and its order fits');
  perform public.online_captured(txo, 400000, v_tag || '9', null, 'UPI');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok((select money from public.ow_online_payments(v_pgA) p where p.txn_id = txo) = 'direct_waiting', '2 on its way to the owner');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(not exists (select 1 from public.sa_online_payables() x where x.hostel_id = v_pgA), '2 nothing to send by hand');
  perform public.sa_set_online_route(v_pgA, null);

  -- ─── 3. Where the owner wants the rent ───
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_send_to(%L, %L, %L)', v_pgA, 'x@okaxis', 'Not Mine')) like '42501%', '3 another owner');
  perform pg_temp.as_user(v_ownA, 'aal1');
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_send_to(%L, %L, %L)', v_pgA, 'a@okaxis', 'Owner A')) like '42501%', '3 needs a two-step login');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_send_to(%L, %L, %L)', v_pgA, 'not a upi', 'Owner A')) like 'P0001%', '3 a bad UPI ID');
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_set_send_to(%L, %L, %L)', v_pgA, 'a@okaxis', ' ')) like 'P0001%', '3 no name');
  j := public.ow_set_send_to(v_pgA, ' Owner.A@OKAXIS ', 'Owner  A');
  perform pg_temp.ok(j = '{"send_to_upi": "owner.a@okaxis", "send_to_name": "Owner A"}'::jsonb, '3 cleaned and saved: ' || j::text);
  perform public.ow_set_send_to(v_pgA, 'owner.a@okaxis', 'Owner A');
  perform pg_temp.ok(public.ow_online_status(v_pgA) ->> 'send_to_upi' = 'owner.a@okaxis', '3 the owner sees it');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select count(*) from public.notifications where user_id = v_sa and dedupe_key like 'online:send-to:' || v_pgA || '%') = 1, '3 the admin is told, but not when nothing changed');

  -- ─── 4. From the payment to "it is in my bank" ───
  perform pg_temp.as_service();
  perform public.online_captured(tx1, 500000, v_tag || '1', 'BANK1', 'UPI');
  tx2 := (public.online_open_rent(t2, v_mon, 300000, v_dig)) ->> 'txn_id';
  perform public.online_captured(tx2, 300000, v_tag || '2', 'BANK2', 'UPI');
  tx3 := (public.online_open_rent(t3, v_mon, 400000, v_dig)) ->> 'txn_id';
  perform public.online_captured(tx3, 400000, v_tag || '3', 'BANK3', 'UPI');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok((select count(*) = 3 from public.ow_online_payments(v_pgA) p where p.money = 'with_cashfree' and not p.sent_open and p.payout_id is null), '4 all three are with Cashfree');
  perform pg_temp.as_user(v_sa);
  select * into r from public.sa_online_payables() where hostel_id = v_pgA;
  perform pg_temp.ok(r.payments = 3 and r.amount_paise = 1200000 and r.in_bank_paise = 0 and r.owner_id = v_ownA and r.send_to_upi = 'owner.a@okaxis' and r.send_to_name = 'Owner A'
    and jsonb_array_length(r.items) = 3 and r.items -> 0 ->> 'tenant' is not null and r.items -> 0 ->> 'month' = v_mon, '4 the full rent is owed: ' || row_to_json(r)::text);

  -- Settlements: not before half a day, a few at a time, three times a day, for ten days.
  perform pg_temp.as_service();
  perform pg_temp.ok(not exists (select 1 from public.online_claim_unsettled(20) c where c ->> 'txn_id' = tx1), '4 too early to ask');
  perform pg_temp.as_postgres();
  update public.online_payments set settle_checked_at = now() where settled_on is null and txn_id not in (tx1, tx2, tx3);
  update public.online_payments set captured_at = now() - interval '1 day' where txn_id in (tx1, tx2, tx3, txo);
  perform pg_temp.as_service();
  select count(*) into v_n from public.online_claim_unsettled(2);
  perform pg_temp.ok(v_n = 2, '4 no more than asked for');
  select count(*) into v_n from public.online_claim_unsettled(20);
  perform pg_temp.ok(v_n = 1, '4 then the last one, and not the one that goes to the owner');
  perform pg_temp.ok((select count(*) from public.online_claim_unsettled(20)) = 0, '4 not again right away');
  perform pg_temp.as_postgres();
  update public.online_payments set settle_checked_at = now() - interval '9 hours', captured_at = now() - case when txn_id = tx1 then interval '1 day' else interval '11 days' end where txn_id in (tx1, tx2);
  perform pg_temp.as_service();
  perform pg_temp.ok((select count(*) = 1 and min(c ->> 'txn_id') = tx1 from public.online_claim_unsettled(20) c), '4 again later, and never after ten days');
  perform pg_temp.ok(public.online_settled(v_tag || '1', 488200, 11800, ' utr-in-1 ', app.today()) and not public.online_settled(v_tag || '1', 1, 1, 'utr-in-2', app.today()), '4 settled once');
  perform pg_temp.ok(not public.online_settled(v_tag || '2', 1, null, 'x', null) and not public.online_settled(v_tag || '9', 400000, 0, 'x', app.today()) and not public.online_settled('nobody', 1, 0, 'x', app.today()),
    '4 not without a date, not for Easy Split, not for an unknown payment');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok((select money from public.ow_online_payments(v_pgA) p where p.txn_id = tx1) = 'in_transit', '4 it left Cashfree');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select in_bank_paise from public.sa_online_payables() where hostel_id = v_pgA) = 500000, '4 the owner gets the full rent, not what Cashfree left of it');
  select * into r from public.sa_online_payments('all', 50, 0, tx1);
  perform pg_temp.ok(r.settled_paise = 488200 and r.fee_paise = 11800 and r.settlement_ref = 'UTR-IN-1' and r.settled_on = app.today() and r.payout_id is null, '4 the admin sees the charge');
  j := public.sa_online_overview();
  perform pg_temp.ok((j ->> 'to_send_paise')::bigint - (o0 ->> 'to_send_paise')::bigint = 1200000 and (j ->> 'in_bank_paise')::bigint - (o0 ->> 'in_bank_paise')::bigint = 500000
    and (j ->> 'to_send_owners')::int - (o0 ->> 'to_send_owners')::int = 1, '4 overview: ' || j::text);

  -- Refunds and disputes are not sent on.
  perform pg_temp.as_service();
  perform public.online_disputed(v_tag || '2', 'Chargeback');
  perform public.online_refund_begin(v_sa, tx3, 'Wrong month');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select payments = 1 and amount_paise = 500000 from public.sa_online_payables() where hostel_id = v_pgA), '4 held back while disputed or on its way back');
  perform pg_temp.as_user(v_ownA);
  perform pg_temp.ok((select sum(amount_paise) filter (where money in ('with_cashfree', 'in_transit')) = 500000 and count(*) filter (where money = 'held') = 2 from public.ow_online_payments(v_pgA)), '4 the owner sees the same amount waiting');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L, %L], %L, 800000)', tx1, tx2, 'UTRTEST0001')) like '22023%', '4 a disputed payment in the list');
  perform public.sa_online_close(tx2, 'We won the dispute');
  perform pg_temp.as_service();
  perform public.online_refund_result(tx3, 'done', 100000, '778');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select payments = 3 and amount_paise = 1100000 from public.sa_online_payables() where hostel_id = v_pgA), '4 what is left after part of a refund is still the owner''s');
  perform pg_temp.as_service();
  perform public.online_refund_result(tx3, 'done', 400000, '779');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select payments = 2 and amount_paise = 800000 from public.sa_online_payables() where hostel_id = v_pgA), '4 a refunded rent is not listed');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L], %L, 400000)', tx3, 'UTRTEST0001')) like '22023%', '4 and cannot be sent');

  -- The transfer.
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L], %L, 488200)', tx1, 'UTRTEST0001')) like '22023%5,000%', '4 less than the rent');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L], %L, 500000)', tx1, 'x')) like '22023%', '4 a bad bank reference');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L], %L, 500000, %L)', tx1, 'UTRTEST0001', app.today() + 1)) like '22023%', '4 a date in the future');
  perform pg_temp.ok(pg_temp.refused('select public.sa_record_online_payout(array[]::text[], ''UTRTEST0001'', 0)') like '22023%' and pg_temp.refused('select public.sa_record_online_payout(null, ''UTRTEST0001'', 0)') like '22023%', '4 nothing chosen');
  v_pay := public.sa_record_online_payout(array[tx1, tx1], ' ' || lower(v_tag) || 'a ', 500000, app.today() - 1);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L], %L, 500000)', tx1, 'UTRTEST0002')) like '22023%', '4 not sent twice');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L], %L, 300000)', tx2, v_tag || 'A')) like '22023%already recorded%', '4 one bank reference counts once');
  perform public.sa_undo_online_payout(v_pay);
  perform pg_temp.ok((select payments from public.sa_online_payables() where hostel_id = v_pgA) = 2, '4 undone: listed again');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_undo_online_payout(%L)', v_pay)) like '22023%', '4 undone once');
  v_pay := public.sa_record_online_payout(array[tx1], v_tag || 'A', 500000, app.today());
  select * into r from public.sa_online_payouts(500) where id = v_pay;
  perform pg_temp.ok(r.amount_paise = 500000 and r.bank_ref = upper(v_tag || 'A') and r.payments = 1 and r.paid_on = app.today() and r.received_at is null and r.hostel_name = v_tag || ' A PG', '4 the history');
  perform pg_temp.ok((select p.payout_id = v_pay and p.payout_ref = upper(v_tag || 'A') and p.payout_on = app.today() from public.sa_online_payments('all', 50, 0, tx1) p), '4 the payment knows its transfer');
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_online_payout_received(%L)', v_pay)) like '22023%', '4 another owner cannot confirm');
  perform pg_temp.as_user(t1);
  perform pg_temp.ok(pg_temp.refused(format('select public.ow_online_payout_received(%L)', v_pay)) like '42501%', '4 nor a tenant');
  perform pg_temp.as_user(v_ownA);
  select * into r from public.ow_online_payments(v_pgA) p where p.txn_id = tx1;
  perform pg_temp.ok(r.money = 'sent' and r.sent_open and r.payout_id = v_pay and r.bank_ref = upper(v_tag || 'A') and r.sent_on = app.today() and r.sent_paise = 500000, '4 the owner sees the transfer');
  perform public.ow_online_payout_received(v_pay);
  perform public.ow_online_payout_received(v_pay);
  perform pg_temp.ok((select money = 'received' and not sent_open from public.ow_online_payments(v_pgA) p where p.txn_id = tx1), '4 it arrived');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_undo_online_payout(%L)', v_pay)) like '22023%', '4 a confirmed transfer stays');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select count(*) from public.notifications where user_id = v_ownA and title = 'Rent sent to you') = 2
    and (select count(*) from public.notifications where user_id = v_ownA and title = 'A transfer was corrected') = 1, '4 the owner is told of each step');
  perform pg_temp.ok((select count(*) filter (where action = 'online.payout.recorded') = 2 and count(*) filter (where action = 'online.payout.undone') = 1
    and count(*) filter (where action = 'online.payout.received') = 1 from public.audit_log where hostel_id = v_pgA), '4 and everything is logged');
  -- A refund after the transfer: the record says that the owner has the money.
  perform pg_temp.as_service();
  perform public.online_refund_begin(v_sa, tx1, 'Paid by mistake');
  perform public.online_refund_result(tx1, 'failed', null, null, 'Low balance');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select (meta ->> 'already_sent_to_owner')::boolean from public.audit_log where action = 'online.refund.requested' and target_id = tx1), '4 the refund says so');

  -- What changed in the meantime is named, and one transfer is for one property.
  update public.online_payments set hostel_id = v_pgB where txn_id = tx2;
  insert into public.online_payments (purpose, hostel_id, student_id, user_id, owner_id, period_month, amount_paise, merchant_digest, route, state, cf_payment_id, captured_at, posted_at)
  values ('rent', v_pgA, s1, t1, v_ownA, '2020-01', 100000, v_dig, 'platform', 'captured', v_tag || '5', now(), now()) returning txn_id into tx4;
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L, %L], %L, 400000)', tx2, tx4, v_tag || 'C')) = '22023 Make a separate transfer for each property.', '4 two properties');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L, %L], %L, 600000)', tx1, tx4, v_tag || 'C')) like '22023%already sent%', '4 names: already sent');
  perform pg_temp.as_service();
  perform public.online_disputed(v_tag || '5', 'Chargeback');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L], %L, 100000)', tx4, v_tag || 'C')) like '22023%disputed%', '4 names: disputed');
  perform public.sa_online_close(tx4, 'We won the dispute');
  v_pay2 := public.sa_record_online_payout(array[tx4], v_tag || 'C', 100000);

  -- After a dispute or a refund a transfer cannot be undone: less would be left to send than was sent.
  perform pg_temp.as_service();
  perform public.online_disputed(v_tag || '5', 'Chargeback');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_undo_online_payout(%L)', v_pay2)) like '22023%refunded or disputed%', '4 no undo while disputed');
  perform public.sa_online_close(tx4, 'We won the dispute');
  perform public.sa_undo_online_payout(v_pay2);
  v_pay2 := public.sa_record_online_payout(array[tx4], v_tag || 'C', 100000);
  perform pg_temp.as_service();
  perform public.online_refund_begin(v_sa, tx4, 'Paid by mistake');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_undo_online_payout(%L)', v_pay2)) like '22023%refunded or disputed%', '4 no undo while a refund is open');
  perform pg_temp.as_service();
  perform public.online_refund_result(tx4, 'done', 40000, '780');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_undo_online_payout(%L)', v_pay2)) like '22023%refunded or disputed%', '4 no undo after a refund');
  perform pg_temp.ok(exists (select 1 from public.sa_online_payouts(500) where id = v_pay2 and payments = 1), '4 the entry stays');
  perform pg_temp.as_postgres();
  update public.online_payments set payout_id = null where txn_id = tx4;
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L], %L, 100000)', tx4, v_tag || 'D')) like '22023 Part of this rent was refunded%600%', '4 names: partly refunded');
  perform pg_temp.as_service();
  perform public.online_refund_result(tx4, 'done', 100000, '781');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L], %L, 100000)', tx4, v_tag || 'D')) like '22023%was refunded%', '4 names: refunded');
  perform pg_temp.as_postgres();
  update public.online_payments set hostel_id = v_pgA where txn_id = tx2;

  -- ─── 5. The Super Admin's home agrees with the lists it opens ───
  perform set_config('app.self_signup_profile', v_ownC::text, true);
  insert into public.users (id, role, full_name, email, status, must_change_password, signup_source)
  values (v_ownC, 'owner', v_tag || ' Owner C', v_tag || '-c@example.com', 'active', false, 'self_email');
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id) values (t3, 'student', 'account.deletion.requested', 'user', t3::text), (t3, 'student', 'account.deletion.requested', 'user', t3::text);
  insert into public.security_alerts (severity, kind, summary) values ('low', 'test', v_tag);
  perform pg_temp.as_user(v_sa);
  j := public.sa_home();
  perform pg_temp.ok((select count(*) from jsonb_object_keys(j)) = 15 and not exists (select 1 from jsonb_each(j) e where e.value = 'null'::jsonb), '5 every figure is there: ' || j::text);
  perform pg_temp.ok((j ->> 'payments_attention')::int = (public.sa_online_overview() ->> 'attention')::int and (j ->> 'to_send_paise')::bigint = (public.sa_online_overview() ->> 'to_send_paise')::bigint
    and (j ->> 'to_send_owners')::int = (public.sa_online_overview() ->> 'to_send_owners')::int, '5 money: ' || j::text);
  perform pg_temp.ok((j ->> 'signups_waiting')::int = (select coalesce(max(total_count), 0) from public.sa_signups(p_plan_status => 'no_pg'))
    and (j ->> 'signups_waiting')::int = (j0 ->> 'signups_waiting')::int + 1, '5 sign-ups: ' || j::text);
  perform pg_temp.ok((j ->> 'demo_requests_open')::int = (select count(*) from public.sa_demo_requests('requested', 200)), '5 demos');
  perform pg_temp.ok((j ->> 'deletions_waiting')::int = (select count(distinct user_id) from public.sa_deleted_accounts('self_request', null, null, 200) where can_purge)
    and (j ->> 'deletions_waiting')::int = (j0 ->> 'deletions_waiting')::int + 1, '5 deletions, a person counted once: ' || j::text);
  perform pg_temp.ok((j ->> 'plans_ending')::int = (j0 ->> 'plans_ending')::int + 1 and (j ->> 'plans_ended')::int = (j0 ->> 'plans_ended')::int + 1, '5 plans: ' || j::text);
  -- The app's own lists: Money, Plans and the staff of a property.
  perform pg_temp.ok((j ->> 'plans_ending')::int = (select count(*) from public.sa_workspace_subscriptions where hostel_status <> 'suspended' and days_left between 0 and 14)
    and (j ->> 'plans_ended')::int = (select count(*) from public.sa_workspace_subscriptions where hostel_status <> 'suspended' and (days_left is null or days_left < 0)), '5 the plan lists: ' || j::text);
  perform count(*) from (select full_name, role, phone from public.users where hostel_id = v_pgA and role in ('manager', 'warden') and status = 'active' and deleted_at is null) q;
  select * into r from public.rpc_sa_dashboard();
  perform pg_temp.ok((j ->> 'properties_total')::int = r.total_hostels and (j ->> 'owners')::int = r.total_owners and (j ->> 'tenants')::int = r.total_students
    and (j ->> 'properties_active')::int = (j0 ->> 'properties_active')::int + (select count(*) from public.hostels where id in (v_pgA, v_pgB) and status = 'active'), '5 totals: ' || j::text);
  perform pg_temp.ok((j ->> 'plan_income_month')::numeric = (j0 ->> 'plan_income_month')::numeric + 700, '5 plan income in rupees');
  perform pg_temp.ok((j ->> 'security_alerts_open')::int = (j0 ->> 'security_alerts_open')::int + 1, '5 alerts');
  perform pg_temp.as_postgres();
  update public.hostels set status = 'suspended' where id in (v_pgA, v_pgB);
  perform pg_temp.as_user(v_sa);
  j := public.sa_home();
  perform pg_temp.ok((j ->> 'plans_ending')::int = (j0 ->> 'plans_ending')::int and (j ->> 'plans_ended')::int = (j0 ->> 'plans_ended')::int, '5 a suspended property is not listed');
  perform pg_temp.as_postgres();
  update public.hostels set status = 'active' where id in (v_pgA, v_pgB);

  -- ─── 6. New owner, and people who leave ───
  perform pg_temp.as_user(v_sa);
  perform public.sa_set_online_route(v_pgA, 'off');
  perform pg_temp.as_postgres();
  update public.hostels set owner_user_id = v_ownB where id = v_pgA;
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select x.route = 'platform' and x.setting = 'general' and x.needs_review from public.sa_online_routes() x where x.hostel_id = v_pgA), '6 the old owner''s setting does not count');
  select * into r from public.sa_online_payables() where hostel_id = v_pgA;
  perform pg_temp.ok(r.owner_id = v_ownA and r.amount_paise = 300000 and r.send_to_upi is null, '6 rent paid before is owed to the old owner, whose UPI ID is asked again');
  perform pg_temp.as_user(v_ownB);
  perform pg_temp.ok(public.ow_online_status(v_pgA) = '{"route": "platform", "send_to_upi": null, "send_to_name": null}'::jsonb, '6 the new owner does not see the old UPI ID');
  perform pg_temp.ok((select count(*) from public.ow_online_payments(v_pgA)) = 0, '6 nor the old rent');
  perform public.ow_set_send_to(v_pgA, 'owner.b@okaxis', 'Owner B');
  perform pg_temp.as_service();
  tx4 := (public.online_open_rent(t2, v_next, 300000, v_dig)) ->> 'txn_id';
  perform public.online_captured(tx4, 300000, v_tag || '4', 'BANK4', 'UPI');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select count(*) = 2 and count(*) filter (where owner_id = v_ownB and send_to_upi = 'owner.b@okaxis') = 1 and count(*) filter (where owner_id = v_ownA and send_to_upi is null) = 1
    from public.sa_online_payables() where hostel_id = v_pgA), '6 one card for each owner');
  perform pg_temp.ok(pg_temp.refused(format('select public.sa_record_online_payout(array[%L, %L], %L, 600000)', tx2, tx4, v_tag || 'B')) like '22023%separate transfer%', '6 one transfer goes to one owner');
  v_pay2 := public.sa_record_online_payout(array[tx4], v_tag || 'B', 300000);
  perform pg_temp.as_postgres();
  delete from public.students where id = s1;
  delete from auth.users where id = t1;
  update public.hostels set owner_user_id = v_ownA where id = v_pgA;
  delete from public.hostels where id = v_pgB;
  delete from auth.users where id = v_ownB;
  perform pg_temp.ok((select amount_paise = 300000 and owner_id is null and hostel_id = v_pgA from public.online_payouts where id = v_pay2)
    and (select amount_paise = 300000 and payout_id = v_pay2 and owner_id is null from public.online_payments where txn_id = tx4)
    and (select amount_paise = 500000 and payout_id = v_pay and user_id is null from public.online_payments where txn_id = tx1), '6 the money records outlive the people');
  perform pg_temp.ok(not exists (select 1 from public.online_send_to where owner_id = v_ownB), '6 the UPI ID does not');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok((select owner_name is null and payments = 1 from public.sa_online_payouts(500) where id = v_pay2), '6 the history still lists it');
  perform pg_temp.as_postgres();
  perform pg_temp.ok(pg_get_functiondef('public.sa_purge_account(uuid, text)'::regprocedure) like '%delete from public.online_send_to where owner_id = p_user;%', '6 an account deleted for good loses its UPI ID');

  -- ─── 7. Nobody disappears while their rent is still here ───
  -- By the Super Admin: owner A has no property and no tenants any more, only rent that was not sent.
  update public.hostels set owner_user_id = (select id from kept_people where what = 'owner') where id = v_pgA;
  perform pg_temp.as_user(v_sa);
  v_txt := format('select public.sa_purge_account(%L, %L)', v_ownA, 'Asked for it');
  perform pg_temp.ok(pg_temp.refused(v_txt) = 'P0001 Rent for this owner is still to be sent. Send it first, then delete the account.', '7 not while rent is to be sent');
  perform pg_temp.as_service();
  perform public.online_disputed(v_tag || '2', 'Chargeback');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(v_txt) like 'P0001 Rent for this owner is held%', '7 not while a dispute holds it');
  perform public.sa_online_close(tx2, 'We won the dispute');
  perform pg_temp.as_service();
  perform public.online_refund_begin(v_sa, tx2, 'Paid by mistake');
  perform pg_temp.as_user(v_sa);
  perform pg_temp.ok(pg_temp.refused(v_txt) like 'P0001 Rent for this owner is held%', '7 not while a refund holds it');
  perform pg_temp.as_service();
  perform public.online_refund_result(tx2, 'failed', null, null, 'Low balance');
  -- By themself, and by anything that deletes the login.
  perform pg_temp.as_postgres();
  update public.online_payments set owner_id = v_ownC where txn_id = tx2;
  perform pg_temp.as_user(v_ownC);
  perform pg_temp.ok(pg_temp.refused('select public.me_delete_account()') like 'P0001 Some of your rent has not been sent%', '7 not by themself');
  perform pg_temp.as_postgres();
  perform pg_temp.ok(pg_temp.refused(format('delete from auth.users where id = %L', v_ownC)) like '23503%', '7 not by deleting the login');
  -- By the nightly clean-up: it keeps that login, says so, and still erases everybody else.
  update public.online_payments set owner_id = t3 where txn_id = tx2;
  update public.students set status = 'vacated' where id in (s2, s3);
  update public.students set erasure_requested_at = now() - interval '32 days', erasure_due_at = now() - case when id = s3 then interval '2 days' else interval '1 day' end where id in (s2, s3);
  perform app.apply_retention();
  perform pg_temp.ok((select count(*) = 2 from public.students where id in (s2, s3) and erased_at is not null), '7 the clean-up erases both');
  perform pg_temp.ok(exists (select 1 from public.users where id = t3) and not exists (select 1 from auth.users where id = t2), '7 it keeps only the login that is owed rent');
  perform pg_temp.ok(exists (select 1 from public.security_alerts where kind = 'privacy.erasure.account_retained' and details ->> 'user_id' = t3::text), '7 and says so');
  perform pg_temp.ok((select owner_id = t3 from public.online_payments where txn_id = tx2), '7 the payment still knows its owner');
  -- Once the rent is sent, the accounts can go.
  update public.online_payments set owner_id = v_ownA where txn_id = tx2;
  perform pg_temp.as_user(v_sa);
  perform public.sa_record_online_payout(array[tx2], v_tag || 'E', 300000);
  perform public.sa_purge_account(v_ownA, 'Asked for it');
  perform pg_temp.as_user(v_ownC);
  perform pg_temp.ok((public.me_delete_account() ->> 'deleted')::boolean, '7 nothing is owed: deleted by themself');
  perform pg_temp.as_postgres();
  perform pg_temp.ok((select full_name = 'Deleted user' from public.users where id = v_ownA) and not exists (select 1 from public.users where id = v_ownC), '7 sent: deleted for good');
  perform app.online_tick();
end $test$;

select 'ALL COLLECT TESTS PASSED' as result;

rollback;
