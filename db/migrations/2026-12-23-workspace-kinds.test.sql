-- Run after 2026-12-23-workspace-kinds.sql with scripts/run-sql-test.sh: everything is rolled back.
do $test$
declare
  kinds jsonb := '{"pg_hostel":["pg","hostel","co_living","flats"],
                   "apartments":["flats","houses","rooms"],
                   "shops":["shops","offices","stalls"],
                   "other":["society","classes","club","other"]}';
  all_kinds text[] := array['pg','hostel','co_living','flats','houses','rooms','shops','offices','stalls',
                            'society','classes','club','other'];
  tag text := 'KindTest' || substr(gen_random_uuid()::text, 1, 8);
  cat text; kind text; uid uuid; addr text; res jsonb; ok boolean; said text; n int;
  homes jsonb := '{}';
begin
  -- Every kind is taken for its own type and refused for the others.
  for cat in select jsonb_object_keys(kinds) loop
    foreach kind in array all_kinds loop
      uid := gen_random_uuid(); addr := uid::text || '@example.invalid';
      perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
      insert into auth.users (id, email) values (uid, addr);
      perform public.svc_create_self_signup_profile(uid, 'owner', tag, null, addr, 'self_google', null, null);
      perform set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', uid,
        'aal', 'aal2', 'app_metadata', jsonb_build_object('workspace_category', cat))::text, true);
      begin
        res := public.ow_create_first_hostel(tag || cat || kind, kind,
          case cat when 'pg_hostel' then 'coed' else '' end, '1 Example Road', 'Test area', 'Test city',
          '560001', 1, 2, 1);
        ok := true;
        homes := homes || jsonb_build_object(cat, res->>'hostel_id');
      exception when others then ok := false; said := sqlerrm;
      end;
      if ok <> ((kinds->cat) ? kind) then
        raise exception '% / %: created=%, expected %. %', cat, kind, ok, (kinds->cat) ? kind, coalesce(said, '');
      end if;
      if not ok and said <> 'Choose what it is.' then raise exception '% / % said: %', cat, kind, said; end if;
      if ok and not exists (select 1 from public.hostels h where h.id = (res->>'hostel_id')::uuid
                               and h.property_type = kind and h.workspace_category = cat
                               and (h.gender_policy is null) = (cat <> 'pg_hostel')) then
        raise exception '% / % was not saved as asked', cat, kind;
      end if;
    end loop;
  end loop;

  -- A photo is needed for a home and not for a shop or a group; the opening list holds one type.
  for cat in select jsonb_object_keys(kinds) loop
    uid := gen_random_uuid(); addr := uid::text || '@example.invalid';
    perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
    insert into auth.users (id, email) values (uid, addr);
    perform public.svc_create_self_signup_profile(uid, 'student', tag,
      '9' || lpad((random() * 999999999)::bigint::text, 9, '0'), addr, 'self_google', null, null);
    perform set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', uid,
      'aal', 'aal2', 'app_metadata', jsonb_build_object('workspace_category', cat))::text, true);

    select count(*) into n from public.st_browse_hostels() b join public.hostels h on h.id = b.hostel_id
     where h.workspace_category <> cat;
    if n <> 0 then raise exception '%: the opening list held % places of another type', cat, n; end if;
    if not exists (select 1 from public.st_browse_hostels()) then raise exception '%: nothing to browse', cat; end if;

    begin
      perform public.st_request_join((homes->>cat)::uuid, 'Business: Tea and snacks');
      ok := true;
    exception when others then ok := false; said := sqlerrm;
    end;
    if ok <> (cat in ('shops', 'other')) then raise exception '%: request without a photo gave %', cat, ok; end if;
    if not ok and said <> 'Add a profile photo before sending a request.' then
      raise exception '%: request without a photo said: %', cat, said;
    end if;
    -- Never across types.
    begin
      perform public.st_request_join((homes->>(case cat when 'shops' then 'other' else 'shops' end))::uuid, null);
      raise exception 'crossed';
    exception when others then
      if sqlerrm = 'crossed' then raise exception '%: could ask an owner of another type', cat; end if;
    end;
  end loop;
end
$test$;
select 'workspace kinds: 52 combinations, photo rule and opening list passed' as result;
