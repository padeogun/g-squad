-- -------------------------------------------------------------------------------------
-- Migration 70: leadership roles are kept apart from team roles (Paul, 13 Dec 2026).
--
--   "Leadership roles should not be available to team Leaders to assign to their team
--    members, except Deputy Team Leader. When a Team Leader assigns a Deputy Team Leader
--    role to a team member, it should trigger to the Operations Lead to invite the member to
--    the leadership team. Separate Leadership Roles from Team Roles; each team should only
--    see and assign roles that are assigned to their unit."
--
-- What changes:
--   1. Every role in church_roles is now either a TEAM role or a LEADERSHIP role
--      (church_roles.role_kind).
--        * Team roles belong to one team (unit_id set). The two church-wide defaults that
--          every team has, Member and Welfare and Pastoral Coordinator, are team roles too.
--        * Leadership roles are church-wide (no unit). Team Lead and Deputy Team Lead are
--          leadership roles, and so is every church-wide role a church added itself (it was
--          not assigned to any one unit). The Operations Lead can turn one of those back into
--          a team role on Reference forms by giving it a unit.
--   2. Who gives which label on a team membership (unit_memberships.church_role_id):
--        * A Team Lead gives their own team's team roles, the two shared defaults, and
--          Deputy Team Lead. Nothing else, and they cannot change a member who holds another
--          leadership role (for example Team Lead).
--        * The Operations Lead, G-Squad Coordinator and Resident Pastor give any role, as
--          before (row-level security still decides which memberships they may change).
--      Checked in the database (a trigger on unit_memberships), so every route is covered:
--      My Unit, adding a member (create_member), bulk upload and the API.
--   3. When a team member is labelled Deputy Team Lead, the Operations Lead gets a notice
--      (leader_notices, kind 'deputy_named') to invite them as a leader with the Deputy Team
--      Lead role for that team (which also puts them in the Leadership team, migration 58).
--      No notice when that member's login already holds that role for that team.
--
-- Why a column and not a separate table: the label lives in one place (church_roles) and is
-- read by rotas, projects and reports; a kind flag keeps every existing reference working.
-- -------------------------------------------------------------------------------------

-- ================================================================ 1. Role kinds
create type public.church_role_kind as enum ('team', 'leadership');

-- Added nullable so existing rows can be filled in first; NOT NULL is set below.
alter table public.church_roles add column role_kind public.church_role_kind;

update public.church_roles
   set role_kind = case
         when default_key in ('team_lead', 'deputy_team_lead') then 'leadership'
         when default_key is not null then 'team'
         -- A church-wide role a church added itself is not assigned to any one unit.
         when unit_id is null then 'leadership'
         else 'team'
       end::public.church_role_kind;

alter table public.church_roles alter column role_kind set not null;

-- Review 85 L3: church-wide roles a church added itself are now leadership roles, so Team Leads
-- no longer give them. Say which ones are in use, so the Operations Lead can give each a unit
-- (making it a team role again) where that is what it really is.
do $$
declare v_list text;
begin
  select string_agg(distinct r.name, ', ' order by r.name) into v_list
  from public.church_roles r
  where r.role_kind = 'leadership' and r.default_key is null
    and exists (select 1 from public.unit_memberships m where m.church_role_id = r.id and m.status <> 'ended');
  if v_list is not null then
    raise notice 'Migration 70: these church-wide roles are now leadership roles and are held in teams: %. Give each a unit on Reference forms if it is really a team role.', v_list;
  end if;
end $$;

-- Backstop for the friendlier messages in the trigger below: a team role belongs to one team
-- (or is one of the shared defaults); a leadership role is church-wide.
alter table public.church_roles add constraint church_roles_kind_shape check (
  (role_kind = 'leadership' and unit_id is null)
  or (role_kind = 'team' and (unit_id is not null or default_key is not null))
);
comment on column public.church_roles.role_kind is
  'Migration 70: team (belongs to one unit, or a shared default) or leadership (church-wide; Team Leads give only Deputy Team Lead).';

