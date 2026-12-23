-- One request per verified split. An uncertain network response requires review in PayU.
begin;
create table public.payu_rent_releases (
  txn_id text primary key references public.payu_rent_orders(txn_id),
  payu_id text not null unique,
  requested_at timestamptz not null default now(),
  state text not null default 'requested' check(state in ('requested','accepted','review'))
);
alter table public.payu_rent_releases enable row level security;
revoke all on public.payu_rent_releases from public,anon,authenticated,service_role;
grant select,insert,update(state) on public.payu_rent_releases to service_role;
commit;
