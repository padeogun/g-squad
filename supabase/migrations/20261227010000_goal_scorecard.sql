-- -------------------------------------------------------------------------------------
-- Migration 87 (Paul, 27 Dec 2026): the six things the 2027-2028 Expression Plan needs that the
-- Goals page could not hold.
--
--   1. A lead on each goal: a leader with a sign-in, the role as the plan words it ("Soul
--      Winning Lead"), or both. Naming a lead gives no rights: the goal's keeper still records.
--   2. A target for each quarter. Q4 is the year-end target already on the goal, so only Q1 to
--      Q3 are added. Each is optional, and they are fixed at approval like the target.
--   3. A status each quarter: not started, on track, at risk, done.
--   4. Wins, challenges and adjustments each quarter.
--   5. The network priority a goal serves (the network's five for 2027).
--   6. Risks, resources and support requests for the year (goal_plan_items).
--
-- Who does what follows migration 38: church goals are kept by the Resident Pastor or the
-- Operations Lead, team goals by the Team Lead; every leader of the church reads them. The
-- status describes the work, never a person, and no ASHLIE value is scored (R20).
-- -------------------------------------------------------------------------------------

create type public.goal_track as enum ('not_started', 'on_track', 'at_risk', 'done');
create type public.network_priority as enum (
  'decisions_for_christ', 'young_professionals', 'greatness_communities', 'discipleship_pipeline', 'leaders_development');
create type public.goal_plan_kind as enum ('risk', 'resource', 'support');
create type public.goal_risk_level as enum ('low', 'medium', 'high');

-- 1. The goal: lead, quarter targets, network priority ----------------------------------------
alter table public.goals
  add column lead_user_id     uuid,
  add column lead_role        text check (length(btrim(lead_role)) between 1 and 80),
  add column q1_target        integer check (q1_target between 0 and 1000000),
  add column q2_target        integer check (q2_target between 0 and 1000000),
  add column q3_target        integer check (q3_target between 0 and 1000000),
  add column network_priority public.network_priority,
  -- As for the year's target: a figure needs something that is counted.
  add constraint goals_quarter_targets_measured
    check (measure is not null or (q1_target is null and q2_target is null and q3_target is null)),
  -- Same church only; removing the account clears the lead and leaves the goal.
  add constraint goals_lead_fkey foreign key (church_id, lead_user_id)
    references public.app_users(church_id, id) on delete set null (lead_user_id);
create index goals_lead on public.goals (lead_user_id) where lead_user_id is not null;
comment on column public.goals.lead_user_id is 'Migration 87: the leader who leads this goal. Gives no rights.';
comment on column public.goals.lead_role is 'Migration 87: the lead''s role as the plan words it, e.g. "Soul Winning Lead".';

-- 2. Each quarter: status, wins, challenges, adjustments --------------------------------------
-- The figure becomes optional, because a goal without a measure still has a status.
alter table public.goal_progress
  alter column value drop not null,
  add column status      public.goal_track,
  add column wins        text check (length(wins) <= 1000),
  add column challenges  text check (length(challenges) <= 1000),
  add column adjustments text check (length(adjustments) <= 1000),
  add constraint goal_progress_says_something check (value is not null or status is not null);
comment on column public.goal_progress.status is 'Migration 87: how the work is going this quarter. About the goal, never a person (R20).';

-- app.goal_guard re-created whole from migration 50; only the parts marked "Migration 87" are new.
CREATE OR REPLACE FUNCTION app.goal_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_keeper boolean;
  v_decider boolean;
begin
  if app.is_system() then return coalesce(new, old); end if;
  -- Migration 87: the lead's account was just removed (the foreign key clears the lead). Whoever
  -- removed it need not keep the goal, so this one change passes, and nothing else with it.
  if tg_op = 'UPDATE' and old.lead_user_id is not null and new.lead_user_id is null
     and not exists (select 1 from public.app_users u where u.id = old.lead_user_id) then
    new := old;
    new.lead_user_id := null;
    return new;
  end if;
  if tg_op = 'DELETE' then
    -- Only a draft that nothing serves yet, by its keeper (foreign keys refuse a goal in use).
    if old.status <> 'draft' or not app.can_keep_goal(old.unit_id) then
      raise exception 'Only a draft goal is deleted, by whoever keeps it; retire an approved goal instead' using errcode = '42501';
    end if;
    return old;
  end if;
  v_keeper := app.can_keep_goal(new.unit_id);
  -- Migration 50: or a proxy covering the decider (never for a goal they keep); logged.
  v_decider := app.can_decide_goal_acting(new.unit_id);
  if tg_op = 'UPDATE' and new.status is distinct from old.status and v_decider and not v_keeper
     and not app.can_decide_goal(new.unit_id) then
    perform app.log_acting('goals', new.id, new.status::text);
  end if;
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
    -- Migration 87: the quarter targets and the network priority are part of what is approved.
    if (new.statement, new.focus_area, new.measure, new.baseline, new.target,
        new.q1_target, new.q2_target, new.q3_target, new.network_priority)
       is distinct from (old.statement, old.focus_area, old.measure, old.baseline, old.target,
        old.q1_target, old.q2_target, old.q3_target, old.network_priority) then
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
  -- Migration 87: who leads the goal can change after approval (people move on), so it is not
  -- part of the approved words. Only its keeper names the lead: an active leader of this church.
  if tg_op = 'INSERT' or (new.lead_user_id, new.lead_role) is distinct from (old.lead_user_id, old.lead_role) then
    if tg_op = 'UPDATE' and not v_keeper then
      raise exception 'Whoever keeps the goal names its lead' using errcode = '42501';
    end if;
    if tg_op = 'UPDATE' and old.status = 'retired' then
      raise exception 'A retired goal keeps its lead' using errcode = '23514';
    end if;
    if new.lead_user_id is not null and (tg_op = 'INSERT' or new.lead_user_id is distinct from old.lead_user_id)
       and not exists (select 1 from public.app_users u
                       where u.id = new.lead_user_id and u.church_id = (select app.current_church_id()) and u.is_active) then
      raise exception 'Choose an active leader of this church' using errcode = '23514';
    end if;
  end if;
  new.church_id := (select app.current_church_id());
  new.updated_at := now();
  return new;
end $function$;

-- goals_overview from migration 38: the latest figure skips quarters that have a status only.
CREATE OR REPLACE FUNCTION public.goals_overview(p_year integer)
 RETURNS TABLE(goal_id uuid, team_goals bigint, projects bigint, projects_done bigint, latest_quarter date, latest_value integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
         (select gp.quarter from public.goal_progress gp where gp.goal_id = g.id and gp.value is not null order by gp.quarter desc limit 1),
         (select gp.value from public.goal_progress gp where gp.goal_id = g.id and gp.value is not null order by gp.quarter desc limit 1)
  from public.goals g
  where g.church_id = app.current_church_id() and g.goal_year = p_year
$function$;

-- 3. Risks, resources and support requests for the year ---------------------------------------
create table public.goal_plan_items (
  id          uuid primary key default gen_random_uuid(),
  church_id   uuid not null default app.current_church_id() references public.churches(id) on delete restrict,
  plan_year   smallint not null check (plan_year between 2025 and 2100),
  kind        public.goal_plan_kind not null,
  title       text not null check (length(btrim(title)) between 2 and 200),  -- the risk, the resource, or who is asked
  detail      text check (length(detail) <= 1000),                           -- the response, what is needed, or what for
  risk_level  public.goal_risk_level,
  is_settled  boolean not null default false,   -- dealt with, provided or answered (kept as a record)
  created_by  uuid,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  -- A risk has a level; nothing else does.
  check ((kind = 'risk') = (risk_level is not null))
);
create index goal_plan_items_year on public.goal_plan_items (church_id, plan_year);
comment on table public.goal_plan_items is
  'Migration 87: the year''s risks, resources needed and support asked for, beside the church goals. Plans, not personal data.';

create or replace function app.goal_plan_item_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if tg_op = 'INSERT' then
    new.created_by := (select auth.uid());
    new.created_at := now();
  else
    if new.church_id <> old.church_id or new.plan_year <> old.plan_year or new.kind <> old.kind then
      raise exception 'An item stays with its year and kind' using errcode = '23514';
    end if;
    new.created_by := old.created_by;
    new.created_at := old.created_at;
  end if;
  new.church_id := (select app.current_church_id());
  new.updated_at := now();
  return new;
end $$;
revoke all on function app.goal_plan_item_guard() from public, anon, authenticated;
grant execute on function app.goal_plan_item_guard() to service_role;
create trigger goal_plan_items_guard before insert or update on public.goal_plan_items
  for each row execute function app.goal_plan_item_guard();
create trigger goal_plan_items_audit after insert or update or delete on public.goal_plan_items
  for each row execute function app.audit_row_change();

-- Read by every leader of the church, like the goals; written by whoever keeps church goals.
alter table public.goal_plan_items enable row level security;
revoke all on public.goal_plan_items from public, anon, authenticated;
grant select, insert, update, delete on public.goal_plan_items to authenticated;
create policy goal_plan_items_read on public.goal_plan_items for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy goal_plan_items_insert on public.goal_plan_items for insert to authenticated
  with check (church_id = (select app.current_church_id()) and (select app.can_keep_goal(null)));
create policy goal_plan_items_update on public.goal_plan_items for update to authenticated
  using (church_id = (select app.current_church_id()) and (select app.can_keep_goal(null)))
  with check (church_id = (select app.current_church_id()) and (select app.can_keep_goal(null)));
create policy goal_plan_items_delete on public.goal_plan_items for delete to authenticated
  using (church_id = (select app.current_church_id()) and (select app.can_keep_goal(null)));

-- SECURITY REVIEW 108 (K04): a goal's lead changes after approval and a quarter can be corrected
-- later, so who changed them and when is logged (column names only, never the words).
create trigger goals_audit after insert or update or delete on public.goals
  for each row execute function app.audit_row_change();
create trigger goal_progress_audit after insert or update or delete on public.goal_progress
  for each row execute function app.audit_row_change();

-- 4. Go-live reset (migration 74's function): also empties the new table -------------------
CREATE OR REPLACE FUNCTION app.go_live_reset(p_church uuid, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  -- Activity tables emptied for this church, in an order the "restrict" links allow
  -- (invitations and issues before projects; goal links before goals). Rows in tables not
  -- named here that hang off these go with them ("on delete cascade").
  v_tables text[] := array[
    -- Migration 74: figures packs sent to the network from test data.
    'figures_packs',
    'kyc_invitations', 'newsletter_deliveries', 'newsletter_rsvps', 'newsletter_reactions',
    'newsletter_snapshots', 'newsletter_items', 'newsletter_issues', 'email_link_tokens',
    'goal_plan_items',   -- Migration 87: risks, resources and support requests
    'project_goals', 'goal_supports', 'goal_progress', 'goals',
    'programme_reports', 'project_milestones', 'unit_programmes',
    'event_safeguarding', 'project_committee_members', 'event_attendance', 'project_outcomes',
    'project_focus_review', 'project_focus', 'event_plan_actions', 'event_plans',
    'project_inputs', 'assignments', 'team_demand', 'projects',
    'service_grid_blocks', 'service_segments', 'service_grids',
    'service_attendance', 'service_timings', 'monthly_reports', 'unit_focus_reflections',
    'one_to_one_answers', 'one_to_one_walk', 'one_to_ones', 'recognitions',
    'checkin_flags', 'pastoral_notes', 'person_faith', 'holidays', 'absences',
    'leadership_stage_changes', 'person_pathway', 'assimilation_steps', 'course_completions',
    'member_mentors', 'community_support_roles',
    'app_feedback', 'deletion_requests', 'signin_email_requests', 'attendance_restore_requests',
    'leadership_notices'];
  v_t text;
  v_n bigint;
  v_counts jsonb := '{}'::jsonb;
  v_people bigint;
begin
  if p_church is null then
    raise exception 'No church' using errcode = '22023';
  end if;
  perform app.data_controls_lock(p_church);
  -- SECURITY REVIEW 67 (X01): a button never wipes real members. Once sending to members is
  -- on, or a real import has begun (the load's own test, review 29 R05: more than 10 people
  -- who are neither sample people nor leaders), the reset is refused; such records are
  -- checked and removed one by one instead.
  if exists (select 1 from public.church_settings where church_id = p_church and newsletter_live) then
    raise exception 'Sending to members is switched on, so this church is live: nothing is reset' using errcode = '42501';
  end if;
  if (select count(*) from public.people p
       where p.church_id = p_church
         and (p.email is null or p.email not like '%@g-squad.example')
         and not exists (select 1 from public.app_users u where u.person_id = p.id)) > 10 then
    raise exception 'More than 10 member records are not sample data, so real members may be in: nothing is reset' using errcode = '42501';
  end if;
  -- A sent Greatness Brief guards its items against change; this transaction may remove
  -- them (review 67 X06; app.issue_item_changed checks this flag, system changes only).
  perform set_config('gsquad.data_reset', 'on', true);
  -- Sample rows in the set-up lists first, and the roles test loads gave (review 67 X02:
  -- test sign-ins must not carry sample-given roles into a live church), except the
  -- Coordinator's own, who is pressing the button.
  perform app.sample_data_remove(p_church, true, jsonb_build_object('removed_by', p_actor), p_actor);
  foreach v_t in array v_tables loop
    -- Table names come from the fixed list above (format %I quotes them), never from a caller.
    execute format('delete from public.%I where church_id = $1', v_t) using p_church;
    get diagnostics v_n = row_count;
    if v_n > 0 then v_counts := v_counts || jsonb_build_object(v_t, v_n); end if;
  end loop;
  -- Members who are not leaders: a leader is an ACTIVE sign-in linked to the record (review
  -- 67 X05: a switched-off test sign-in's record goes too). Their team places,
  -- newsletter-team places and anything else of theirs go with them.
  delete from public.unit_memberships m
   where m.church_id = p_church
     and not exists (select 1 from public.app_users u where u.person_id = m.person_id and u.is_active);
  delete from public.people p
   where p.church_id = p_church
     and not exists (select 1 from public.app_users u where u.person_id = p.id and u.is_active);
  get diagnostics v_people = row_count;
  -- SECURITY REVIEW 67 (X05): testers' phone numbers for KYC test sends, and names typed as
  -- free text on template parts (the team a part is led by stays).
  update public.kyc_settings set test_phones = '{}' where church_id = p_church and cardinality(test_phones) > 0;
  update public.service_template_segments set led_by_text = null where church_id = p_church and led_by_text is not null;
  -- Notices the deletions above may have raised for leaders go last, so none are left.
  delete from public.leader_notices where church_id = p_church;
  -- Live for good (app.went_live_guard lets the system set it once).
  insert into public.church_settings (church_id, went_live_at) values (p_church, now())
  on conflict (church_id) do update set went_live_at = now();
  return v_counts || jsonb_build_object('members_removed', v_people);
end;
$function$;
