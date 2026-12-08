-- =====================================================================================
-- Migration 64: Costed action points and bottom-up budgets (Paul, 8 Dec 2026).
--
-- Why: an event's budget (section 5 of the High-level Event Planning form) was one top-down
-- figure with nothing behind it. Paul wants project initiators to be practical and
-- accountable: each action point (and each milestone of a goal-based project) can now carry
-- money, the lines add up to a bottom-up figure shown beside the top-down estimate, and the
-- actual amounts recorded as the work is done let a project be reviewed and re-evaluated as
-- it goes.
--
-- Decisions (Paul, 8 Dec 2026, from the review in the project thread):
--   B. Inform and alert. The bottom-up figure never blocks or reopens a budget approval on its
--      own. When the expected spend goes over the approved budget by more than the tolerance,
--      the project's managers and Finance see an alert; Finance decides what happens.
--   1. Actual amounts are recorded as well as estimates.
--   2. The alert tolerance is set by the Finance Lead (the "finance" role): a percentage and a
--      fixed amount in pounds. With both set, an overrun must pass both to alert, so a few
--      pounds over on a small budget, or a fraction of a percent on a big one, stay quiet.
--      Until Finance sets them: 10% and 50 pounds.
--   3. All leaders see the money, as they already see the budget estimate, so the amounts sit
--      on the action point and milestone rows (no separate, tighter table is needed).
--   4. The project's managers, and the leader an action point is given to, record actual
--      amounts. A Team Lead ticking a committee member's action point does not.
--   5. An event that needs funds costs its action points: Finance (or the Resident Pastor)
--      can approve a budget only once at least one action point carries an estimated cost.
--      An event that needs no budget states where its funding comes from.
--   6. Income (tickets, or other income planned for) is recorded too, as its own lines.
--   7. Goal-based projects: their milestones carry money in the same way.
--   8. A suggested top-down estimate from the actual costs of past events of the same type
--      and size (median plus 10%, once at least three such events have actual costs).
--   9. (Paul, 8 Dec 2026, follow-up) A cost that comes up after a project has closed is still
--      recorded, for full reporting. An approved project may add new costs; each new or
--      increased cost on an approved, under-way or finished project is flagged to the
--      leadership (the Resident Pastor, the Operations Lead and Finance) as a notice, so the
--      project can be reassessed.
--
-- Access lives here (CLAUDE.md): the new table has row-level security, guards on each change,
-- an audit trigger, and checks in supabase/tests/10_access_and_rules.sql (section M64).
-- =====================================================================================

-- ---------- 1. Money on action points and milestones ------------------------------------
-- A line is a cost or an income; a line with no kind carries no money at all.
create type public.money_kind as enum ('cost', 'income');

alter table public.event_plan_actions
  add column money_kind    public.money_kind,
  add column estimated_gbp numeric(10,2) check (estimated_gbp >= 0),   -- the plan
  add column actual_gbp    numeric(10,2) check (actual_gbp >= 0),      -- what was spent or received
  add column money_note    text check (length(money_note) <= 300),     -- e.g. "venue hire, 4 hours"
  add constraint event_plan_actions_money_kind
    check (money_kind is not null or (estimated_gbp is null and actual_gbp is null and money_note is null));

alter table public.project_milestones
  add column money_kind    public.money_kind,
  add column estimated_gbp numeric(10,2) check (estimated_gbp >= 0),
  add column actual_gbp    numeric(10,2) check (actual_gbp >= 0),
  add column money_note    text check (length(money_note) <= 300),
  add constraint project_milestones_money_kind
    check (money_kind is not null or (estimated_gbp is null and actual_gbp is null and money_note is null));

comment on column public.event_plan_actions.money_kind is
  'Migration 64: cost or income for the bottom-up budget; null when the action point carries no money.';
comment on column public.project_milestones.money_kind is
  'Migration 64: cost or income for the bottom-up budget; null when the milestone carries no money.';

-- Indexes for the totals, which only ever look at lines that carry money.
create index event_plan_actions_money on public.event_plan_actions (project_id) where money_kind is not null;
create index project_milestones_money on public.project_milestones (project_id) where money_kind is not null;

