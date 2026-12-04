-- -------------------------------------------------------------------------------------
-- Migration 56 (Paul, 4 Dec 2026): only one G-Squad Coordinator and only one Operations
-- Lead (Deputy Resident Pastor) can exist at any time in a church.
--   * A unique index is the guarantee (two appointments at the same moment cannot both
--     succeed), like role_assignments_one_team_lead.
--   * A trigger gives a plain message first, saying who to end first.
--   * Handing over = end the current holder's role, then give it to the new person (the
--     Operations Lead: Resident Pastor only, migration 55).
-- Live held exactly one of each when this was written (checked 4 Dec 2026).
-- -------------------------------------------------------------------------------------

create or replace function app.one_holder_roles() returns trigger
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if new.is_active and new.role in ('gsquad_coordinator', 'operations_lead')
     and (tg_op = 'INSERT' or not old.is_active or old.role <> new.role or old.user_id <> new.user_id or old.church_id <> new.church_id)
     and exists (select 1 from public.role_assignments ra
                 where ra.church_id = new.church_id and ra.role = new.role and ra.is_active and ra.id <> new.id) then
    raise exception 'There is already % — end their role first, then give it to someone else',
      case new.role when 'gsquad_coordinator' then 'a G-Squad Coordinator' else 'an Operations Lead (Deputy Resident Pastor)' end
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.one_holder_roles() from public, anon, authenticated;
-- Applies to everyone, the system included: it is a rule about the church, not about who acts.
create trigger z1_one_holder_roles before insert or update on public.role_assignments
  for each row execute function app.one_holder_roles();

create unique index if not exists role_assignments_one_coordinator on public.role_assignments (church_id)
  where role = 'gsquad_coordinator' and is_active;
create unique index if not exists role_assignments_one_ops_lead on public.role_assignments (church_id)
  where role = 'operations_lead' and is_active;
