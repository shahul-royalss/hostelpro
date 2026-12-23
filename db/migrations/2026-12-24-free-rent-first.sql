-- Free UPI comes before PayU. An owner who switches it on has chosen it, and a PayU route can be set
-- while PayU itself is not connected yet: tenants of such a property had a Pay button that led nowhere.
begin;

create or replace function public.st_rent_way()
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare
  s        public.students%rowtype;
  x        public.hostel_upi_settings%rowtype;
  v_way    text := 'desk';
  v_claims jsonb := '[]';
begin
  select * into s from app.rent_stay(auth.uid());
  if found then
    select u.* into x from public.hostel_upi_settings u join public.hostels h on h.id = u.hostel_id
     where u.hostel_id = s.hostel_id and u.direct_on and u.updated_by = h.owner_user_id and app.hostel_writable(h.id);
    if found then
      v_way := 'direct';
    elsif public.st_online_rent() then
      v_way := 'payu';
    end if;
    -- Only this stay: a message about another property says nothing about the months shown here.
    select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'month', c.period_month, 'amount_paise', c.amount_paise,
             'state', c.state, 'sent_at', c.sent_at, 'decided_at', c.decided_at, 'utr', c.utr, 'note', c.note, 'upi_id', c.upi_id)
             order by c.sent_at desc), '[]')
      into v_claims
      from (select d.* from public.direct_rents d
             where d.user_id = auth.uid() and d.student_id = s.id
               and (d.state = 'sent' or d.decided_at > now() - interval '60 days')
             order by (d.state = 'sent') desc, d.sent_at desc limit 30) c;
  end if;
  return jsonb_build_object('way', v_way, 'upi_id', x.upi_vpa, 'payee', x.payee_name,
                            'business', coalesce(x.business, false), 'claims', v_claims);
end $fn$;

commit;