-- ---------- 2. Funding source when no budget is needed ----------------------------------
alter table public.event_plans
  add column funding_source_note text check (length(funding_source_note) <= 1000);
comment on column public.event_plans.funding_source_note is
  'Migration 64: where the money comes from when the event needs no budget (Paul, decision 5).';

-- ---------- 3. Alert tolerance, set by Finance -------------------------------------------
create table public.budget_settings (
  church_id      uuid primary key default app.current_church_id() references public.churches(id) on delete cascade,
  tolerance_pct  numeric(5,2) check (tolerance_pct between 0 and 100),   -- % of the budget
  tolerance_gbp  numeric(10,2) check (tolerance_gbp between 0 and 99999999),  -- pounds
  updated_by     uuid,
  updated_at     timestamptz not null default now(),
  -- At least one measure, or nothing would ever alert.
  check (tolerance_pct is not null or tolerance_gbp is not null)
);
comment on table public.budget_settings is
  'Migration 64: when a project''s expected spend is far enough over its budget to alert (set by Finance).';

-- Who and when are the database's, never the caller's; a church's row stays with the church.
create or replace function app.budget_settings_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.church_id <> old.church_id then
    raise exception 'Settings stay with their church' using errcode = '42501';
  end if;
  new.updated_by := (select auth.uid());
  new.updated_at := now();
  return new;
end $$;
revoke all on function app.budget_settings_guard() from public, anon, authenticated;
grant execute on function app.budget_settings_guard() to service_role;
create trigger budget_settings_guard before insert or update on public.budget_settings
  for each row execute function app.budget_settings_guard();

alter table public.budget_settings enable row level security;
revoke all on public.budget_settings from public, anon, authenticated;
grant select, insert, update on public.budget_settings to authenticated;
-- Every leader reads it (the budget panel explains when it alerts); only Finance changes it.
-- No delete: Finance changes the values instead.
create policy budget_settings_read on public.budget_settings for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy budget_settings_insert on public.budget_settings for insert to authenticated
  with check (church_id = (select app.current_church_id())
              and (select app.has_any_role(array['finance']::public.app_role[])));
create policy budget_settings_update on public.budget_settings for update to authenticated
  using (church_id = (select app.current_church_id())
         and (select app.has_any_role(array['finance']::public.app_role[])))
  with check (church_id = (select app.current_church_id()));

create trigger budget_settings_audit after insert or update or delete on public.budget_settings
  for each row execute function app.audit_row_change();

-- ---------- 4. Budget rules on the event plan (decision 5) ------------------------------
-- A trigger of its own, named to run after event_plan_guard (triggers run in name order), so
-- the guard's checks on who may decide come first and are untouched. The sample-data loader
-- (no signed-in user) is let through, as everywhere else.
create or replace function app.event_plan_money_rules() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;

  -- Approving a budget needs the build-up behind it: at least one costed action point.
  if new.budget_status = 'approved'
     and (tg_op = 'INSERT' or old.budget_status is distinct from 'approved')
     and not exists (select 1 from public.event_plan_actions a
                      where a.project_id = new.project_id and a.money_kind = 'cost'
                        and coalesce(a.estimated_gbp, 0) > 0) then
    raise exception 'Cost the action points before the budget is approved: at least one needs an estimated cost'
      using errcode = '23514';
  end if;

  -- SECURITY REVIEW 74 (A01): "no budget needed" while action points carry costs is a budget
  -- decision, so only Finance or the Resident Pastor make it (as F11 does for the estimate).
  -- Before, a manager could cost the plan, blank the estimate and skip Finance altogether.
  if new.budget_status = 'not_needed'
     and (tg_op = 'INSERT' or old.budget_status is distinct from 'not_needed')
     and not app.has_any_role(array['finance', 'resident_pastor']::public.app_role[])
     and exists (select 1 from public.event_plan_actions a
                  where a.project_id = new.project_id and a.money_kind = 'cost'
                    and coalesce(a.estimated_gbp, 0) > 0) then
    raise exception 'Action points carry costs, so Finance or the Resident Pastor decide whether a budget is needed'
      using errcode = '42501';
  end if;

  -- No budget needed: say where the funding comes from, and keep saying it.
  if new.budget_status = 'not_needed'
     and nullif(btrim(coalesce(new.funding_source_note, '')), '') is null
     and (tg_op = 'INSERT' or old.budget_status is distinct from 'not_needed'
          or new.funding_source_note is distinct from old.funding_source_note) then
    raise exception 'An event that needs no budget states where its funding comes from'
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.event_plan_money_rules() from public, anon, authenticated;
grant execute on function app.event_plan_money_rules() to service_role;
create trigger event_plan_money_rules before insert or update on public.event_plans
  for each row execute function app.event_plan_money_rules();

