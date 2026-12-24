-- Rollback for draft 048. Roll back 049 first if it was applied.
drop function if exists public.submit_manual_checkin(uuid, text, double precision, double precision, text, text);
drop function if exists public.flc_caller_manages_event(uuid);
drop function public.submit_checkin(uuid, text, text, text, text, text,
  double precision, double precision, text, text, text);
alter function public.submit_checkin_unbound(uuid, text, text, text, text, text,
  double precision, double precision, text, text, text) rename to submit_checkin;
grant execute on function public.submit_checkin(uuid, text, text, text, text, text,
  double precision, double precision, text, text, text)
  to public, anon, authenticated, service_role;
drop function if exists public.flc_caller_ids();
