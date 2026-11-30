-- =====================================================================================
-- Migration 38: the goals framework (decisions of 29 Nov 2026, Paul).
--
-- Every project serves a goal, and goals are recognised at church and team levels.
--   * Church goals: entered by the Resident Pastor or the Operations Lead, and approved by the
--     Resident Pastor as agreed with the leadership (usually at the December Leaders' retreat).
--   * Team goals: drafted by the team's Team Lead, each serving at least one church goal of the
--     same year, and approved by the team's Purpose Head (or the Resident Pastor). Nobody
--     approves their own team's goal: where the team's Team Lead is also its purpose's Head, the
--     Operations Lead approves instead (decisions of 29 Nov 2026).
--   * A goal holds a statement, one of the four focus areas, and optionally a measure, a
--     baseline and a target (e.g. "Grow Greatness Communities from 6 to 10", groups, 6 -> 10).
--     Progress is typed each quarter by whoever keeps the goal. Goals are about the church's
--     work, never about people: ASHLIE values are never scored (R20) and no goal names a member.
--   * Projects: every event and every goal-based project is linked to at least one approved goal
--     of its year before it is submitted or approved. A church or purpose project links to
--     church goals; a team project to its own team's goals or to church goals. Ordinary Sundays,
--     routine team activities (linked through the team's programmes) and the Brief are exempt.
--     Every Sunday is exempt, special Sundays included (decision of 29 Nov 2026: "all but Sundays
--     and routine activities"). The links are fixed once the project is approved.
-- SECURITY REVIEW 31: a project is submitted and approved only with a goal that still fits it
-- (approved, of its year, of its level) (H01); a note is the decider's alone (H03); a goal with
-- recorded progress is not reopened (H04); a team goal is approved only while it serves an
-- approved church goal (H05); links are checked against the locked row (H06).
-- Goals and their progress are read across the church (they are plans, not personal data).
-- =====================================================================================

create type public.goal_status as enum ('draft', 'submitted', 'approved', 'retired');

create table public.goals (
  id           uuid primary key default gen_random_uuid(),
  church_id    uuid not null default app.current_church_id() references public.churches(id) on delete restrict,
  unit_id      uuid,                                   -- null = a church goal
  goal_year    smallint not null check (goal_year between 2025 and 2100),
  statement    text not null check (length(btrim(statement)) between 3 and 300),
  focus_area   public.focus_area not null,
  measure      text check (length(btrim(measure)) between 1 and 120),   -- what is counted, e.g. "groups"
  baseline     integer check (baseline between 0 and 1000000),
  target       integer check (target between 0 and 1000000),
  status       public.goal_status not null default 'draft',
  decision_note text check (length(decision_note) <= 1000),             -- why it was sent back
  created_by   uuid,
  approved_by  uuid,
  approved_at  timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (church_id, id),
  -- A target is for something counted.
  check (target is null or measure is not null),
  check (baseline is null or measure is not null),
  check ((status in ('approved', 'retired')) = (approved_at is not null)),
  foreign key (church_id, unit_id) references public.units(church_id, id) on delete cascade
);
create index goals_year on public.goals (church_id, goal_year);
create index goals_unit on public.goals (unit_id) where unit_id is not null;
comment on table public.goals is
  'Church and team goals for a year (migration 38). Team goals serve church goals; projects serve goals.';

-- Which church goals a team goal serves (at least one, same year).
create table public.goal_supports (
  church_id       uuid not null default app.current_church_id() references public.churches(id) on delete restrict,
  team_goal_id    uuid not null,
  church_goal_id  uuid not null,
  primary key (team_goal_id, church_goal_id),
  foreign key (church_id, team_goal_id) references public.goals(church_id, id) on delete cascade,
  foreign key (church_id, church_goal_id) references public.goals(church_id, id) on delete restrict
);
create index goal_supports_church_goal on public.goal_supports (church_goal_id);

-- Which goals a project serves.
create table public.project_goals (
  church_id   uuid not null default app.current_church_id() references public.churches(id) on delete restrict,
  project_id  uuid not null,
  goal_id     uuid not null,
  added_by    uuid,
  created_at  timestamptz not null default now(),
  primary key (project_id, goal_id),
  foreign key (church_id, project_id) references public.projects(church_id, id) on delete cascade,
  foreign key (church_id, goal_id) references public.goals(church_id, id) on delete restrict
);
create index project_goals_goal on public.project_goals (goal_id);

-- Progress towards a goal's target, once a quarter.
create table public.goal_progress (
  id          uuid primary key default gen_random_uuid(),
  church_id   uuid not null default app.current_church_id() references public.churches(id) on delete restrict,
  goal_id     uuid not null,
  quarter     date not null check (extract(day from quarter) = 1 and extract(month from quarter) in (1, 4, 7, 10)),
  value       integer not null check (value between 0 and 1000000),
  note        text check (length(note) <= 1000),
  recorded_by uuid,
  updated_at  timestamptz not null default now(),
  unique (goal_id, quarter),
  foreign key (church_id, goal_id) references public.goals(church_id, id) on delete cascade
);

-- -------------------------------------------------------------------------------------
-- Who keeps and who decides a goal
-- -------------------------------------------------------------------------------------
-- Keeps (drafts, records progress, retires): church goals, the Resident Pastor or the
-- Operations Lead (decision of 29 Nov 2026: either enters them); team goals, the team's Team Lead.
create or replace function app.can_keep_goal(p_unit uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select case when p_unit is null then app.has_any_role(array['resident_pastor','operations_lead']::public.app_role[])
              else app.is_unit_lead_of(p_unit) end
$$;
revoke all on function app.can_keep_goal(uuid) from public, anon;
grant execute on function app.can_keep_goal(uuid) to authenticated, service_role;

-- Is a Team Lead (or Deputy) of this team also the Head of its purpose? (Then that Purpose Head
-- would be approving their own team's goals, so the Operations Lead approves.)
-- SECURITY REVIEW 32 (J02, J05): Deputies count as the team; switched-off accounts do not.
create or replace function app.team_lead_heads_purpose(p_unit uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.units u
                 join public.role_assignments tl on tl.unit_id = u.id and tl.role in ('unit_lead', 'deputy_unit_lead') and tl.is_active
                 join public.app_users au on au.id = tl.user_id and au.is_active
                 join public.role_assignments ph on ph.user_id = tl.user_id and ph.role = 'purpose_head'
                                                and ph.purpose_id = u.purpose_id and ph.is_active
                 where u.id = p_unit and u.church_id = app.current_church_id())
$$;
revoke all on function app.team_lead_heads_purpose(uuid) from public, anon;
grant execute on function app.team_lead_heads_purpose(uuid) to authenticated, service_role;

-- Decides (approves or sends back): church goals, the Resident Pastor (recording what the
-- leadership agreed). Team goals: the Resident Pastor, or the team's Purpose Head, except
-- (decision of 29 Nov 2026) where the team's Team Lead is also that Purpose Head, when the
-- Operations Lead decides instead. Nobody decides their own team's goal.
create or replace function app.can_decide_goal(p_unit uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  -- SECURITY REVIEW 32: the team's own Team Lead or Deputy never decides (J02); another Purpose
  -- Head of the same purpose who does not lead the team still may (J04); the Operations Lead
  -- decides where one of the team's leaders heads its purpose.
  select case
    when p_unit is null then app.has_role('resident_pastor')
    when app.sees_unit(p_unit) then false
    else app.has_role('resident_pastor')
      or app.is_purpose_head_of_unit(p_unit)
      or (app.has_role('operations_lead') and app.team_lead_heads_purpose(p_unit))
  end
$$;
revoke all on function app.can_decide_goal(uuid) from public, anon;
grant execute on function app.can_decide_goal(uuid) to authenticated, service_role;

create or replace function app.goal_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_keeper boolean;
  v_decider boolean;
begin
  if app.is_system() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    -- Only a draft that nothing serves yet, by its keeper (foreign keys refuse a goal in use).
    if old.status <> 'draft' or not app.can_keep_goal(old.unit_id) then
      raise exception 'Only a draft goal is deleted, by whoever keeps it; retire an approved goal instead' using errcode = '42501';
    end if;
    return old;
  end if;
  v_keeper := app.can_keep_goal(new.unit_id);
  v_decider := app.can_decide_goal(new.unit_id);
  if tg_op = 'INSERT' then
    if not v_keeper then
      raise exception 'Church goals are entered by the Resident Pastor or the Operations Lead; team goals are drafted by the team''s Team Lead' using errcode = '42501';
    end if;
    if new.status <> 'draft' then
      raise exception 'A goal starts as a draft' using errcode = '23514';
    end if;
    new.created_by := (select auth.uid());
    new.created_at := now();
    new.approved_by := null;
    new.approved_at := null;
    -- SECURITY REVIEW 31 (H03): a note is written only by the decider, when sending back.
    new.decision_note := null;
  else
    if new.unit_id is distinct from old.unit_id or new.church_id <> old.church_id or new.goal_year <> old.goal_year then
      raise exception 'A goal stays with its level and year' using errcode = '42501';
    end if;
    new.created_by := old.created_by;
    new.created_at := old.created_at;
    -- What the goal says is changed only while it is a draft (once approved, projects and team
    -- goals rest on it; to change it, its decider sends it back to draft first).
    if (new.statement, new.focus_area, new.measure, new.baseline, new.target)
       is distinct from (old.statement, old.focus_area, old.measure, old.baseline, old.target) then
      if old.status <> 'draft' or new.status <> 'draft' or not v_keeper then
        raise exception 'A goal is changed as a draft, by whoever keeps it' using errcode = '23514';
      end if;
    end if;
    if new.status <> old.status then
      case
        when old.status = 'draft' and new.status = 'submitted' then
          -- Team goals go to the Purpose Head; church goals are approved directly.
          if new.unit_id is null or not v_keeper then
            raise exception 'A team''s Team Lead submits its goals for approval' using errcode = '42501';
          end if;
        when new.status = 'approved' and (old.status = 'submitted' or (old.status = 'draft' and new.unit_id is null)) then
          -- (Church goals: the Resident Pastor approves, whoever entered them.)
          if not v_decider then
            raise exception 'Team goals are approved by the team''s Purpose Head (the Operations Lead where its Team Lead is that Purpose Head) or the Resident Pastor; church goals by the Resident Pastor' using errcode = '42501';
          end if;
        when new.status = 'draft' and old.status in ('submitted', 'approved') then
          -- Sent back (or withdrawn while submitted) for changes.
          if not (v_decider or (old.status = 'submitted' and v_keeper)) then
            raise exception 'Only whoever decides this goal sends it back' using errcode = '42501';
          end if;
          -- An approved goal that projects or team goals already serve stays as it is (they were
          -- approved against it); retire it and set a new one instead.
          -- SECURITY REVIEW 31 (H04): nor one with recorded progress (it would show against new words).
          if old.status = 'approved'
             and (exists (select 1 from public.project_goals pg where pg.goal_id = old.id)
                  or exists (select 1 from public.goal_supports gs where gs.church_goal_id = old.id)
                  or exists (select 1 from public.goal_progress gp where gp.goal_id = old.id)) then
            raise exception 'Projects, team goals or recorded progress rest on this goal: retire it and set a new one instead' using errcode = '23514';
          end if;
        when new.status = 'retired' and old.status = 'approved' then
          if not (v_keeper or v_decider) then
            raise exception 'Only whoever keeps or decides this goal retires it' using errcode = '42501';
          end if;
        when new.status = 'approved' and old.status = 'retired' then
          if not v_decider then
            raise exception 'Only whoever decides this goal brings it back' using errcode = '42501';
          end if;
        else
          raise exception 'A goal moves draft, submitted, approved, retired' using errcode = '23514';
      end case;
    elsif not (v_keeper or v_decider) then
      raise exception 'Only whoever keeps or decides this goal changes it' using errcode = '42501';
    end if;
    -- A team goal serves at least one approved church goal before it is submitted or approved.
    -- SECURITY REVIEW 31 (H05): checked at every move to approved too, in case the church goal was
    -- retired while the team goal waited.
    if new.unit_id is not null and new.status in ('submitted', 'approved') and new.status <> old.status
       and not exists (select 1 from public.goal_supports s join public.goals c on c.id = s.church_goal_id
                       where s.team_goal_id = new.id and c.status = 'approved') then
      raise exception 'Link the team goal to at least one church goal first' using errcode = '23514';
    end if;
    -- Approval is recorded by the database.
    if new.status = 'approved' and old.status <> 'approved' then
      new.decision_note := null;       -- (review 31 H09: an old send-back note does not linger)
      if old.status <> 'retired' then
        new.approved_by := (select auth.uid());
        new.approved_at := now();
      else
        new.approved_by := old.approved_by;
        new.approved_at := old.approved_at;
      end if;
    elsif new.status = 'draft' then
      new.approved_by := null;
      new.approved_at := null;
    elsif new.status = 'submitted' then
      new.approved_by := null;
      new.approved_at := null;
      new.decision_note := null;
    else
      new.approved_by := old.approved_by;
      new.approved_at := old.approved_at;
    end if;
    -- A sent-back note is written only by the decider, when sending back.
    if new.decision_note is distinct from old.decision_note
       and not (v_decider and new.status = 'draft' and old.status in ('submitted', 'approved'))
       and new.status <> 'submitted' then
      raise exception 'The decider adds a note when sending a goal back' using errcode = '42501';
    end if;
  end if;
  new.church_id := (select app.current_church_id());
  new.updated_at := now();
  return new;
end $$;
revoke all on function app.goal_guard() from public, anon, authenticated;
grant execute on function app.goal_guard() to service_role;
create trigger goals_guard before insert or update or delete on public.goals
  for each row execute function app.goal_guard();

-- A team goal's links to church goals are set while it is a draft, by its keeper, to approved
-- church goals of the same year.
create or replace function app.goal_support_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  t public.goals;
  c public.goals;
  v_team uuid := case when tg_op = 'DELETE' then old.team_goal_id else new.team_goal_id end;
begin
  if app.is_system() then return coalesce(new, old); end if;
  -- (Review 31 H06: locked, so a link can't change while the goal is being submitted.)
  select * into t from public.goals g where g.id = v_team for share;
  if not found then
    if tg_op = 'DELETE' then return old; end if;    -- the team goal is being deleted
    raise exception 'Choose a team goal' using errcode = '23514';
  end if;
  if t.unit_id is null then
    raise exception 'Only a team goal serves a church goal' using errcode = '23514';
  end if;
  if not app.can_keep_goal(t.unit_id) or t.status <> 'draft' then
    raise exception 'The team''s Team Lead links its goal to church goals while it is a draft' using errcode = '23514';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if tg_op = 'UPDATE' then
    raise exception 'Remove the link and add another' using errcode = '23514';
  end if;
  select * into c from public.goals g where g.id = new.church_goal_id;
  if not found or c.unit_id is not null or c.status <> 'approved' or c.goal_year <> t.goal_year then
    raise exception 'A team goal serves an approved church goal of the same year' using errcode = '23514';
  end if;
  new.church_id := t.church_id;
  return new;
end $$;
revoke all on function app.goal_support_guard() from public, anon, authenticated;
grant execute on function app.goal_support_guard() to service_role;
create trigger goal_supports_guard before insert or update or delete on public.goal_supports
  for each row execute function app.goal_support_guard();

-- Can this goal serve this project? Approved; of a year the project runs in (London dates);
-- a church goal for any project, a team goal only for that team's own projects.
create or replace function app.goal_fits_project(p_goal uuid, p_project uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.goals g join public.projects p on p.id = p_project and p.church_id = g.church_id
    where g.id = p_goal and g.status = 'approved'
      and g.goal_year between extract(year from (p.starts_at at time zone 'Europe/London'))::int
                          and extract(year from (p.ends_at at time zone 'Europe/London'))::int
      and (g.unit_id is null or (p.level = 'unit' and p.unit_id = g.unit_id)))
$$;
revoke all on function app.goal_fits_project(uuid, uuid) from public, anon;
grant execute on function app.goal_fits_project(uuid, uuid) to authenticated, service_role;

-- A project's goals are chosen by its managers before it is approved, and then fixed (like its
-- focus areas): the approver approved the project for those goals.
create or replace function app.project_goal_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_project uuid := case when tg_op = 'DELETE' then old.project_id else new.project_id end;
  v_status public.project_status;
begin
  if app.is_system() then return coalesce(new, old); end if;
  -- (Review 31 H06: locked, so a link can't be removed while the project is being approved.)
  select p.status into v_status from public.projects p where p.id = v_project for share;
  if not found then
    if tg_op = 'DELETE' then return old; end if;    -- the project is being deleted
    raise exception 'Choose a project' using errcode = '23514';
  end if;
  if not app.can_manage_project(v_project) then
    raise exception 'Only the project''s owner or the Operations Lead links it to goals' using errcode = '42501';
  end if;
  if v_status not in ('draft', 'submitted') then
    raise exception 'A project''s goals are fixed once it is approved' using errcode = '23514';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if tg_op = 'UPDATE' then
    raise exception 'Remove the link and add another' using errcode = '23514';
  end if;
  if not app.goal_fits_project(new.goal_id, new.project_id) then
    raise exception 'Choose an approved goal of the project''s year: a church goal, or one of its own team''s goals' using errcode = '23514';
  end if;
  new.church_id := (select app.current_church_id());
  new.added_by := (select auth.uid());
  new.created_at := now();
  return new;
end $$;
revoke all on function app.project_goal_guard() from public, anon, authenticated;
grant execute on function app.project_goal_guard() to service_role;
create trigger project_goals_guard before insert or update or delete on public.project_goals
  for each row execute function app.project_goal_guard();

-- Every event and goal-based project serves a goal before it is submitted or approved.
-- Ordinary Sundays, routine team activities and the Brief are exempt. Projects already
-- submitted or approved before this migration are not sent back; the rule applies at their
-- next submission or approval.
create or replace function app.project_needs_goal() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() or new.status = old.status or new.status not in ('submitted', 'approved') then
    return new;
  end if;
  -- SECURITY REVIEW 31 (H01): a goal that still fits: approved (not retired since), of a year
  -- the project runs in now, and of its level and team now. Before, a link made and then left
  -- behind by a change of dates or team, or a goal retired since, still counted.
  if (new.is_goal or (new.is_event and not new.is_sunday_service))
     and not exists (select 1 from public.project_goals pg join public.goals g on g.id = pg.goal_id
                     where pg.project_id = new.id and g.status = 'approved'
                       -- the row as it will be (dates, level and team may change in the same update)
                       and g.goal_year between extract(year from (new.starts_at at time zone 'Europe/London'))::int
                                           and extract(year from (new.ends_at at time zone 'Europe/London'))::int
                       and (g.unit_id is null or (new.level = 'unit' and new.unit_id = g.unit_id))) then
    raise exception 'Link the project to at least one approved goal of its year: a church goal, or one of its team''s goals' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.project_needs_goal() from public, anon, authenticated;
grant execute on function app.project_needs_goal() to service_role;
create trigger project_needs_goal before update of status on public.projects
  for each row execute function app.project_needs_goal();

-- Progress is recorded by whoever keeps the goal, for an approved goal, for a quarter of its
-- year that has begun.
create or replace function app.goal_progress_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  g public.goals;
  v_goal uuid := case when tg_op = 'DELETE' then old.goal_id else new.goal_id end;
begin
  if app.is_system() then return coalesce(new, old); end if;
  select * into g from public.goals x where x.id = v_goal;
  if not found then
    if tg_op = 'DELETE' then return old; end if;
    raise exception 'Choose a goal' using errcode = '23514';
  end if;
  if not app.can_keep_goal(g.unit_id) then
    raise exception 'Progress is recorded by whoever keeps the goal' using errcode = '42501';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if tg_op = 'UPDATE' and (new.goal_id <> old.goal_id or new.quarter <> old.quarter) then
    raise exception 'Progress stays with its goal and quarter' using errcode = '23514';
  end if;
  if g.status <> 'approved' then
    raise exception 'Progress is recorded for an approved goal' using errcode = '23514';
  end if;
  if extract(year from new.quarter)::int <> g.goal_year
     or new.quarter > (now() at time zone 'Europe/London')::date then
    raise exception 'Record progress for a quarter of the goal''s year that has begun' using errcode = '23514';
  end if;
  new.church_id := g.church_id;
  new.recorded_by := (select auth.uid());
  new.updated_at := now();
  return new;
end $$;
revoke all on function app.goal_progress_guard() from public, anon, authenticated;
grant execute on function app.goal_progress_guard() to service_role;
create trigger goal_progress_guard before insert or update or delete on public.goal_progress
  for each row execute function app.goal_progress_guard();

-- -------------------------------------------------------------------------------------
-- Row-level security: read across the church; writes by the rules above.
-- -------------------------------------------------------------------------------------
alter table public.goals enable row level security;
alter table public.goal_supports enable row level security;
alter table public.project_goals enable row level security;
alter table public.goal_progress enable row level security;
revoke all on public.goals, public.goal_supports, public.project_goals, public.goal_progress from public, anon, authenticated;
grant select, insert, update, delete on public.goals, public.goal_supports, public.project_goals, public.goal_progress to authenticated;

create policy goals_read on public.goals for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy goals_insert on public.goals for insert to authenticated
  with check (church_id = (select app.current_church_id()) and app.can_keep_goal(unit_id));
create policy goals_update on public.goals for update to authenticated
  using (church_id = (select app.current_church_id()) and (app.can_keep_goal(unit_id) or app.can_decide_goal(unit_id)))
  with check (church_id = (select app.current_church_id()) and (app.can_keep_goal(unit_id) or app.can_decide_goal(unit_id)));
create policy goals_delete on public.goals for delete to authenticated
  using (church_id = (select app.current_church_id()) and app.can_keep_goal(unit_id));

create policy goal_supports_read on public.goal_supports for select to authenticated
  using (church_id = (select app.current_church_id()));
-- The guards check the rest; the policies also require the goal's keeper (defence in depth).
create policy goal_supports_write on public.goal_supports for insert to authenticated
  with check (church_id = (select app.current_church_id())
              and exists (select 1 from public.goals g where g.id = team_goal_id and app.can_keep_goal(g.unit_id)));
create policy goal_supports_delete on public.goal_supports for delete to authenticated
  using (church_id = (select app.current_church_id())
         and exists (select 1 from public.goals g where g.id = team_goal_id and app.can_keep_goal(g.unit_id)));

create policy project_goals_read on public.project_goals for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy project_goals_insert on public.project_goals for insert to authenticated
  with check (church_id = (select app.current_church_id()) and app.can_manage_project(project_id));
create policy project_goals_delete on public.project_goals for delete to authenticated
  using (church_id = (select app.current_church_id()) and app.can_manage_project(project_id));

create policy goal_progress_read on public.goal_progress for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy goal_progress_insert on public.goal_progress for insert to authenticated
  with check (church_id = (select app.current_church_id())
              and exists (select 1 from public.goals g where g.id = goal_id and app.can_keep_goal(g.unit_id)));
create policy goal_progress_update on public.goal_progress for update to authenticated
  using (church_id = (select app.current_church_id())
         and exists (select 1 from public.goals g where g.id = goal_id and app.can_keep_goal(g.unit_id)))
  with check (church_id = (select app.current_church_id()));
create policy goal_progress_delete on public.goal_progress for delete to authenticated
  using (church_id = (select app.current_church_id())
         and exists (select 1 from public.goals g where g.id = goal_id and app.can_keep_goal(g.unit_id)));

-- -------------------------------------------------------------------------------------
-- The year's goals at a glance: each goal with how many team goals and projects serve it and
-- its latest progress. Counts only; read across the church, like the goals.
-- -------------------------------------------------------------------------------------
create or replace function public.goals_overview(p_year int)
returns table (goal_id uuid, team_goals bigint, projects bigint, projects_done bigint,
               latest_quarter date, latest_value integer)
language sql stable security definer set search_path = ''
as $$
  select g.id,
         (select count(*) from public.goal_supports s join public.goals t on t.id = s.team_goal_id
           where s.church_goal_id = g.id and t.status in ('submitted', 'approved')),
         -- Projects serving the goal directly, or through a team goal that serves it.
         (select count(distinct pg.project_id) from public.project_goals pg join public.projects p on p.id = pg.project_id
           where p.status <> 'cancelled'
             and (pg.goal_id = g.id or pg.goal_id in (select s.team_goal_id from public.goal_supports s where s.church_goal_id = g.id))),
         (select count(distinct pg.project_id) from public.project_goals pg join public.projects p on p.id = pg.project_id
           where p.status = 'done'
             and (pg.goal_id = g.id or pg.goal_id in (select s.team_goal_id from public.goal_supports s where s.church_goal_id = g.id))),
         (select gp.quarter from public.goal_progress gp where gp.goal_id = g.id order by gp.quarter desc limit 1),
         (select gp.value from public.goal_progress gp where gp.goal_id = g.id order by gp.quarter desc limit 1)
  from public.goals g
  where g.church_id = app.current_church_id() and g.goal_year = p_year
$$;
revoke all on function public.goals_overview(int) from public, anon;
grant execute on function public.goals_overview(int) to authenticated, service_role;

-- Which of the year's goals the signed-in leader decides (for the Goals page's queue).
create or replace function public.goals_i_decide(p_year int) returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select g.id from public.goals g
  where g.church_id = app.current_church_id() and g.goal_year = p_year and app.can_decide_goal(g.unit_id)
$$;
revoke all on function public.goals_i_decide(int) from public, anon;
grant execute on function public.goals_i_decide(int) to authenticated, service_role;