-- SECURITY REVIEW 74 (A02): who entered or changed money is in the audit log, for action
-- points and milestones as for every other record that matters.
create trigger event_plan_actions_audit after insert or update or delete on public.event_plan_actions
  for each row execute function app.audit_row_change();
create trigger project_milestones_audit after insert or update or delete on public.project_milestones
  for each row execute function app.audit_row_change();

-- ---------- 5. Action points: the owner may record the actual amount (decision 4) --------
-- action_guard re-created whole from migration 43 with only the lines marked "Migration 64"
-- changed. Someone who does not manage the project could only tick the action point; now the
-- leader it is given to may also record what was spent or received. A Team Lead who ticks a
-- committee member's action point on their behalf still only ticks it.
create or replace function app.action_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if new.project_id <> old.project_id or new.church_id <> old.church_id then
    raise exception 'An action point cannot move to another project' using errcode = '42501';
  end if;
  if not app.can_manage_project(old.project_id)
     -- Migration 64: the status and the actual amount (the amount checked just below).
     and (to_jsonb(new) - array['status', 'actual_gbp']) <> (to_jsonb(old) - array['status', 'actual_gbp'])
     -- Migration 43: the member left the committee; their assignment is cleared.
     and not app.committee_assignment_cleared(old.project_id, old.person_id, new.person_id,
                                              to_jsonb(new) - 'person_id', to_jsonb(old) - 'person_id') then
    raise exception 'You can only mark your action point done' using errcode = '42501';
  end if;
  -- Migration 64: only the action point's own leader (or a manager) records the actual amount.
  if not app.can_manage_project(old.project_id)
     and new.actual_gbp is distinct from old.actual_gbp
     and old.owner_user_id is distinct from (select auth.uid()) then
    raise exception 'Only the leader given this action point, or the project''s managers, record what was spent'
      using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app.action_guard() from public, anon, authenticated;
grant execute on function app.action_guard() to service_role;

-- ---------- 6. Milestones: actual amounts while the plan is approved --------------------
-- milestone_guard re-created whole from migration 43 with only the lines marked "Migration 64"
-- changed. Once the Resident Pastor has approved the plan, its milestones (and so their
-- estimates) are fixed; the managers may still record what was actually spent or received.
create or replace function app.milestone_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_today date := (now() at time zone 'Europe/London')::date;
  v_project uuid := case when tg_op = 'DELETE' then old.project_id else new.project_id end;
  p public.projects;
