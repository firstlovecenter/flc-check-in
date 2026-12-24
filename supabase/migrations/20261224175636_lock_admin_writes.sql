-- 051: Only the right people can change events, rosters and profiles.
--
-- Applied to production 2026-12-24. Rollback: supabase/rollbacks/20261224175636_lock_admin_writes.down.sql
--
-- APPLY ONLY WHEN:
--   1. Web and iOS builds that call sync_own_profile are released.
--   2. Token exchange is on in every client. Without a token, admins get
--      "identity_required" on every change from here on.
--
-- Why triggers for events and rosters: many paths write them (direct updates,
-- create_checkin_event, end_event_now, reset_event_pin, delete_event, and an
-- old create_checkin_event overload that exists only in production). A guard on
-- the table covers all of them, including any added later.
--

do $$
begin
  if to_regprocedure('public.flc_caller_can_edit_event(uuid)') is null then
    raise exception '051 requires 050_admin_write_rpcs';
  end if;
end $$;


-- ─── 1. Guards ──────────────────────────────────────────────────────────────
-- True for app traffic: PostgREST always connects as `authenticator`, and
-- SECURITY DEFINER does not change session_user. Cron jobs, migrations and the
-- service role (tree sync, auto-checkout) are not app traffic.
create or replace function public.flc_is_app_request()
returns boolean
language sql
stable
set search_path = public
as $$
  select session_user = 'authenticator'
     and coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '')
         <> 'service_role'
$$;

create or replace function public.guard_checkin_events()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ids text[] := public.flc_caller_ids();
begin
  if not public.flc_is_app_request() then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if cardinality(v_ids) = 0 then
    raise exception 'identity_required' using errcode = '42501';
  end if;

  if tg_op = 'INSERT' then
    if not public.flc_caller_can_create_for(new.scope_level, new.scope_church_id) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    -- From the token, not the request. created_by_id references a profile, so
    -- use whichever of the caller's two ids has one.
    select id into new.created_by_id from public.member_profiles
     where id = any(v_ids) order by array_position(v_ids, id) limit 1;
    if new.created_by_id is null then
      raise exception 'profile_missing' using errcode = '42501';
    end if;
    return new;
  end if;

  if tg_op = 'UPDATE' then
    if not public.flc_caller_can_edit_event(old.id)
       or new.id <> old.id
       or new.created_by_id is distinct from old.created_by_id
       or new.qr_secret is distinct from old.qr_secret
       or ((new.scope_level, new.scope_church_id) is distinct from (old.scope_level, old.scope_church_id)
           and not public.flc_caller_can_create_for(new.scope_level, new.scope_church_id)) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    return new;
  end if;

  -- DELETE: the creator or a denomination admin (rule from 043). delete_event
  -- checks an email and id sent by the client; this checks the token. The log
  -- entry is written here because the app cannot: by the time it tries, the
  -- event its entry refers to is gone.
  if not (coalesce(old.created_by_id = any(v_ids), false) or public.flc_caller_is_denomination_admin()) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  insert into public.audit_log (action, actor_id, details)
  values ('event.delete', v_ids[1], jsonb_build_object('event_id', old.id, 'event_name', old.name));
  return old;
end;
$$;
drop trigger if exists checkin_events_guard on public.checkin_events;
create trigger checkin_events_guard before insert or update or delete on public.checkin_events
  for each row execute function public.guard_checkin_events();

-- Per statement, not per row: a roster is written thousands of rows at a time
-- for a single event.
create or replace function public.guard_event_roster()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.flc_is_app_request() then
    return null;
  end if;
  if not public.flc_is_signed_in() then
    raise exception 'identity_required' using errcode = '42501';
  end if;
  if exists (select 1 from (select distinct event_id from new_rows) r
              where not public.flc_caller_can_edit_event(r.event_id)) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if tg_op = 'UPDATE' then
    if exists (select 1 from (select distinct event_id from old_rows) r
                where not public.flc_caller_can_edit_event(r.event_id)) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
  end if;
  return null;
end;
$$;
drop trigger if exists event_scope_members_guard_insert on public.event_scope_members;
create trigger event_scope_members_guard_insert after insert on public.event_scope_members
  referencing new table as new_rows
  for each statement execute function public.guard_event_roster();
drop trigger if exists event_scope_members_guard_update on public.event_scope_members;
create trigger event_scope_members_guard_update after update on public.event_scope_members
  referencing new table as new_rows old table as old_rows
  for each statement execute function public.guard_event_roster();
revoke execute on function public.guard_checkin_events(), public.guard_event_roster(),
  public.flc_is_app_request() from public, anon, authenticated;


-- ─── 2. An event's extra churches ───────────────────────────────────────────
-- Every church added must be one the caller may hold events for; otherwise an
-- admin could hand their event to another church, or that church's admins to it.
do $$
begin
  if to_regprocedure('public.set_event_scopes_unchecked(uuid,jsonb)') is null then
    alter function public.set_event_scopes(uuid, jsonb) rename to set_event_scopes_unchecked;
  end if;
end $$;
revoke execute on function public.set_event_scopes_unchecked(uuid, jsonb) from public, anon, authenticated;

