-- Undoes 20261224194938_biometric_checkin.sql.
-- The widened method checks stay: attendance already recorded as BIOMETRIC must remain valid.
-- Turning the method off for every event is enough to stop it; phones then see "not enabled".
update public.checkin_events
   set allowed_check_in_methods = case
         when cardinality(array_remove(allowed_check_in_methods, 'BIOMETRIC')) = 0 then array['QR']
         else array_remove(allowed_check_in_methods, 'BIOMETRIC') end
 where 'BIOMETRIC' = any(allowed_check_in_methods);

do $do$
declare
  v_def text := pg_get_functiondef('public.submit_checkin_unbound(uuid,text,text,text,text,text,double precision,double precision,text,text,text)'::regprocedure);
  v_from int := position(E'  elsif p_method = ''BIOMETRIC'' then\n' in v_def);
  v_to   int := position(E'  elsif p_method = ''FACE_ID'' then\n' in v_def);
begin
  if v_from = 0 or v_to <= v_from then
    raise exception 'submit_checkin_unbound has no biometric branch to remove';
  end if;
  execute left(v_def, v_from - 1) || substr(v_def, v_to);
end $do$;

-- "if exists": 20261224234824_face_checkin.sql already drops most of these. Undo that one first.
drop function if exists public.biometric_challenge(uuid, text);
drop function if exists public.biometric_status(text);
drop function if exists public.biometric_accept(text[], uuid, text, text, text, text, text);
drop table if exists public.biometric_claims, public.biometric_challenges, public.biometric_keys;