begin
  if app.is_system() then return coalesce(new, old); end if;
  select * into p from public.projects x where x.id = v_project and x.church_id = (select app.current_church_id());
  if not found then
    -- The project is being deleted (a draft), and its milestones go with it.
    if tg_op = 'DELETE' and not exists (select 1 from public.projects x where x.id = v_project) then
      return old;
    end if;
    raise exception 'Milestones belong to a goal-based project' using errcode = '23514';
  end if;
  if not p.is_goal then
    raise exception 'Milestones belong to a goal-based project' using errcode = '23514';
  end if;
  -- Migration 43: the member left the committee (or was anonymised), so their assignment is
  -- cleared, even on a closed project; nothing else about the milestone changes.
  if tg_op = 'UPDATE' and app.committee_assignment_cleared(p.id, old.person_id, new.person_id,
       to_jsonb(new) - array['person_id','updated_at'], to_jsonb(old) - array['person_id','updated_at']) then
    new.updated_at := now();
    return new;
  end if;
  -- Migration 43: a committee member's Team Lead (or the Coordinator) may mark that member's
  -- milestone met or not met on their behalf, and nothing else.
  if not app.can_manage_project(p.id) then
    if not (tg_op = 'UPDATE' and p.status not in ('done', 'cancelled')
            and old.person_id is not null and app.can_edit_person(old.person_id)
            and (to_jsonb(new) - array['done_on','updated_at']) = (to_jsonb(old) - array['done_on','updated_at'])) then
      raise exception 'Only the project''s owner or the Operations Lead changes its milestones' using errcode = '42501';
    end if;
  end if;
  if p.status = 'cancelled' then
    raise exception 'This project has closed' using errcode = '23514';
  end if;
  -- Migration 64 (decision 9): after closure the managers may still record what was spent or
  -- received, and add a cost or income that came up afterwards (already met, so the closed
  -- project does not gain an open milestone). Nothing else changes.
  if p.status = 'done' then
    if not (app.can_manage_project(p.id)
            and ((tg_op = 'UPDATE' and (to_jsonb(new) - array['actual_gbp','updated_at']) = (to_jsonb(old) - array['actual_gbp','updated_at']))
                 -- SECURITY REVIEW 75 (B02): a cost that came up afterwards, with its amount,
                 -- already met (a day that has come: checked below).
                 or (tg_op = 'INSERT' and new.money_kind = 'cost' and coalesce(new.actual_gbp, 0) > 0
                     and new.estimated_gbp is null and new.done_on is not null))) then
      raise exception 'This project has closed: only amounts spent or received can still be recorded' using errcode = '23514';
    end if;
    -- A line added after closure is due the day it was met.
    if tg_op = 'INSERT' then new.due_on := new.done_on; end if;
  end if;
  -- SECURITY REVIEW 30 (G01): the Resident Pastor approved this plan. While it is approved or
  -- under way only whether each milestone is met changes; to change the plan, move the project
  -- back to draft and submit it again. Before, an owner could delete every milestone and close.
  if p.status in ('submitted', 'approved', 'in_progress') then
    -- SECURITY REVIEW 75 (B02): only a new cost with an amount; anything else is a change of
    -- plan, which goes back to draft and through approval (review 30, G01).
    if tg_op = 'INSERT' and new.money_kind = 'cost' and coalesce(new.estimated_gbp, 0) > 0
       and p.status <> 'submitted' then
      null;  -- Migration 64 (decision 9): a new cost or income on an approved plan; flagged below.
    elsif tg_op <> 'UPDATE'
       -- Migration 43: who does the work (person_id) may change without re-approval.
       -- Migration 64: and the actual amount spent or received (actual_gbp).
       or (to_jsonb(new) - array['done_on','updated_at','person_id','actual_gbp'])
          <> (to_jsonb(old) - array['done_on','updated_at','person_id','actual_gbp']) then
      raise exception 'The plan is with the Resident Pastor or approved: move the project back to draft to change its milestones'
        using errcode = '23514';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if new.done_on is not null and new.done_on > v_today then
    raise exception 'A milestone is met on a day that has come' using errcode = '23514';
  end if;
  if tg_op = 'UPDATE' then
    if new.project_id <> old.project_id or new.church_id <> old.church_id then
      raise exception 'A milestone stays with its project' using errcode = '42501';
    end if;
    new.created_by := old.created_by;
    new.created_at := old.created_at;
  else
    new.created_by := (select auth.uid());
    new.created_at := now();
  end if;
  new.church_id := p.church_id;
  new.updated_at := now();
  return new;
end $$;
revoke all on function app.milestone_guard() from public, anon, authenticated;
grant execute on function app.milestone_guard() to service_role;

-- ---------- 7. The money summary of one project ------------------------------------------
-- Security invoker on purpose: it reads only what the caller's row-level security already
-- lets them read (every leader reads projects, plans, action points and milestones of their
-- own church), so it cannot reveal anything new. Another church's project returns null.
--
-- Figures (all pounds):
--   top_down          the estimate in section 5 (events only)
--   approved          that estimate once Finance approved it, otherwise null
--   cost_estimated    sum of estimated costs (the bottom-up figure)
--   cost_actual       sum of actual costs recorded so far
--   cost_forecast     what the costs now look like: each line's actual if recorded, else its estimate
--   income_*          the same for income lines
--   net_forecast      cost_forecast minus income_forecast
--   basis / over      what the forecast is measured against (approved budget; for a goal
--                     project, or an event with no budget needed, the bottom-up estimate or
--                     zero), and how far over it the forecast is
--   alert             over the tolerance (decision 2)
--   suggestion        decision 8, events only
create or replace function public.project_money(p_project uuid) returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  p public.projects;
  e public.event_plans;
  v_has_plan boolean;
  t record;
  v_pct numeric; v_gbp numeric; v_set boolean;
  v_basis numeric; v_over numeric; v_alert boolean;
  r record;
