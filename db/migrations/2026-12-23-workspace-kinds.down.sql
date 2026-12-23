-- Undoes 2026-12-23-workspace-kinds.sql. A property of a new kind goes back to the one value its
-- type had before.
begin;

create or replace function pg_temp.patch(p_fn regprocedure, variadic p_pairs text[]) returns void
language plpgsql as $$
declare
  v_def text := replace(pg_get_functiondef(p_fn), E'\r\n', E'\n');
  i int;
begin
  for i in 1 .. array_length(p_pairs, 1) by 2 loop
    if (length(v_def) - length(replace(v_def, p_pairs[i], ''))) <> length(p_pairs[i]) then
      raise exception '%: expected this text exactly once: %', p_fn, p_pairs[i];
    end if;
    v_def := replace(v_def, p_pairs[i], p_pairs[i + 1]);
  end loop;
  execute v_def;
end $$;

update public.hostels set property_type = 'flats' where property_type in ('houses', 'rooms');
update public.hostels set property_type = 'shops' where property_type in ('offices', 'stalls');
update public.hostels set property_type = 'other' where property_type in ('society', 'classes', 'club');
alter table public.hostels drop constraint hostels_property_type_check,
  add constraint hostels_property_type_check
  check (property_type in ('pg', 'hostel', 'co_living', 'flats', 'shops', 'other'));

select pg_temp.patch(
  'public.ow_create_first_hostel(text,text,text,text,text,text,text,integer,integer,integer,numeric,numeric)',
  $old$or (v_category = 'apartments' and v_type not in ('flats','houses','rooms'))$old$,
  $new$or (v_category = 'apartments' and v_type <> 'flats')$new$,
  $old$or (v_category = 'shops' and v_type not in ('shops','offices','stalls'))
     or (v_category = 'other' and v_type not in ('society','classes','club','other')) then$old$,
  $new$or (v_category in ('shops','other') and v_type <> v_category) then$new$,
  'Choose what it is.', 'Choose a property type for your workspace.',
  'Enter a name (2 to 120 characters).', 'Enter the PG name (2 to 120 characters).',
  'Enter a number between 1 and 500.', 'Rooms must be between 1 and 500.');

select pg_temp.patch(
  'public.st_request_join(uuid,text)',
  $old$if v_me.avatar_path is null and app.signup_workspace_category() in ('pg_hostel', 'apartments') then$old$,
  'if v_me.avatar_path is null then',
  'You already have a place here. Ask your owner to remove you before joining another.',
  'You are already part of a PG. Ask your PG owner to remove you before joining another.',
  'Cancel that request to ask another owner.', 'Cancel that request to ask another PG.',
  'This owner is not taking requests right now.', 'This PG is not taking requests right now.');

select pg_temp.patch(
  'public.st_browse_hostels()',
  'where h.workspace_category = app.signup_workspace_category() and h.listed',
  'where h.listed');

commit;
