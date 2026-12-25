-- One phone per person. The first successful check-in on someone's own phone ties the two together;
-- after that no other phone can check them in, and that phone can check in nobody else. An admin
-- releases the phone when its owner changes it. Check-ins that an admin does for others are not affected.

create table public.member_devices (
  id         uuid primary key default gen_random_uuid(),
  member_ids text[] not null,        -- both ids of the person (auth and graph), as in member_faces
  device     text not null unique,   -- 'app:…' from the native apps, a bare hash from the website
  bound_at   timestamptz not null default now()
);
create index member_devices_member_ids_idx on public.member_devices using gin (member_ids);
alter table public.member_devices enable row level security;
revoke all on public.member_devices from public, anon, authenticated;

-- Null when this person may check in on this phone, otherwise the refusal.
create function public.device_refusal(p_ids text[], p_device text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare
  v_owner public.member_devices%rowtype;
  v_mine  public.member_devices%rowtype;
begin
  if coalesce(p_device, '') = '' then return jsonb_build_object('ok', false, 'reason', 'phone_unknown'); end if;
  -- Two check-ins at once must not both find the phone, or the person, free.
  perform pg_advisory_xact_lock(hashtextextended('device_of:' || p_ids[1], 0));
  perform pg_advisory_xact_lock(hashtextextended('device:' || p_device, 0));

  select * into v_owner from public.member_devices where device = p_device;
  if found then
    if v_owner.member_ids && p_ids then return null; end if;
    return jsonb_build_object('ok', false, 'reason', 'phone_of_other', 'claimed_by_name',
      (select nullif(trim(concat_ws(' ', title, first_name, last_name)), '')
         from public.member_profiles where id = any(v_owner.member_ids) limit 1));
  end if;
  select * into v_mine from public.member_devices where member_ids && p_ids limit 1;
  -- Someone who used the website may move to an app without an admin, but not back or to another app.
  if not found or (v_mine.device not like 'app:%' and p_device like 'app:%') then return null; end if;
  return jsonb_build_object('ok', false, 'reason', 'phone_not_yours');
end $$;

create function public.device_bind(p_ids text[], p_device text)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  update public.member_devices set
      bound_at   = case when device = p_device then bound_at else now() end,
      device     = p_device,
      member_ids = (select array_agg(distinct x) from unnest(member_ids || p_ids) x)
   where member_ids && p_ids and (device <> p_device or not member_ids @> p_ids);
  if not exists (select 1 from public.member_devices where member_ids && p_ids) then
    insert into public.member_devices (member_ids, device) values (p_ids, p_device);
  end if;
end $$;
revoke all on function public.device_refusal(text[], text), public.device_bind(text[], text) from public, anon, authenticated;

create or replace function public.submit_checkin(
  p_event_id uuid, p_member_id text, p_member_name text, p_member_role text, p_member_unit text, p_method text,
  p_lat double precision, p_lng double precision, p_fingerprint text, p_qr_token text default null, p_pin_plain text default null)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare
  v_ids      text[] := public.flc_caller_ids();
  v_existing public.checkin_records%rowtype;
  v_result   jsonb;
begin
  if cardinality(v_ids) = 0 then
    raise log 'checkin_identity outcome=identity_required event=%', p_event_id;
    return jsonb_build_object('ok', false, 'reason', 'identity_required');
  end if;
  if p_member_id is null or not (p_member_id = any(v_ids)) then
    raise log 'checkin_identity outcome=identity_mismatch event=%', p_event_id;
    return jsonb_build_object('ok', false, 'reason', 'identity_mismatch');
  end if;

  if p_lat is null or p_lng is null then
    return jsonb_build_object('ok', false, 'reason', 'outside_fence');
  end if;

  -- One person can hold two ids (auth and graph). A record under either one
  -- means they are already present.
  select * into v_existing from public.checkin_records
   where event_id = p_event_id and member_id = any(v_ids) limit 1;
  if found then
    return jsonb_build_object('ok', true, 'reason', 'already_checked_in',
      'record', jsonb_build_object('id', v_existing.id,
        'is_late', v_existing.is_late, 'method', v_existing.method));
  end if;

  v_result := public.device_refusal(v_ids, p_fingerprint);
  if v_result is not null then return v_result; end if;

  v_result := public.submit_checkin_pin_limited(
    p_event_id, p_member_id, p_member_name, p_member_role, p_member_unit,
    p_method, p_lat, p_lng, p_fingerprint, p_qr_token, p_pin_plain);
  if (v_result ->> 'ok')::boolean then perform public.device_bind(v_ids, p_fingerprint); end if;
  return v_result;
end $$;

-- For admins: same people as face_delete.
create function public.device_release(p_member_id text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  v_ids    text[] := public.flc_caller_ids();
  v_scopes jsonb := coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb -> 'flc_scopes', '{}'::jsonb);
begin
  if cardinality(v_ids) = 0 then return jsonb_build_object('ok', false, 'reason', 'identity_required'); end if;
  if not public.flc_caller_is_denomination_admin() then
    if p_member_id = any(v_ids)
       or exists (select 1 from public.member_devices where member_ids @> array[p_member_id] and member_ids && v_ids) then
      return jsonb_build_object('ok', false, 'reason', 'phone_own');
    end if;
    if not exists (
      select 1 from public.member_profiles p, jsonb_each_text(v_scopes) hat
       where p.id = p_member_id and hat.value = 'admin'
         and p.scope_ids -> split_part(hat.key, ':', 1) @> to_jsonb(substr(hat.key, strpos(hat.key, ':') + 1))) then
      return jsonb_build_object('ok', false, 'reason', 'phone_not_your_member');
    end if;
  end if;
  delete from public.member_devices where member_ids @> array[p_member_id];
  if not found then return jsonb_build_object('ok', false, 'reason', 'phone_none'); end if;
  insert into public.audit_log (action, actor_id, actor_name, target_id, target_name)
  values ('device.release', v_ids[1],
    (select nullif(trim(concat_ws(' ', first_name, last_name)), '') from public.member_profiles where id = any(v_ids) limit 1),
    p_member_id,
    (select nullif(trim(concat_ws(' ', first_name, last_name)), '') from public.member_profiles where id = p_member_id));
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.device_release(text) from public;
grant execute on function public.device_release(text) to anon, authenticated, service_role;
