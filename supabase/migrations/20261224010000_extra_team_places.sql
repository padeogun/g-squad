-- -------------------------------------------------------------------------------------
-- Migration 81 (24 Dec 2026): tighter rules for adding an existing member to one more team.
--
-- The member page now has "Add to another team" (G-Squad Coordinator and Operations Lead, as
-- memberships_write has allowed since migration 23; who may add is unchanged). Security
-- review 101 found two gaps that the screen makes easier to reach:
--   L2  the database accepted a member who has left G-Squad, and a team that is switched off;
--       only the screen kept them out, so a page left open could still add them.
--   L3  an addition under the team limit left no trace, although it opens the member's record
--       and faith fields to another team's leaders.
-- No table, policy or grant changes.
-- -------------------------------------------------------------------------------------

create or replace function app.membership_extra_place_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- The app's own work, and the Leadership team, which follows leaders' roles (migration 58).
  if app.is_system() or (app.in_leadership_sync() and app.is_leadership_unit(new.unit_id)) then return new; end if;
  -- Joining only: a new live place, or an ended one opened again.
  if new.status = 'ended' or (tg_op = 'UPDATE' and old.status <> 'ended') then return new; end if;

  if exists (select 1 from public.units u where u.id = new.unit_id and not u.is_active) then
    raise exception 'This team is switched off, so nobody can join it' using errcode = '23514';
  end if;
  -- A person entered in this same transaction (the add-member form and the bulk upload) is
  -- let through: those record someone's dates, which may include a leaving date.
  if exists (select 1 from public.people p
             where p.id = new.person_id and p.status = 'left' and p.created_at < now()) then
    raise exception 'This member has left G-Squad. Clear their leaving date before adding them to a team'
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.membership_extra_place_guard() from public, anon, authenticated;
grant execute on function app.membership_extra_place_guard() to service_role;
create trigger membership_extra_place_guard before insert or update of status on public.unit_memberships
  for each row execute function app.membership_extra_place_guard();

-- Who gave an existing member a place, in which team. Ids only: no name or other detail.
-- AFTER, so a refused insert (row-level security, unique index) writes nothing. New members
-- are left out: people.created_by and the bulk upload's own audit rows already say who.
create or replace function app.audit_extra_place() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() or (app.in_leadership_sync() and app.is_leadership_unit(new.unit_id)) then return null; end if;
  if exists (select 1 from public.people p where p.id = new.person_id and p.created_at < now()) then
    perform app.audit('team_place_added', 'unit_memberships', new.id,
                      jsonb_build_object('person_id', new.person_id, 'unit_id', new.unit_id, 'status', new.status));
  end if;
  return null;
end $$;
revoke all on function app.audit_extra_place() from public, anon, authenticated;
grant execute on function app.audit_extra_place() to service_role;
create trigger unit_memberships_audit_extra_place after insert on public.unit_memberships
  for each row execute function app.audit_extra_place();
