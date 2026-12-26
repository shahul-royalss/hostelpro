-- FIRST FILE OF THE REHEARSAL OF 2026-12-27-collect-for-owners.sql: remembers every payment and route as
-- they are before it, together with three made-up ones, so that the test can prove that none was lost or
-- changed. Nothing is kept. Run from the repository root:
--   bash scripts/run-sql-test.sh db/migrations/2026-12-27-collect-for-owners.before.test.sql \
--     db/migrations/2026-12-27-collect-for-owners.sql db/migrations/2026-12-27-collect-for-owners.test.sql

begin;

create temp table kept_people (what text primary key, id uuid not null default gen_random_uuid());
insert into kept_people (what) values ('owner'), ('tenant'), ('pg'), ('student');
do $before$
declare
  v_owner uuid := (select id from kept_people where what = 'owner');  v_tenant uuid := (select id from kept_people where what = 'tenant');
  v_pg    uuid := (select id from kept_people where what = 'pg');     v_st     uuid := (select id from kept_people where what = 'student');
  v_mail  text := 'kept-' || left(v_owner::text, 8);
begin
  insert into auth.users (id, email) values (v_owner, v_mail || '-o@example.com'), (v_tenant, v_mail || '-t@example.com');
  insert into public.users (id, role, full_name, email, status, must_change_password)
  values (v_owner, 'owner', 'Kept Owner', v_mail || '-o@example.com', 'active', false);
  insert into public.hostels (id, name, owner_user_id, total_floors, total_rooms, city, locality, pincode, address, status, rent_due_day)
  values (v_pg, 'Kept PG', v_owner, 1, 1, 'Pune', 'Sector 5', '411001', '5 Test Road', 'active', 1);
  insert into public.subscriptions (hostel_id, owner_user_id, start_date, end_date, amount) values (v_pg, v_owner, app.today(), app.today() + 100, 0);
  insert into public.users (id, role, full_name, email, hostel_id, status, must_change_password)
  values (v_tenant, 'student', 'Kept Tenant', v_mail || '-t@example.com', v_pg, 'active', false);
  insert into public.students (id, hostel_id, user_id, full_name, phone, date_of_joining, monthly_fee)
  values (v_st, v_pg, v_tenant, 'Kept Tenant', '9' || lpad((random() * 999999999)::bigint::text, 9, '0'), app.today() - 60, 5000);
  insert into public.online_routes (hostel_id, owner_id, route) values (v_pg, v_owner, 'own');
  insert into public.online_payments (purpose, hostel_id, student_id, user_id, owner_id, period_month, amount_paise, merchant_digest, route,
      state, cf_payment_id, captured_at, posted_at, refund_state, refunded_paise, refunded_at)
  values ('rent', v_pg, v_st, v_tenant, v_owner, to_char(app.today(), 'YYYY-MM'), 200, repeat('b', 64), 'own', 'captured', 'KEPT_1', now() - interval '2 days', now(), null, 0, null),
         ('rent', v_pg, v_st, v_tenant, v_owner, to_char(app.today(), 'YYYY-MM'), 300, repeat('b', 64), 'own', 'captured', 'KEPT_2', now() - interval '3 days', null, 'done', 300, now());
  insert into public.online_payments (purpose, hostel_id, student_id, user_id, owner_id, period_month, amount_paise, merchant_digest, route)
  values ('rent', v_pg, v_st, v_tenant, v_owner, to_char(app.today(), 'YYYY-MM'), 500000, repeat('b', 64), 'own');
end $before$;

create temp table kept_payments as select p.txn_id as id, to_jsonb(p) as was from public.online_payments p;
create temp table kept_routes   as select r.hostel_id as id, to_jsonb(r) as was from public.online_routes r;

-- Every row is still there with every old column as it was, and no row was added.
create function pg_temp.check_kept()
returns void language plpgsql as $$
begin
  if (select count(*) from kept_payments) < 3
     or (select count(*) from kept_payments) <> (select count(*) from public.online_payments)
     or (select count(*) from kept_routes) <> (select count(*) from public.online_routes)
     or exists (select 1 from kept_payments k left join public.online_payments p on p.txn_id = k.id where p.txn_id is null or not to_jsonb(p) @> k.was)
     or exists (select 1 from kept_routes k left join public.online_routes r on r.hostel_id = k.id where r.hostel_id is null or not to_jsonb(r) @> k.was) then
    raise exception 'FAIL a payment or a route was lost or changed';
  end if;
end $$;

rollback;