begin
  select * into p from public.projects x where x.id = p_project;
  if not found then return null; end if;
  select * into e from public.event_plans x where x.project_id = p_project;
  v_has_plan := found;

  -- Every line that carries money, from the event plan's action points and the milestones.
  with lines as (
    select a.money_kind as k, a.estimated_gbp as est, a.actual_gbp as act, a.status = 'done' as done
      from public.event_plan_actions a where a.project_id = p_project and a.money_kind is not null
    union all
    select m.money_kind, m.estimated_gbp, m.actual_gbp, m.done_on is not null
      from public.project_milestones m where m.project_id = p_project and m.money_kind is not null
  )
  select
    coalesce(sum(est) filter (where k = 'cost'), 0)                    as cost_est,
    coalesce(sum(act) filter (where k = 'cost'), 0)                    as cost_act,
    coalesce(sum(coalesce(act, est, 0)) filter (where k = 'cost'), 0)  as cost_fc,
    coalesce(sum(est) filter (where k = 'income'), 0)                  as inc_est,
    coalesce(sum(act) filter (where k = 'income'), 0)                  as inc_act,
    coalesce(sum(coalesce(act, est, 0)) filter (where k = 'income'), 0) as inc_fc,
    count(*) filter (where k = 'cost')                                 as cost_lines,
    count(*) filter (where k = 'income')                               as income_lines,
    count(*) filter (where est is null)                                as no_estimate,
    count(*) filter (where done and act is null)                       as done_no_actual
  into t from lines;

  -- The tolerance Finance set, or the starting values.
  select s.tolerance_pct, s.tolerance_gbp into v_pct, v_gbp
    from public.budget_settings s where s.church_id = p.church_id;
  v_set := found;
  if not v_set then v_pct := 10; v_gbp := 50; end if;

  -- What the forecast is measured against.
  if v_has_plan and e.budget_status = 'approved' then
    v_basis := coalesce(e.budget_estimate_gbp, 0);
  elsif v_has_plan and e.budget_status = 'not_needed' then
    v_basis := 0;                    -- no budget: any spend counts as over
  elsif not v_has_plan and p.is_goal then
    v_basis := t.cost_est;           -- goal projects: actuals against their own estimates
  else
    v_basis := null;                 -- an event budget still waiting for Finance: no alert yet
  end if;
  v_over := case when v_basis is null then null else greatest(t.cost_fc - v_basis, 0) end;
  -- Decision 2: with both measures set the overrun must pass both; with one, that one.
  -- A percentage of a zero budget means nothing, so only the pounds count there.
  v_alert := coalesce(v_over, 0) > 0
    and (v_pct is null or v_basis = 0 or v_over > v_basis * v_pct / 100)
    and (v_gbp is null or v_over > v_gbp)
    and not (v_basis = 0 and v_gbp is null);

  -- Decision 8: past events of the same type and size that recorded actual costs.
  select 0::bigint as n, null::double precision as median into r;   -- none, unless found below
  if v_has_plan and p.type_id is not null then
    select count(*) as n, percentile_cont(0.5) within group (order by x.total) as median
      into r
      from (
        select q.id, sum(a.actual_gbp) as total
          from public.projects q
          join public.event_plans qe on qe.project_id = q.id
          join public.event_plan_actions a on a.project_id = q.id and a.money_kind = 'cost' and a.actual_gbp is not null
         where q.church_id = p.church_id and q.id <> p.id and q.type_id = p.type_id
           and qe.size = e.size and q.status = 'done'
         group by q.id
      ) x;
  end if;

  return jsonb_build_object(
    'project_id', p.id,
    'kind', case when v_has_plan then 'event' when p.is_goal then 'goal' else 'other' end,
    'top_down', case when v_has_plan then e.budget_estimate_gbp end,
    'budget_status', case when v_has_plan then e.budget_status end,
    'approved', case when v_has_plan and e.budget_status = 'approved' then coalesce(e.budget_estimate_gbp, 0) end,
    'cost_estimated', t.cost_est, 'cost_actual', t.cost_act, 'cost_forecast', t.cost_fc,
    'income_estimated', t.inc_est, 'income_actual', t.inc_act, 'income_forecast', t.inc_fc,
    'net_forecast', t.cost_fc - t.inc_fc,
    'cost_lines', t.cost_lines, 'income_lines', t.income_lines,
    'lines_without_estimate', t.no_estimate, 'done_without_actual', t.done_no_actual,
    'basis', v_basis, 'over', v_over, 'alert', v_alert,
    'tolerance_pct', v_pct, 'tolerance_gbp', v_gbp, 'tolerance_set_by_finance', v_set,
    'suggestion', case when r.n >= 3 then jsonb_build_object(
        'events', r.n, 'median', round(r.median::numeric, 2), 'suggested', round(r.median::numeric * 1.1, 2)) end,
    'past_events_with_actuals', coalesce(r.n, 0)
  );
