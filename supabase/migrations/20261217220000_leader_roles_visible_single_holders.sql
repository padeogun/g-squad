-- -------------------------------------------------------------------------------------
-- Migration 71: leaders see each other's roles; one Deputy and one Welfare Coordinator per
-- team; naming a Deputy becomes a to-do for the Operations Lead (Paul, 17 Dec 2026).
--
--   "Team Leader logged in, opened the Leaders menu but does not see Leaders' roles; he just
--    sees 'No roles'. Leaders' Roles should be visible."
--   "Deputy Team Lead and Welfare and Pastoral Coordinator can only be assigned to 1 team
--    member each; both roles can not be assigned to the same person."
--   "Deputy Team Lead assignment doesn't yet trigger a workflow for the operations lead to
--    invite the Deputy Team Lead as a leader."
--
-- What changes:
--   1. Every signed-in leader reads the church's CURRENT leader roles (role_assignments rows
--      with is_active). Ended roles stay readable only by the leader themselves and by the
--      Operations Lead, G-Squad Coordinator and Resident Pastor, as before. Writing is
--      unchanged. The columns are who, which role, which team or purpose and when: no
--      personal data beyond what the Leaders list already shows.
--   2. On team memberships (unit_memberships.church_role_id):
--        * a team has at most one live Deputy Team Lead and at most one live Welfare and
--          Pastoral Coordinator ("live" = any place that is not ended, waiting ones included);
--        * one person cannot hold both labels at the same time, in the same team or in two
--          different teams (a place has one label, so within one team this already held).
--      Checked in a trigger, so My Unit, adding a member, bulk upload and the API are all
--      covered. Existing places that already break the rule are left as they are (the
--      migration lists them); the rule bites the next time such a label is given.
--   3. The Deputy notice from migration 70 now closes itself when the work is done:
--        * when the member's login is given the Deputy Team Lead role for that team (the
--          invitation from the notice does exactly that), or
--        * when the member stops being that team's Deputy (label changed or place ended).
--      If the Deputy role is later taken away while the member is still labelled Deputy, the
--      to-do comes back (Review 89 M03).
--      The screens show it as a to-do with an Invite button until then. Changes made by the
--      system (SQL editor, scheduled jobs) leave it open for the Operations Lead to tick.
--      Deputies named before migration 70 reached the database get their notice now.
-- -------------------------------------------------------------------------------------

-- ================================================================ 1. Leaders' roles visible
-- Why a wider policy and not a function: the Leaders page already reads this table, and the
-- only rows added for most leaders are other leaders' current roles, which carry nothing
-- sensitive. History (is_active = false) stays with the people who manage roles.
drop policy roles_read on public.role_assignments;
create policy roles_read on public.role_assignments for select to authenticated
  using (church_id = (select app.current_church_id())
         and (is_active
              or user_id = (select auth.uid())
              or (select app.has_any_role(array['operations_lead','resident_pastor','gsquad_coordinator']::public.app_role[]))));

-- ================================================================ 2. One holder per team
-- The two labels this rule is about, by their fixed keys (names can be edited by a church).
create or replace function app.membership_single_holder_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_key text;
  v_other text;
