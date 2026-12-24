-- DRAFT 049: Bind check-ins to the signed-in caller, stage 2 of 2 (enforce).
--
-- NOT APPLIED. Requires 048 and 053_pin_lockout_and_event_expiry.
--
-- APPLY ONLY WHEN ALL OF THESE ARE TRUE, or real people are locked out:
--   1. Token exchange is on in every client (web, Capacitor, iOS), and its
--      failure rate has been near zero through at least one full service.
--   2. Web and iOS call submit_manual_checkin, and old app versions that INSERT
--      into checkin_records are retired. Their manual check-in stops here.
--      (Current clients keep a fallback insert; delete it after this ships.)
--   3. Clients handle `identity_required` (retry the exchange, keep the queued
--      entry) and `identity_mismatch` (ask the user to sign in again).
--   4. Postgres logs show no unexplained `checkin_identity` lines from 048.
--
-- Rollback: 049_checkin_identity_enforce.down.sql

do $$
begin
  if to_regprocedure('public.submit_checkin_pin_limited(uuid,text,text,text,text,text,double precision,double precision,text,text,text)') is null
     or to_regprocedure('public.submit_manual_checkin(uuid,text,double precision,double precision,text,text)') is null then
    raise exception '049 requires 053_pin_lockout_and_event_expiry';
  end if;
end $$;

create or replace function public.submit_checkin(
  p_event_id    uuid,
  p_member_id   text,
  p_member_name text,
  p_member_role text,
  p_member_unit text,
  p_method      text,
  p_lat         double precision,
  p_lng         double precision,
  p_fingerprint text,
  p_qr_token    text default null,
  p_pin_plain   text default null
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_ids      text[] := public.flc_caller_ids();
  v_existing public.checkin_records%rowtype;
begin
  if cardinality(v_ids) = 0 then
    raise log 'checkin_identity outcome=identity_required event=%', p_event_id;
    return jsonb_build_object('ok', false, 'reason', 'identity_required');
  end if;
  if p_member_id is null or not (p_member_id = any(v_ids)) then
    raise log 'checkin_identity outcome=identity_mismatch event=%', p_event_id;
    return jsonb_build_object('ok', false, 'reason', 'identity_mismatch');
  end if;

  if p_lat is null or p_lng is null then
    return jsonb_build_object('ok', false, 'reason', 'outside_fence');
  end if;

  -- One person can hold two ids (auth and graph). A record under either one
  -- means they are already present.
  select * into v_existing from public.checkin_records
   where event_id = p_event_id and member_id = any(v_ids) limit 1;
  if found then
    return jsonb_build_object('ok', true, 'reason', 'already_checked_in',
      'record', jsonb_build_object('id', v_existing.id,
        'is_late', v_existing.is_late, 'method', v_existing.method));
  end if;

  return public.submit_checkin_pin_limited(
    p_event_id, p_member_id, p_member_name, p_member_role, p_member_unit,
    p_method, p_lat, p_lng, p_fingerprint, p_qr_token, p_pin_plain);
end;
$$;

-- Attendance is now written only by SECURITY DEFINER functions.
drop policy if exists "anon_insert_checkin_records" on public.checkin_records;
drop policy if exists "anon_update_checkin_records" on public.checkin_records;
revoke insert, update, delete, truncate on public.checkin_records from public, anon, authenticated;
