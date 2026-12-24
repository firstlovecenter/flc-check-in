-- Face check-in. Applied to production 2026-12-24. Rollback: supabase/rollbacks/20261224234824_face_checkin.down.sql
-- Replaces the phone-key biometric method (20261224194938).
--
-- The device turns a face into 128 numbers (a template); no photo is ever sent. Templates are
-- stored and compared only here, and no function returns one or a match score.
-- Match limits come from 2,320 public photos (LFW), 2.7 million different-person comparisons:
--   0.42 wrong match 1 in 10,800, genuine photo missed 3.3%   (own phone, one person)
--   0.55 wrong match 1 in 537,000, genuine photo missed 14%   (entrance tablet, whole roster)
-- Those photos are mostly not of African faces. Re-check both limits with our own members.

create extension if not exists vector with schema extensions;

create table public.member_faces (
  id           uuid primary key default gen_random_uuid(),
  member_ids   text[] not null check (cardinality(member_ids) > 0),
  consented_at timestamptz not null default now()
);
create index member_faces_members on public.member_faces using gin (member_ids);

create table public.member_face_templates (
  face_id  uuid not null references public.member_faces (id) on delete cascade,
  position smallint not null,
  template extensions.vector(128) not null,
  primary key (face_id, position)
);

create table public.face_attempts (
  member_id    text primary key,
  failures     int not null,
  window_start timestamptz not null
);

alter table public.member_faces enable row level security;
alter table public.member_face_templates enable row level security;
alter table public.face_attempts enable row level security;
revoke all on public.member_faces, public.member_face_templates, public.face_attempts from public, anon, authenticated;

create function public.face_status()
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare v_ids text[] := public.flc_caller_ids();
begin
  if cardinality(v_ids) = 0 then return jsonb_build_object('ok', false, 'reason', 'identity_required'); end if;
  return jsonb_build_object('ok', true, 'registered', exists (select 1 from public.member_faces where member_ids && v_ids));
end $$;

-- Only an admin over one of the member's churches may clear a saved face, and never their own:
-- otherwise a leader could swap in someone else's. Denomination admins have nobody above them.
create function public.face_delete(p_member_id text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  v_ids    text[] := public.flc_caller_ids();
  v_scopes jsonb := coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb -> 'flc_scopes', '{}'::jsonb);
begin
  if cardinality(v_ids) = 0 then return jsonb_build_object('ok', false, 'reason', 'identity_required'); end if;
  if not public.flc_caller_is_denomination_admin() then
    if p_member_id = any(v_ids)
       or exists (select 1 from public.member_faces where member_ids @> array[p_member_id] and member_ids && v_ids) then
      return jsonb_build_object('ok', false, 'reason', 'own_face');
    end if;
    if not exists (
      select 1 from public.member_profiles p, jsonb_each_text(v_scopes) hat
       where p.id = p_member_id and hat.value = 'admin'
         and p.scope_ids -> split_part(hat.key, ':', 1) @> to_jsonb(substr(hat.key, strpos(hat.key, ':') + 1))) then
      return jsonb_build_object('ok', false, 'reason', 'not_your_member');
    end if;
  end if;
  delete from public.member_faces where member_ids @> array[p_member_id];
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_saved_face'); end if;
  insert into public.audit_log (action, actor_id, actor_name, target_id, target_name)
  values ('face.clear', v_ids[1],
    (select nullif(trim(concat_ws(' ', first_name, last_name)), '') from public.member_profiles where id = any(v_ids) limit 1),
    p_member_id,
    (select nullif(trim(concat_ws(' ', first_name, last_name)), '') from public.member_profiles where id = p_member_id));
  return jsonb_build_object('ok', true);
end $$;

-- p_templates: 3 to 5 scans from one setup, each 128 numbers, straight ahead first.
create function public.face_enrol(p_templates jsonb, p_consent boolean)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare
  v_ids  text[] := public.flc_caller_ids();
  v_face uuid;
  v_t    extensions.vector(128)[];
