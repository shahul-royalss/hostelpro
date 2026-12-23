begin;
-- Both gateways share the existing one-open-order constraint during upgrades.
alter table public.collect_upi_orders
  add column if not exists gateway text not null default 'collect_upi',
  add column if not exists provider_order_id text,
  add column if not exists upi_link text;

create or replace function public.close_unpaid_rent_order(p_attempt uuid)
returns boolean language plpgsql security invoker set search_path = '' as $$
declare current_state text;
begin
  select status into current_state from public.direct_upi_attempts
    where id=p_attempt for update;
  if current_state is null or current_state not in ('CREATED','AWAITING_PAYMENT','EXPIRED') then return false; end if;
  update public.collect_upi_orders set closed_at=now()
    where attempt_id=p_attempt and closed_at is null and utr is null;
  if not found then return false; end if;
  update public.direct_upi_attempts set status='EXPIRED'
    where id=p_attempt and status in ('CREATED','AWAITING_PAYMENT');
  return true;
end $$;
revoke all on function public.close_unpaid_rent_order(uuid) from public, anon, authenticated;
grant execute on function public.close_unpaid_rent_order(uuid) to service_role;
commit;
