-- Correct figures on event pages, and face check-in of others limited to the event's creator.
--
-- 1. get_event_dashboard_stats answered "0 present, 0 absent" to a caller whose sign-in had lapsed,
--    because row security hid every row. Finished events looked empty. It now refuses instead, so the
--    apps renew the sign-in and ask again.
-- 2. get_event_scope_rollup took a church's id from one place and its name from another, so rows could
--    carry another church's name; it counted people with several churches in only one of them; it left
--    out people without a church at that level; and it could not be narrowed to one parent church.
-- 3. face_kiosk_checkin: creator only.

create or replace function public.get_event_dashboard_stats(
  p_event_id uuid, p_member_ids text[] default null, p_total_expected integer default null,
  p_allowed_roles text[] default null, p_not_started boolean default false, p_viewer_member_ids text[] default '{}')
returns table(attended integer, absent integer, viewer_checked_in boolean, updated_at timestamptz)
language plpgsql stable security definer set search_path to 'public' as $$
#variable_conflict use_column
begin
  if not public.flc_is_signed_in() then
    raise exception 'identity_required' using errcode = '42501';
  end if;
  return query
  with population as (
    select distinct u.member_id
      from unnest(p_member_ids) as u(member_id)
     where cardinality(p_member_ids) > 0
    union all
    select m.member_id
      from public.event_scope_members m
     where coalesce(cardinality(p_member_ids), 0) = 0
       and m.event_id = p_event_id
       and (p_allowed_roles is null
            or exists (select 1 from public.member_profiles p
                        where p.id = m.member_id and p.roles && p_allowed_roles))
  ),
  counts as (
    select count(*)::int as total, count(r.member_id)::int as attended
      from population pop
      left join public.checkin_records r on r.event_id = p_event_id and r.member_id = pop.member_id
  )
  select c.attended,
         case when p_not_started then 0 else c.total - c.attended end,
         exists (select 1 from public.checkin_records r
                  where r.event_id = p_event_id and r.member_id = any(coalesce(p_viewer_member_ids, '{}'))),
         now()
    from counts c;
end $$;

-- Replaced, not overloaded: PostgREST cannot choose between two versions. Older apps send only the
-- first three arguments and keep working.
drop function public.get_event_scope_rollup(uuid, text, text[]);
-- The member list: scope_ids decides, and the single <level>_id column only where it is empty. That
-- column can be out of date, which put people in a list their row did not count.
create or replace function public.get_event_scope_profiles_unchecked(
  p_event_id        uuid,
  p_allowed_roles   text[] default null,
  p_scope_level     text   default null,
  p_scope_church_id text   default null,
  p_search          text   default null
)
returns table (
  id text,
  email text,
  title text,
  first_name text,
  last_name text,
  phone text,
  picture_url text,
  roles text[],
  bacenta_id text,
  bacenta_name text,
  governorship_id text,
  governorship_name text,
  council_id text,
  council_name text,
  stream_id text,
  stream_name text,
  campus_id text,
  campus_name text,
  oversight_id text,
  oversight_name text,
  denomination_id text,
  denomination_name text,
  scope_ids jsonb,
  scope_paths jsonb,
  updated_at timestamptz
)
language sql
security definer
set search_path = public
as $$
  select
    p.id, p.email, p.title, p.first_name, p.last_name, p.phone, p.picture_url,
    p.roles,
    p.bacenta_id, p.bacenta_name,
    p.governorship_id, p.governorship_name,
    p.council_id, p.council_name,
    p.stream_id, p.stream_name,
    p.campus_id, p.campus_name,
    p.oversight_id, p.oversight_name,
    p.denomination_id, p.denomination_name,
    p.scope_ids, p.scope_paths,
    p.updated_at
  from public.event_scope_members esm
  join public.member_profiles p on p.id = esm.member_id
  where esm.event_id = p_event_id
    -- Role filter: the same "eligible" rule the client used to apply in JS.
    and (p_allowed_roles is null or p.roles && p_allowed_roles)
    -- Sub-scope drill-down. Prefers scope_ids (which holds every level the
    -- member touches) and falls back to the flat primary-chain column, so a
    -- member in two hierarchies is found under BOTH — the flat columns alone
    -- describe only their primary chain.
    and (
      p_scope_level is null or p_scope_church_id is null
      or coalesce(
        nullif(p.scope_ids -> p_scope_level, '[]'::jsonb),
        jsonb_build_array(
        case p_scope_level
          when 'bacenta'      then p.bacenta_id
          when 'governorship' then p.governorship_id
          when 'council'      then p.council_id
          when 'stream'       then p.stream_id
          when 'campus'       then p.campus_id
          when 'oversight'    then p.oversight_id
          when 'denomination' then p.denomination_id
        end
        )) ? p_scope_church_id
    )
    -- Server-side search so a large roster can be looked up without being
    -- downloaded first.
    and (
      p_search is null or btrim(p_search) = ''
      or lower(coalesce(p.first_name, '') || ' ' || coalesce(p.last_name, '') || ' ' || coalesce(p.email, ''))
         like '%' || lower(btrim(p_search)) || '%'
    )
  -- p.id is REQUIRED, not cosmetic: it is the unique tiebreaker that keeps
  -- paginated .range() reads stable across separate page requests. Without it,
  -- rows with identical (possibly all-null) name/email tuples can reorder
  -- between pages and silently skip or duplicate members. See migration 031.
  order by p.first_name nulls last, p.last_name nulls last, p.email nulls last, p.id;
