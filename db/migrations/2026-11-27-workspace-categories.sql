begin;
alter table public.hostels add column workspace_category text not null default 'pg_hostel'
  check (workspace_category in ('pg_hostel','apartments','shops','other'));
alter table public.hostels drop constraint hostels_property_type_check,
  add constraint hostels_property_type_check check (property_type in ('pg','hostel','co_living','flats','shops','other'));
create function app.signup_workspace_category() returns text language sql stable
set search_path = '' as $$
  select coalesce(auth.jwt()->'app_metadata'->>'workspace_category', 'pg_hostel')
$$;

CREATE OR REPLACE FUNCTION public.ow_create_first_hostel(p_name text, p_property_type text, p_gender_policy text, p_address text, p_locality text, p_city text, p_pincode text, p_floors integer, p_rooms integer, p_beds_per_room integer, p_latitude numeric DEFAULT NULL::numeric, p_longitude numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid      uuid := auth.uid();
  v_category text := app.signup_workspace_category();
  v_source   text;
  v_name     text := app.clean_line(p_name);
  v_address  text := app.clean_line(p_address);
  v_locality text := app.clean_line(p_locality);
  v_city     text := app.clean_line(p_city);
  v_pincode  text := btrim(coalesce(p_pincode, ''));
  v_type     text := lower(btrim(coalesce(p_property_type, '')));
  v_gender   text := lower(btrim(coalesce(p_gender_policy, '')));
  v_hostel   uuid;
  v_today    date := app.today();
  v_end      date := app.today() + 30;
begin
  if v_uid is null or not coalesce(app.user_role() = 'owner' and app.mfa_satisfied(), false) then
    raise exception 'Only an owner account can add a PG here.' using errcode = '42501';
  end if;
  select u.signup_source into v_source from public.users u where u.id = v_uid;
  if v_source is null or v_source = 'admin' then
    raise exception 'Your PG is added by the platform administrator for this account.' using errcode = 'P0001';
  end if;
  if app.email_verification_owed(v_uid) then
    raise exception 'Verify your email address before adding a PG.' using errcode = 'P0001';
  end if;

  perform app.spend('first_hostel', 5, 86400, 'Too many attempts. Try again tomorrow.');

  if v_name is null or char_length(v_name) < 2 or char_length(v_name) > 120 then
    raise exception 'Enter the PG name (2 to 120 characters).' using errcode = 'P0001', hint = 'name';
  end if;
  if (v_category = 'pg_hostel' and v_type not in ('pg','hostel','co_living','flats'))
     or (v_category = 'apartments' and v_type <> 'flats')
     or (v_category in ('shops','other') and v_type <> v_category) then
    raise exception 'Choose a property type for your workspace.' using errcode = 'P0001', hint = 'property_type';
  end if;
  if v_category <> 'pg_hostel' then
    v_gender := null;
  elsif v_gender not in ('boys', 'girls', 'coed') then
    raise exception 'Choose Boys, Girls or Co-ed.' using errcode = 'P0001', hint = 'gender_policy';
  end if;
  if v_address is null or char_length(v_address) < 5 or char_length(v_address) > 500 then
    raise exception 'Enter the full address (5 to 500 characters).' using errcode = 'P0001', hint = 'address';
  end if;
  if v_locality is null or char_length(v_locality) < 2 or char_length(v_locality) > 120 then
    raise exception 'Enter the locality (2 to 120 characters).' using errcode = 'P0001', hint = 'locality';
  end if;
  if v_city is null or char_length(v_city) < 2 or char_length(v_city) > 80 then
    raise exception 'Enter the city (2 to 80 characters).' using errcode = 'P0001', hint = 'city';
  end if;
  if v_pincode !~ '^[1-9][0-9]{5}$' then
    raise exception 'Enter a valid 6-digit pincode.' using errcode = 'P0001', hint = 'pincode';
  end if;
  if p_floors is null or p_floors < 1 or p_floors > 50 then
    raise exception 'Floors must be between 1 and 50.' using errcode = 'P0001', hint = 'floors';
  end if;
  if p_rooms is null or p_rooms < 1 or p_rooms > 500 then
    raise exception 'Rooms must be between 1 and 500.' using errcode = 'P0001', hint = 'rooms';
  end if;
  if p_beds_per_room is null or p_beds_per_room < 1 or p_beds_per_room > 20 then
    raise exception 'Beds per room must be between 1 and 20.' using errcode = 'P0001', hint = 'beds_per_room';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or (p_latitude is not null and (p_latitude = 'NaN' or p_longitude = 'NaN'
                                     or p_latitude not between 6 and 38 or p_longitude not between 68 and 98)) then
    raise exception 'That map pin is outside India. Try again or skip it.' using errcode = 'P0001', hint = 'location';
  end if;

  -- Double taps and retries: one at a time per owner, and a second one finds the first.
  perform pg_advisory_xact_lock(hashtextextended('first-hostel:' || v_uid::text, 0));
  if exists (select 1 from public.hostels h where h.owner_user_id = v_uid) then
    raise exception 'Your PG is already set up.' using errcode = 'P0001', hint = 'already_exists';
  end if;

  insert into public.hostels (name, owner_user_id, total_floors, total_rooms, beds_per_room_default, address,
                              created_by, locality, city, pincode, property_type, gender_policy,
                              latitude, longitude, listed, workspace_category)
  values (v_name, v_uid, p_floors, p_rooms, p_beds_per_room, v_address, v_uid, v_locality, v_city, v_pincode,
          v_type, v_gender, round(p_latitude, 6), round(p_longitude, 6), true, v_category)
  returning id into v_hostel;

  insert into public.subscriptions (hostel_id, owner_user_id, start_date, end_date, amount, created_by, notes, kind)
  values (v_hostel, v_uid, v_today, v_end, 0, v_uid, 'free trial', 'trial');

  -- Same rooms semantics as sa_create_hostel_with_subscription: p_rooms is the TOTAL, spread over the floors.
  perform public.scaffold_hostel(v_hostel, p_floors, p_rooms, p_beds_per_room);

  perform set_config('app.binding_owner', v_hostel::text, true);
  update public.users set hostel_id = v_hostel where id = v_uid and hostel_id is null;
  perform set_config('app.binding_owner', '', true);

  insert into public.notifications (hostel_id, user_id, type, title, body, link)
  select v_hostel, u.id, 'system', 'New workspace signed up', v_name || ', ' || v_city, '/super-admin/hostels'
    from public.users u
   where u.role = 'super_admin' and u.status = 'active' and u.deleted_at is null;

  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (v_uid, 'owner', 'owner.hostel.self_created', 'hostel', v_hostel::text, v_hostel,
          jsonb_build_object('city', v_city, 'property_type', v_type, 'floors', p_floors, 'rooms', p_rooms,
                             'beds_per_room', p_beds_per_room, 'has_location', p_latitude is not null,
                             'trial_end', v_end, 'surface', 'rpc'));

  return jsonb_build_object('hostel_id', v_hostel, 'name', v_name, 'trial_start', v_today, 'trial_end', v_end);
end
$function$
;
CREATE OR REPLACE FUNCTION public.st_search_hostels(p_query text)
 RETURNS TABLE(hostel_id uuid, name text, property_type text, gender_policy text, locality text, city text, distance_km numeric, logo_path text, rating_avg numeric, rating_count integer, amenities text[])
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_q text := app.clean_line(p_query);
  v_like text;
begin
  if auth.uid() is null or not coalesce(app.user_role() = 'student', false) then
    raise exception 'Only a tenant account can search for PGs.' using errcode = '42501';
  end if;
  if v_q is null or char_length(v_q) < 2 or char_length(v_q) > 60 then
    raise exception 'Type at least 2 letters of the PG name or city.' using errcode = 'P0001';
  end if;
  perform app.spend('hostel_search', 120, 3600, 'Too many searches. Try again in a few minutes.');
  v_like := '%' || replace(replace(replace(v_q, '\', '\\'), '%', '\%'), '_', '\_') || '%';

  return query
    select h.id, h.name, h.property_type, h.gender_policy, h.locality, h.city, null::numeric,
           h.logo_path, rt.avg, rt.n, h.amenities
      from public.hostels h
      left join lateral (select round(avg(r.rating)::numeric, 1) as avg, count(*)::int as n
                           from public.pg_reviews r where r.hostel_id = h.id) rt on true
     where h.workspace_category = app.signup_workspace_category() and h.listed
       and h.status = 'active'
       and (h.name ilike v_like or h.city ilike v_like or h.locality ilike v_like)
       and app.hostel_writable(h.id)
     order by (h.name ilike v_q || '%') desc, h.name, h.id
     limit 25;
end
$function$
;
CREATE OR REPLACE FUNCTION public.st_nearby_hostels(p_lat numeric, p_lng numeric)
 RETURNS TABLE(hostel_id uuid, name text, property_type text, gender_policy text, locality text, city text, distance_km numeric, logo_path text, rating_avg numeric, rating_count integer, amenities text[])
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_dlat numeric := 0.45;   -- ~50 km
  v_dlng numeric;
begin
  if auth.uid() is null or not coalesce(app.user_role() = 'student', false) then
    raise exception 'Only a tenant account can search for PGs.' using errcode = '42501';
  end if;
  if p_lat is null or p_lng is null or p_lat = 'NaN' or p_lng = 'NaN'
     or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'Your location could not be read. Search by name or city instead.' using errcode = 'P0001';
  end if;
  perform app.spend('hostel_search', 120, 3600, 'Too many searches. Try again in a few minutes.');
  v_dlng := 0.45 / greatest(cos(radians(p_lat::double precision)), 0.1)::numeric;

  return query
    select q.id, q.name, q.property_type, q.gender_policy, q.locality, q.city, round(q.km::numeric, 1),
           q.logo_path, rt.avg, rt.n, q.amenities
      from (
        select h.id, h.name, h.property_type, h.gender_policy, h.locality, h.city, h.logo_path, h.amenities,
               6371 * 2 * asin(sqrt(
                 power(sin(radians((h.latitude - p_lat)::double precision) / 2), 2)
                 + cos(radians(p_lat::double precision)) * cos(radians(h.latitude::double precision))
                   * power(sin(radians((h.longitude - p_lng)::double precision) / 2), 2))) as km
          from public.hostels h
         where h.workspace_category = app.signup_workspace_category() and h.listed
           and h.status = 'active'
           and h.latitude between p_lat - v_dlat and p_lat + v_dlat
           and h.longitude between p_lng - v_dlng and p_lng + v_dlng
           and app.hostel_writable(h.id)
      ) q
      left join lateral (select round(avg(r.rating)::numeric, 1) as avg, count(*)::int as n
                           from public.pg_reviews r where r.hostel_id = q.id) rt on true
     where q.km <= 50
     order by q.km, q.name
     limit 25;
end
$function$
;
CREATE OR REPLACE FUNCTION public.st_request_join(p_hostel_id uuid, p_message text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid     uuid := auth.uid();
  v_me      public.users%rowtype;
  v_msg     text := app.clean_line(p_message);
  v_hostel  public.hostels%rowtype;
  v_pending text;
  v_id      uuid;
begin
  if v_uid is null or not coalesce(app.user_role() = 'student', false) then
    raise exception 'Only a tenant account can ask to join a PG.' using errcode = '42501';
  end if;
  perform app.spend('join_request', 10, 86400, 'Too many requests today. Try again tomorrow.');

  perform pg_advisory_xact_lock(hashtextextended('join-request:' || v_uid::text, 0));
  select * into v_me from public.users u where u.id = v_uid for update;
  if v_me.hostel_id is not null
     or exists (select 1 from public.students s where s.user_id = v_uid and s.status <> 'vacated') then
    raise exception 'You are already part of a PG. Ask your PG owner to remove you before joining another.'
      using errcode = 'P0001';
  end if;
  select h.name into v_pending
    from public.hostel_join_requests r join public.hostels h on h.id = r.hostel_id
   where r.user_id = v_uid and r.status = 'pending';
  if v_pending is not null then
    raise exception 'You already asked to join %. Cancel that request to ask another PG.', v_pending
      using errcode = 'P0001';
  end if;
  if v_me.phone is null then
    raise exception 'Add your phone number in Your details first.' using errcode = 'P0001', hint = 'phone';
  end if;
  if v_me.avatar_path is null then
    raise exception 'Add a profile photo before sending a request.' using errcode = 'P0001', hint = 'avatar';
  end if;
  if v_msg is not null and char_length(v_msg) > 300 then
    raise exception 'Keep the message under 300 characters.' using errcode = 'P0001', hint = 'message';
  end if;

  select * into v_hostel from public.hostels h where h.id = p_hostel_id and h.workspace_category = app.signup_workspace_category();
  if v_hostel.id is null or not v_hostel.listed or v_hostel.status <> 'active'
     or not coalesce(app.hostel_writable(v_hostel.id), false) then
    raise exception 'This PG is not taking requests right now.' using errcode = 'P0001';
  end if;

  insert into public.hostel_join_requests (hostel_id, user_id, message)
  values (v_hostel.id, v_uid, v_msg)
  returning id into v_id;

  insert into public.notifications (hostel_id, user_id, type, title, body, link)
  select v_hostel.id, x.id, 'system', 'New join request',
         v_me.full_name || ' wants to join ' || v_hostel.name || '.', x.link
    from (
      select u.id, '/owner/join-requests' as link
        from public.users u
       where u.id = v_hostel.owner_user_id and u.status = 'active' and u.deleted_at is null
      union
      select u.id, '/warden/join-requests'
        from public.staff_hostel_access a
        join public.users u on u.id = a.user_id
       where a.hostel_id = v_hostel.id and u.role = 'warden' and u.status = 'active' and u.deleted_at is null
    ) x;

  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (v_uid, 'student', 'student.join_request.create', 'join_request', v_id::text, v_hostel.id,
          jsonb_build_object('has_message', v_msg is not null, 'surface', 'rpc'));

  return jsonb_build_object('request_id', v_id, 'hostel_id', v_hostel.id, 'hostel_name', v_hostel.name,
                            'status', 'pending');
end
$function$
;
CREATE OR REPLACE FUNCTION public.stf_request_join(p_hostel_id uuid, p_message text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_u   public.users%rowtype;
  v_h   public.hostels%rowtype;
  v_msg text := app.clean_line(p_message);
  v_id  uuid;
begin
  select * into v_u from public.users u where u.id = auth.uid() and u.status = 'active' and u.deleted_at is null;
  if v_u.id is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  if not v_u.staff_applicant or v_u.role <> 'student' or v_u.hostel_id is not null then
    raise exception 'Only a staff sign-up account can ask to join a PG as staff.' using errcode = '42501';
  end if;
  if v_msg is not null and char_length(v_msg) > 300 then
    raise exception 'Keep the message under 300 characters.' using errcode = 'P0001', hint = 'message';
  end if;
  perform app.spend('staff_join', 10, 86400, 'Too many requests today. Try again tomorrow.');
  select * into v_h from public.hostels h where h.id = p_hostel_id and h.workspace_category = app.signup_workspace_category() and h.listed and h.status = 'active';
  if v_h.id is null or not coalesce(app.hostel_writable(v_h.id), false) then
    raise exception 'This PG is not available.' using errcode = 'P0001';
  end if;
  begin
    insert into public.staff_join_requests (hostel_id, user_id, message) values (v_h.id, v_u.id, v_msg)
    returning id into v_id;
  exception when unique_violation then
    raise exception 'You already have a pending request. Cancel it to ask another PG.' using errcode = 'P0001';
  end;
  insert into public.notifications (hostel_id, user_id, type, title, body, link)
  values (v_h.id, v_h.owner_user_id, 'system', 'New staff request',
          v_u.full_name || ' wants to join ' || v_h.name || ' as staff.', '/owner/staff-requests');
  insert into public.audit_log (actor_user_id, actor_role, action, target_type, target_id, hostel_id, meta)
  values (v_u.id, 'student', 'staff.join_request.create', 'staff_join_request', v_id::text, v_h.id,
          jsonb_build_object('surface', 'rpc'));
  return app.staff_request_json(v_id);
end
$function$
;
create view public.sa_workspace_subscriptions with (security_invoker = true) as
  select r.*, h.workspace_category from public.rpc_sa_hostels() r
  join public.hostels h on h.id = r.hostel_id where app.is_super_admin();
revoke all on public.sa_workspace_subscriptions from public, anon;
grant select on public.sa_workspace_subscriptions to authenticated;
notify pgrst, 'reload schema';
commit;
