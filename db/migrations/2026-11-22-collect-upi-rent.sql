begin;
create table public.collect_upi_orders (
  attempt_id uuid primary key references public.direct_upi_attempts(id),
  hostel_id uuid not null references public.hostels(id),
  owner_id uuid not null references public.users(id),
  token_digest text not null,
  user_id uuid not null references public.users(id),
  period_month text not null,
  vpa text not null,
  reference text not null unique,
  amount_paise bigint not null check (amount_paise > 0),
  checkout_url text,
  utr text,
  created_at timestamptz not null default now(),
  unique(user_id, period_month)
);
alter table public.collect_upi_orders enable row level security;
revoke all on public.collect_upi_orders from public, anon, authenticated;
grant select, insert, update on public.collect_upi_orders to service_role;
commit;
