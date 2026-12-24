-- DRAFT 048: Bind check-ins to the signed-in caller, stage 1 of 2 (observe).
--
-- NOT APPLIED. Lives in supabase/drafts/ so `supabase db push` cannot pick it
-- up. Review, then move to supabase/migrations/ to ship.
--
-- Problem
-- -------
-- submit_checkin trusts p_member_id. Any caller holding the publishable key and
-- a current QR/PIN can check in any member. Manual check-in is worse: clients
-- INSERT into checkin_records directly, so the admin and geofence checks are
-- only suggestions made by the UI.
--
-- This stage
-- ----------
-- * submit_checkin compares p_member_id with the flc-token-exchange claims and
--   LOGS a mismatch or missing identity. It does not reject either yet.
-- * submit_manual_checkin is added for clients to move to. It is strict from
--   day one because no existing client calls it.
-- * Missing coordinates are rejected. NULL made the old geofence test evaluate
--   to NULL, which skipped it.
--
-- Direct table writes stay open until 049. Nothing here closes that hole.
--
-- Rollback: 048_checkin_identity_observe.down.sql


-- ─── 1. Who is calling? ─────────────────────────────────────────────────────
-- Only tokens minted by flc-token-exchange count; the plain anon key yields an
-- empty array. Both ids are returned because the web app submits the auth id
-- (sub) and iOS usually submits the graph id. There is deliberately no email
-- bridge through member_profiles: anon can still UPDATE that table, so a caller
-- could put their own email on someone else's row.
create or replace function public.flc_caller_ids()
returns text[]
language sql
stable
set search_path = public
as $$
  select case when c.claims ->> 'iss' = 'flc-token-exchange'
    then array_remove(array[
           nullif(c.claims ->> 'sub', ''),
           nullif(c.claims ->> 'graph_member_id', '')], null)
    else array[]::text[]
  end
  from (select nullif(current_setting('request.jwt.claims', true), '')::jsonb as claims) c;
$$;
revoke execute on function public.flc_caller_ids() from public, anon, authenticated;


-- ─── 2. submit_checkin becomes an identity check around the existing body ───
-- Renamed, not copied, so whatever body prod is running is preserved exactly.
-- FUTURE MIGRATIONS: change check-in rules in submit_checkin_unbound. Replacing
-- submit_checkin itself would silently remove the identity check.
do $$
begin
  if to_regprocedure('public.submit_checkin_unbound(uuid,text,text,text,text,text,double precision,double precision,text,text,text)') is null then
    alter function public.submit_checkin(uuid, text, text, text, text, text,
      double precision, double precision, text, text, text)
      rename to submit_checkin_unbound;
  end if;
end $$;
revoke execute on function public.submit_checkin_unbound(uuid, text, text, text, text, text,
  double precision, double precision, text, text, text)
  from public, anon, authenticated;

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
  -- Observe only. 049 turns these two branches into rejections.
  if cardinality(v_ids) = 0 then
    raise log 'checkin_identity outcome=identity_required event=%', p_event_id;
  elsif p_member_id is null or not (p_member_id = any(v_ids)) then
    raise log 'checkin_identity outcome=identity_mismatch event=%', p_event_id;
  end if;

  if p_lat is null or p_lng is null then
    return jsonb_build_object('ok', false, 'reason', 'outside_fence');
  end if;

  return public.submit_checkin_unbound(
    p_event_id, p_member_id, p_member_name, p_member_role, p_member_unit,
    p_method, p_lat, p_lng, p_fingerprint, p_qr_token, p_pin_plain);
end;
$$;
revoke execute on function public.submit_checkin(uuid, text, text, text, text, text,
  double precision, double precision, text, text, text) from public;
grant execute on function public.submit_checkin(uuid, text, text, text, text, text,
  double precision, double precision, text, text, text)
  to anon, authenticated, service_role;


