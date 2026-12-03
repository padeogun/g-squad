-- -------------------------------------------------------------------------------------
-- Migration 52: linking a leader's login to their G-Squad member record (Leaders page).
--
-- The link (app_users.person_id) now matters for access: it is how the app knows a leader is
-- in the Maturity Purpose, and so whether they may hold the TECi Coordinator role (which
-- reads faith details) or the Newsletter Editor role (migration 51). It also decides whose
-- holiday time off creates, and stops leaders recognising their own values. So:
--   * only the Resident Pastor or G-Squad Coordinator changes a link (the same people who
--     give those roles); the Resident Pastor's own account is linked only by the Resident
--     Pastor; nobody changes their own (K04, unchanged);
--   * a member record is linked to at most one login;
--   * only an active, not anonymised member of the same church can be linked;
--   * every change is audited (app_users_audit, existing) with the old and new record.
-- The Operations Lead keeps every other admin right on accounts (app_users_admin policy).
-- -------------------------------------------------------------------------------------

-- One login per member record.
create unique index if not exists app_users_one_login_per_person
  on public.app_users (person_id) where person_id is not null;

create or replace function app.app_user_link_guard() returns trigger
language plpgsql volatile security definer set search_path = ''
as $$
begin
  -- Service role (invites, imports), SQL editor and scheduled jobs: not limited.
  if app.is_system() then return new; end if;
  if tg_op = 'UPDATE' and new.person_id is not distinct from old.person_id then return new; end if;
  -- New accounts come from the invite function (service role); a member link is set afterwards.
  if tg_op = 'INSERT' and new.person_id is null then return new; end if;

  if not app.has_any_role(array['resident_pastor', 'gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Resident Pastor or G-Squad Coordinator links a login to a member record' using errcode = '42501';
  end if;
  if exists (select 1 from public.role_assignments ra
             where ra.user_id = new.id and ra.is_active and ra.role = 'resident_pastor')
     and not app.has_role('resident_pastor') then
    raise exception 'Only the Resident Pastor links the Resident Pastor''s login' using errcode = '42501';
  end if;
  if new.person_id is not null and not exists (
       select 1 from public.people p
       where p.id = new.person_id and p.church_id = new.church_id
         and p.status = 'active' and p.anonymised_at is null) then
    raise exception 'Choose an active G-Squad member' using errcode = '22023';
  end if;
  if new.person_id is not null and exists (
       select 1 from public.app_users u where u.person_id = new.person_id and u.id <> new.id) then
    raise exception 'That member is already linked to another login' using errcode = '23505';
  end if;
  return new;
end $$;
revoke all on function app.app_user_link_guard() from public, anon, authenticated;

-- Named to fire after app_user_guard (same-kind triggers run in name order), so the
-- own-account (K04) and id/church checks answer first.
drop trigger if exists z_app_user_link_guard on public.app_users;
create trigger z_app_user_link_guard before insert or update of person_id on public.app_users
  for each row execute function app.app_user_link_guard();
