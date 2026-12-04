-- -------------------------------------------------------------------------------------
-- Migration 58 (Paul, 4 Dec 2026): all leaders are, by default, team members under the
-- Resident Pastor. Paul chose "a Leadership team led by the Resident Pastor".
--
--   * Each church gets one Leadership team (units.is_leadership). It is a team, not a
--     serving unit: it has no Purpose Head, no rota, no volunteers needed, no Team Lead or
--     Deputy role assignments, and it is left out of capacity, dashboards and the R3 limit.
--   * The Resident Pastor leads it by role (app.is_unit_lead_of), so it follows whoever holds
--     the Resident Pastor role; they hold one-to-ones with leaders like any Team Lead.
--   * Its members are kept by the database, never typed in: every active leader (an active
--     login with at least one active role, linked to a current member record) has a live
--     membership; the Resident Pastor's own record carries the Team Lead label. Giving,
--     ending or moving a role, linking a login and a member leaving or being anonymised all
--     re-sync it (app.sync_leadership_team), so nobody has to remember.
--   * Leading it never counts as serving: it is not counted towards the number of teams
--     someone may join before approval (R3), nor in the nightly "many units" check-in flag.
-- -------------------------------------------------------------------------------------

alter table public.units add column is_leadership boolean not null default false;
comment on column public.units.is_leadership is
  'Migration 58: the Leadership team (one per church), led by the Resident Pastor; members follow leaders'' roles.';
create unique index units_one_leadership_team on public.units (church_id) where is_leadership;

