-- What each workspace type can be (23 December 2026).
--
-- Sign-up now asks "what is it?" in the words of the type chosen: flats, houses or rooms for a
-- landlord; shops, offices or stalls for a shop owner; a society, classes, a club or something else
-- for a group. The answer is hostels.property_type, as before, so every older value and every older
-- app version keeps working.
--
-- Also: a photo is asked for only where somebody moves into a home (a PG or a rented house), and the
-- list a person sees before searching holds places of their own type, as search and "near you" do.
--
-- The functions are patched in place rather than restated, so nothing else in them can change by
-- accident. A text that is not there exactly once stops the migration.
--
-- Rolled-back test: bash scripts/run-sql-test.sh db/migrations/2026-12-23-workspace-kinds.sql \
--                                               db/migrations/2026-12-23-workspace-kinds.test.sql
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

alter table public.hostels drop constraint hostels_property_type_check,
  add constraint hostels_property_type_check check (property_type in (
    'pg', 'hostel', 'co_living',
    'flats', 'houses', 'rooms',
    'shops', 'offices', 'stalls',
    'society', 'classes', 'club', 'other'));

select pg_temp.patch(
  'public.ow_create_first_hostel(text,text,text,text,text,text,text,integer,integer,integer,numeric,numeric)',
  $old$or (v_category = 'apartments' and v_type <> 'flats')$old$,
  $new$or (v_category = 'apartments' and v_type not in ('flats','houses','rooms'))$new$,
  $old$or (v_category in ('shops','other') and v_type <> v_category) then$old$,
  $new$or (v_category = 'shops' and v_type not in ('shops','offices','stalls'))
     or (v_category = 'other' and v_type not in ('society','classes','club','other')) then$new$,
  'Choose a property type for your workspace.', 'Choose what it is.',
  'Enter the PG name (2 to 120 characters).', 'Enter a name (2 to 120 characters).',
  'Rooms must be between 1 and 500.', 'Enter a number between 1 and 500.');

select pg_temp.patch(
  'public.st_request_join(uuid,text)',
  'if v_me.avatar_path is null then',
  $new$if v_me.avatar_path is null and app.signup_workspace_category() in ('pg_hostel', 'apartments') then$new$,
  'You are already part of a PG. Ask your PG owner to remove you before joining another.',
  'You already have a place here. Ask your owner to remove you before joining another.',
  'Cancel that request to ask another PG.', 'Cancel that request to ask another owner.',
  'This PG is not taking requests right now.', 'This owner is not taking requests right now.');

select pg_temp.patch(
  'public.st_browse_hostels()',
  'where h.listed',
  'where h.workspace_category = app.signup_workspace_category() and h.listed');

commit;
