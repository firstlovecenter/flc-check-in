-- Rollback for draft 053. If draft 049 was applied, roll it back first.
-- 1. Re-run section 2 of 20261224150555_checkin_identity_observe.sql (submit_checkin only).
-- 2. Then:
select cron.unschedule('hineni-end-finished-events');
drop function if exists public.submit_checkin_pin_limited(uuid, text, text, text, text, text,
  double precision, double precision, text, text, text);
