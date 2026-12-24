-- 052: Personal data and event secrets are no longer public.
--
-- Applied to production 2026-12-24. Rollback: supabase/rollbacks/20261224175713_lock_reads.down.sql
--
-- Today the publishable key, which ships in every copy of the app, can read
-- every member's email and phone number, and every event's qr_secret and
-- pin_hash straight from the table.
--
-- APPLY ONLY WHEN:
--   1. Older web and iOS builds are retired. They ask for pin_hash (or every
--      column) and use get_event_display_secret, so event pages, pause/extend/
--      edit and venue screens fail in them.
--   2. Admins know that a venue screen now needs a sign-in or a display link.
--   3. Token exchange has been reliable through a full service. A signed-in
--      person whose exchange fails sees empty lists, not an error.
--
-- Any signed-in person can still read these tables. Narrowing that by church is
-- separate work.
--

do $$
declare
  v_cols text;
begin
  if to_regprocedure('public.guard_checkin_events()') is null then
    raise exception '052 requires 051_lock_admin_writes';
  end if;
  -- Built from the catalogue so a column that exists only in production is kept
  -- readable. A column added LATER needs its own grant.
  select string_agg(quote_ident(column_name), ', ') into v_cols
    from information_schema.columns
   where table_schema = 'public' and table_name = 'checkin_events'
     and column_name not in ('qr_secret', 'pin_hash');
  revoke select on public.checkin_events from public, anon, authenticated;
  execute format('grant select (%s) on public.checkin_events to anon, authenticated', v_cols);
end $$;

revoke execute on function public.get_event_display_secret(uuid) from public, anon, authenticated;

-- Names vary between production and init.sql, so drop every SELECT policy.
do $$
declare
  v_table text;
  v_pol   record;
begin
  foreach v_table in array array['member_profiles', 'checkin_records', 'event_scope_members',
    'absence_notes', 'audit_log', 'special_groups', 'special_group_members']
  loop
    for v_pol in select policyname from pg_policies
                  where schemaname = 'public' and tablename = v_table and cmd = 'SELECT'
    loop
      execute format('drop policy %I on public.%I', v_pol.policyname, v_table);
    end loop;
    execute format('create policy "signed_in_read_%s" on public.%I for select to anon '
      || 'using ((select public.flc_is_signed_in()))', v_table, v_table);
    execute format('revoke select on public.%I from authenticated', v_table);
  end loop;
end $$;

-- These bypass RLS and return names, emails and phone numbers.
revoke execute on function public.get_defaulted_profiles(uuid, text[]) from public, anon, authenticated;
do $$
begin
  if to_regprocedure('public.get_event_scope_profiles_unchecked(uuid,text[],text,text,text)') is null then
    alter function public.get_event_scope_profiles(uuid, text[], text, text, text)
      rename to get_event_scope_profiles_unchecked;
  end if;
end $$;
revoke execute on function public.get_event_scope_profiles_unchecked(uuid, text[], text, text, text)
  from public, anon, authenticated;

create or replace function public.get_event_scope_profiles(
  p_event_id uuid, p_allowed_roles text[] default null, p_scope_level text default null,
  p_scope_church_id text default null, p_search text default null)
returns table (
  id text, email text, title text, first_name text, last_name text, phone text, picture_url text,
  roles text[], bacenta_id text, bacenta_name text, governorship_id text, governorship_name text,
  council_id text, council_name text, stream_id text, stream_name text, campus_id text,
  campus_name text, oversight_id text, oversight_name text, denomination_id text,
  denomination_name text, scope_ids jsonb, scope_paths jsonb, updated_at timestamptz)
language plpgsql
stable
security definer
set search_path = public
as $$
#variable_conflict use_column
begin
  if not public.flc_is_signed_in() then
    raise exception 'identity_required' using errcode = '42501';
  end if;
  -- The order must be total: callers page through this with range requests.
  return query
    select * from public.get_event_scope_profiles_unchecked(
             p_event_id, p_allowed_roles, p_scope_level, p_scope_church_id, p_search) x
     order by x.first_name nulls last, x.last_name nulls last, x.email nulls last, x.id;
end;
$$;
revoke execute on function public.get_event_scope_profiles(uuid, text[], text, text, text) from public;
grant execute on function public.get_event_scope_profiles(uuid, text[], text, text, text)
  to anon, authenticated, service_role;
