-- Rollback for draft 049: reopens direct writes as 038 left them.
-- THEN re-run section 2 of 053_pin_lockout_and_event_expiry, which
-- restores the log-only submit_checkin. Until that is done, identity is still enforced.
grant insert, update on public.checkin_records to anon, authenticated;
drop policy if exists "anon_insert_checkin_records" on public.checkin_records;
create policy "anon_insert_checkin_records" on public.checkin_records
  for insert to anon with check (true);
drop policy if exists "anon_update_checkin_records" on public.checkin_records;
create policy "anon_update_checkin_records" on public.checkin_records
  for update to anon using (true) with check (true);