$$;

create function public.get_event_scope_rollup(
  p_event_id uuid, p_child_level text, p_allowed_roles text[] default null,
  p_scope_level text default null, p_scope_church_id text default null,
  -- Adds a row with an empty church_id for people who have no church at this level.
  p_include_unassigned boolean default false)
returns table(church_id text, church_name text, expected integer, attended integer)
language plpgsql stable security definer set search_path to 'public' as $$
#variable_conflict use_column
declare
  v_parents text[];
begin
  if not public.flc_is_signed_in() then
    raise exception 'identity_required' using errcode = '42501';
  end if;
  -- A member of two councils must not bring the other council's churches into this one's list.
  select array_agg(g.id) into v_parents
    from public.graph_churches g
   where g.id = p_scope_church_id
      or (p_scope_church_id is null and g.id in (
            select s.scope_church_id from public.event_scopes s where s.event_id = p_event_id
            union select e.scope_church_id from public.checkin_events e where e.id = p_event_id));

  return query
  with recursive inside(id, depth) as (
    select unnest(v_parents), 0
    union
    select g.id, inside.depth + 1
      from inside join public.graph_churches g on g.parent_id = inside.id where inside.depth < 8
  ),
  pop as (
    -- The same people, by the same rule, as the member list a row opens.
    select p.id, r.member_id is not null as present,
           coalesce(nullif(p.scope_ids -> p_child_level, '[]'::jsonb),
                    case when to_jsonb(p) ->> (p_child_level || '_id') is null then '[]'::jsonb
                         else jsonb_build_array(to_jsonb(p) ->> (p_child_level || '_id')) end) as child_ids,
           to_jsonb(p) ->> (p_child_level || '_id') as flat_id,
           to_jsonb(p) ->> (p_child_level || '_name') as flat_name
      from public.event_scope_members m
      join public.member_profiles p on p.id = m.member_id
      left join public.checkin_records r on r.event_id = p_event_id and r.member_id = p.id
     where m.event_id = p_event_id
       and (p_allowed_roles is null or p.roles && p_allowed_roles)
       and (p_scope_level is null or p_scope_church_id is null
            or coalesce(nullif(p.scope_ids -> p_scope_level, '[]'::jsonb),
                        jsonb_build_array(to_jsonb(p) ->> (p_scope_level || '_id'))) ? p_scope_church_id)
  ),
  placed as (
    select distinct pop.id, pop.present, c.id as child_id,
           coalesce(g.name, case when c.id = pop.flat_id then pop.flat_name end) as child_name
      from pop
      cross join lateral jsonb_array_elements_text(pop.child_ids) as c(id)
      left join public.graph_churches g on g.id = c.id
     where v_parents is null or g.id is null or g.id in (select inside.id from inside)
  )
  select x.church_id, x.church_name, x.expected, x.attended from (
    select placed.child_id as church_id, max(placed.child_name) as church_name,
           count(*)::int as expected, (count(*) filter (where placed.present))::int as attended
      from placed group by placed.child_id
    union all
    select '', null, count(*)::int, (count(*) filter (where pop.present))::int
      from pop
     where p_include_unassigned and not exists (select 1 from placed where placed.id = pop.id)
    having count(*) > 0
  ) x
  order by x.church_id = '', x.attended desc, x.expected desc, x.church_name nulls last;
