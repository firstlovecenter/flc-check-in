-- Undoes 20261225074854_one_phone_per_person.sql. Forgets which phone belongs to whom.
create or replace function public.submit_checkin(
  p_event_id uuid, p_member_id text, p_member_name text, p_member_role text, p_member_unit text, p_method text,
  p_lat double precision, p_lng double precision, p_fingerprint text, p_qr_token text default null, p_pin_plain text default null)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare
  v_ids      text[] := public.flc_caller_ids();
  v_existing public.checkin_records%rowtype;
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
  select * into v_existing from public.checkin_records
   where event_id = p_event_id and member_id = any(v_ids) limit 1;
  if found then
    return jsonb_build_object('ok', true, 'reason', 'already_checked_in',
      'record', jsonb_build_object('id', v_existing.id,
        'is_late', v_existing.is_late, 'method', v_existing.method));
  end if;
  return public.submit_checkin_pin_limited(
    p_event_id, p_member_id, p_member_name, p_member_role, p_member_unit,
    p_method, p_lat, p_lng, p_fingerprint, p_qr_token, p_pin_plain);
end $$;
drop function public.device_release(text);
drop function public.device_bind(text[], text);
drop function public.device_refusal(text[], text);
drop table public.member_devices;
