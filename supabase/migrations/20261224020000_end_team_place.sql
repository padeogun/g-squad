-- -------------------------------------------------------------------------------------
-- Migration 82 (Paul, 24 Dec 2026: "Yes, build it"): take a member out of a team.
--
-- Before, no screen did this, so a wrong addition could not be undone in the app. The
-- database let the Operations Lead and the team's own Team Lead end a place, but not the
-- G-Squad Coordinator, who adds most of them.
--   1. public.end_team_place(place): the Coordinator, the Operations Lead, or the team's Team
--      Lead ends one place. A function rather than a wider update policy, so the Coordinator
--      gains only this, not changing roles and stages on every place.
--      The place is ended, not deleted: history stays, and the member can be added again.
--      Rota bookings and sign-in roles are left alone (they have their own screens and rules);
--      the function says which remain, so the leader can deal with them.
--   2. Ending a place is logged, whichever route is used (review 101, L3).
-- -------------------------------------------------------------------------------------

create or replace function public.end_team_place(p_place uuid)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_place public.unit_memberships;
begin
  select * into v_place from public.unit_memberships m
   where m.id = p_place and m.church_id = app.current_church_id()
   for update;
  -- One answer for "no such place" and "not yours", so ids cannot be tested.
  if not found or not (app.has_any_role(array['gsquad_coordinator', 'operations_lead']::public.app_role[])
                       or app.is_unit_lead_of(v_place.unit_id)) then
    raise exception 'Only the G-Squad Coordinator, the Operations Lead or the team''s Team Lead can take a member out of a team'
      using errcode = '42501';
  end if;
  if v_place.status = 'ended' then
    raise exception 'They are no longer in that team. Reload the page' using errcode = 'P0001';
  end if;
  -- A waiting request is declined with the other approvals, which records the decision (R03).
  if v_place.status = 'pending_approval' and app.has_role('gsquad_coordinator') then
    raise exception 'This place is waiting for your approval. Decline it with the other serving approvals'
      using errcode = 'P0001';
  end if;

  -- The triggers still apply: the Leadership team's places, and who may end a Team Lead's.
  update public.unit_memberships set status = 'ended' where id = v_place.id;

  return jsonb_build_object(
    -- Dates booked for this team from today on (London), which stay until changed on the rota.
    -- Dates, because a Team Lead may no longer see the member's name there (review 102 N1).
    'upcoming', (select coalesce(jsonb_agg(distinct a.serve_date order by a.serve_date), '[]'::jsonb) from public.assignments a
                  where a.person_id = v_place.person_id and a.unit_id = v_place.unit_id
                    and a.status in ('planned', 'pending_approval')
                    and a.serve_date >= (now() at time zone 'Europe/London')::date),
    -- A sign-in that still leads or deputises for this team: ended on Leaders, not here.
    'still_leads', exists (select 1 from public.role_assignments ra join public.app_users u on u.id = ra.user_id
                            where u.person_id = v_place.person_id and ra.unit_id = v_place.unit_id
                              and ra.is_active and ra.role in ('unit_lead', 'deputy_unit_lead')));
end $$;
revoke all on function public.end_team_place(uuid) from public, anon;
grant execute on function public.end_team_place(uuid) to authenticated, service_role;

-- Ids only. A declined or withdrawn request is already logged as serving_approval_decided,
-- and anonymising has its own audit row.
create or replace function app.audit_place_ended() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() or (app.in_leadership_sync() and app.is_leadership_unit(new.unit_id))
     or current_setting('gsquad.anonymising', true) = 'on' then return null; end if;
  if old.status = 'active' and new.status = 'ended' then
    perform app.audit('team_place_ended', 'unit_memberships', new.id,
                      jsonb_build_object('person_id', new.person_id, 'unit_id', new.unit_id));
  end if;
  return null;
end $$;
revoke all on function app.audit_place_ended() from public, anon, authenticated;
grant execute on function app.audit_place_ended() to service_role;
create trigger unit_memberships_audit_place_ended after update of status on public.unit_memberships
  for each row execute function app.audit_place_ended();