begin
  -- The Leadership team's sync, on its own team only (Review 89 M02); nothing to check on an
  -- ended place.
  if (app.in_leadership_sync() and app.is_leadership_unit(new.unit_id))
     or new.status = 'ended' or new.church_role_id is null then return new; end if;
  -- Only when this place newly carries the label: given now, moved to another team, or a
  -- place reopened. Edits to stage, notes and so on are not checked, so places that already
  -- broke the rule before this migration can still be edited.
  -- Review 89 M04: a place handed to another person (system changes only) is checked too.
  if tg_op = 'UPDATE' and new.church_role_id is not distinct from old.church_role_id
     and new.unit_id is not distinct from old.unit_id
     and new.person_id is not distinct from old.person_id
     and old.status <> 'ended' then
    return new;
  end if;

  select r.default_key into v_key from public.church_roles r where r.id = new.church_role_id;
  if v_key is distinct from 'deputy_team_lead' and v_key is distinct from 'welfare_pastoral' then return new; end if;
  v_other := case v_key when 'deputy_team_lead' then 'welfare_pastoral' else 'deputy_team_lead' end;

  -- Review 89 (race): two leaders naming two different Deputies of the same team at the same
  -- moment would each see no other holder. One lock per church for these two labels makes
  -- the second wait for the first; it is rare, so the wider lock costs nothing in practice.
  perform pg_advisory_xact_lock(hashtext('gsquad.single_holder'), hashtext(new.church_id::text));

  -- At most one live holder of this label in the team.
  if exists (select 1 from public.unit_memberships m
             join public.church_roles r on r.id = m.church_role_id
             where m.unit_id = new.unit_id and m.status <> 'ended' and m.id <> new.id
               and r.default_key = v_key) then
    raise exception '%',
      case v_key when 'deputy_team_lead'
        then 'This team already has a Deputy Team Lead. Give that member another role first: a team has one Deputy Team Lead.'
        else 'This team already has a Welfare and Pastoral Coordinator. Give that member another role first: a team has one Welfare and Pastoral Coordinator.'
      end
      using errcode = '23514';
  end if;

  -- Not the same person as the other label, in any team. (Names no team, so a Team Lead
  -- learns nothing about another team beyond the rule itself.)
  if exists (select 1 from public.unit_memberships m
             join public.church_roles r on r.id = m.church_role_id
             where m.person_id = new.person_id and m.status <> 'ended' and m.id <> new.id
               and r.default_key = v_other) then
    raise exception '%',
      case v_key when 'deputy_team_lead'
        then 'This member is already a Welfare and Pastoral Coordinator. One person cannot be both a Deputy Team Lead and a Welfare and Pastoral Coordinator.'
        else 'This member is already a Deputy Team Lead. One person cannot be both a Deputy Team Lead and a Welfare and Pastoral Coordinator.'
      end
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.membership_single_holder_guard() from public, anon, authenticated;
-- Named after unit_memberships_role_guard and _role_kind_guard (alphabetical order), so the
-- label is known to be one this person may give before this rule is checked.
create trigger unit_memberships_single_holder before insert or update on public.unit_memberships
  for each row execute function app.membership_single_holder_guard();

-- Places that already break the rule: say which teams, so they can be put right by hand.
do $$
declare v_list text;
begin
  select string_agg(format('%s (%s %s)', u.name, c.n, c.label), '; ' order by u.name) into v_list
  from (select m.unit_id,
               case r.default_key when 'deputy_team_lead' then 'Deputy Team Leads' else 'Welfare and Pastoral Coordinators' end as label,
               count(*) as n
        from public.unit_memberships m join public.church_roles r on r.id = m.church_role_id
        where m.status <> 'ended' and r.default_key in ('deputy_team_lead', 'welfare_pastoral')
        group by m.unit_id, r.default_key having count(*) > 1) c
  join public.units u on u.id = c.unit_id;
  if v_list is not null then
    raise notice 'Migration 71: these teams have more than one holder of a one-per-team role: %. Change all but one by hand.', v_list;
  end if;
  select count(distinct m.person_id)::text into v_list
  from public.unit_memberships m join public.church_roles r on r.id = m.church_role_id
  where m.status <> 'ended' and r.default_key = 'deputy_team_lead'
    and exists (select 1 from public.unit_memberships m2 join public.church_roles r2 on r2.id = m2.church_role_id
                where m2.person_id = m.person_id and m2.status <> 'ended' and r2.default_key = 'welfare_pastoral');
  if v_list <> '0' then
    raise notice 'Migration 71: % member(s) are both a Deputy Team Lead and a Welfare and Pastoral Coordinator. Change one of the two by hand.', v_list;
  end if;
end $$;