create or replace function public.set_event_scopes(p_event_id uuid, p_scopes jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.flc_is_app_request() then
    if not public.flc_is_signed_in() then
      return jsonb_build_object('ok', false, 'reason', 'identity_required');
    end if;
    if not public.flc_caller_can_edit_event(p_event_id)
       or exists (select 1 from jsonb_array_elements(coalesce(p_scopes, '[]'::jsonb)) x
                   where not public.flc_caller_can_create_for(x ->> 'level', x ->> 'id')) then
      return jsonb_build_object('ok', false, 'reason', 'forbidden');
    end if;
  end if;
  return public.set_event_scopes_unchecked(p_event_id, p_scopes);
end;
$$;
revoke execute on function public.set_event_scopes(uuid, jsonb) from public;
grant execute on function public.set_event_scopes(uuid, jsonb) to anon, authenticated, service_role;


-- ─── 3. Table privileges ────────────────────────────────────────────────────
-- Events: created only by RPC; only the columns the edit screens use can be
-- updated directly. created_by, qr_secret, pin_hash and the scope cannot.
revoke insert, update, delete, truncate on public.checkin_events from public, anon, authenticated;
grant update (name, event_type, venue_name, starts_at, ends_at, status,
  allowed_check_in_methods, allowed_roles, geofence_type, geofence_center_lat,
  geofence_center_lng, geofence_radius_m, geofence_polygon, series_id, series_index,
  is_public) on public.checkin_events to anon;

revoke all on public.event_scope_members from authenticated;
revoke delete, truncate on public.event_scope_members from public, anon;
grant select on public.event_scope_members to authenticated;

-- Profiles and the church tree are written by tree sync and sync_own_profile.
revoke insert, update, delete, truncate on public.member_profiles, public.church_hierarchy
  from public, anon, authenticated;
revoke execute on function public.reconcile_inactive_member_profiles(text[]) from public, anon, authenticated;
grant execute on function public.reconcile_inactive_member_profiles(text[]) to service_role;

-- Never used directly by a client. RLS already blocks them; remove the grants.
revoke all on public.checkin_attempts, public.checkin_devices, public.face_match_claims
  from public, anon, authenticated;

-- The app never uses the `authenticated` role, but production has policies
-- letting any such user write and delete events, records and profiles.
drop policy if exists "auth_insert_checkin_events"  on public.checkin_events;
drop policy if exists "auth_update_checkin_events"  on public.checkin_events;
drop policy if exists "auth_delete_checkin_events"  on public.checkin_events;
drop policy if exists "auth_insert_member_profiles" on public.member_profiles;
drop policy if exists "auth_update_member_profiles" on public.member_profiles;
drop policy if exists "auth_delete_member_profiles" on public.member_profiles;
drop policy if exists "anon_insert_checkin_events"  on public.checkin_events;
drop policy if exists "anon_insert_member_profiles" on public.member_profiles;
drop policy if exists "anon_update_member_profiles" on public.member_profiles;

drop policy if exists "anon_all_church_hierarchy" on public.church_hierarchy;
drop policy if exists "read_church_hierarchy" on public.church_hierarchy;
create policy "read_church_hierarchy" on public.church_hierarchy
  for select to anon, authenticated using (true);


-- ─── 4. Special groups, absence notes, audit log ────────────────────────────
revoke truncate on public.special_groups, public.special_group_members, public.absence_notes,
  public.audit_log from public, anon, authenticated;
revoke insert, update, delete on public.special_groups_with_counts from public, anon, authenticated;

drop policy if exists "anon_all_special_groups" on public.special_groups;
drop policy if exists "read_special_groups" on public.special_groups;
create policy "read_special_groups" on public.special_groups for select to anon using (true);
drop policy if exists "admin_write_special_groups" on public.special_groups;
create policy "admin_write_special_groups" on public.special_groups for all to anon
  using ((select public.flc_caller_is_denomination_admin()))
  with check ((select public.flc_caller_is_denomination_admin()));

drop policy if exists "anon_all_special_group_members" on public.special_group_members;
drop policy if exists "read_special_group_members" on public.special_group_members;
create policy "read_special_group_members" on public.special_group_members for select to anon using (true);
drop policy if exists "admin_write_special_group_members" on public.special_group_members;
create policy "admin_write_special_group_members" on public.special_group_members for all to anon
  using ((select public.flc_caller_is_denomination_admin()))
  with check ((select public.flc_caller_is_denomination_admin()));

drop policy if exists "anon_all_absence_notes" on public.absence_notes;
drop policy if exists "read_absence_notes" on public.absence_notes;
create policy "read_absence_notes" on public.absence_notes for select to anon using (true);
drop policy if exists "manager_insert_absence_notes" on public.absence_notes;
create policy "manager_insert_absence_notes" on public.absence_notes for insert to anon
  with check (public.flc_caller_manages_event(event_id));
drop policy if exists "manager_update_absence_notes" on public.absence_notes;
create policy "manager_update_absence_notes" on public.absence_notes for update to anon
  using (public.flc_caller_manages_event(event_id))
  with check (public.flc_caller_manages_event(event_id));

-- Append-only, in your own name, about an event you can edit.
revoke update, delete on public.audit_log from public, anon, authenticated;
drop policy if exists "anon_insert_audit_log" on public.audit_log;
drop policy if exists "own_insert_audit_log" on public.audit_log;
create policy "own_insert_audit_log" on public.audit_log for insert to anon
  with check (actor_id = any(public.flc_caller_ids())
              and (event_id is null or public.flc_caller_can_edit_event(event_id)));
