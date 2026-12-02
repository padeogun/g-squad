-- =====================================================================================
-- Migration 42: nobody holds two of Resident Pastor, G-Squad Coordinator and Operations Lead
-- (Paul's decision, 2 Dec 2026; security review 40, B06).
--
-- Why: these three roles check one another. The Coordinator approves the Greatness Brief
-- first and the Resident Pastor gives final approval; the Operations Lead approves church
-- projects the Resident Pastor oversees. One person holding two of them could approve their
-- own work twice.
--
-- How:
--   * Giving one of the three roles (or switching an old one back on) is refused while the
--     person already holds another of them. This applies to everyone, system changes included,
--     so neither a workflow nor a one-off SQL grant can combine them.
--   * Accounts that already held two before this migration (Paul's: Coordinator and Operations
--     Lead, for the test period) keep them; nothing is ended here. Go-live waits until none is
--     left: "Start sending to members" is refused while anyone holds two (migration 41).
-- =====================================================================================

create or replace function app.senior_roles_not_combined() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- Only a role becoming active matters: a new row, a role switched back on, or a row changed
  -- into one of the three. Ending a role, or editing an existing row, is never blocked, so the
  -- accounts held over from before this migration can still be tidied up.
  -- SECURITY REVIEW 41 C01: "the same row" means the same person too. Moving an active
  -- Coordinator row onto someone who is already Operations Lead (user_id changed, role and
  -- is_active not) passed as an edit and combined the two.
  if not new.is_active
     or new.role not in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')
     or (tg_op = 'UPDATE' and old.is_active and old.role = new.role and old.user_id = new.user_id) then
    return new;
  end if;
  if exists (select 1 from public.role_assignments ra
             where ra.user_id = new.user_id and ra.is_active and ra.id <> new.id
               and ra.role in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')
               and ra.role <> new.role) then
    raise exception 'Nobody holds two of Resident Pastor, G-Squad Coordinator and Operations Lead'
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.senior_roles_not_combined() from public, anon, authenticated;
grant execute on function app.senior_roles_not_combined() to service_role;

-- Two people given roles at the same moment could each pass the check above; this lock on the
-- person's account row makes a second grant for the same person wait for the first.
create or replace function app.senior_roles_lock() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.is_active and new.role in ('resident_pastor', 'gsquad_coordinator', 'operations_lead') then
    -- SECURITY REVIEW 41 C04: "for no key update" still makes two grants for one person wait
    -- for each other, but (unlike "for update") does not hold up every other table's foreign-key
    -- check on this account while the grant is open. (Assumes READ COMMITTED, the API's
    -- default: each statement after the wait sees the first grant once it has committed.)
    perform 1 from public.app_users u where u.id = new.user_id for no key update;
  end if;
  return new;
end $$;
revoke all on function app.senior_roles_lock() from public, anon, authenticated;
grant execute on function app.senior_roles_lock() to service_role;

-- Triggers fire in name order: take the lock ("a_…") before checking ("b_…").
drop trigger if exists a_senior_roles_lock on public.role_assignments;
create trigger a_senior_roles_lock before insert or update on public.role_assignments
  for each row execute function app.senior_roles_lock();
drop trigger if exists b_senior_roles_not_combined on public.role_assignments;
create trigger b_senior_roles_not_combined before insert or update on public.role_assignments
  for each row execute function app.senior_roles_not_combined();

-- For the Leaders page: accounts in the caller's church still holding two of the three
-- (held over from before this migration), so they can be put right before go-live.
-- Inviters only; ids only.
create or replace function public.combined_senior_roles()
returns table (user_id uuid)
language sql stable security definer set search_path = ''
as $$
  select ra.user_id
  from public.role_assignments ra
  where ra.church_id = app.current_church_id() and ra.is_active
    and ra.role in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')
    and (app.has_role('operations_lead') or app.has_role('gsquad_coordinator') or app.has_role('resident_pastor'))
  group by ra.user_id
  having count(distinct ra.role) > 1
$$;
revoke all on function public.combined_senior_roles() from public, anon;
grant execute on function public.combined_senior_roles() to authenticated;
