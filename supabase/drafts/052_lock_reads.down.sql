-- Rollback for draft 052: makes the reads public again.
grant select on public.checkin_events to anon, authenticated;
grant execute on function public.get_event_display_secret(uuid) to anon, authenticated;
grant execute on function public.get_defaulted_profiles(uuid, text[]) to anon, authenticated;
do $$
declare
  v_table text;
begin
  foreach v_table in array array['member_profiles', 'checkin_records', 'event_scope_members',
    'absence_notes', 'audit_log', 'special_groups', 'special_group_members']
  loop
    execute format('drop policy if exists "signed_in_read_%s" on public.%I', v_table, v_table);
    execute format('create policy "anon_read_%s" on public.%I for select to anon using (true)', v_table, v_table);
  end loop;
  if to_regprocedure('public.get_event_scope_profiles_unchecked(uuid,text[],text,text,text)') is not null then
    drop function public.get_event_scope_profiles(uuid, text[], text, text, text);
    alter function public.get_event_scope_profiles_unchecked(uuid, text[], text, text, text)
      rename to get_event_scope_profiles;
  end if;
end $$;
grant execute on function public.get_event_scope_profiles(uuid, text[], text, text, text)
  to anon, authenticated, service_role;