end $$;
revoke all on function public.get_event_scope_rollup(uuid, text, text[], text, text, boolean) from public;
grant execute on function public.get_event_scope_rollup(uuid, text, text[], text, text, boolean) to anon, authenticated, service_role;

create or replace function public.face_kiosk_checkin(
  p_event_id uuid, p_template jsonb, p_lat double precision, p_lng double precision, p_fingerprint text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare
  v_ids    text[] := public.flc_caller_ids();
  v_event  public.checkin_events%rowtype;
  v_best   record;
  v_record public.checkin_records%rowtype;
  v_name   text;
begin
  if cardinality(v_ids) = 0 then return jsonb_build_object('ok', false, 'reason', 'identity_required'); end if;
  select * into v_event from public.checkin_events where id = p_event_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'event_not_found'); end if;
  -- Only the person who created the event checks others in by face, not every admin above it.
  if v_event.created_by_id is null or not (v_event.created_by_id = any(v_ids)) then return jsonb_build_object('ok', false, 'reason', 'forbidden'); end if;
  if v_event.status = 'PAUSED' then return jsonb_build_object('ok', false, 'reason', 'event_paused'); end if;
  if v_event.status = 'ENDED' or now() > v_event.ends_at then return jsonb_build_object('ok', false, 'reason', 'event_ended'); end if;
  if now() < v_event.starts_at - interval '1 hour' then return jsonb_build_object('ok', false, 'reason', 'not_started'); end if;
  if not ('BIOMETRIC' = any(v_event.allowed_check_in_methods)) then return jsonb_build_object('ok', false, 'reason', 'method_not_allowed'); end if;
  if p_lat is null or p_lng is null or not coalesce(public.point_in_event_geofence(p_event_id, p_lat, p_lng), false) then
    return jsonb_build_object('ok', false, 'reason', 'admin_outside_fence');
  end if;

  begin
    with scores as (
      select f.member_ids, min(m.member_id) as member_id,
             max(1 - (t.template <=> p_template::text::extensions.vector(128))) as score
        from public.event_scope_members m
        join public.member_profiles mp on mp.id = m.member_id and mp.is_active
        join public.member_faces f on f.member_ids @> array[m.member_id]
        join public.member_face_templates t on t.face_id = f.id
       where m.event_id = p_event_id
         and (v_event.scope_level = 'special_group' or public.roles_overlap_allowed(mp.roles, v_event.allowed_roles))
       group by f.id, f.member_ids)
    select *, lead(score) over (order by score desc) as next_score into v_best from scores order by score desc limit 1;
  exception when data_exception or invalid_text_representation then
    return jsonb_build_object('ok', false, 'reason', 'face_unclear');
  end;
  -- Stricter than on a phone, and never a guess between two people who look alike.
  if v_best.score is null or v_best.score = 'NaN' or v_best.score < 0.55 or v_best.score - coalesce(v_best.next_score, 0) < 0.08 then
    return jsonb_build_object('ok', false, 'reason', 'face_no_match');
  end if;

  select coalesce(nullif(trim(concat_ws(' ', first_name, last_name)), ''), id) into v_name
    from public.member_profiles where id = v_best.member_id;
  if exists (select 1 from public.checkin_records where event_id = p_event_id and member_id = any(v_best.member_ids)) then
    return jsonb_build_object('ok', true, 'reason', 'already_checked_in', 'member_name', v_name);
  end if;
  insert into public.checkin_records (event_id, member_id, member_name, member_role, member_unit_name,
    method, geo_verified, check_in_lat, check_in_lng, device_fingerprint, verified_by)
  select p_event_id, id, v_name, roles[1], coalesce(bacenta_name, governorship_name, council_name, stream_name),
         'BIOMETRIC', true, p_lat, p_lng, 'entrance:' || coalesce(p_fingerprint, v_ids[1]), 'entrance:' || v_ids[1]
    from public.member_profiles where id = v_best.member_id
  on conflict (event_id, member_id) do nothing
  returning * into v_record;
  return jsonb_build_object('ok', true, 'member_name', v_name,
    'reason', case when v_record.id is null then 'already_checked_in' end);
end $$;