begin
  if cardinality(v_ids) = 0 then return jsonb_build_object('ok', false, 'reason', 'identity_required'); end if;
  if p_consent is not true then return jsonb_build_object('ok', false, 'reason', 'consent_required'); end if;
  begin
    if jsonb_array_length(p_templates) not between 3 and 5 then raise data_exception; end if;
    select array_agg(value::text::extensions.vector(128)) into v_t from jsonb_array_elements(p_templates);
  exception when data_exception or invalid_text_representation or invalid_parameter_value then
    return jsonb_build_object('ok', false, 'reason', 'face_unclear');
  end;
  -- Every scan must be the same person as the first. The upper bound rejects blank scans: their score is NaN, which
  -- Postgres sorts above every number.
  if exists (select 1 from unnest(v_t) t
              where not coalesce(1 - (v_t[1] <=> t) between 0.42 and 1.001, false)) then
    return jsonb_build_object('ok', false, 'reason', 'face_unclear');
  end if;
  perform pg_advisory_xact_lock(hashtextextended('member_faces:' || v_ids[1], 0));
  -- Swapping in a different face needs a deletion first.
  if exists (select 1 from public.member_faces where member_ids && v_ids) then
    return jsonb_build_object('ok', false, 'reason', 'face_already_set');
  end if;
  insert into public.member_faces (member_ids) values (v_ids) returning id into v_face;
  insert into public.member_face_templates select v_face, n, t from unnest(v_t) with ordinality u(t, n);
  return jsonb_build_object('ok', true);
end $$;

-- Own phone: is this the signed-in person? submit_checkin then applies every usual rule.
create function public.face_checkin(
  p_event_id uuid, p_member_id text, p_member_name text, p_member_role text, p_member_unit text,
  p_template jsonb, p_lat double precision, p_lng double precision, p_fingerprint text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare
  v_ids      text[] := public.flc_caller_ids();
  v_score    double precision;
  v_failures int;
begin
  if cardinality(v_ids) = 0 then return jsonb_build_object('ok', false, 'reason', 'identity_required'); end if;
  if p_member_id is null or not (p_member_id = any(v_ids)) then
    return jsonb_build_object('ok', false, 'reason', 'identity_mismatch');
  end if;
  insert into public.face_attempts values (v_ids[1], 0, now())
  on conflict (member_id) do update set
    failures     = case when face_attempts.window_start < now() - interval '5 minutes' then 0 else face_attempts.failures end,
    window_start = case when face_attempts.window_start < now() - interval '5 minutes' then now() else face_attempts.window_start end
  returning failures into v_failures;
  if v_failures >= 10 then return jsonb_build_object('ok', false, 'reason', 'face_locked'); end if;

  begin
    select max(1 - (t.template <=> p_template::text::extensions.vector(128))) into v_score
      from public.member_faces f join public.member_face_templates t on t.face_id = f.id
     where f.member_ids && v_ids;
  exception when data_exception or invalid_text_representation then
    return jsonb_build_object('ok', false, 'reason', 'face_unclear');
  end;
  if v_score is null then return jsonb_build_object('ok', false, 'reason', 'face_not_set_up'); end if;
  if v_score = 'NaN' or v_score < 0.42 then
    update public.face_attempts set failures = failures + 1 where member_id = v_ids[1];
    return jsonb_build_object('ok', false, 'reason', 'face_no_match');
  end if;
  delete from public.face_attempts where member_id = v_ids[1];

  insert into public.biometric_claims (event_id, member_id, device_fingerprint, expires_at)
  select id, p_member_id, p_fingerprint, now() + interval '60 seconds' from public.checkin_events where id = p_event_id
  on conflict (event_id, member_id) do update
    set device_fingerprint = excluded.device_fingerprint, expires_at = excluded.expires_at;
  return public.submit_checkin(p_event_id, p_member_id, p_member_name, p_member_role, p_member_unit,
    'BIOMETRIC', p_lat, p_lng, p_fingerprint);
end $$;

-- Entrance tablet, signed in as someone who manages the event: who on the roster is this?
create function public.face_kiosk_checkin(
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

revoke all on function public.face_status(), public.face_delete(text), public.face_enrol(jsonb, boolean),
  public.face_checkin(uuid, text, text, text, text, jsonb, double precision, double precision, text),
  public.face_kiosk_checkin(uuid, jsonb, double precision, double precision, text) from public;
grant execute on function public.face_status(), public.face_delete(text), public.face_enrol(jsonb, boolean),
  public.face_checkin(uuid, text, text, text, text, jsonb, double precision, double precision, text),
  public.face_kiosk_checkin(uuid, jsonb, double precision, double precision, text) to anon, authenticated, service_role;

-- The phone-key method can no longer check anyone in. submit_checkin keeps using biometric_claims.
drop function public.biometric_challenge(uuid, text);
drop function public.biometric_status(text);
drop function public.biometric_accept(text[], uuid, text, text, text, text, text);
drop table public.biometric_keys, public.biometric_challenges;
