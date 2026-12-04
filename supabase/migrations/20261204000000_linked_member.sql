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
-- Security review 55 (fixed before first applied):
--   R01 clearing the link of a member being anonymised, or whose record is deleted, is
--       always allowed (erasure must not fail because a leader is also a member);
--   R02 a link change that would leave a TECi Coordinator or Newsletter Editor outside
--       Maturity is refused (remove the role first), under the same per-person lock as the
--       role rules, so the two cannot be changed past each other.
-- The Operations Lead keeps every other admin right on accounts (app_users_admin policy).
-- -------------------------------------------------------------------------------------

-- One login per member record.
create unique index if not exists app_users_one_login_per_person
  on public.app_users (person_id) where person_id is not null;

-- As app.is_maturity_member (migration 51), but for a given member record: the one the
-- login is about to be linked to (R02).
create or replace function app.is_maturity_member_as(p_user uuid, p_person uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  with m as (select app.maturity_purpose_ids((select church_id from public.app_users where id = p_user)) ids)
  select exists (select 1 from public.role_assignments ra, m
                 where ra.user_id = p_user and ra.is_active and ra.role = 'purpose_head' and ra.purpose_id = any (m.ids))
      or exists (select 1 from public.role_assignments ra join public.units un on un.id = ra.unit_id, m
                 where ra.user_id = p_user and ra.is_active and ra.role in ('unit_lead','deputy_unit_lead') and un.purpose_id = any (m.ids))
      or exists (select 1 from public.unit_memberships um join public.units un on un.id = um.unit_id, m
                 where p_person is not null and um.person_id = p_person and um.status = 'active' and un.purpose_id = any (m.ids))
$$;
revoke all on function app.is_maturity_member_as(uuid, uuid) from public, anon, authenticated;

create or replace function app.app_user_link_guard() returns trigger
language plpgsql volatile security definer set search_path = ''
as $$
begin
  -- Service role (invites, imports), SQL editor and scheduled jobs: not limited.
  if app.is_system() then return new; end if;
  if tg_op = 'UPDATE' and new.person_id is not distinct from old.person_id then return new; end if;
  -- New accounts come from the invite function (service role); a member link is set afterwards.
  if tg_op = 'INSERT' and new.person_id is null then return new; end if;
  -- R01: the link is being cleared because the member is anonymised (app.anonymise) or their
  -- record deleted (foreign key): always allowed, so erasure is never undone.
  if tg_op = 'UPDATE' and new.person_id is null
     and not exists (select 1 from public.people p where p.id = old.person_id and p.anonymised_at is null) then
    return new;
  end if;
  -- R02: the same per-person lock as app.role_rules / app.limited_role_rules.
  perform pg_advisory_xact_lock(hashtextextended('gsquad.role_rules:' || new.id::text, 0));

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
  -- R02: a TECi Coordinator or Newsletter Editor must stay a Maturity member (migration 51).
  if exists (select 1 from public.role_assignments ra
             where ra.user_id = new.id and ra.is_active and ra.role in ('teci_coordinator', 'newsletter_editor'))
     and cardinality(app.maturity_purpose_ids(new.church_id)) > 0
     and not app.is_maturity_member_as(new.id, new.person_id) then
    raise exception 'They hold the TECi Coordinator or Newsletter Editor role, which needs a Maturity member. Remove that role first.'
      using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app.app_user_link_guard() from public, anon, authenticated;

-- Named to fire after app_user_guard (same-kind triggers run in name order), so the
-- own-account (K04) and id/church checks answer first.
drop trigger if exists z_app_user_link_guard on public.app_users;
create trigger z_app_user_link_guard before insert or update of person_id on public.app_users
  for each row execute function app.app_user_link_guard();