end $$;
revoke all on function public.project_money(uuid) from public, anon;
grant execute on function public.project_money(uuid) to authenticated;

-- ---------- 8. Budget alerts for the attention inbox ------------------------------------
-- The projects whose expected spend is over the tolerance, for those who must act: the
-- project's managers, and Finance and the Resident Pastor for every project. Worked out
-- live, so an alert goes away by itself once the figures are back within the tolerance or
-- the budget is decided again. Open projects only (an event until its review is complete).
create or replace function public.budget_alerts() returns table (
  project_id uuid, project_name text, kind text, basis numeric, cost_forecast numeric, over numeric)
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_finance boolean := app.has_any_role(array['finance', 'resident_pastor']::public.app_role[]);
  q record;
  m jsonb;
begin
  for q in
    select p.id, p.name from public.projects p
     where p.church_id = (select app.current_church_id())
       and (p.status in ('approved', 'in_progress')
            or (p.status = 'done' and exists (select 1 from public.event_plans e
                                               where e.project_id = p.id and e.review_completed_at is null)))
       -- Only projects with money lines, or with a budget decision, can be over.
       and (exists (select 1 from public.event_plan_actions a where a.project_id = p.id and a.money_kind is not null)
            or exists (select 1 from public.project_milestones mm where mm.project_id = p.id and mm.money_kind is not null))
       and (v_finance or app.can_manage_project(p.id))
     order by p.starts_at
  loop
    m := public.project_money(q.id);
    if (m ->> 'alert')::boolean then
      project_id := q.id; project_name := q.name; kind := m ->> 'kind';
      basis := (m ->> 'basis')::numeric; cost_forecast := (m ->> 'cost_forecast')::numeric; over := (m ->> 'over')::numeric;
      return next;
    end if;
  end loop;
end $$;
revoke all on function public.budget_alerts() from public, anon;
grant execute on function public.budget_alerts() to authenticated;

-- ---------- 9. New costs on approved projects are flagged (decision 9) ------------------
-- Notices go to the Resident Pastor, the Operations Lead and, new here, Finance.
alter table public.leader_notices drop constraint if exists leader_notices_audience_check;
alter table public.leader_notices add constraint leader_notices_audience_check
  check (audience in ('resident_pastor', 'operations_lead', 'finance'));
alter table public.leader_notices drop constraint if exists leader_notices_kind_check;
alter table public.leader_notices add constraint leader_notices_kind_check check (kind in (
  'member_linked', 'member_unlinked',
  'restore_requested', 'restore_declined', 'restore_applied', 'restore_withdrawn',
  'attendance_deleted',
  'deletion_requested', 'deletion_declined', 'member_deleted', 'leader_deleted',
  'signin_email_changed', 'signin_email_requested',
  'unplanned_cost'));

-- A cost line added to, or increased on, a project that is approved, under way or finished.
-- The notice names the project and the line, and how much it adds. Lines added while the
-- plan is still a draft (or waiting for approval) are part of the plan and are not flagged.
create or replace function app.flag_unplanned_cost() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  p public.projects;
  v_now numeric;    -- the line's amount now: the larger of its estimate and its actual
  v_base numeric;   -- what is already known: the highest amount flagged before, else the plan
  r public.app_role;
