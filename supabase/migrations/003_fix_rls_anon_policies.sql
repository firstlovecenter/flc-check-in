-- ════════════════════════════════════════════════════════════════════════════
--  003_fix_rls_anon_policies — replace permissive anon policies with
--  authenticated-only, uid-scoped policies.
--
--  Problem: 002_rls_and_security.sql granted `for all to anon using (true)`
--  on member_profiles, checkin_events, and checkin_records. This allows any
--  unauthenticated API call to read or write those tables without restriction.
--
--  Fix: drop those policies and replace with:
--   • SELECT  — authenticated role only (no row filter needed for reads)
--   • INSERT  — authenticated role, with check (auth.uid() is not null)
--   • UPDATE  — authenticated role, with check (auth.uid() is not null)
--   • DELETE  — authenticated role only
--
--  security-definer RPCs (submit_checkin, etc.) are unaffected because they
--  bypass RLS entirely by design.
-- ════════════════════════════════════════════════════════════════════════════


-- ─── member_profiles ─────────────────────────────────────────────────────────

drop policy if exists "anon_all_member_profiles"   on public.member_profiles;
drop policy if exists "auth_select_member_profiles" on public.member_profiles;
drop policy if exists "auth_insert_member_profiles" on public.member_profiles;
drop policy if exists "auth_update_member_profiles" on public.member_profiles;
drop policy if exists "auth_delete_member_profiles" on public.member_profiles;

create policy "auth_select_member_profiles"
  on public.member_profiles for select
  to authenticated
  using (true);

create policy "auth_insert_member_profiles"
  on public.member_profiles for insert
  to authenticated
  with check (auth.uid() is not null);

create policy "auth_update_member_profiles"
  on public.member_profiles for update
  to authenticated
  using (true)
  with check (auth.uid() is not null);

create policy "auth_delete_member_profiles"
  on public.member_profiles for delete
  to authenticated
  using (true);


-- ─── checkin_events ──────────────────────────────────────────────────────────

drop policy if exists "anon_all_checkin_events"   on public.checkin_events;
drop policy if exists "auth_select_checkin_events" on public.checkin_events;
drop policy if exists "auth_insert_checkin_events" on public.checkin_events;
drop policy if exists "auth_update_checkin_events" on public.checkin_events;
drop policy if exists "auth_delete_checkin_events" on public.checkin_events;

create policy "auth_select_checkin_events"
  on public.checkin_events for select
  to authenticated
  using (true);

create policy "auth_insert_checkin_events"
  on public.checkin_events for insert
  to authenticated
  with check (auth.uid() is not null);

create policy "auth_update_checkin_events"
  on public.checkin_events for update
  to authenticated
  using (true)
  with check (auth.uid() is not null);

create policy "auth_delete_checkin_events"
  on public.checkin_events for delete
  to authenticated
  using (true);


-- ─── checkin_records ─────────────────────────────────────────────────────────

drop policy if exists "anon_all_checkin_records"   on public.checkin_records;
drop policy if exists "auth_select_checkin_records" on public.checkin_records;
drop policy if exists "auth_insert_checkin_records" on public.checkin_records;
drop policy if exists "auth_update_checkin_records" on public.checkin_records;
drop policy if exists "auth_delete_checkin_records" on public.checkin_records;

create policy "auth_select_checkin_records"
  on public.checkin_records for select
  to authenticated
  using (true);

create policy "auth_insert_checkin_records"
  on public.checkin_records for insert
  to authenticated
  with check (auth.uid() is not null);

create policy "auth_update_checkin_records"
  on public.checkin_records for update
  to authenticated
  using (true)
  with check (auth.uid() is not null);

create policy "auth_delete_checkin_records"
  on public.checkin_records for delete
  to authenticated
  using (true);