-- Fills in and checks the kind on every insert or update.
--   * The default roles' kinds are fixed by the app (Team Lead and Deputy Team Lead are
--     leadership; Member and Welfare and Pastoral Coordinator are team), whatever is sent.
--   * A role added without a kind (older callers, SQL) is a leadership role if it has no unit
--     and a team role if it has one, matching how existing roles were sorted above.
--   * Otherwise a plain sentence instead of the constraint's name.
create or replace function app.church_role_kind_rules() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.default_key in ('team_lead', 'deputy_team_lead') then
    new.role_kind := 'leadership';
    return new;
  elsif new.default_key is not null then
    new.role_kind := 'team';
    return new;
  end if;
  if new.role_kind is null then
    new.role_kind := case when new.unit_id is null then 'leadership' else 'team' end;
  end if;
  if new.role_kind = 'team' and new.unit_id is null then
    raise exception 'A team role belongs to one team: choose its unit, or make it a leadership role'
      using errcode = '22023';
  end if;
  if new.role_kind = 'leadership' and new.unit_id is not null then
    raise exception 'A leadership role is church-wide: leave the unit empty, or make it a team role'
      using errcode = '22023';
  end if;
  return new;
end $$;
revoke all on function app.church_role_kind_rules() from public, anon, authenticated;
grant execute on function app.church_role_kind_rules() to service_role;
-- "a_" so it runs before church_roles_guard and the Leadership-team check, which then see
-- the final kind.
create trigger a_church_role_kind before insert or update on public.church_roles
  for each row execute function app.church_role_kind_rules();

-- Who may give leadership roles on a team membership (other than Deputy Team Lead).
create or replace function app.gives_leadership_roles() returns boolean
language sql stable security definer set search_path = ''
as $$
  select app.has_any_role(array['operations_lead', 'gsquad_coordinator', 'resident_pastor']::public.app_role[])
$$;
revoke all on function app.gives_leadership_roles() from public, anon;
grant execute on function app.gives_leadership_roles() to authenticated, service_role;

-- ================================================================ 2. Team Leads give team roles
create or replace function app.membership_leadership_role_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_new public.church_roles;
  v_old public.church_roles;
begin
  -- The app's own work (SQL editor, scheduled jobs) is not limited, nor the Leadership team's
  -- sync on the Leadership team's own places (review 85 L6: that unit only, as elsewhere).
  if app.is_system() or (app.in_leadership_sync() and app.is_leadership_unit(new.unit_id)) then return new; end if;
  -- A change of label is checked, and (review 85 L1) ending or moving a place, which takes a
  -- label away just as surely. Stage, notes and so on are not role grants.
  if tg_op = 'UPDATE' and new.church_role_id is not distinct from old.church_role_id
     and new.unit_id is not distinct from old.unit_id
     and not (old.status <> 'ended' and new.status = 'ended') then
    return new;
  end if;
  if app.gives_leadership_roles() then return new; end if;

  -- The label being given: a team role, or Deputy Team Lead.
  -- Review 85 L5: FOR SHARE, so the role's kind cannot change between this check and commit
  -- (the Operations Lead turning a team role into a leadership role at the same moment waits).
  if new.church_role_id is not null
     and (tg_op = 'INSERT' or new.church_role_id is distinct from old.church_role_id) then
    select * into v_new from public.church_roles r where r.id = new.church_role_id for share;
    if found and v_new.role_kind = 'leadership' and v_new.default_key is distinct from 'deputy_team_lead' then
      raise exception 'Leadership roles are given by the Operations Lead, G-Squad Coordinator or Resident Pastor. A Team Lead gives their team''s roles and Deputy Team Lead.'
        using errcode = '42501';
    end if;
    -- A team role of another team is refused by app.membership_role_guard (migration 22).
  end if;

  -- The label being taken away: a member holding another leadership role (Team Lead, or a
  -- church-wide leadership role) is changed, moved or ended only by those who give it.
  if tg_op = 'UPDATE' and old.church_role_id is not null and old.status <> 'ended' then
    select * into v_old from public.church_roles r where r.id = old.church_role_id for share;
    if found and v_old.role_kind = 'leadership' and v_old.default_key is distinct from 'deputy_team_lead' then
      raise exception 'This member holds a leadership role (%). Ask the Operations Lead to change it.', v_old.name
        using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