begin
  if app.is_system() or new.money_kind is distinct from 'cost' then return null; end if;
  select * into p from public.projects x where x.id = new.project_id;
  if not found or p.status not in ('approved', 'in_progress', 'done') then return null; end if;
  -- SECURITY REVIEW 75 (B01): the actual amount counts too, so unplanned spend recorded only
  -- as an actual is flagged like an estimate.
  v_now := greatest(coalesce(new.estimated_gbp, 0), coalesce(new.actual_gbp, 0));
  -- SECURITY REVIEW 75 (B03): flag a line only above the highest amount already flagged for
  -- it, so lowering and raising a figure again (or switching its kind) sends nothing new.
  select max((n.detail ->> 'line_total')::numeric) into v_base
    from public.leader_notices n
   where n.church_id = p.church_id and n.kind = 'unplanned_cost' and n.detail ->> 'line_id' = new.id::text;
  if v_base is null then
    v_base := case when tg_op = 'UPDATE' and old.money_kind = 'cost'
                   then greatest(coalesce(old.estimated_gbp, 0), coalesce(old.actual_gbp, 0)) else 0 end;
  end if;
  if v_now <= v_base then return null; end if;
  foreach r in array array['resident_pastor', 'operations_lead', 'finance']::public.app_role[] loop
    perform app.write_leader_notice(p.church_id, r, 'unplanned_cost', null, jsonb_build_object(
      'project', p.id, 'project_name', p.name,
      'line_id', new.id, 'line_table', tg_table_name,
      'line', left(coalesce(to_jsonb(new) ->> 'description', to_jsonb(new) ->> 'title'), 200),
      'amount', v_now - v_base, 'line_total', v_now, 'closed', p.status = 'done'));
  end loop;
  return null;
end $$;
revoke all on function app.flag_unplanned_cost() from public, anon, authenticated;
grant execute on function app.flag_unplanned_cost() to service_role;
create trigger event_plan_actions_flag_cost after insert or update of money_kind, estimated_gbp, actual_gbp on public.event_plan_actions
  for each row execute function app.flag_unplanned_cost();
create trigger project_milestones_flag_cost after insert or update of money_kind, estimated_gbp, actual_gbp on public.project_milestones
  for each row execute function app.flag_unplanned_cost();

-- ---------- 10. Action points of cancelled and finished events (review 75, B04) ---------
-- Before, nothing stopped changes to the action points of a cancelled event, and a finished
-- event's were fully editable. Now a cancelled event's action points never change; a
-- finished event's may be ticked, have what was spent or received recorded, or gain a cost
-- that came up afterwards (with its amount; flagged as above). Like milestones.
create or replace function app.action_status_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_status public.project_status;
begin
  if app.is_system() then return coalesce(new, old); end if;
  select x.status into v_status from public.projects x where x.id = coalesce(new.project_id, old.project_id);
  if not found then return coalesce(new, old); end if;   -- the project itself is being deleted
  -- A member leaving a committee clears their task, whatever the project's state (migration 43).
  if tg_op = 'UPDATE' and app.committee_assignment_cleared(old.project_id, old.person_id, new.person_id,
       to_jsonb(new) - 'person_id', to_jsonb(old) - 'person_id') then
    return new;
  end if;
  if v_status = 'cancelled' then
    raise exception 'This event was cancelled: its action points no longer change' using errcode = '23514';
  end if;
  if v_status = 'done' then
    if (tg_op = 'UPDATE' and (to_jsonb(new) - array['status', 'actual_gbp']) = (to_jsonb(old) - array['status', 'actual_gbp']))
       or (tg_op = 'INSERT' and new.money_kind = 'cost' and coalesce(new.actual_gbp, 0) > 0) then
      return new;
    end if;
    raise exception 'This event has finished: only ticks and amounts spent or received can still be recorded' using errcode = '23514';
  end if;
  return coalesce(new, old);
end $$;
revoke all on function app.action_status_guard() from public, anon, authenticated;
grant execute on function app.action_status_guard() to service_role;
create trigger action_status_guard before insert or update or delete on public.event_plan_actions
  for each row execute function app.action_status_guard();
