-- Rollback for draft 051: reopens the writes the app had before.
-- Deliberately not restored: the auth_* policies and `authenticated` write
-- grants, which nothing used.
drop trigger if exists checkin_events_guard on public.checkin_events;
drop trigger if exists event_scope_members_guard_insert on public.event_scope_members;
drop trigger if exists event_scope_members_guard_update on public.event_scope_members;
do $$
begin
  if to_regprocedure('public.set_event_scopes_unchecked(uuid,jsonb)') is not null then
    drop function public.set_event_scopes(uuid, jsonb);
    alter function public.set_event_scopes_unchecked(uuid, jsonb) rename to set_event_scopes;
  end if;
end $$;
grant execute on function public.set_event_scopes(uuid, jsonb) to anon, authenticated, service_role;
drop function if exists public.guard_checkin_events();
drop function if exists public.guard_event_roster();
drop function if exists public.flc_is_app_request();

grant insert, update on public.checkin_events, public.member_profiles to anon;
grant insert, update, delete on public.church_hierarchy to anon;
grant execute on function public.reconcile_inactive_member_profiles(text[]) to anon, authenticated;

create policy "anon_insert_checkin_events"  on public.checkin_events  for insert to anon with check (true);
create policy "anon_insert_member_profiles" on public.member_profiles for insert to anon with check (true);
create policy "anon_update_member_profiles" on public.member_profiles for update to anon using (true) with check (true);

drop policy if exists "read_church_hierarchy" on public.church_hierarchy;
create policy "anon_all_church_hierarchy" on public.church_hierarchy for all to anon using (true) with check (true);

drop policy if exists "read_special_groups" on public.special_groups;
drop policy if exists "admin_write_special_groups" on public.special_groups;
create policy "anon_all_special_groups" on public.special_groups for all to anon using (true) with check (true);
drop policy if exists "read_special_group_members" on public.special_group_members;
drop policy if exists "admin_write_special_group_members" on public.special_group_members;
create policy "anon_all_special_group_members" on public.special_group_members for all to anon using (true) with check (true);

drop policy if exists "read_absence_notes" on public.absence_notes;
drop policy if exists "manager_insert_absence_notes" on public.absence_notes;
drop policy if exists "manager_update_absence_notes" on public.absence_notes;
create policy "anon_all_absence_notes" on public.absence_notes for all to anon using (true) with check (true);
drop policy if exists "own_insert_audit_log" on public.audit_log;
create policy "anon_insert_audit_log" on public.audit_log for insert to anon with check (true);