-- Is this the church's Leadership team? Used by guards and the functions below.
create or replace function app.is_leadership_unit(p_unit uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((select u.is_leadership from public.units u where u.id = p_unit), false)
$$;
revoke all on function app.is_leadership_unit(uuid) from public, anon;
grant execute on function app.is_leadership_unit(uuid) to authenticated, service_role;

-- True only inside app.sync_leadership_team, in this transaction. The marker carries the
-- transaction id, so a value left over from another transaction never matches.
create or replace function app.in_leadership_sync() returns boolean
language sql volatile set search_path = ''
as $$
  select coalesce(current_setting('gsquad.leadership_sync', true), '') = txid_current()::text
$$;
revoke all on function app.in_leadership_sync() from public, anon;
grant execute on function app.in_leadership_sync() to authenticated, service_role;

-- -------------------------------------------------------------------------------------
-- 1. The Leadership team itself.
-- -------------------------------------------------------------------------------------
create or replace function app.add_leadership_team(p_church uuid) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
  v_name text := 'Leadership Team';
begin
  select u.id into v_id from public.units u where u.church_id = p_church and u.is_leadership;
  if v_id is not null then return v_id; end if;
  -- A serving unit may already be called that; never take it over, pick another name.
  if exists (select 1 from public.units u where u.church_id = p_church and lower(u.name) = lower(v_name)) then
    v_name := 'Leadership Team (Resident Pastor)';
  end if;
  perform set_config('gsquad.leadership_unit', txid_current()::text, true);
  insert into public.units (church_id, name, objectives, regular_monthly_need, is_leadership)
  values (p_church, v_name,
          'Every leader, led by the Resident Pastor. Members follow leaders'' roles and are kept by the app.',
          0, true)
  returning id into v_id;
  perform set_config('gsquad.leadership_unit', '', true);
  return v_id;
end $$;
revoke all on function app.add_leadership_team(uuid) from public, anon, authenticated;
grant execute on function app.add_leadership_team(uuid) to service_role;

-- The Leadership team's shape is fixed: it stays active, has no Purpose Head (so Purpose
-- Heads never read leaders' one-to-ones), needs no regular volunteers, and is never deleted.
-- Its name, objectives and target headcount may still be edited on Reference forms.
create or replace function app.units_leadership_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    if old.is_leadership then
      raise exception 'The Leadership team cannot be deleted' using errcode = '42501';
    end if;
    return old;
  end if;
  if (tg_op = 'INSERT' and new.is_leadership) or (tg_op = 'UPDATE' and new.is_leadership is distinct from old.is_leadership) then
    if coalesce(current_setting('gsquad.leadership_unit', true), '') <> txid_current()::text then
      raise exception 'The Leadership team is set up by the app' using errcode = '42501';
    end if;
  end if;
  if new.is_leadership and (not new.is_active or new.purpose_id is not null or new.regular_monthly_need <> 0) then
    raise exception 'The Leadership team stays active, sits under no purpose and needs no regular volunteers'
      using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app.units_leadership_guard() from public, anon, authenticated;
grant execute on function app.units_leadership_guard() to service_role;
create trigger a_units_leadership_guard before insert or update or delete on public.units
  for each row execute function app.units_leadership_guard();

-- Existing churches now; new churches when they are created.
do $$ begin perform app.add_leadership_team(c.id) from public.churches c; end $$;

create or replace function app.church_leadership_team() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform app.add_leadership_team(new.id);
  return null;
end $$;
revoke all on function app.church_leadership_team() from public, anon, authenticated;
grant execute on function app.church_leadership_team() to service_role;
create trigger churches_leadership_team after insert on public.churches
  for each row execute function app.church_leadership_team();

-- -------------------------------------------------------------------------------------
-- 2. Not a serving team: nothing that books, rotas or scopes a role may point at it.
-- -------------------------------------------------------------------------------------
create or replace function app.not_leadership_unit() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if new.unit_id is not null and (tg_op = 'INSERT' or new.unit_id is distinct from old.unit_id)
     and app.is_leadership_unit(new.unit_id) then
    raise exception 'The Leadership team is not a serving team; it is led by the Resident Pastor and follows leaders'' roles'
      using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app.not_leadership_unit() from public, anon, authenticated;
grant execute on function app.not_leadership_unit() to service_role;

-- Team Lead / Deputy assignments (the Resident Pastor leads it by role), rota needs and
-- bookings, projects, team-specific roles, service report sections and programmes.
create trigger a_not_leadership_unit before insert or update on public.role_assignments
  for each row execute function app.not_leadership_unit();
create trigger a_not_leadership_unit before insert or update on public.team_demand
  for each row execute function app.not_leadership_unit();
create trigger a_not_leadership_unit before insert or update on public.assignments
  for each row execute function app.not_leadership_unit();
create trigger a_not_leadership_unit before insert or update on public.projects
  for each row execute function app.not_leadership_unit();
create trigger a_not_leadership_unit before insert or update on public.church_roles
  for each row execute function app.not_leadership_unit();
create trigger a_not_leadership_unit before insert or update on public.service_report_sections
  for each row execute function app.not_leadership_unit();
create trigger a_not_leadership_unit before insert or update on public.unit_programmes
  for each row execute function app.not_leadership_unit();
-- Review 62 (Z07): team goals need a decider other than the team's lead; nobody but a proxy
-- could approve the Leadership team's, so it has none.
create trigger a_not_leadership_unit before insert or update on public.goals
  for each row execute function app.not_leadership_unit();

-- -------------------------------------------------------------------------------------
-- 3. Its members are kept by the app.
-- -------------------------------------------------------------------------------------
-- Who belongs: each current member record linked to an active login that holds at least
-- one active role. is_rp marks the Resident Pastor (shown as the team's Team Lead).
create or replace function app.leadership_people(p_church uuid)
returns table (person_id uuid, is_rp boolean)
language sql stable security definer set search_path = ''
as $$
  select u.person_id, bool_or(ra.role = 'resident_pastor')
  from public.app_users u
  join public.role_assignments ra on ra.user_id = u.id and ra.is_active
  join public.people p on p.id = u.person_id
  where u.church_id = p_church and u.is_active and u.person_id is not null
    and p.status <> 'left' and p.anonymised_at is null
  group by u.person_id
$$;
revoke all on function app.leadership_people(uuid) from public, anon, authenticated;
grant execute on function app.leadership_people(uuid) to service_role;

create or replace function app.sync_leadership_team(p_church uuid) returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_unit   uuid;
  v_lead   uuid;
  v_member uuid;
  v_rp     uuid;   -- the Resident Pastor's member record (Team Lead label)
  v_today  date := (now() at time zone 'Europe/London')::date;
begin
  select u.id into v_unit from public.units u where u.church_id = p_church and u.is_leadership;
  if v_unit is null then return; end if;
  -- One sync at a time per church, so two role changes at once cannot both add someone.
  perform pg_advisory_xact_lock(hashtextextended('gsquad.leadership_sync:' || p_church::text, 0));
  perform set_config('gsquad.leadership_sync', txid_current()::text, true);

  select r.id into v_lead   from public.church_roles r where r.church_id = p_church and r.default_key = 'team_lead';
  select r.id into v_member from public.church_roles r where r.church_id = p_church and r.default_key = 'member';

  -- Leaders no longer: end their place (history kept, like any team).
  update public.unit_memberships m
     set status = 'ended', ended_on = v_today
   where m.unit_id = v_unit and m.status <> 'ended'
     and not exists (select 1 from app.leadership_people(p_church) l where l.person_id = m.person_id);

  -- One Team Lead label: the Resident Pastor's record. If two records hold the role for a
  -- moment (a handover), the one already labelled keeps it, so the label does not flip.
  select l.person_id into v_rp
  from app.leadership_people(p_church) l
  where l.is_rp
  order by exists (select 1 from public.unit_memberships m
                   where m.unit_id = v_unit and m.person_id = l.person_id and m.status <> 'ended'
                     and m.church_role_id = v_lead) desc, l.person_id
  limit 1;

  -- Labels: first take Team Lead away from everyone else (one Team Lead per team), then
  -- give it to the Resident Pastor; every other leader is a Member.
  update public.unit_memberships m
     set church_role_id = v_member
   where m.unit_id = v_unit and m.status <> 'ended' and m.person_id is distinct from v_rp
     and m.church_role_id is distinct from v_member;
  update public.unit_memberships m
     set church_role_id = v_lead
   where m.unit_id = v_unit and m.status <> 'ended' and m.person_id = v_rp
     and m.church_role_id is distinct from v_lead;

  -- New leaders join.
  insert into public.unit_memberships (church_id, person_id, unit_id, church_role_id, status, joined_on)
  select p_church, l.person_id, v_unit, case when l.person_id = v_rp then v_lead else v_member end, 'active', v_today
  from app.leadership_people(p_church) l
  where not exists (select 1 from public.unit_memberships m
                    where m.unit_id = v_unit and m.person_id = l.person_id and m.status <> 'ended');

  perform set_config('gsquad.leadership_sync', '', true);
end $$;
revoke all on function app.sync_leadership_team(uuid) from public, anon, authenticated;
grant execute on function app.sync_leadership_team(uuid) to service_role;

-- Re-sync after anything that changes who is a leader. Statement-level, so a bulk change
-- syncs once. Review 62 (Z04, Z05, Z09):
--   * only the signed-in leader's own church (each login belongs to one church); the system
--     (no signed-in user: migrations, jobs, admin fixes) syncs every church;
--   * the church lock is taken BEFORE the statement, ahead of the per-person role locks, so
--     two transactions changing roles always take locks in the same order (no deadlock);
--   * app_users only for the columns that matter (not a display-name edit);
--   * nothing while a church is being removed, so a teardown does not re-create places.
create or replace function app.leadership_churches() returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select c.id from public.churches c
  where (app.current_church_id() is null or c.id = app.current_church_id())
    and coalesce(current_setting('gsquad.church_deleting', true), '') = ''
  order by c.id
$$;
revoke all on function app.leadership_churches() from public, anon, authenticated;
grant execute on function app.leadership_churches() to service_role;

create or replace function app.leadership_team_lock() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('gsquad.leadership_sync:' || c::text, 0))
  from app.leadership_churches() c;
  return null;
end $$;
revoke all on function app.leadership_team_lock() from public, anon, authenticated;
grant execute on function app.leadership_team_lock() to service_role;

create or replace function app.leadership_team_resync() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform app.sync_leadership_team(c) from app.leadership_churches() c;
  return null;
end $$;
revoke all on function app.leadership_team_resync() from public, anon, authenticated;
grant execute on function app.leadership_team_resync() to service_role;

create trigger a_leadership_team_lock before insert or update or delete on public.role_assignments
  for each statement execute function app.leadership_team_lock();
create trigger zz_leadership_team_sync after insert or update or delete on public.role_assignments
  for each statement execute function app.leadership_team_resync();
create trigger a_leadership_team_lock before insert or delete or update of is_active, person_id, church_id on public.app_users
  for each statement execute function app.leadership_team_lock();
create trigger zz_leadership_team_sync after insert or delete or update of is_active, person_id, church_id on public.app_users
  for each statement execute function app.leadership_team_resync();
create trigger a_leadership_team_lock before update of status, anonymised_at on public.people
  for each statement execute function app.leadership_team_lock();
create trigger zz_leadership_team_sync after update of status, anonymised_at on public.people
  for each statement execute function app.leadership_team_resync();

-- Nobody writes Leadership team places by hand: only the sync above, anonymisation (which
-- ends a person's places) and the system. Runs before the other membership guards.
create or replace function app.leadership_membership_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() or app.in_leadership_sync()
     or current_setting('gsquad.anonymising', true) = 'on' then
    return coalesce(new, old);
  end if;
  if (tg_op <> 'INSERT' and app.is_leadership_unit(old.unit_id))
     or (tg_op <> 'DELETE' and app.is_leadership_unit(new.unit_id)) then
    raise exception 'The Leadership team follows leaders'' roles and is kept by the app; change the leader''s roles instead'
      using errcode = '42501';
  end if;
  return coalesce(new, old);
end $$;
revoke all on function app.leadership_membership_guard() from public, anon, authenticated;
grant execute on function app.leadership_membership_guard() to service_role;
create trigger a_leadership_membership_guard before insert or update or delete on public.unit_memberships
  for each row execute function app.leadership_membership_guard();

-- -------------------------------------------------------------------------------------
-- 4. Current definitions, changed only where marked "Migration 58".
-- -------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.membership_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_live int;
  v_max int;
begin
  if app.is_system() then return new; end if;
  -- Migration 58: the Leadership team is kept by app.sync_leadership_team (its marker is
  -- checked by app.leadership_membership_guard, which runs first); not a serving team.
  if app.in_leadership_sync() and app.is_leadership_unit(new.unit_id) then return new; end if;

  if tg_op = 'UPDATE' and (new.person_id <> old.person_id or new.unit_id <> old.unit_id or new.church_id <> old.church_id) then
    raise exception 'Person and unit of a membership cannot be changed; end it and add a new one' using errcode = '42501';
  end if;

  -- SECURITY REVIEW 23 (R05): one team change at a time per person, so two teams adding the
  -- same person at the same moment cannot both count the other as not yet there.
  perform pg_advisory_xact_lock(hashtextextended('gsquad-teams:' || new.person_id::text, 0));
  select s.units_before_approval into v_max from public.church_settings s where s.church_id = new.church_id;
  select count(*) into v_live from public.unit_memberships m
  where m.person_id = new.person_id and m.status = 'active' and m.id <> new.id
    and not app.is_leadership_unit(m.unit_id);   -- Migration 58: leading is not serving (R3)

  if tg_op = 'INSERT' then
    new.approved_by := null;
    if v_live >= v_max then
      if app.has_role('gsquad_coordinator') then
        new.status := 'active';
        new.approved_by := (select auth.uid());
      else
        new.status := 'pending_approval';     -- waits for the G-Squad Coordinator
        perform app.audit('serving_approval_requested', 'unit_memberships', new.id,
                          jsonb_build_object('kind', 'team', 'person_id', new.person_id, 'unit_id', new.unit_id));
      end if;
    elsif new.status = 'pending_approval' then
      new.status := 'active';
    end if;
    return new;
  end if;

  -- UPDATE: approving a pending membership is for the G-Squad Coordinator only.
  if old.status = 'pending_approval' and new.status = 'active' then
    -- Migration 50 (review 53, P06): or a proxy covering the Coordinator, deciding through
    -- public.decide_serving_approval (which marks the request).
    if not (app.has_role('gsquad_coordinator') or (current_setting('gsquad.serving_decision', true) = new.id::text and app.acting_has_role('gsquad_coordinator'))) then
      raise exception 'The G-Squad Coordinator must approve joining another team' using errcode = '42501';
    end if;
    new.approved_by := (select auth.uid());
  elsif new.approved_by is distinct from old.approved_by then
    raise exception 'approved_by is set automatically' using errcode = '42501';
  end if;
  -- SECURITY REVIEW 23 (R03): only the Coordinator decides a waiting request. Others may
  -- withdraw it (end it): the team's lead, who asked, or the Operations Lead. Before, the
  -- Resident Pastor, who may update memberships (migration 7), could end a waiting request,
  -- which declines it, although the Resident Pastor is kept in the loop read-only.
  -- SECURITY REVIEW 23 (R04): a withdrawal is logged, so it does not just vanish from the list.
  if old.status = 'pending_approval' and new.status = 'ended'
     and current_setting('gsquad.serving_decision', true) is distinct from new.id::text then
    if not (app.is_unit_lead_of(new.unit_id) or app.has_role('operations_lead')) then
      raise exception 'The G-Squad Coordinator decides this request; the team''s lead can withdraw it' using errcode = '42501';
    end if;
    perform app.audit('serving_approval_decided', 'unit_memberships', new.id,
                      jsonb_build_object('kind', 'team', 'decision', 'withdrawn', 'person_id', new.person_id, 'unit_id', new.unit_id));
  end if;
  -- Re-activating an ended membership counts as joining again.
  if old.status = 'ended' and new.status = 'active' and v_live >= v_max and not app.has_role('gsquad_coordinator') then
    new.status := 'pending_approval';
    perform app.audit('serving_approval_requested', 'unit_memberships', new.id,
                      jsonb_build_object('kind', 'team', 'person_id', new.person_id, 'unit_id', new.unit_id));
  end if;
  -- ended_on follows status.
  if new.status = 'ended' and new.ended_on is null then new.ended_on := current_date; end if;
  if new.status <> 'ended' then new.ended_on := null; end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION app.membership_reopen_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if app.is_system() then return new; end if;
  -- Migration 58: a leader given a role again rejoins the Leadership team automatically.
  if app.in_leadership_sync() and app.is_leadership_unit(new.unit_id) then return new; end if;
  if old.status = 'ended' and new.status <> 'ended' then
    if not app.has_any_role(array['operations_lead','resident_pastor']::public.app_role[]) then
      raise exception 'Only the Operations Lead can bring someone back into a unit' using errcode = '42501';
    end if;
    if exists (select 1 from public.people p where p.id = new.person_id and p.anonymised_at is not null) then
      raise exception 'This record has been anonymised and cannot join a unit' using errcode = '42501';
    end if;
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION app.raise_automatic_flags()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_count int := 0; v_rows int;
begin
  -- Inactive volunteers.
  insert into public.checkin_flags (church_id, person_id, source, raised_by)
  select e.church_id, e.person_id, 'inactive', null
  from public.v_engagement e where e.engagement = 'inactive'
  on conflict do nothing;
  get diagnostics v_rows = row_count; v_count := v_count + v_rows;

  -- New volunteers reaching 90 days (or the church's setting), flagged once.
  insert into public.checkin_flags (church_id, person_id, source, raised_by)
  select p.church_id, p.id, 'new_90_days', null
  from public.people p join public.church_settings s on s.church_id = p.church_id
  where p.status = 'active'
    and p.date_joined between current_date - (s.new_volunteer_days + 6) and current_date - s.new_volunteer_days
    and not exists (select 1 from public.checkin_flags f where f.person_id = p.id and f.source = 'new_90_days')
  on conflict do nothing;
  get diagnostics v_rows = row_count; v_count := v_count + v_rows;

  -- Serving in more units than the church allows.
  insert into public.checkin_flags (church_id, person_id, source, raised_by)
  select p.church_id, p.id, 'many_units', null
  from public.people p join public.church_settings s on s.church_id = p.church_id
  where p.status = 'active'
    and (select count(*) from public.unit_memberships m where m.person_id = p.id and m.status = 'active'
           and not app.is_leadership_unit(m.unit_id)) > s.units_before_approval   -- Migration 58
  on conflict do nothing;
  get diagnostics v_rows = row_count; v_count := v_count + v_rows;

  -- Over their limit in each of the last two full months.
  insert into public.checkin_flags (church_id, person_id, source, raised_by)
  select p.church_id, p.id, 'over_limit_two_months', null
  from public.people p
  where p.status = 'active'
    and app.hours_in_month(p.id, (date_trunc('month', current_date) - interval '1 month')::date) > app.hours_limit(p.id)
    and app.hours_in_month(p.id, (date_trunc('month', current_date) - interval '2 months')::date) > app.hours_limit(p.id)
  on conflict do nothing;
  get diagnostics v_rows = row_count; v_count := v_count + v_rows;

  -- Migration 30 (decision of 25 Oct 2026): leaders holding more leadership at once than the
  -- church allows (Team Lead or Deputy roles, plus live projects they own), when their account
  -- is linked to their G-Squad record. A flag only: their serving limit is unchanged.
  -- SECURITY REVIEW 20 (F02): only on a current G-Squad member (not left, paused or
  -- anonymised), and not again within 90 days of the last such check-in being closed. Before,
  -- a flag closed by the Pastoral Lead ("we have talked") was raised again the next night for
  -- as long as the leader held the same roles, and a flag could be raised on an anonymised record.
  insert into public.checkin_flags (church_id, person_id, source, raised_by)
  select l.church_id, l.person_id, 'leader_load', null
  from app.leader_loads(null) l
  join public.people p on p.id = l.person_id and p.church_id = l.church_id
  where l.over and p.status = 'active' and p.anonymised_at is null
    and not exists (select 1 from public.checkin_flags f
                    where f.person_id = l.person_id and f.source = 'leader_load'
                      and (f.status = 'open' or f.closed_at > now() - interval '90 days'))
  on conflict do nothing;
  get diagnostics v_rows = row_count; v_count := v_count + v_rows;

  return v_count;
end $function$;

CREATE OR REPLACE FUNCTION public.church_dashboard()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_church uuid := app.current_church_id();
  v_today date := (now() at time zone 'Europe/London')::date;
  v_q date := date_trunc('quarter', v_today)::date;
  v jsonb;
begin
  -- The leadership group and the roles that plan across the church (app.is_dashboard_reader).
  if v_church is null or not app.is_dashboard_reader() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;

  with ppl as (   -- current G-Squad members (not left, not anonymised)
    select p.id, p.status, app.engagement_of(p.id) as eng
    from public.people p
    where p.church_id = v_church and p.status <> 'left' and p.anonymised_at is null
  ),
  live as (       -- their live memberships in active units
    select m.person_id, m.unit_id
    from public.unit_memberships m
    join ppl on ppl.id = m.person_id
    join public.units u on u.id = m.unit_id and u.is_active and not u.is_leadership   -- Migration 58: serving teams only
    where m.status <> 'ended'
  ),
  next_grid as (
    select g.id, g.service_date, g.status, g.version, g.project_id
    from public.service_grids g
    where g.church_id = v_church and g.is_sunday and g.service_date >= v_today
    order by g.service_date limit 1
  )
  select jsonb_build_object(
    'as_of', v_today,
    'volunteers', (select count(*) from ppl),
    'team_places', (select count(*) from live),
    'multi_unit', (select count(*) from (select person_id from live group by person_id having count(*) >= 2) x),
    'units', (select count(*) from public.units u where u.church_id = v_church and u.is_active and not u.is_leadership),
    'purposes', (select count(*) from public.purposes pu where pu.church_id = v_church),
    'engagement', jsonb_build_object(
        'active',     (select count(*) from ppl where eng = 'active'),
        'occasional', (select count(*) from ppl where eng = 'occasional'),
        'new',        (select count(*) from ppl where eng = 'new'),
        'inactive',   (select count(*) from ppl where eng = 'inactive'),
        'paused',     (select count(*) from ppl where eng = 'paused')),
    'over_limit', (select count(*) from ppl where ppl.status = 'active'
                   and app.hours_in_month(ppl.id, v_today) > app.hours_limit(ppl.id)),   -- migration 28: by hours
    -- SECURITY REVIEW 12 (R03): current members only, like every other figure here.
    'checkins_open', (select count(*) from public.checkin_flags f join ppl on ppl.id = f.person_id where f.status = 'open'),
    'inputs_outstanding', (select count(*) from public.project_inputs i where i.church_id = v_church and i.status <> 'received'),
    'inputs_overdue', (select count(*) from public.project_inputs i
                       where i.church_id = v_church and i.status <> 'received' and i.due_on < v_today),
    'units_table', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'unit_id', u.id, 'name', u.name, 'purpose', pu.name,
                 'headcount', (select count(*) from live where live.unit_id = u.id),
                 'target', u.target_headcount,
                 'active', (select count(*) from live join ppl on ppl.id = live.person_id
                            where live.unit_id = u.id and ppl.eng = 'active'),
                 'open_8_weeks', app.unit_open_slots(u.id, v_today, v_today + 56),
                 'one_to_ones_quarter', app.one_to_ones_seen(u.id, v_q))
               order by u.name)
        from public.units u left join public.purposes pu on pu.id = u.purpose_id
        where u.church_id = v_church and u.is_active and not u.is_leadership), '[]'::jsonb),
    'next_sunday', (select jsonb_build_object(
                      'grid_id', ng.id, 'service_date', ng.service_date, 'status', ng.status, 'version', ng.version,
                      'units_needed', (select count(distinct td.unit_id) from public.team_demand td where td.project_id = ng.project_id),
                      'open_slots', (select coalesce(sum(app.unit_open_slots(x.unit_id, ng.service_date, ng.service_date)), 0)
                                     from (select distinct td.unit_id from public.team_demand td where td.project_id = ng.project_id) x))
                    from next_grid ng)
  ) into v;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION public.capacity_calendar(p_year integer)
 RETURNS TABLE(unit_id uuid, unit_name text, month date, spare numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not app.has_any_role(array['resident_pastor','purpose_head','gsquad_coordinator','unit_lead',
                                'deputy_unit_lead','operations_lead']::public.app_role[]) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  return query
    select u.id, u.name, m::date, app.unit_capacity(u.id, m::date)
    from public.units u
    cross join generate_series(make_date(p_year, 1, 1), make_date(p_year, 12, 1), interval '1 month') m
    where u.church_id = app.current_church_id() and u.is_active and not u.is_leadership   -- Migration 58
    order by u.name, m;
end $function$;

CREATE OR REPLACE FUNCTION public.maturity_report(p_quarter date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_church uuid := app.current_church_id();
  v_q date := date_trunc('quarter', coalesce(p_quarter, (now() at time zone 'Europe/London')::date))::date;
  v_end date := (v_q + interval '3 months')::date;
  v_leadership jsonb;
  v_pathway jsonb;
  v_rest jsonb;
  v_faith boolean;
begin
  -- The roles that read the monthly report and the four focus areas.
  if not app.has_any_role(array['gsquad_coordinator','resident_pastor','purpose_head',
                                'operations_lead','pastoral_lead']::public.app_role[]) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  -- SECURITY REVIEW 28 (Ann A01): team by team, a count in a small team is a person, so
  -- maturity events are counted per team only for the Coordinator and the Resident Pastor (who
  -- may see every member's faith) and the Operations Lead (decision of 27 Nov 2026). For the others the team's attended_maturity is null and
  -- took_part leaves maturity events out. Church-wide habit totals stay for all five roles,
  -- as the pathway counts do (review 27, P05).
  v_faith := app.has_any_role(array['gsquad_coordinator','resident_pastor','operations_lead']::public.app_role[]);   -- Ops Lead: decision of 27 Nov 2026

  -- Leadership: members at each stage now (active members in a live team place, counted once
  -- per stage), and moves to a later stage during the quarter.
  with live as (
    select distinct m.person_id, m.leadership_stage_id
    from public.unit_memberships m join public.people p on p.id = m.person_id
    where m.church_id = v_church and m.status = 'active' and p.status = 'active' and p.anonymised_at is null
      and not app.is_leadership_unit(m.unit_id)   -- Review 62 (Z08): serving teams' pipeline only
  ), moves as (
    select c.person_id
    from public.leadership_stage_changes c
    join public.leadership_stages fs on fs.id = c.from_stage_id
    join public.leadership_stages ts on ts.id = c.to_stage_id
    where c.church_id = v_church and c.changed_on >= v_q and c.changed_on < v_end and ts.sort_order > fs.sort_order
  )
  select jsonb_build_object(
           'stages', (select coalesce(jsonb_agg(jsonb_build_object('stage', ls.name,
                               'members', (select count(distinct l.person_id) from live l where l.leadership_stage_id = ls.id))
                             order by ls.sort_order), '[]')
                      from public.leadership_stages ls where ls.church_id = v_church),
           'no_stage', (select count(distinct l.person_id) from live l
                        where l.leadership_stage_id is null
                          and not exists (select 1 from live l2 where l2.person_id = l.person_id and l2.leadership_stage_id is not null)),
           'moves_up', (select count(*) from moves),
           'members_moved_up', (select count(distinct person_id) from moves),
           'leadership_courses', (select count(*) from public.course_completions c join public.course_types t on t.id = c.course_type_id
                                  where c.church_id = v_church and t.kind = 'leadership' and c.completed_on >= v_q and c.completed_on < v_end))
    into v_leadership;

  -- Pathway: each active member's latest stage reached by the quarter's end, and moves to a
  -- later stage recorded in the quarter (first entries counted apart).
  with entries as (
    select x.person_id, x.reached_on, x.recorded_at, s.stage_no, s.id as stage_id,
           lag(s.stage_no) over (partition by x.person_id order by x.reached_on, x.recorded_at) as prev_no
    from public.person_pathway x join public.pathway_stages s on s.id = x.stage_id
    where x.church_id = v_church and x.reached_on < v_end
  ), latest as (
    select distinct on (e.person_id) e.person_id, e.stage_id
    from entries e join public.people p on p.id = e.person_id
    where p.status = 'active' and p.anonymised_at is null
    order by e.person_id, e.reached_on desc, e.recorded_at desc
  )
  select jsonb_build_object(
           'stages', (select coalesce(jsonb_agg(jsonb_build_object('stage', s.name, 'stage_no', s.stage_no,
                               'members', (select count(*) from latest l where l.stage_id = s.id))
                             order by s.stage_no), '[]')
                      from public.pathway_stages s where s.church_id = v_church),
           'not_recorded', (select count(*) from public.people p
                            where p.church_id = v_church and p.status = 'active' and p.anonymised_at is null
                              and not exists (select 1 from latest l where l.person_id = p.id)),
           'moved_on', (select count(*) from entries e where e.reached_on >= v_q and e.prev_no is not null and e.stage_no > e.prev_no),
           'first_recorded', (select count(*) from entries e where e.reached_on >= v_q and e.prev_no is null))
    into v_pathway;

  select jsonb_build_object(
           'members', (select count(*) from public.people p
                       where p.church_id = v_church and p.status = 'active' and p.anonymised_at is null),
           'courses', (select coalesce(jsonb_agg(jsonb_build_object('course', t.name, 'kind', t.kind,
                               'completed', (select count(*) from public.course_completions c
                                             where c.course_type_id = t.id and c.completed_on >= v_q and c.completed_on < v_end))
                             order by t.sort_order), '[]')
                       from public.course_types t where t.church_id = v_church),
           'water_baptisms', (select count(*) from public.person_faith f
                              where f.church_id = v_church and f.water_baptism_date >= v_q and f.water_baptism_date < v_end),
           'spirit_baptisms', (select count(*) from public.person_faith f
                               where f.church_id = v_church and f.holy_spirit_baptism_date >= v_q and f.holy_spirit_baptism_date < v_end),
           'new_members', (select count(*) from public.people p
                           where p.church_id = v_church and p.anonymised_at is null and p.date_joined >= v_q and p.date_joined < v_end),
           -- Settled in during the quarter: the six recorded steps all done, the last of them in it.
           'settled_in', (select count(*) from (
                            select s.person_id from public.assimilation_steps s
                            where s.church_id = v_church
                            group by s.person_id
                            having count(distinct s.step) = 6 and max(s.done_on) >= v_q and max(s.done_on) < v_end) z),
           'day_30_held', (select count(*) from public.assimilation_steps s
                           where s.church_id = v_church and s.step = 'day_30_conversation' and s.done_on >= v_q and s.done_on < v_end),
           'day_90_held', (select count(*) from public.assimilation_steps s
                           where s.church_id = v_church and s.step = 'day_90_conversation' and s.done_on >= v_q and s.done_on < v_end),
           -- Pairings open at the quarter's end, by kind, and those started in it.
           'pairings', (select coalesce(jsonb_agg(jsonb_build_object('kind', k.kind,
                               'open', (select count(*) from public.member_mentors mm
                                        where mm.church_id = v_church and mm.kind = k.kind and mm.started_on < v_end
                                          and (mm.ended_on is null or mm.ended_on >= v_end)),
                               'started', (select count(*) from public.member_mentors mm
                                           where mm.church_id = v_church and mm.kind = k.kind
                                             and mm.started_on >= v_q and mm.started_on < v_end))
                             order by k.kind), '[]')
                        from unnest(enum_range(null::public.mentor_kind)) as k(kind)),
           'one_to_ones', (select count(distinct o.person_id) from public.one_to_ones o
                           where o.church_id = v_church and o.quarter_start = v_q
                             and not app.is_leadership_unit(o.unit_id)),   -- Review 62 (Z08): Team Leads' one-to-ones
           -- Migration 36 (decision of 27 Nov 2026): taking part in maturity events (prayer,
           -- Bible study, or an event whose primary aim is Discipleship & Maturity) counts as a
           -- maturity habit. Counts only: facts, never a score for anyone.
           'habits', (select jsonb_build_object(
                        'maturity_events', count(distinct ea.project_id),
                        'attendances', count(*),
                        'members_attending', count(distinct ea.person_id),
                        'members_attending_3_plus', (select count(*) from (
                            select ea2.person_id from public.event_attendance ea2
                            where ea2.church_id = v_church and ea2.attended_on >= v_q and ea2.attended_on < v_end
                              and app.is_maturity_event(ea2.project_id)
                            group by ea2.person_id having count(*) >= 3) z))
                      from public.event_attendance ea
                      where ea.church_id = v_church and ea.attended_on >= v_q and ea.attended_on < v_end
                        and app.is_maturity_event(ea.project_id)),
           -- Team engagement: per active team, members who attended an event or served on one
           -- (not Sundays) in the quarter, and members on a planning committee.
           'teams', (select coalesce(jsonb_agg(jsonb_build_object(
                        'team', u.name,
                        'members', t.members, 'took_part', t.took_part, 'attended_maturity', t.maturity, 'on_committees', t.committees)
                        order by u.name), '[]')
                     from public.units u
                     cross join lateral (
                       select count(distinct m.person_id) as members,
                              count(distinct m.person_id) filter (where
                                exists (select 1 from public.event_attendance ea
                                        where ea.person_id = m.person_id and ea.attended_on >= v_q and ea.attended_on < v_end
                                          and (v_faith or not app.is_maturity_event(ea.project_id)))
                                or exists (select 1 from public.assignments a
                                           where a.person_id = m.person_id and a.unit_id = m.unit_id
                                             and a.status in ('planned', 'served') and a.serve_date >= v_q and a.serve_date < v_end
                                             and not app.is_sunday_project(a.project_id))) as took_part,
                              case when v_faith then count(distinct m.person_id) filter (where
                                exists (select 1 from public.event_attendance ea
                                        where ea.person_id = m.person_id and ea.attended_on >= v_q and ea.attended_on < v_end
                                          and app.is_maturity_event(ea.project_id))) end as maturity,
                              count(distinct m.person_id) filter (where
                                exists (select 1 from public.project_committee_members cm join public.projects p on p.id = cm.project_id
                                        where cm.person_id = m.person_id and p.starts_at < v_end
                                          and (p.ends_at >= v_q)
                                          and p.status in ('approved', 'in_progress', 'done'))) as committees   -- SECURITY REVIEW 28 (Ann A03)
                       from public.unit_memberships m join public.people pp on pp.id = m.person_id
                       where m.unit_id = u.id and m.status = 'active' and pp.status = 'active' and pp.anonymised_at is null) t
                     where u.church_id = v_church and u.is_active and not u.is_leadership))   -- Migration 58
    into v_rest;

  return jsonb_build_object('quarter_start', v_q, 'quarter_end', (v_end - 1),
                            'leadership', v_leadership, 'pathway', v_pathway) || v_rest;
end $function$;

CREATE OR REPLACE FUNCTION app.is_unit_lead_of(p_unit uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1
    from public.role_assignments ra
    join public.app_users u on u.id = ra.user_id and u.is_active
    where ra.user_id = (select auth.uid()) and ra.role = 'unit_lead'
      and ra.unit_id = p_unit and ra.is_active
  )
  -- Migration 58 (Paul, 4 Dec 2026): the Resident Pastor leads the Leadership team, by role
  -- rather than by a Team Lead assignment, so it follows whoever is Resident Pastor.
  or (app.is_leadership_unit(p_unit) and app.has_role('resident_pastor')
      and exists (select 1 from public.units u where u.id = p_unit and u.church_id = app.current_church_id()))   -- Review 62 (Z06)
$function$;

-- "Serving in a team" (newsletter team, fair share, only-in-my-teams) means a serving team.
CREATE OR REPLACE FUNCTION app.only_in_my_teams(p_person uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.unit_memberships m where m.person_id = p_person and m.status <> 'ended'
                 and not app.is_leadership_unit(m.unit_id))   -- Migration 58
     and not exists (select 1 from public.unit_memberships m
                     where m.person_id = p_person and m.status <> 'ended' and not app.is_unit_lead_of(m.unit_id)
                       and not app.is_leadership_unit(m.unit_id))
$function$;

CREATE OR REPLACE FUNCTION public.fair_share(p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_church uuid := app.current_church_id();
  v_from date := date_trunc('month', coalesce(p_month, current_date))::date;
  v_to date := (date_trunc('month', coalesce(p_month, current_date)) + interval '1 month')::date;
  v jsonb;
begin
  -- The Church Dashboard's readers (migration 22: not the TECi Coordinator).
  if v_church is null or not app.is_dashboard_reader() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  with members as (
    -- Active members in at least one team.
    -- SECURITY REVIEW 20 (F08): ... that is still running, as the Church Dashboard counts
    -- (migration 28). Before, members left only in a closed team were counted as "not asked".
    select p.id from public.people p
    where p.church_id = v_church and p.status = 'active' and p.anonymised_at is null
      and exists (select 1 from public.unit_memberships m join public.units u on u.id = m.unit_id and u.is_active and not u.is_leadership   -- Migration 58
                  where m.person_id = p.id and m.status = 'active')
  ),
  hrs as (
    -- SECURITY REVIEW 20 (F05): only this month's live slots are joined (the person and date
    -- index), not every slot each member ever had.
    select m.id, coalesce(sum(a.hours), 0) as h
    from members m
    left join public.assignments a on a.person_id = m.id and a.status in ('planned', 'served')
                                   and a.serve_date >= v_from and a.serve_date < v_to
    group by m.id
  ),
  ranked as (
    select h, row_number() over (order by h desc) as rn, count(*) over () as n from hrs
  )
  select jsonb_build_object(
    'month', v_from,
    'members', (select count(*) from hrs),
    'bands', jsonb_build_object(
      'none',        (select count(*) from hrs where h = 0),
      'up_to_3',     (select count(*) from hrs where h > 0 and h <= 3),
      'three_to_6',  (select count(*) from hrs where h > 3 and h <= 6),
      'six_to_9',    (select count(*) from hrs where h > 6 and h <= 9),
      'over_9',      (select count(*) from hrs where h > 9)),
    -- Share of all hours given by the busiest fifth; null with no hours.
    -- SECURITY REVIEW 20 (F01): and null with fewer than 10 members, so the busiest fifth is
    -- always at least two people. Before, with five members or fewer the "fifth" was one person
    -- and, with the church's total hours (also returned), every dashboard reader, Team Leads
    -- included, could work out that one person's hours. The total is no longer returned: the
    -- screen never showed it.
    'busiest_fifth_share', (select case when sum(h) > 0 and count(*) >= 10
                                        then round(100 * sum(h) filter (where rn <= ceil(n * 0.2)) / sum(h))
                                   end from ranked),
    -- Active members with no slot at all (any status but cancelled) in the three months to the
    -- end of this one.
    'not_asked_3_months', (select count(*) from members m
                           where not exists (select 1 from public.assignments a
                                             where a.person_id = m.id and a.status <> 'cancelled'
                                               and a.serve_date >= (v_from - interval '2 months')::date
                                               and a.serve_date < v_to)),
    'leaders_over', (select count(*) from app.leader_loads(v_church) l where l.over)
  ) into v;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION app.limited_roles_tidy()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n integer := 0; k integer;
begin
  update public.role_assignments ra set is_active = false
   where ra.is_active and ra.role in ('teci_coordinator', 'newsletter_editor')
     and cardinality(app.maturity_purpose_ids(ra.church_id)) > 0
     and not app.is_maturity_member(ra.user_id);
  get diagnostics k = row_count; n := n + k;
  delete from public.newsletter_team t
   where not exists (select 1 from public.people p
                     join public.unit_memberships um on um.person_id = p.id and um.status = 'active' and not app.is_leadership_unit(um.unit_id)   -- Migration 58
                     where p.id = t.person_id and p.status = 'active' and p.anonymised_at is null);
  get diagnostics k = row_count; n := n + k;
  return n;
end $function$;

CREATE OR REPLACE FUNCTION public.add_newsletter_team_member(p_person uuid, p_contribution text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
  if not app.can_keep_newsletter_team() then
    raise exception 'Only a Newsletter Editor or the G-Squad Coordinator keeps the newsletter team' using errcode = '42501';
  end if;
  if not exists (select 1 from public.people p
                 join public.unit_memberships um on um.person_id = p.id and um.status = 'active' and not app.is_leadership_unit(um.unit_id)   -- Migration 58
                 where p.id = p_person and p.church_id = app.current_church_id() and p.status = 'active' and p.anonymised_at is null) then
    raise exception 'Choose a G-Squad member who is serving in a team' using errcode = '22023';
  end if;
  insert into public.newsletter_team (church_id, person_id, contribution)
  values (app.current_church_id(), p_person, nullif(btrim(left(p_contribution, 60)), ''))
  on conflict (church_id, person_id) do nothing
  returning id into v_id;
  if v_id is null then raise exception 'They are already on the team' using errcode = '23505'; end if;
  -- Q08: say who, so the log still reads after they are removed.
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (app.current_church_id(), (select auth.uid()), 'newsletter_team_added', 'people', p_person, jsonb_build_object('team_row', v_id));
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.newsletter_team_list()
 RETURNS TABLE(id uuid, display_name text, contribution text, still_serving boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select t.id, p.first_name || ' ' || p.surname, t.contribution,
         p.status = 'active' and exists (select 1 from public.unit_memberships um where um.person_id = p.id and um.status = 'active'
                 and not app.is_leadership_unit(um.unit_id))   -- Migration 58
  from public.newsletter_team t join public.people p on p.id = t.person_id
  where t.church_id = app.current_church_id()
    and app.has_any_role(array['newsletter_editor','gsquad_coordinator','resident_pastor','operations_lead']::public.app_role[])
  order by 2
$function$;

CREATE OR REPLACE FUNCTION public.newsletter_member_search(p_q text)
 RETURNS TABLE(person_id uuid, display_name text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with q as (select replace(replace(replace(btrim(coalesce(p_q, '')), '\', '\\'), '%', '\%'), '_', '\_') || '%' as pat,
                    char_length(btrim(coalesce(p_q, ''))) as len)
  select p.id, p.first_name || ' ' || p.surname
  from public.people p, q
  where app.can_keep_newsletter_team() and q.len between 2 and 60
    and p.church_id = app.current_church_id() and p.status = 'active' and p.anonymised_at is null
    and exists (select 1 from public.unit_memberships um where um.person_id = p.id and um.status = 'active'
                 and not app.is_leadership_unit(um.unit_id))   -- Migration 58
    and (p.first_name ilike q.pat escape '\' or p.surname ilike q.pat escape '\'
         or (p.first_name || ' ' || p.surname) ilike q.pat escape '\')
    and not exists (select 1 from public.newsletter_team t where t.person_id = p.id)
  order by 2
  limit 10
$function$;

-- Security review 62: leading the Leadership team means one-to-ones, not editing leaders'
-- records; leaders' one-to-ones are private to the writer and the Resident Pastor; a
-- Leadership place does not split anyone's serving capacity.
CREATE OR REPLACE FUNCTION app.can_edit_person(p_person uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.people p
    where p.id = p_person
      and p.church_id = app.current_church_id()
      and (
        app.has_role('gsquad_coordinator')
        -- Their Team Lead: Unit Lead of a unit they are in now (not ended).
        or exists (
          select 1 from public.unit_memberships m
          where m.person_id = p.id and m.status <> 'ended' and app.is_unit_lead_of(m.unit_id)
            and not app.is_leadership_unit(m.unit_id)   -- Review 62 (Z01)
        )
      )
  )
$function$;

CREATE OR REPLACE FUNCTION app.can_edit_faith(p_person uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.people p
    where p.id = p_person
      and p.church_id = app.current_church_id()
      -- SECURITY REVIEW FIX M02: never on an anonymised record. app.anonymise() deletes the
      -- faith row but leaves memberships in place, so the Coordinator (or a Team Lead of a
      -- still-active membership) could otherwise write special category data back onto a
      -- record that R8 or an erasure request has wiped. (people_guard already closes the
      -- member columns, L02.)
      and p.anonymised_at is null
      and (
        app.has_role('gsquad_coordinator')
        or exists (
          select 1 from public.unit_memberships m
          where m.person_id = p.id and m.status = 'active' and app.is_unit_lead_of(m.unit_id)
            and not app.is_leadership_unit(m.unit_id)   -- Review 62 (Z01)
        )
      )
  )
$function$;

CREATE OR REPLACE FUNCTION app.can_read_one_to_one(p_unit uuid, p_lead uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when app.is_leadership_unit(p_unit)
    -- Review 62 (Z02): leaders' one-to-ones (the Coordinator is a leader too): writer and RP only.
    then p_lead = (select auth.uid()) or app.has_role('resident_pastor')
    else (p_lead = (select auth.uid()) and not app.is_unit_deputy_of(p_unit))
      or app.has_any_role(array['resident_pastor','gsquad_coordinator']::public.app_role[])
      or app.is_purpose_head_of_unit(p_unit)
  end
$function$;

CREATE OR REPLACE FUNCTION app.can_see_walk(p_oto uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.one_to_ones o
                 where o.id = p_oto and o.church_id = app.current_church_id()
                   and ((o.lead_user_id = (select auth.uid()) and not app.is_unit_deputy_of(o.unit_id))
                        or app.has_role('resident_pastor')
                        -- Review 62 (Z02): not the Coordinator on leaders' one-to-ones.
                        or (app.has_role('gsquad_coordinator') and not app.is_leadership_unit(o.unit_id))))
$function$;

CREATE OR REPLACE FUNCTION app.unit_capacity(p_unit uuid, p_month date, p_exclude_project uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with bounds as (
    select date_trunc('month', p_month)::date as m_start,
           (date_trunc('month', p_month) + interval '1 month - 1 day')::date as m_end
  ),
  members as (
    select m.person_id
    from public.unit_memberships m
    join public.people p on p.id = m.person_id
    cross join bounds b
    where m.unit_id = p_unit and m.status = 'active' and p.status = 'active'
      and m.joined_on <= b.m_end
  ),
  offers as (
    select mb.person_id,
           app.personal_limit(mb.person_id)::numeric
             / greatest(1, (select count(*) from public.unit_memberships x
                            where x.person_id = mb.person_id and x.status = 'active'
                              and not app.is_leadership_unit(x.unit_id)))   -- Review 62 (Z03)
             * (1 - coalesce((
                  select sum(least(h.ends_on, b.m_end) - greatest(h.starts_on, b.m_start) + 1)
                  from public.holidays h
                  where h.person_id = mb.person_id and h.starts_on <= b.m_end and h.ends_on >= b.m_start
                ), 0)::numeric / (b.m_end - b.m_start + 1)) as offer
    from members mb, bounds b
  ),
  demand as (
    select coalesce(sum(d.slots_needed), 0) as slots
    from public.team_demand d
    join public.projects pr on pr.id = d.project_id, bounds b
    where d.unit_id = p_unit
      and d.on_date between b.m_start and b.m_end
      and pr.status in ('submitted', 'approved', 'in_progress')
      and (p_exclude_project is null or pr.id <> p_exclude_project)
  )
  select round(coalesce((select sum(offer) from offers), 0)
               - (select u.regular_monthly_need from public.units u where u.id = p_unit)
               - (select slots from demand), 1)
$function$;

-- -------------------------------------------------------------------------------------
-- 5. Fill the Leadership team now, from today's roles.
-- -------------------------------------------------------------------------------------
do $$ begin perform app.sync_leadership_team(c.id) from public.churches c; end $$;
