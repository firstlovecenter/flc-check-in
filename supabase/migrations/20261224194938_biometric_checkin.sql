-- Biometric check-in (Face ID / fingerprint).
-- Applied to production 2026-12-24. Rollback: supabase/rollbacks/20261224194938_biometric_checkin.down.sql
--
-- The phone matches the face or finger itself. A match unlocks a private key in its secure chip,
-- which signs a one-time challenge; the biometric-checkin edge function verifies that signature
-- and calls biometric_accept, which leaves a claim that submit_checkin uses up. No face or
-- fingerprint data ever reaches this database, only public keys.

create table public.biometric_keys (
  id                 uuid primary key default gen_random_uuid(),
  member_ids         text[] not null check (cardinality(member_ids) > 0),
  device_fingerprint text not null,
  public_key         text not null,
  platform           text,
  created_at         timestamptz not null default now(),
  last_used_at       timestamptz not null default now(),
  revoked_at         timestamptz
);
comment on table public.biometric_keys is
  'Phones registered for biometric check-in. One active phone per member and one member per phone; replaced rows are kept with revoked_at.';
create unique index biometric_keys_active_device on public.biometric_keys (device_fingerprint) where revoked_at is null;
create index biometric_keys_members on public.biometric_keys using gin (member_ids) where revoked_at is null;

create table public.biometric_challenges (
  member_id          text primary key,
  event_id           uuid references public.checkin_events (id) on delete cascade, -- null: setting up, not checking in
  device_fingerprint text not null,
  nonce              text not null,
  expires_at         timestamptz not null
);
create index biometric_challenges_event on public.biometric_challenges (event_id);

create table public.biometric_claims (
  event_id           uuid not null references public.checkin_events (id) on delete cascade,
  member_id          text not null,
  device_fingerprint text not null,
  expires_at         timestamptz not null,
  primary key (event_id, member_id)
);

alter table public.biometric_keys enable row level security;
alter table public.biometric_challenges enable row level security;
alter table public.biometric_claims enable row level security;
revoke all on public.biometric_keys, public.biometric_challenges, public.biometric_claims from public, anon, authenticated;