-- ─── 3. Manual check-in, authorised by the server ───────────────────────────
-- Mirrors capsFor() in src/utils/eventCaps.ts: denomination admins, or an admin
-- hat that IS or provably CONTAINS one of the event's churches. For a special
-- group, an admin who is on the roster.
create or replace function public.flc_caller_manages_event(p_event_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_ids       text[] := public.flc_caller_ids();
  v_claims    jsonb;
  v_on_roster boolean;
  v_hat       record;
  v_rel       jsonb;
begin
  if cardinality(v_ids) = 0 then
    return false;
  end if;
  v_claims := current_setting('request.jwt.claims', true)::jsonb;

  if coalesce(v_claims -> 'flc_roles', '[]'::jsonb) ? 'adminDenomination' then
    return true;
  end if;

  select exists (
    select 1 from public.event_scope_members
     where event_id = p_event_id and member_id = any(v_ids)
  ) into v_on_roster;

  for v_hat in
    select split_part(key, ':', 1) as level,
           substr(key, strpos(key, ':') + 1) as id
      from jsonb_each_text(coalesce(v_claims -> 'flc_scopes', '{}'::jsonb))
     where value = 'admin'
  loop
    v_rel := public.event_scope_relation(p_event_id, v_hat.level, v_hat.id, v_on_roster);
    if v_rel ->> 'relation' in ('exact', 'ancestor')
       and coalesce((v_rel ->> 'verified')::boolean, false) then
      return true;
    end if;
  end loop;
  return false;
end;
$$;
revoke execute on function public.flc_caller_manages_event(uuid) from public, anon, authenticated;

-- Name, role and unit come from member_profiles and verified_by from the token,
-- so the caller cannot attribute the entry to another admin.
create or replace function public.submit_manual_checkin(
  p_event_id    uuid,
  p_member_id   text,
  p_lat         double precision,
  p_lng         double precision,
  p_reason      text default null,
  p_fingerprint text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ids    text[] := public.flc_caller_ids();
  v_record public.checkin_records%rowtype;
begin
  if cardinality(v_ids) = 0 then
    return jsonb_build_object('ok', false, 'reason', 'identity_required');
  end if;
  if not exists (select 1 from public.checkin_events where id = p_event_id) then
    return jsonb_build_object('ok', false, 'reason', 'event_not_found');
  end if;
  if not public.flc_caller_manages_event(p_event_id) then
    return jsonb_build_object('ok', false, 'reason', 'forbidden');
  end if;
  if p_lat is null or p_lng is null
     or not coalesce(public.point_in_event_geofence(p_event_id, p_lat, p_lng), false) then
    return jsonb_build_object('ok', false, 'reason', 'admin_outside_fence');
  end if;
  if not exists (
    select 1 from public.event_scope_members
     where event_id = p_event_id and member_id = p_member_id
  ) then
    return jsonb_build_object('ok', false, 'reason', 'not_eligible');
  end if;

  insert into public.checkin_records (
    event_id, member_id, member_name, member_role, member_unit_name,
    method, geo_verified, check_in_lat, check_in_lng,
    device_fingerprint, manual_reason, verified_by)
  select p_event_id, mp.id,
         coalesce(nullif(trim(concat_ws(' ', mp.first_name, mp.last_name)), ''), mp.id),
         mp.roles[1],
         coalesce(mp.bacenta_name, mp.governorship_name, mp.council_name, mp.stream_name),
         'MANUAL', true, p_lat, p_lng,
         coalesce(p_fingerprint, 'manual:' || v_ids[1]),
         nullif(trim(p_reason), ''), 'admin:' || v_ids[1]
    from public.member_profiles mp
   where mp.id = p_member_id
  on conflict (event_id, member_id) do nothing
  returning * into v_record;

  if v_record.id is null then
    return jsonb_build_object('ok', false, 'reason', 'already_checked_in');
  end if;
  return jsonb_build_object('ok', true, 'record', to_jsonb(v_record));
end;
$$;
revoke execute on function public.submit_manual_checkin(uuid, text, double precision, double precision, text, text)
  from public;
grant execute on function public.submit_manual_checkin(uuid, text, double precision, double precision, text, text)
  to anon, authenticated, service_role;
