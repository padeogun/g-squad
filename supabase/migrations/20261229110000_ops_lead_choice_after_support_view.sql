-- Migration 90 (29 Dec 2026). The Resident Pastor could lose the choice of Operations Lead.
-- Found while retaking the guide's pictures. PostgREST keeps its database connections, and once a
-- Super-Admin view has run on one, `gsquad.support_view` reads back as '' there, not null. The
-- function asked "is null?", so the Resident Pastor was then treated as a read-only support view
-- and the picker on Leaders disappeared until that connection was renewed. app.in_support_view()
-- already treats '' as "no view", so use it. Only the v_rp line differs from migration 85.
CREATE OR REPLACE FUNCTION public.handover_ops_lead_state()
 RETURNS TABLE(in_setup boolean, can_name boolean, named_user_id uuid, named_name text, named_by_name text, named_at timestamp with time zone, applied_at timestamp with time zone, suggested_user_id uuid, suggested_name text, current_names text[], named_email text, suggested_email text, duplicate_names text[], problem text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_church uuid := app.current_church_id();
  h public.handover_ops_lead;
  v_suggested uuid;
  -- Review 105 H07: in a Super-Admin view (read-only) nobody is offered the choice.
  -- Migration 90: asked through the shared helper, which also reads '' as no view.
  v_rp boolean := app.has_role('resident_pastor') and not app.in_support_view();
begin
  if v_church is null
     or not app.has_any_role(array['resident_pastor', 'gsquad_coordinator', 'operations_lead']::public.app_role[]) then
    return;
  end if;
  select * into h from public.handover_ops_lead where church_id = v_church;
  v_suggested := app.suggested_ops_lead(v_church);
  return query
  select app.in_setup_window(v_church),
         app.in_setup_window(v_church) and v_rp,
         h.user_id,
         (select u.display_name from public.app_users u where u.id = h.user_id),
         (select u.display_name from public.app_users u where u.id = h.named_by),
         h.named_at,
         h.applied_at,
         v_suggested,
         (select u.display_name from public.app_users u where u.id = v_suggested),
         coalesce((select array_agg(u.display_name order by u.display_name)
                   from public.role_assignments ra join public.app_users u on u.id = ra.user_id
                   where ra.church_id = v_church and ra.is_active and ra.role = 'operations_lead'), '{}'),
         case when v_rp then (select a.email::text from auth.users a where a.id = h.user_id) end,
         case when v_rp then (select a.email::text from auth.users a where a.id = v_suggested) end,
         coalesce((select array_agg(d.n) from (select lower(btrim(u.display_name)) n from public.app_users u
                    where u.church_id = v_church and u.is_active group by 1 having count(*) > 1) d), '{}'),
         app.next_ops_lead_problem(v_church);
end $function$

;