revoke all on function app.membership_leadership_role_guard() from public, anon, authenticated;
grant execute on function app.membership_leadership_role_guard() to service_role;
-- Runs after unit_memberships_role_guard (alphabetical), which checks the role is this team's.
create trigger unit_memberships_role_kind_guard before insert or update on public.unit_memberships
  for each row execute function app.membership_leadership_role_guard();

-- ================================================================ 3. Tell the Operations Lead
alter table public.leader_notices drop constraint if exists leader_notices_kind_check;
alter table public.leader_notices add constraint leader_notices_kind_check check (kind in (
  'member_linked', 'member_unlinked',
  'restore_requested', 'restore_declined', 'restore_applied', 'restore_withdrawn',
  'attendance_deleted',
  'deletion_requested', 'deletion_declined', 'member_deleted', 'leader_deleted',
  'signin_email_changed', 'signin_email_requested',
  'unplanned_cost',
  'deputy_named'));

-- A member newly labelled Deputy Team Lead in a serving team: one notice for the Operations
-- Lead. It names the member (member_id lets app.leader_notices_scrub replace the name if the
-- member is later anonymised) and the team, and says whether the member already has a login.
create or replace function app.tell_deputy_named() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_deputy uuid;
  v_login uuid;
begin
  -- Review 85 L4: only for a live place. A place waiting for approval is told about when it
  -- is approved (its status becomes active), not before.
  if app.in_leadership_sync() or new.status <> 'active' or new.church_role_id is null then return null; end if;
  select r.id into v_deputy from public.church_roles r
   where r.church_id = new.church_id and r.default_key = 'deputy_team_lead';
  if new.church_role_id is distinct from v_deputy then return null; end if;
  -- Only when the label is new on this live place: given now, or the place became active.
  if tg_op = 'UPDATE' and old.church_role_id is not distinct from new.church_role_id
     and old.status = 'active' then
    return null;
  end if;
  -- The Leadership team is kept by the app and has no Deputy (migration 58).
  if app.is_leadership_unit(new.unit_id) then return null; end if;

  select u.id into v_login from public.app_users u where u.person_id = new.person_id;
  -- Nothing to do if their login already holds the Deputy Team Lead role for this team.
  if v_login is not null and exists (
       select 1 from public.role_assignments ra
       where ra.user_id = v_login and ra.role = 'deputy_unit_lead' and ra.unit_id = new.unit_id and ra.is_active) then
    return null;
  end if;

  -- Review 85 L4: one unseen notice per member and team is enough; switching the label on and
  -- off again does not pile up more.
  if exists (select 1 from public.leader_notices n
             where n.church_id = new.church_id and n.kind = 'deputy_named' and n.seen_at is null
               and n.detail ->> 'member_id' = new.person_id::text and n.detail ->> 'unit_id' = new.unit_id::text) then
    return null;
  end if;

  perform app.write_leader_notice(new.church_id, 'operations_lead', 'deputy_named', v_login,
    jsonb_build_object(
      'member', (select p.first_name || ' ' || p.surname from public.people p where p.id = new.person_id),
      'member_id', new.person_id,
      'unit', (select un.name from public.units un where un.id = new.unit_id),
      'unit_id', new.unit_id,
      'has_login', v_login is not null));
  return null;
end $$;
revoke all on function app.tell_deputy_named() from public, anon, authenticated;
grant execute on function app.tell_deputy_named() to service_role;
create trigger unit_memberships_tell_deputy after insert or update of church_role_id, status on public.unit_memberships
  for each row execute function app.tell_deputy_named();
