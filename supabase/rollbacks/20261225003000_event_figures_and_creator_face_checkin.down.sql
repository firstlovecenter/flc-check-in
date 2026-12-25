-- Undoes 20261225003000_event_figures_and_creator_face_checkin.sql.
create or replace function public.get_event_dashboard_stats(
  p_event_id uuid,
  p_member_ids text[] default null,
  p_total_expected int default null,
  p_allowed_roles text[] default null,
  p_not_started boolean default false,
  p_viewer_member_ids text[] default '{}'
)
returns table (
  attended int,
  absent int,
  viewer_checked_in boolean,
  updated_at timestamptz
)
language sql
stable
set search_path = public
as $$
  with population as (
    select distinct u.member_id
    from unnest(coalesce(p_member_ids, '{}')) as u(member_id)
    where p_member_ids is not null and array_length(p_member_ids, 1) is not null
    union all
    select m.member_id
    from public.event_scope_members m
    where (p_member_ids is null or array_length(p_member_ids, 1) is null)
      and m.event_id = p_event_id
      and (
        p_allowed_roles is null
        or exists (
          select 1 from public.member_profiles p
          where p.id = m.member_id
            and p.roles && p_allowed_roles
        )
      )
  ),
  counts as (
    select
      count(*)::int as total,
      count(*) filter (where exists (
        select 1 from public.checkin_records r
        where r.event_id = p_event_id
          and r.member_id = pop.member_id
      ))::int as attended
    from population pop
  )
  select
    counts.attended,
    case
      when p_not_started then 0
      else greatest(0, counts.total - counts.attended)
    end as absent,
    exists (
      select 1
      from public.checkin_records r
      where r.event_id = p_event_id
        and r.member_id = any(coalesce(p_viewer_member_ids, '{}'))
    ) as viewer_checked_in,
    now() as updated_at
  from counts;
$$;
alter function public.get_event_dashboard_stats(uuid, text[], integer, text[], boolean, text[]) security invoker;

drop function public.get_event_scope_rollup(uuid, text, text[], text, text, boolean);
create or replace function public.get_event_scope_rollup(
  p_event_id      uuid,
  p_child_level   text,
  p_allowed_roles text[] default null
)
returns table (church_id text, church_name text, expected int, attended int)
language sql
stable
security definer
set search_path = public
as $$
  with pop as (
    select
      p.id,
      coalesce(
        -- scope_ids is authoritative; a member may appear under several ids at
        -- one level, so take the first deterministically.
        (select jsonb_array_elements_text(p.scope_ids -> p_child_level) limit 1),
        case p_child_level
          when 'bacenta'      then p.bacenta_id
          when 'governorship' then p.governorship_id
          when 'council'      then p.council_id
          when 'stream'       then p.stream_id
          when 'campus'       then p.campus_id
          when 'oversight'    then p.oversight_id
          when 'denomination' then p.denomination_id
        end
      ) as child_id,
      case p_child_level
        when 'bacenta'      then p.bacenta_name
        when 'governorship' then p.governorship_name
        when 'council'      then p.council_name
        when 'stream'       then p.stream_name
        when 'campus'       then p.campus_name
        when 'oversight'    then p.oversight_name
        when 'denomination' then p.denomination_name
      end as child_name
    from public.event_scope_members esm
    join public.member_profiles p on p.id = esm.member_id
    where esm.event_id = p_event_id
      and p.is_active
      and (p_allowed_roles is null or p.roles && p_allowed_roles)
  )
  select
    pop.child_id                                   as church_id,
    max(pop.child_name)                            as church_name,
    count(*)::int                                  as expected,
    count(*) filter (where exists (
      select 1 from public.checkin_records r
       where r.event_id = p_event_id and r.member_id = pop.id
    ))::int                                        as attended
  from pop
  where pop.child_id is not null
  group by pop.child_id
  order by attended desc, expected desc, max(pop.child_name) nulls last;
$$;
grant execute on function public.get_event_scope_rollup(uuid, text, text[]) to anon, authenticated, service_role;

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
  if not public.flc_caller_manages_event(p_event_id) then return jsonb_build_object('ok', false, 'reason', 'forbidden'); end if;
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
      or coalesce(p.scope_ids -> p_scope_level, '[]'::jsonb) @> to_jsonb(p_scope_church_id)
      or (
        case p_scope_level
          when 'bacenta'      then p.bacenta_id
          when 'governorship' then p.governorship_id
          when 'council'      then p.council_id
          when 'stream'       then p.stream_id
          when 'campus'       then p.campus_id
          when 'oversight'    then p.oversight_id
          when 'denomination' then p.denomination_id
        end
      ) = p_scope_church_id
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
