-- Undoes 20261224234824_face_checkin.sql. DELETES EVERY SAVED FACE; members would have to scan again.
-- To only pause face check-in, run the first statement alone.
-- The phone-key method is not brought back: the apps no longer have it. Attendance already recorded
-- as BIOMETRIC stays. The pgvector extension stays, as something else may use it by then.
update public.checkin_events
   set allowed_check_in_methods = case
         when cardinality(array_remove(allowed_check_in_methods, 'BIOMETRIC')) = 0 then array['QR']
         else array_remove(allowed_check_in_methods, 'BIOMETRIC') end
 where 'BIOMETRIC' = any(allowed_check_in_methods) and status <> 'ENDED';

drop function public.face_kiosk_checkin(uuid, jsonb, double precision, double precision, text);
drop function public.face_checkin(uuid, text, text, text, text, jsonb, double precision, double precision, text);
drop function public.face_enrol(jsonb, boolean);
drop function public.face_delete(text);
drop function public.face_status();
drop table public.member_face_templates, public.member_faces, public.face_attempts;