-- ================================================================ 3. Deputy to-do closes itself
-- The notice guard (migration 53) lets readers change only the seen tick. The closing below
-- also records why it closed, so it gets its own narrow way through: a nested trigger, in the
-- same transaction that set the flag (the same pattern as the anonymise scrub).
create or replace function app.leader_notice_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  -- Review 56 S05: the anonymise scrub (app.leader_notices_scrub, a nested trigger) may
  -- replace names; nothing else but the seen tick changes.
  if pg_trigger_depth() > 1 and current_setting('gsquad.notice_scrub', true) = 'on' then return new; end if;
  -- Migration 71: app.close_deputy_notices (called only from triggers) closes a Deputy to-do.
  if pg_trigger_depth() > 1 and current_setting('gsquad.notice_close', true) = txid_current()::text then return new; end if;
  if (to_jsonb(new) - array['seen_by','seen_at']) <> (to_jsonb(old) - array['seen_by','seen_at']) then
    raise exception 'Only the seen tick changes on a notice' using errcode = '42501';
  end if;
  if new.seen_by is not null then
    new.seen_by := (select auth.uid());
    new.seen_at := now();
  else
    new.seen_at := null;
  end if;
  return new;
end $$;
revoke all on function app.leader_notice_guard() from public, anon, authenticated;

