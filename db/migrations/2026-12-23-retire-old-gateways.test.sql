-- Run through scripts/run-sql-test.sh, after both 2026-12-23 migrations. Nothing is kept.
do $test$
declare
  v_tag text := 'rg-' || left(gen_random_uuid()::text, 8);
  v_owner uuid := gen_random_uuid(); v_tenant uuid := gen_random_uuid(); v_pg uuid := gen_random_uuid(); v_st uuid := gen_random_uuid();
  v_bad text; j jsonb; n int;
begin
  -- No function, view, policy, comment or column still names an old gateway.
  select string_agg(x, ', ') into v_bad from (
    select n.nspname || '.' || p.proname as x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'app') and p.prosrc ~* '(razorpay|cashfree|karopay|collect_upi|direct_upi|payment_intents|payment_claims|payment_refunds|rent_payments|owner_settlements|subscription_payments|owner_payment_accounts|\mrz_|\mcf_)'
    union all select 'view ' || viewname from pg_views where schemaname = 'public' and definition ~* '(razorpay|cashfree|payment_intents|subscription_payments)'
    union all select 'column ' || table_name || '.' || column_name from information_schema.columns
     where table_schema = 'public' and column_name ~* '(razorpay|cashfree|gateway)'
    union all select 'comment ' || d.description from pg_description d join pg_class c on c.oid = d.objoid join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and d.description ~* '(razorpay|cashfree|karopay)'
    union all select 'cron ' || jobname from cron.job where command ~* 'cashfree') z;
  if v_bad is not null then raise exception 'FAIL still named: %', left(v_bad, 600); end if;

  -- The functions that were changed still run.
  insert into auth.users (id, email) values (v_owner, v_tag || '-o@example.com'), (v_tenant, v_tag || '-t@example.com');
  insert into public.users (id, role, full_name, email, status, must_change_password) values
    (v_owner, 'owner', v_tag || ' Owner', v_tag || '-o@example.com', 'active', false);
  insert into public.hostels (id, name, owner_user_id, total_floors, total_rooms, city, locality, pincode, address, status, rent_due_day)
  values (v_pg, v_tag || ' PG', v_owner, 1, 1, 'Pune', 'Sector 5', '411001', '5 Test Road', 'active', 1);
  insert into public.subscriptions (hostel_id, owner_user_id, start_date, end_date, amount) values (v_pg, v_owner, app.today(), app.today() + 100, 0);
  insert into public.users (id, role, full_name, email, hostel_id, status, must_change_password) values
    (v_tenant, 'student', 'Tara Tenant', v_tag || '-t@example.com', v_pg, 'active', false);
  insert into public.students (id, hostel_id, user_id, full_name, phone, date_of_joining, monthly_fee) values
    (v_st, v_pg, v_tenant, 'Tara Tenant', '9' || lpad((random() * 999999999)::bigint::text, 9, '0'), app.today() - 40, 5000);

  perform set_config('request.jwt.claims', json_build_object('sub', v_owner, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  set local role authenticated;
  j := public.ow_plan_status(v_pg);
  if j ->> 'state' <> 'active' or j -> 'last_payment' <> 'null'::jsonb then raise exception 'FAIL plan status %', j; end if;

  reset role;
  perform set_config('request.jwt.claims', '', true);
  insert into public.payu_payments (purpose, hostel_id, user_id, owner_id, plan_id, amount_paise, merchant_digest, route)
  values ('plan', v_pg, v_owner, v_owner, 'monthly', 109900, repeat('a', 64), 'own');
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  perform public.payu_captured((select txn_id from public.payu_payments where hostel_id = v_pg), 109900, '5512345678', null, 'UPI');
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  set local role authenticated;
  j := public.ow_plan_status(v_pg);
  if j #>> '{last_payment,plan_id}' <> 'monthly' or j #>> '{last_payment,period_end}' is null then raise exception 'FAIL last plan payment %', j; end if;

  perform set_config('request.jwt.claims', json_build_object('sub', v_tenant, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  select count(*) into n from public.st_timeline();
  if n < 1 then raise exception 'FAIL the timeline is empty'; end if;

  -- Deleting an account and erasing a tenant both used to touch payment_intents.
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  update public.students set status = 'vacated', vacated_at = now() where id = v_st;
  if app.erase_student(v_st) is not true then raise exception 'FAIL erasure refused'; end if;
  perform set_config('request.jwt.claims', '', true);
  if (select full_name from public.students where id = v_st) = 'Tara Tenant' then raise exception 'FAIL not erased'; end if;
  if pg_get_functiondef('public.me_delete_account()'::regprocedure) not like '%v_uid%' then raise exception 'FAIL me_delete_account is damaged'; end if;
end $test$;
select 'ALL RETIRE TESTS PASSED' as result;
