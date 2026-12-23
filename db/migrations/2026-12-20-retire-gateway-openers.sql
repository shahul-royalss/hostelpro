-- Apply with the gateway retirement release. Existing transactions can still
-- be reconciled, refunded or confirmed using their original references.
begin;
revoke execute on function public.st_begin_direct_upi(text),
  public.rz_open_intent(text,bigint),public.cf_reserve_payment(text,bigint)
  from public,anon,authenticated,service_role;
commit;
