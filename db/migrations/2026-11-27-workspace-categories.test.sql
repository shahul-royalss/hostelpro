begin;
do $test$
declare
  cat text; uid uuid; wid uuid; admin_uid uuid; tenant_uid uuid;
  tag text := 'WorkspaceTest' || substr(gen_random_uuid()::text,1,8);
  addr text; result jsonb; n int;
begin
  admin_uid := gen_random_uuid(); addr := admin_uid::text || '@example.invalid';
  perform set_config('request.jwt.claims','{"role":"service_role"}',true);
  insert into auth.users(id,email) values(admin_uid,addr);
  insert into public.users(id,role,full_name,email,status,must_change_password)
    values(admin_uid,'super_admin',tag,addr,'active',false);
  foreach cat in array array['pg_hostel','apartments','shops','other'] loop
    uid := gen_random_uuid();
    addr := uid::text || '@example.invalid';
    perform set_config('request.jwt.claims','{"role":"service_role"}',true);
    insert into auth.users(id,email) values(uid,addr);
    perform public.svc_create_self_signup_profile(uid,'owner',tag,null,addr,'self_google',null,null);
    perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',uid,'aal','aal2',
      'app_metadata',jsonb_build_object('workspace_category',cat))::text,true);
    result := public.ow_create_first_hostel(tag || cat, case cat when 'pg_hostel' then 'pg' when 'apartments' then 'flats' else cat end,
      case cat when 'pg_hostel' then 'coed' else '' end,'1 Example Road','Test area','Test city','560001',1,1,1);
    wid := (result->>'hostel_id')::uuid;
    if not exists (select 1 from public.hostels where id=wid and workspace_category=cat) then raise exception 'category persistence failed %',cat; end if;
    perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',admin_uid,'aal','aal2')::text,true);
    execute 'set local role authenticated';
    select count(*) into n from public.sa_workspace_subscriptions where hostel_id=wid and workspace_category=cat;
    if n<>1 then raise exception 'admin listing failed %',cat; end if;
    perform public.sa_renew_subscription(wid,current_date+60,0,'Workspace verification');
    execute 'reset role';
  end loop;
  tenant_uid := gen_random_uuid(); addr:=tenant_uid::text || '@example.invalid';
  perform set_config('request.jwt.claims','{"role":"service_role"}',true);
  insert into auth.users(id,email) values(tenant_uid,addr);
  perform public.svc_create_self_signup_profile(tenant_uid,'student',tag,null,addr,'self_google',null,null);
  foreach cat in array array['pg_hostel','apartments','shops','other'] loop
    perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',tenant_uid,'aal','aal2',
      'app_metadata',jsonb_build_object('workspace_category',cat))::text,true);
    select count(*) into n from public.st_search_hostels(tag);
    if n<>1 or not exists (select 1 from public.st_search_hostels(tag) where name=tag||cat) then raise exception 'discovery failed %',cat; end if;
    if exists (select 1 from public.sa_workspace_subscriptions) then raise exception 'non-admin could list subscriptions'; end if;
  end loop;
end
$test$;
select 'Four owner setups, admin grants, category-filtered discovery, and access separation passed' as result;
rollback;