-- Closes the open Deputy to-dos for one member (and team, when given). Marked seen by the
-- leader whose change did the work, with the reason in detail.outcome. A system change (no
-- signed-in leader) leaves them open: seen_by must name a leader, and the Operations Lead
-- then ticks it themselves.
create or replace function app.close_deputy_notices(p_church uuid, p_person uuid, p_unit uuid, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare v_by uuid := (select auth.uid());
begin
  if v_by is null or p_person is null then return; end if;
  perform set_config('gsquad.notice_close', txid_current()::text, true);
  update public.leader_notices n
     set seen_by = v_by, seen_at = now(), detail = n.detail || jsonb_build_object('outcome', p_reason)
   where n.church_id = p_church and n.kind = 'deputy_named' and n.seen_at is null
     and n.detail ->> 'member_id' = p_person::text
     and (p_unit is null or n.detail ->> 'unit_id' = p_unit::text);
  perform set_config('gsquad.notice_close', '', true);
end $$;
revoke all on function app.close_deputy_notices(uuid, uuid, uuid, text) from public, anon, authenticated;

-- (a) A login is given the Deputy Team Lead role for a team: the invitation (invite-leader
-- creates the login linked to the member, then gives the role) or Leaders > Add role.
-- Review 89 M03: and the other way round, when that role is taken away (ended or deleted)
-- while the member is still labelled their team's Deputy, the to-do comes back, so the
-- Operations Lead is reminded to sort it out (as for any notice, their own change comes seen).
create or replace function app.deputy_role_closes_notice() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_person uuid;
begin
  if tg_op <> 'DELETE' and new.is_active and new.role = 'deputy_unit_lead' and new.unit_id is not null then
    perform app.close_deputy_notices(new.church_id,
      (select u.person_id from public.app_users u where u.id = new.user_id), new.unit_id, 'role_given');
    return null;
  end if;
  -- The role taken away: it was an active Deputy role and is no longer.
  if tg_op = 'INSERT' or not (old.is_active and old.role = 'deputy_unit_lead' and old.unit_id is not null) then return null; end if;
  if tg_op = 'UPDATE' and new.is_active and new.role = 'deputy_unit_lead' and new.unit_id is not distinct from old.unit_id then return null; end if;
  select u.person_id into v_person from public.app_users u where u.id = old.user_id;
  if v_person is null or not exists (
       select 1 from public.unit_memberships m join public.church_roles r on r.id = m.church_role_id
       where m.person_id = v_person and m.unit_id = old.unit_id and m.status = 'active' and r.default_key = 'deputy_team_lead') then
    return null;
  end if;
  -- One open to-do per member and team, as in migration 70.
  if exists (select 1 from public.leader_notices n
             where n.church_id = old.church_id and n.kind = 'deputy_named' and n.seen_at is null
               and n.detail ->> 'member_id' = v_person::text and n.detail ->> 'unit_id' = old.unit_id::text) then
    return null;
  end if;
  perform app.write_leader_notice(old.church_id, 'operations_lead', 'deputy_named', old.user_id,
    jsonb_build_object(
      'member', (select p.first_name || ' ' || p.surname from public.people p where p.id = v_person),
      'member_id', v_person,
      'unit', (select un.name from public.units un where un.id = old.unit_id),
      'unit_id', old.unit_id,
      'has_login', true));
  return null;
end $$;
revoke all on function app.deputy_role_closes_notice() from public, anon, authenticated;
create trigger role_assignments_close_deputy_notice after insert or update of is_active, role, unit_id or delete on public.role_assignments
  for each row execute function app.deputy_role_closes_notice();

-- (b) A login that already holds the role is linked to the member record afterwards.
create or replace function app.deputy_link_closes_notice() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare r record;
begin
  if new.person_id is null or new.person_id is not distinct from old.person_id then return null; end if;
  for r in select ra.church_id, ra.unit_id from public.role_assignments ra
           where ra.user_id = new.id and ra.role = 'deputy_unit_lead' and ra.is_active and ra.unit_id is not null loop
    perform app.close_deputy_notices(r.church_id, new.person_id, r.unit_id, 'role_given');
  end loop;
  return null;
end $$;
revoke all on function app.deputy_link_closes_notice() from public, anon, authenticated;
create trigger app_users_close_deputy_notice after update of person_id on public.app_users
  for each row execute function app.deputy_link_closes_notice();

-- (c) The member stops being that team's Deputy: label changed, place moved or ended.
create or replace function app.deputy_label_removed_closes_notice() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if old.status = 'ended' or old.church_role_id is null then return null; end if;
  if not exists (select 1 from public.church_roles r where r.id = old.church_role_id and r.default_key = 'deputy_team_lead') then
    return null;
  end if;
  if new.church_role_id is distinct from old.church_role_id or new.unit_id is distinct from old.unit_id or new.status = 'ended' then
    perform app.close_deputy_notices(old.church_id, old.person_id, old.unit_id, 'no_longer_deputy');
  end if;
  return null;
end $$;
revoke all on function app.deputy_label_removed_closes_notice() from public, anon, authenticated;
create trigger unit_memberships_close_deputy_notice after update of church_role_id, unit_id, status on public.unit_memberships
  for each row execute function app.deputy_label_removed_closes_notice();

-- Deputies named before migration 70 reached the database have no notice. Write one now for
-- each live Deputy in a serving team whose login does not hold the role yet, who has never had
-- a notice, in a team with only one Deputy (teams with several are listed above and wait for
-- the Operations Lead to choose). As the system, so it arrives unseen.
do $$
declare m record;
begin
  for m in
    select um.church_id, um.person_id, um.unit_id
    from public.unit_memberships um
    join public.church_roles r on r.id = um.church_role_id and r.default_key = 'deputy_team_lead'
    where um.status = 'active' and not app.is_leadership_unit(um.unit_id)
      and (select count(*) from public.unit_memberships o join public.church_roles ro on ro.id = o.church_role_id
           where o.unit_id = um.unit_id and o.status <> 'ended' and ro.default_key = 'deputy_team_lead') = 1
      and not exists (select 1 from public.leader_notices n
                      where n.kind = 'deputy_named' and n.detail ->> 'member_id' = um.person_id::text
                        and n.detail ->> 'unit_id' = um.unit_id::text)
      and not exists (select 1 from public.app_users au join public.role_assignments ra on ra.user_id = au.id
                      where au.person_id = um.person_id and ra.role = 'deputy_unit_lead'
                        and ra.unit_id = um.unit_id and ra.is_active)
  loop
    perform app.write_leader_notice(m.church_id, 'operations_lead', 'deputy_named',
      (select au.id from public.app_users au where au.person_id = m.person_id),
      jsonb_build_object(
        'member', (select p.first_name || ' ' || p.surname from public.people p where p.id = m.person_id),
        'member_id', m.person_id,
        'unit', (select un.name from public.units un where un.id = m.unit_id),
        'unit_id', m.unit_id,
        'has_login', exists (select 1 from public.app_users au where au.person_id = m.person_id)));
  end loop;
end $$;
