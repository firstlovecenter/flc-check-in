-- DRAFT 053: PIN lockout inside submit_checkin, and events that end themselves.
--
-- NOT APPLIED. Requires 048. Safe for existing clients. Apply BEFORE 049, which
-- calls submit_checkin_pin_limited.
-- Rollback: 053_pin_lockout_and_event_expiry.down.sql
set local lock_timeout = '5s';

-- ─── 1. Five wrong PINs in ten minutes, then a fifteen-minute wait ──────────
-- The lockout used to live in record_pin_attempt, which submit_checkin never
-- called, so wrong PINs were unlimited.
--
-- Only a caller whose token proves they are p_member_id is counted. Counting
-- unproven callers would let anyone lock out someone else by typing wrong PINs
-- under their id. Draft 049 rejects unproven callers altogether.
--
-- An admin's "Unlock PIN entry" (reset_event_pin) moves pin_set_at, which
-- starts the count again.
create or replace function public.submit_checkin_pin_limited(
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
  c_max_wrong constant int := 5;
  v_ids      text[] := public.flc_caller_ids();
  v_since    timestamptz;
  v_until    timestamptz;
  v_wrong    int;
  v_result   jsonb;
begin
  if p_method is distinct from 'PIN' or p_member_id is null or not (p_member_id = any(v_ids)) then
    return public.submit_checkin_unbound(
    p_event_id, p_member_id, p_member_name, p_member_role, p_member_unit,
    p_method, p_lat, p_lng, p_fingerprint, p_qr_token, p_pin_plain);
  end if;

  -- One guess at a time per person, so parallel requests cannot beat the count.
  perform pg_advisory_xact_lock(hashtextextended(p_event_id::text || ':' || v_ids[1], 0));

  select greatest(now() - interval '10 minutes', pin_set_at) into v_since
    from public.checkin_events where id = p_event_id;
  select max(lockout_until) into v_until from public.checkin_attempts
   where event_id = p_event_id and member_id = any(v_ids) and lockout_until > now();
  if v_until is not null then
    return jsonb_build_object('ok', false, 'reason', 'locked_out', 'lockout_until', v_until);
  end if;

  v_result := public.submit_checkin_unbound(
    p_event_id, p_member_id, p_member_name, p_member_role, p_member_unit,
    p_method, p_lat, p_lng, p_fingerprint, p_qr_token, p_pin_plain);
  if v_result ->> 'reason' is distinct from 'wrong_pin' then
    return v_result;
  end if;

  select count(*) + 1 into v_wrong from public.checkin_attempts
   where event_id = p_event_id and member_id = any(v_ids)
     and not success and attempted_at > v_since;
  if v_wrong >= c_max_wrong then
    v_until := now() + interval '15 minutes';
  end if;
  insert into public.checkin_attempts (event_id, member_id, success, lockout_until)
  values (p_event_id, p_member_id, false, v_until);
  if v_until is not null then
    return jsonb_build_object('ok', false, 'reason', 'locked_out', 'lockout_until', v_until);
  end if;
  return v_result || jsonb_build_object('attempts_left', c_max_wrong - v_wrong);
end;
$$;
revoke execute on function public.submit_checkin_pin_limited(uuid, text, text, text, text, text,
  double precision, double precision, text, text, text)
  from public, anon, authenticated;


-- ─── 2. submit_checkin, still observing identity, now goes through it ───────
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
  v_ids text[] := public.flc_caller_ids();
begin
  -- Observe only. Draft 049 turns these two branches into rejections.
  if cardinality(v_ids) = 0 then
    raise log 'checkin_identity outcome=identity_required event=%', p_event_id;
  elsif p_member_id is null or not (p_member_id = any(v_ids)) then
    raise log 'checkin_identity outcome=identity_mismatch event=%', p_event_id;
  end if;

  if p_lat is null or p_lng is null then
    return jsonb_build_object('ok', false, 'reason', 'outside_fence');
  end if;

  return public.submit_checkin_pin_limited(
    p_event_id, p_member_id, p_member_name, p_member_role, p_member_unit,
    p_method, p_lat, p_lng, p_fingerprint, p_qr_token, p_pin_plain);
end;
$$;


-- ─── 3. Finished events are marked ENDED ────────────────────────────────────
-- Nothing called this function. Check-in already stops at ends_at; the hour's
-- delay keeps the +30/+60 min buttons available to an admin whose event overran.
create or replace function public.auto_checkout_expired_events()
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_count int;
begin
  update public.checkin_events set status = 'ENDED'
   where status in ('ACTIVE', 'PAUSED') and ends_at <= now() - interval '1 hour';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

select cron.schedule('hineni-end-finished-events', '*/10 * * * *',
  'select public.auto_checkout_expired_events()');
