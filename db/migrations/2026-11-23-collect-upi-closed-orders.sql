begin;
alter table public.collect_upi_orders add column if not exists closed_at timestamptz;
alter table public.collect_upi_orders drop constraint if exists collect_upi_orders_user_id_period_month_key;
create unique index if not exists collect_upi_one_current_order
  on public.collect_upi_orders(user_id,period_month) where closed_at is null;
commit;
