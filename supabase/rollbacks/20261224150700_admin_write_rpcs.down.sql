-- Rollback for draft 050. Roll back 052 and 051 first if they were applied.
drop function if exists public.get_event_display_codes(uuid, text, double precision, double precision);
drop function if exists public.create_event_display_link(uuid);
drop table if exists public.event_display_links;
drop function if exists public.sync_own_profile(jsonb);
do $$
begin
  if to_regprocedure('public.get_descendant_scopes_cached(text,text)') is not null then
    drop function public.get_descendant_scopes(text, text);
    drop function public.get_ancestor_scopes(text, text);
    alter function public.get_descendant_scopes_cached(text, text) rename to get_descendant_scopes;
    alter function public.get_ancestor_scopes_cached(text, text) rename to get_ancestor_scopes;
  end if;
end $$;
drop function if exists public.flc_caller_can_edit_event(uuid);
drop function if exists public.flc_caller_can_create_for(text, text);
drop function if exists public.flc_caller_is_denomination_admin();
drop function if exists public.flc_is_signed_in();
revoke execute on function public.flc_caller_ids(), public.flc_caller_manages_event(uuid)
  from public, anon, authenticated;
