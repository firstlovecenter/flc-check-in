-- 050: Server-side building blocks for locking events, rosters and
-- profiles. Additive: no existing client changes behaviour.
--
-- Applied to production 2026-12-24. Next: release clients, then drafts 049, 051 and 052.
-- Rollback: supabase/rollbacks/20261224150700_admin_write_rpcs.down.sql

do $$
begin
  if to_regprocedure('public.flc_caller_manages_event(uuid)') is null then
    raise exception '050 requires 048_checkin_identity_observe';
  end if;
end $$;


-- ─── 1. Questions about the caller ──────────────────────────────────────────
-- Answered from flc-token-exchange claims only, never from member_profiles,
-- which clients could write until 051.
create or replace function public.flc_is_signed_in()
returns boolean
language sql
stable
security definer
set search_path = public
as $$ select cardinality(public.flc_caller_ids()) > 0 $$;

create or replace function public.flc_caller_is_denomination_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.flc_is_signed_in()
     and coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb
                  -> 'flc_roles', '[]'::jsonb) ? 'adminDenomination'
$$;

-- May the caller hold an event for this church? Mirrors canCreateMeetings() and
-- getCreatorScopes(): admins and leaders, governorship and up, for their own
-- church or one beneath it. Special groups belong to denomination admins.
create or replace function public.flc_caller_can_create_for(p_level text, p_church_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.flc_caller_is_denomination_admin()
      or (public.flc_is_signed_in()
          and p_level is distinct from 'special_group'
          and exists (
            select 1
              from jsonb_object_keys(coalesce(
                     nullif(current_setting('request.jwt.claims', true), '')::jsonb
                     -> 'flc_scopes', '{}'::jsonb)) as hat(key)
             where split_part(key, ':', 1) <> 'bacenta'
               and (key = p_level || ':' || p_church_id
                    or exists (
                      select 1 from public.graph_churches g
                       where g.id = p_church_id and g.level = p_level
                         and g.removed_at is null
                         and substr(key, strpos(key, ':') + 1) = any(g.path)))))
$$;

-- Managers, plus the creator, who must be able to finish setting up the event
-- (roster, extra churches) even when they created it as a leader.
create or replace function public.flc_caller_can_edit_event(p_event_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.flc_is_signed_in()
     and (exists (select 1 from public.checkin_events
                   where id = p_event_id and created_by_id = any(public.flc_caller_ids()))
          or public.flc_caller_manages_event(p_event_id))
$$;

-- Policies run as the caller, so the caller needs EXECUTE. Each function only
-- tells callers about themselves.
revoke execute on function public.flc_is_signed_in(), public.flc_caller_is_denomination_admin(),
  public.flc_caller_can_create_for(text, text), public.flc_caller_can_edit_event(uuid) from public;
grant execute on function public.flc_caller_ids(), public.flc_is_signed_in(),
  public.flc_caller_is_denomination_admin(), public.flc_caller_can_create_for(text, text),
  public.flc_caller_can_edit_event(uuid), public.flc_caller_manages_event(uuid)
  to anon, authenticated, service_role;


-- ─── 2. A member's own profile row ──────────────────────────────────────────
-- Tree sync rebuilds profiles for everyone with a role every 15 minutes. What
-- it cannot create is the row keyed by an auth id that differs from the graph
-- id, which links that login to its roster entry through the email. So: email
-- and leader/admin roles come from the token, churches from the synced row, and
-- only the display fields from the client.
create or replace function public.sync_own_profile(p_display jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  c_structural constant text :=
    '^(leader|admin)(Bacenta|Governorship|Council|Stream|Campus|Oversight|Denomination)$';
  v_claims jsonb := nullif(current_setting('request.jwt.claims', true), '')::jsonb;
  v_id     text;
  v_graph  text;
  v_roles  text[];
  v_src    public.member_profiles%rowtype;
begin
  if not public.flc_is_signed_in() then
    return jsonb_build_object('ok', false, 'reason', 'identity_required');
  end if;
  v_id    := v_claims ->> 'sub';
  v_graph := coalesce(nullif(v_claims ->> 'graph_member_id', ''), v_id);
  select coalesce(array_agg(r), '{}') into v_roles
    from jsonb_array_elements_text(coalesce(v_claims -> 'flc_roles', '[]'::jsonb)) r
   where r ~ c_structural;
  select * into v_src from public.member_profiles where id = v_graph;

  insert into public.member_profiles as p (
    id, email, title, first_name, last_name, phone, picture_url, roles, is_active,
    bacenta_id, bacenta_name, governorship_id, governorship_name, council_id, council_name,
    stream_id, stream_name, campus_id, campus_name, oversight_id, oversight_name,
    denomination_id, denomination_name, scope_ids, scope_paths, updated_at)
  values (
    v_id, nullif(v_claims ->> 'email', ''),
    coalesce(v_src.title,       nullif(left(p_display ->> 'title', 80), '')),
    coalesce(v_src.first_name,  nullif(left(p_display ->> 'first_name', 120), '')),
    coalesce(v_src.last_name,   nullif(left(p_display ->> 'last_name', 120), '')),
    coalesce(v_src.phone,       nullif(left(p_display ->> 'phone', 40), '')),
    coalesce(v_src.picture_url, nullif(left(p_display ->> 'picture_url', 2000), '')),
    v_roles, cardinality(v_roles) > 0,
    v_src.bacenta_id, v_src.bacenta_name, v_src.governorship_id, v_src.governorship_name,
    v_src.council_id, v_src.council_name, v_src.stream_id, v_src.stream_name,
    v_src.campus_id, v_src.campus_name, v_src.oversight_id, v_src.oversight_name,
    v_src.denomination_id, v_src.denomination_name, v_src.scope_ids, v_src.scope_paths, now())
  on conflict (id) do update set
    email       = coalesce(excluded.email, p.email),
    title       = coalesce(excluded.title, p.title),
    first_name  = coalesce(excluded.first_name, p.first_name),
    last_name   = coalesce(excluded.last_name, p.last_name),
    phone       = coalesce(excluded.phone, p.phone),
    picture_url = coalesce(excluded.picture_url, p.picture_url),
    roles       = excluded.roles
                  || array(select r from unnest(p.roles) r where r !~ c_structural),
    is_active   = excluded.is_active,
    bacenta_id        = coalesce(excluded.bacenta_id, p.bacenta_id),
    bacenta_name      = coalesce(excluded.bacenta_name, p.bacenta_name),
    governorship_id   = coalesce(excluded.governorship_id, p.governorship_id),
    governorship_name = coalesce(excluded.governorship_name, p.governorship_name),
    council_id        = coalesce(excluded.council_id, p.council_id),
    council_name      = coalesce(excluded.council_name, p.council_name),
    stream_id         = coalesce(excluded.stream_id, p.stream_id),
    stream_name       = coalesce(excluded.stream_name, p.stream_name),
    campus_id         = coalesce(excluded.campus_id, p.campus_id),
    campus_name       = coalesce(excluded.campus_name, p.campus_name),
    oversight_id      = coalesce(excluded.oversight_id, p.oversight_id),
    oversight_name    = coalesce(excluded.oversight_name, p.oversight_name),
    denomination_id   = coalesce(excluded.denomination_id, p.denomination_id),
    denomination_name = coalesce(excluded.denomination_name, p.denomination_name),
    scope_ids         = coalesce(excluded.scope_ids, p.scope_ids),
    scope_paths       = coalesce(excluded.scope_paths, p.scope_paths),
    updated_at  = now();
  return jsonb_build_object('ok', true);
end;
$$;
revoke execute on function public.sync_own_profile(jsonb) from public;
grant execute on function public.sync_own_profile(jsonb) to anon, authenticated, service_role;


-- ─── 3. Church tree reads come from the synced tree ─────────────────────────
-- church_hierarchy was filled by browsers. 051 stops that, so it would go
-- stale; graph_churches (046) is authoritative. The old walk stays as the
-- fallback for a church the sync has not seen.
do $$
begin
  if to_regprocedure('public.get_descendant_scopes_cached(text,text)') is null then
    alter function public.get_descendant_scopes(text, text) rename to get_descendant_scopes_cached;
    alter function public.get_ancestor_scopes(text, text) rename to get_ancestor_scopes_cached;
  end if;
end $$;

create or replace function public.get_descendant_scopes(p_level text, p_id text)
returns table (level text, id text, name text, parent_id text)
language plpgsql
stable
security definer
set search_path = public
as $$
#variable_conflict use_column
begin
  if exists (select 1 from graph_churches g where g.id = p_id and g.level = p_level and g.removed_at is null) then
    return query select g.level, g.id, g.name, g.parent_id from graph_churches g
                  where g.removed_at is null and g.path @> array[p_id];
  else
    return query select * from get_descendant_scopes_cached(p_level, p_id);
  end if;
end;
$$;

create or replace function public.get_ancestor_scopes(p_level text, p_id text)
returns table (level text, id text, name text, parent_id text)
language plpgsql
stable
security definer
set search_path = public
as $$
#variable_conflict use_column
begin
  if exists (select 1 from graph_churches g where g.id = p_id and g.level = p_level and g.removed_at is null) then
    return query
      select a.level, a.id, a.name, a.parent_id
        from graph_churches g join graph_churches a on a.id = any(g.path)
       where g.id = p_id
       order by array_position(
         array['denomination','oversight','campus','stream','council','governorship','bacenta'], a.level);
  else
    return query select * from get_ancestor_scopes_cached(p_level, p_id);
  end if;
end;
$$;
grant execute on function public.get_descendant_scopes(text, text),
  public.get_ancestor_scopes(text, text) to anon, authenticated, service_role;


-- ─── 4. Venue screens get codes, not the secret ─────────────────────────────
-- get_event_display_secret hands any caller the key to every past and future
-- code of an event. This returns only codes for the next two minutes, and only
-- to: a venue screen opened from a display link, someone who can edit the
-- event, or (PIN only) an eligible attendee standing inside the geofence.
create table if not exists public.event_display_links (
  event_id   uuid primary key references public.checkin_events(id) on delete cascade,
  token_hash bytea not null,
  created_by text not null,
  created_at timestamptz not null default now()
);
alter table public.event_display_links enable row level security;
revoke all on public.event_display_links from public, anon, authenticated;

-- One link per event: a new one switches off the previous, which is also how a
-- leaked link is revoked. It stops working when the event ends.
create or replace function public.create_event_display_link(p_event_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  if not public.flc_is_signed_in() then
    return jsonb_build_object('ok', false, 'reason', 'identity_required');
  end if;
  if not public.flc_caller_can_edit_event(p_event_id) then
    return jsonb_build_object('ok', false, 'reason', 'forbidden');
  end if;
  insert into public.event_display_links (event_id, token_hash, created_by)
  values (p_event_id, extensions.digest(v_token, 'sha256'), (public.flc_caller_ids())[1])
  on conflict (event_id) do update
    set token_hash = excluded.token_hash, created_by = excluded.created_by, created_at = now();
  return jsonb_build_object('ok', true, 'token', v_token);
end;
$$;
revoke execute on function public.create_event_display_link(uuid) from public;
grant execute on function public.create_event_display_link(uuid) to anon, authenticated, service_role;

create or replace function public.get_event_display_codes(
  p_event_id uuid,
  p_token    text default null,
  p_lat      double precision default null,
  p_lng      double precision default null
) returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  v_event  public.checkin_events%rowtype;
  v_epoch  bigint := floor(extract(epoch from now()));
  v_screen boolean;
  v_roles  text[];
  v_found  text;
  v_qr     jsonb := '[]'::jsonb;
  v_pin    jsonb := '[]'::jsonb;
begin
  select * into v_event from public.checkin_events where id = p_event_id;
  if not found then
    return jsonb_build_object('ok', false, 'reason', 'event_not_found');
  end if;

  v_screen := (p_token is not null and exists (
                 select 1 from public.event_display_links
                  where event_id = p_event_id
                    and token_hash = extensions.digest(p_token, 'sha256')))
              or public.flc_caller_can_edit_event(p_event_id);

  if not v_screen then
    if not public.flc_is_signed_in() then
      return jsonb_build_object('ok', false, 'reason',
        case when p_token is null then 'identity_required' else 'forbidden' end);
    end if;
    select snapshot_member_id, profile_roles into v_found, v_roles
      from public.resolve_event_snapshot_member(p_event_id, public.flc_caller_ids(), null);
    if v_found is null
       or not (v_event.scope_level = 'special_group'
               or public.roles_overlap_allowed(v_roles, v_event.allowed_roles)) then
      return jsonb_build_object('ok', false, 'reason', 'forbidden');
    end if;
    if p_lat is null or p_lng is null
       or not coalesce(public.point_in_event_geofence(p_event_id, p_lat, p_lng), false) then
      return jsonb_build_object('ok', false, 'reason', 'outside_fence');
    end if;
  end if;

  if v_event.status <> 'ACTIVE' or now() > v_event.ends_at
     or now() < v_event.starts_at - interval '1 hour' then
    return jsonb_build_object('ok', false, 'reason', 'event_not_open');
  end if;

  -- Same derivations as submit_checkin: QR per 60 s, PIN per 15 s.
  if v_screen and 'QR' = any(v_event.allowed_check_in_methods) then
    select jsonb_agg(jsonb_build_object('bucket', b, 'value',
             p_event_id::text || ':' || b || ':' || encode(extensions.hmac(
               convert_to(p_event_id::text || ':' || b, 'UTF8'), v_event.qr_secret, 'sha256'), 'hex'))
             order by b)
      into v_qr from generate_series(v_epoch / 60, v_epoch / 60 + 1) b;
  end if;
  if 'PIN' = any(v_event.allowed_check_in_methods) then
    select jsonb_agg(jsonb_build_object('bucket', b, 'value',
             lpad(((('x' || right(encode(extensions.hmac(
               convert_to(p_event_id::text || ':' || b, 'UTF8'), v_event.qr_secret, 'sha256'), 'hex'), 8)
             )::bit(32)::bigint) % 1000000)::text, 6, '0')) order by b)
      into v_pin from generate_series(v_epoch / 15, v_epoch / 15 + 7) b;
  end if;

  return jsonb_build_object('ok', true, 'server_time', extract(epoch from now()),
    'qr', v_qr, 'pin', v_pin,
    'event', jsonb_build_object('id', v_event.id, 'name', v_event.name, 'status', v_event.status,
      'scope_level', v_event.scope_level, 'scope_church_name', v_event.scope_church_name,
      'starts_at', v_event.starts_at, 'ends_at', v_event.ends_at,
      'allowed_check_in_methods', v_event.allowed_check_in_methods));
end;
$$;
revoke execute on function public.get_event_display_codes(uuid, text, double precision, double precision) from public;
grant execute on function public.get_event_display_codes(uuid, text, double precision, double precision)
  to anon, authenticated, service_role;