-- Step 1, called by the app: a one-time code for this member, event and phone.
-- Without an event it is for setting up biometrics after sign-in.
create function public.biometric_challenge(p_event_id uuid, p_fingerprint text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare
  v_ids     text[] := public.flc_caller_ids();
  v_methods text[];
  v_nonce   text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  if cardinality(v_ids) = 0 then
    return jsonb_build_object('ok', false, 'reason', 'identity_required');
  end if;
  if coalesce(length(p_fingerprint), 0) < 16 then
    return jsonb_build_object('ok', false, 'reason', 'biometric_failed');
  end if;
  if p_event_id is not null then
    select allowed_check_in_methods into v_methods from public.checkin_events where id = p_event_id;
    if not found then
      return jsonb_build_object('ok', false, 'reason', 'event_not_found');
    end if;
    if not ('BIOMETRIC' = any(v_methods)) then
      return jsonb_build_object('ok', false, 'reason', 'method_not_allowed');
    end if;
  end if;
  insert into public.biometric_challenges as c (member_id, event_id, device_fingerprint, nonce, expires_at)
  values (v_ids[1], p_event_id, p_fingerprint, v_nonce, now() + interval '2 minutes')
  on conflict (member_id) do update
    set event_id = excluded.event_id, device_fingerprint = excluded.device_fingerprint,
        nonce = excluded.nonce, expires_at = excluded.expires_at;
  return jsonb_build_object('ok', true, 'nonce', v_nonce);
end $$;
revoke all on function public.biometric_challenge(uuid, text) from public;
grant execute on function public.biometric_challenge(uuid, text) to anon, authenticated, service_role;

-- Whether this phone is set up, so the app knows whether to offer it.
create function public.biometric_status(p_fingerprint text)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare
  v_ids text[] := public.flc_caller_ids();
begin
  if cardinality(v_ids) = 0 then
    return jsonb_build_object('ok', false, 'reason', 'identity_required');
  end if;
  return (
    select jsonb_build_object(
      'ok', true,
      'registered',   coalesce(bool_or(member_ids && v_ids and device_fingerprint = p_fingerprint), false),
      'other_phone',  coalesce(bool_or(member_ids && v_ids and device_fingerprint <> p_fingerprint), false),
      'other_member', coalesce(bool_or(not (member_ids && v_ids)), false))
    from public.biometric_keys
    where revoked_at is null and (member_ids && v_ids or device_fingerprint = p_fingerprint));
end $$;
revoke all on function public.biometric_status(text) from public;
grant execute on function public.biometric_status(text) to anon, authenticated, service_role;

-- Step 2, called only by the edge function, after it has verified the signature.
-- Registers the phone; with an event, it also leaves the claim that submit_checkin uses.
create function public.biometric_accept(
  p_member_ids text[], p_event_id uuid, p_member_id text, p_nonce text,
  p_fingerprint text, p_public_key text, p_platform text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  v_key public.biometric_keys%rowtype;
begin
  if p_member_id is null or not (p_member_id = any(p_member_ids)) then
    return jsonb_build_object('ok', false, 'reason', 'identity_mismatch');
  end if;

  delete from public.biometric_challenges
   where member_id = any(p_member_ids) and event_id is not distinct from p_event_id and nonce = p_nonce
     and device_fingerprint = p_fingerprint and expires_at > now();
  if not found then
    return jsonb_build_object('ok', false, 'reason', 'biometric_expired');
  end if;

  -- Always in this order, so two registrations cannot deadlock or both win.
  perform pg_advisory_xact_lock(hashtextextended('biometric_keys', 0));
  select * into v_key from public.biometric_keys
   where device_fingerprint = p_fingerprint and revoked_at is null;
  if found and not (v_key.member_ids && p_member_ids) then
    return jsonb_build_object('ok', false, 'reason', 'biometric_other_member');
  end if;

  if v_key.id is not null and v_key.public_key = p_public_key then
    update public.biometric_keys set last_used_at = now(), member_ids = p_member_ids where id = v_key.id;
  else
    -- A new phone, or the faces or fingerprints on this one changed. The old row stays as history.
    update public.biometric_keys set revoked_at = now()
     where member_ids && p_member_ids and revoked_at is null;
    insert into public.biometric_keys (member_ids, device_fingerprint, public_key, platform)
    values (p_member_ids, p_fingerprint, p_public_key, p_platform);
  end if;

  if p_event_id is not null then
    insert into public.biometric_claims (event_id, member_id, device_fingerprint, expires_at)
    values (p_event_id, p_member_id, p_fingerprint, now() + interval '60 seconds')
    on conflict (event_id, member_id) do update
      set device_fingerprint = excluded.device_fingerprint, expires_at = excluded.expires_at;
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.biometric_accept(text[], uuid, text, text, text, text, text) from public, anon, authenticated;
grant execute on function public.biometric_accept(text[], uuid, text, text, text, text, text) to service_role;

-- Step 3: submit_checkin accepts the method only with a fresh claim from the same phone.
do $do$
declare
  v_def text := pg_get_functiondef('public.submit_checkin_unbound(uuid,text,text,text,text,text,double precision,double precision,text,text,text)'::regprocedure);
  v_anchor constant text := E'  elsif p_method = ''FACE_ID'' then\n';
begin
  if (length(v_def) - length(replace(v_def, v_anchor, ''))) <> length(v_anchor) then
    raise exception 'submit_checkin_unbound is not the version this migration expects';
  end if;
  execute replace(v_def, v_anchor,
    E'  elsif p_method = ''BIOMETRIC'' then\n'
    '    delete from public.biometric_claims\n'
    '     where event_id = p_event_id and member_id = p_member_id\n'
    '       and device_fingerprint = p_fingerprint and expires_at > v_now;\n'
    '    if not found then\n'
    '      return jsonb_build_object(''ok'', false, ''reason'', ''biometric_required'');\n'
    '    end if;\n\n' || v_anchor);
end $do$;

alter table public.checkin_events drop constraint checkin_events_allowed_check_in_methods_check;
alter table public.checkin_events add constraint checkin_events_allowed_check_in_methods_check
  check (allowed_check_in_methods <@ array['QR', 'PIN', 'MANUAL', 'FACE_ID', 'BIOMETRIC']);
alter table public.checkin_records drop constraint checkin_records_method_check;
alter table public.checkin_records add constraint checkin_records_method_check
  check (method = any (array['QR', 'PIN', 'MANUAL', 'FACE_ID', 'BIOMETRIC']));
