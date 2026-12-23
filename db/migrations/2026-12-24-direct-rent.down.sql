-- UNDO 2026-12-24-direct-rent.sql. Only while no tenant has reported a payment: these rows say why a
-- month was marked paid, so the table is never dropped with one in it.
begin;

do $$ begin
  if exists (select 1 from public.direct_rents) then
    raise exception 'Tenants have reported payments. Keep the table and set hostel_upi_settings.direct_on to false instead.';
  end if;
end $$;

do $$
declare
  p     record;
  v_src text;
begin
  for p in select * from (values
    ('public.payu_open_rent(uuid, text, bigint, text)',
     ' or exists (select 1 from public.direct_rents d where d.student_id = s.id and d.period_month = p_month and d.state = ''sent'')'),
    ('app.send_rent_reminders()',
     ' and not exists (select 1 from public.direct_rents d where d.student_id = s.id and d.period_month = v_month and d.state = ''sent'' and d.sent_at > now() - interval ''3 days'')'),
    ('public.ow_set_upi_settings(uuid, text, text)',
     ' direct_on = hostel_upi_settings.direct_on and hostel_upi_settings.updated_by is not distinct from excluded.updated_by,'
     || ' business = hostel_upi_settings.business and hostel_upi_settings.updated_by is not distinct from excluded.updated_by and hostel_upi_settings.upi_vpa = excluded.upi_vpa,'),
    ('public.sa_payu_payables()', ' and x.updated_by = r.owner_id'),
    ('public.sa_payu_routes()', ' and x.updated_by = h.owner_user_id')
  ) t(sig, added) loop
    v_src := pg_get_functiondef(p.sig::regprocedure);
    if cardinality(string_to_array(v_src, p.added)) <> 2 then
      raise exception '% changed since this file was written; update it.', p.sig;
    end if;
    execute replace(v_src, p.added, '');
  end loop;
end $$;

create or replace function public.ow_payu_status(p_hostel_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  if app.owns_hostel(p_hostel_id) is not true then raise exception 'Property not found.' using errcode = '42501'; end if;
  return (select jsonb_build_object('route', g.route, 'send_to_upi', x.upi_vpa, 'send_to_name', x.payee_name)
    from public.hostels h
    left join public.payu_routes g on g.hostel_id = h.id and g.owner_id = h.owner_user_id
    left join public.hostel_upi_settings x on x.hostel_id = h.id
   where h.id = p_hostel_id);
end $fn$;

drop trigger direct_rent_new_owner on public.hostels;
drop function app.direct_rent_new_owner(), public.st_rent_way(), public.st_direct_rent_sent(text, bigint, text, text),
  public.st_direct_rent_withdraw(uuid), public.ow_direct_rents(), public.ow_direct_rent_decide(uuid, boolean, text),
  public.ow_set_direct_rent(uuid, boolean, boolean), app.rent_stay(uuid);
drop table public.direct_rents;
alter table public.hostel_upi_settings drop column direct_on, drop column business;

commit;
