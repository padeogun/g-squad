-- =====================================================================================
-- Migration 43: tasks for committee members (Paul's decision, 2 Dec 2026, "Option D").
--
-- G-Squad members on a planning committee never sign in (members have no accounts: every
-- account is a leader's). Leaders keep the record for them:
--   * An action point (event_plan_actions) or a goal-based project's milestone
--     (project_milestones) may be given to a named member of THAT project's committee
--     (person_id). An action point goes to a leader (owner_user_id) or a committee member,
--     never both. Who does the work may change after approval; the plan itself does not.
--   * The project's managers mark it done, as before. So may the member's own Team Lead (or the
--     Coordinator): app.can_edit_person. They may only tick it done or not done.
--   * When someone leaves the committee, their open and finished tasks on that project are
--     simply no longer assigned (person_id cleared), so nobody is tracked for work they left.
-- The project page builds each member's task list to copy into WhatsApp or print; nothing is
-- emailed (a weekly email waits for Resend on the church domain).
-- Read rules are unchanged: action points and milestones are read across the church, as is the
-- committee list itself.
-- =====================================================================================

alter table public.event_plan_actions add column person_id uuid;
alter table public.event_plan_actions
  add constraint event_plan_actions_person_fk foreign key (church_id, person_id)
    references public.people(church_id, id) on delete set null (person_id),
  add constraint event_plan_actions_one_owner check (owner_user_id is null or person_id is null);
create index event_plan_actions_person on public.event_plan_actions (person_id) where person_id is not null;
comment on column public.event_plan_actions.person_id is
  'A member of this project''s planning committee who does this (migration 43); never with owner_user_id.';

alter table public.project_milestones add column person_id uuid;
alter table public.project_milestones
  add constraint project_milestones_person_fk foreign key (church_id, person_id)
    references public.people(church_id, id) on delete set null (person_id);
create index project_milestones_person on public.project_milestones (person_id) where person_id is not null;
comment on column public.project_milestones.person_id is
  'A member of this project''s planning committee who does this (migration 43).';

-- An assignment is being cleared because the person is no longer on the project's committee,
-- and nothing else about the row changes. Clearing such an assignment harms nobody, so the
-- guards let it through whoever triggers it (app.committee_seat_cleanup runs as the person who
-- removed the seat, who may not manage the task's project rows directly).
create or replace function app.committee_assignment_cleared(p_project uuid, p_old uuid, p_new uuid, p_rest_new jsonb, p_rest_old jsonb)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_old is not null and p_new is null and p_rest_new = p_rest_old
     and not exists (select 1 from public.project_committee_members c
                     where c.project_id = p_project and c.person_id = p_old)
$$;
-- SECURITY REVIEW 43 E03: not granted to authenticated. Only the guards call it, and they run as
-- their owner (security definer); a signed-in caller could otherwise ask it, for any project in
-- any church, whether a person sits on that committee.
revoke all on function app.committee_assignment_cleared(uuid, uuid, uuid, jsonb, jsonb) from public, anon, authenticated;
grant execute on function app.committee_assignment_cleared(uuid, uuid, uuid, jsonb, jsonb) to service_role;

-- A task may be given only to a member of that project's committee.
create or replace function app.committee_task_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.person_id is not null
     and (tg_op = 'INSERT' or new.person_id is distinct from old.person_id) then
    -- SECURITY REVIEW 43 E01: the seat is locked (key share) until this change commits, so a
    -- seat removed at the same moment waits for it, and its cleanup then sees and clears this
    -- task. Before, the two could pass each other and leave a task with someone off the committee.
    perform 1 from public.project_committee_members c
     where c.project_id = new.project_id and c.person_id = new.person_id
       for key share;
    if not found then
      raise exception 'A task is given to a leader or to a member of this project''s committee' using errcode = '23514';
    end if;
  end if;
  return new;
end $$;
revoke all on function app.committee_task_guard() from public, anon, authenticated;
grant execute on function app.committee_task_guard() to service_role;
create trigger committee_task_guard before insert or update on public.event_plan_actions
  for each row execute function app.committee_task_guard();
create trigger committee_task_guard before insert or update on public.project_milestones
  for each row execute function app.committee_task_guard();

-- Leaving the committee clears that member's tasks on the project.
create or replace function app.committee_seat_cleanup() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  update public.event_plan_actions set person_id = null
   where project_id = old.project_id and person_id = old.person_id;
  update public.project_milestones set person_id = null
   where project_id = old.project_id and person_id = old.person_id;
  return null;
end $$;
revoke all on function app.committee_seat_cleanup() from public, anon, authenticated;
grant execute on function app.committee_seat_cleanup() to service_role;
create trigger committee_seat_cleanup after delete on public.project_committee_members
  for each row execute function app.committee_seat_cleanup();

-- -------------------------------------------------------------------------------------
-- Action points: the member's Team Lead (or the Coordinator) may tick a committee member's
-- action point. action_guard (migration 24) already limits anyone who does not manage the
-- project to changing the status; it is re-created here only to let a cleared assignment by.
-- -------------------------------------------------------------------------------------
drop policy actions_update on public.event_plan_actions;
create policy actions_update on public.event_plan_actions for update to authenticated
  using (church_id = (select app.current_church_id())
         and (app.can_manage_project(project_id) or owner_user_id = (select auth.uid())
              or (person_id is not null and app.can_edit_person(person_id))))
  with check (church_id = (select app.current_church_id())
         and (app.can_manage_project(project_id) or owner_user_id = (select auth.uid())
              or (person_id is not null and app.can_edit_person(person_id))));

create or replace function app.action_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if new.project_id <> old.project_id or new.church_id <> old.church_id then
    raise exception 'An action point cannot move to another project' using errcode = '42501';
  end if;
  if not app.can_manage_project(old.project_id)
     and (to_jsonb(new) - 'status') <> (to_jsonb(old) - 'status')
     -- Migration 43: the member left the committee; their assignment is cleared.
     and not app.committee_assignment_cleared(old.project_id, old.person_id, new.person_id,
                                              to_jsonb(new) - 'person_id', to_jsonb(old) - 'person_id') then
    raise exception 'You can only mark your action point done' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app.action_guard() from public, anon, authenticated;
grant execute on function app.action_guard() to service_role;

-- -------------------------------------------------------------------------------------
-- Milestones: same people may mark a committee member's milestone met. milestone_guard is
-- re-created from migration 37 with only the lines marked "Migration 43" changed.
-- -------------------------------------------------------------------------------------
drop policy project_milestones_update on public.project_milestones;
create policy project_milestones_update on public.project_milestones for update to authenticated
  using (church_id = (select app.current_church_id())
         and (app.can_manage_project(project_id) or (person_id is not null and app.can_edit_person(person_id))))
  with check (church_id = (select app.current_church_id())
         and (app.can_manage_project(project_id) or (person_id is not null and app.can_edit_person(person_id))));
-- (app.committee_seat_cleanup runs as the tables' owner, so row-level security does not stop it
-- clearing an assignment; the guards above still check what it changes.)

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
  if p.status in ('done', 'cancelled') then
    raise exception 'This project has closed' using errcode = '23514';
  end if;
  -- SECURITY REVIEW 30 (G01): the Resident Pastor approved this plan. While it is approved or
  -- under way only whether each milestone is met changes; to change the plan, move the project
  -- back to draft and submit it again. Before, an owner could delete every milestone and close.
  if p.status in ('submitted', 'approved', 'in_progress') then
    if tg_op <> 'UPDATE'
       -- Migration 43: who does the work (person_id) may change without re-approval.
       or (to_jsonb(new) - array['done_on','updated_at','person_id']) <> (to_jsonb(old) - array['done_on','updated_at','person_id']) then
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

-- -------------------------------------------------------------------------------------
-- SECURITY REVIEW 43 E02: export_person (subject access) includes the tasks given to the member.
-- Re-created whole from migration 36 with only the lines marked "Migration 43" added.
-- -------------------------------------------------------------------------------------
create or replace function public.export_person(p_person uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare v jsonb;
begin
  if not (app.has_role('operations_lead') or app.has_role('resident_pastor'))
     or not exists (select 1 from public.people p where p.id = p_person and p.church_id = app.current_church_id()) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'person',        (select to_jsonb(p) - 'created_by' from public.people p where p.id = p_person),
    'memberships',   (select coalesce(jsonb_agg(to_jsonb(m)), '[]') from public.unit_memberships m where m.person_id = p_person),
    'holidays',      (select coalesce(jsonb_agg(to_jsonb(h)), '[]') from public.holidays h where h.person_id = p_person),
    'assignments',   (select coalesce(jsonb_agg(to_jsonb(a) - 'override_reason'), '[]') from public.assignments a where a.person_id = p_person),
    'one_to_ones',   case when app.has_role('resident_pastor')
                          then (select coalesce(jsonb_agg(to_jsonb(o)), '[]') from public.one_to_ones o where o.person_id = p_person)
                     end,
    'one_to_one_walk', case when app.has_role('resident_pastor')
                          then (select coalesce(jsonb_agg(to_jsonb(w)), '[]') from public.one_to_one_walk w
                                join public.one_to_ones o on o.id = w.one_to_one_id where o.person_id = p_person)
                     end,
    'one_to_one_answers', case when app.has_role('resident_pastor')
                          then (select coalesce(jsonb_agg(jsonb_build_object('question', q.question, 'answer', a.answer, 'quarter', o.quarter_start)), '[]')
                                from public.one_to_one_answers a
                                join public.one_to_ones o on o.id = a.one_to_one_id
                                join public.one_to_one_prompts q on q.id = a.prompt_id
                                where o.person_id = p_person)
                     end,
    'faith',         case when app.can_see_faith(p_person)
                          then (select to_jsonb(f) from public.person_faith f where f.person_id = p_person)
                     end,
    'pastoral_notes', case when app.has_role('resident_pastor')
                          then (select coalesce(jsonb_agg(to_jsonb(n)), '[]') from public.pastoral_notes n where n.person_id = p_person)
                     end,
    'recognitions',  (select coalesce(jsonb_agg(to_jsonb(r)), '[]') from public.recognitions r where r.person_id = p_person),
    'newsletter_rsvps', (select coalesce(jsonb_agg(to_jsonb(r)), '[]') from public.newsletter_rsvps r where r.person_id = p_person),
    'newsletter_reactions', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.newsletter_reactions x where x.person_id = p_person),
    -- Migration 27: which issues were emailed to them, and when.
    'newsletter_deliveries', (select coalesce(jsonb_agg(jsonb_build_object('issue_month', i.issue_month, 'sent_at', d.sent_at)), '[]')
                              from public.newsletter_deliveries d join public.newsletter_issues i on i.id = d.issue_id
                              where d.person_id = p_person and d.provider_id is not null),   -- Y03: confirmed only
    'checkin_flags',    (select coalesce(jsonb_agg(to_jsonb(cf)), '[]') from public.checkin_flags cf where cf.person_id = p_person),
    'community_roles',  (select coalesce(jsonb_agg(to_jsonb(c)), '[]') from public.community_support_roles c where c.person_id = p_person),
    -- Migration 34: settling-in steps, courses completed, and pairings (the other person by name only).
    'settling_in',      (select coalesce(jsonb_agg(jsonb_build_object('step', s.step, 'done_on', s.done_on) order by s.done_on), '[]')
                         from public.assimilation_steps s where s.person_id = p_person),
    'courses',          (select coalesce(jsonb_agg(jsonb_build_object('course', t.name, 'completed_on', c.completed_on) order by c.completed_on), '[]')
                         from public.course_completions c join public.course_types t on t.id = c.course_type_id
                         where c.person_id = p_person
                           -- SECURITY REVIEW 26 (T01), all courses the same (25 Nov 2026): only for
                           -- a caller who may see the member's faith, as for 'faith' above.
                           and app.can_see_faith(p_person)),
    'pairings',         (select coalesce(jsonb_agg(jsonb_build_object(
                           'kind', mm.kind, 'role', case when mm.person_id = p_person then 'supported by' else 'supporting' end,
                           'other_person', (select o.first_name || ' ' || o.surname from public.people o
                                            where o.id = case when mm.person_id = p_person then mm.mentor_person_id else mm.person_id end),
                           'started_on', mm.started_on, 'ended_on', mm.ended_on) order by mm.started_on), '[]')
                         from public.member_mentors mm where mm.person_id = p_person or mm.mentor_person_id = p_person),
    -- Migration 35: leadership stage history, and pathway stages only for a caller who may
    -- see the member's faith (treated like the faith fields, decision of 25 Nov 2026).
    'leadership_stages', (select coalesce(jsonb_agg(jsonb_build_object(
                            'team', u.name, 'from', fs.name, 'to', ts.name, 'changed_on', c.changed_on) order by c.changed_on, c.changed_at), '[]')
                          from public.leadership_stage_changes c
                          join public.units u on u.id = c.unit_id
                          left join public.leadership_stages fs on fs.id = c.from_stage_id
                          left join public.leadership_stages ts on ts.id = c.to_stage_id
                          where c.person_id = p_person),
    'pathway',          case when app.can_see_faith(p_person)
                          then (select coalesce(jsonb_agg(jsonb_build_object('stage', s.name, 'reached_on', x.reached_on)
                                                          order by x.reached_on, x.recorded_at), '[]')
                                from public.person_pathway x join public.pathway_stages s on s.id = x.stage_id
                                where x.person_id = p_person)
                     end,
    -- Migration 36: events attended and planning committee seats.
    -- SECURITY REVIEW 28 (Ann A01): maturity events only for a caller who may see the
    -- member's faith (the Resident Pastor) and the Operations Lead (decision of 27 Nov 2026).
    'events_attended', (select coalesce(jsonb_agg(jsonb_build_object('event', p.name, 'attended_on', ea.attended_on)
                                                  order by ea.attended_on), '[]')
                        from public.event_attendance ea join public.projects p on p.id = ea.project_id
                        where ea.person_id = p_person
                          and (app.can_see_faith(p_person) or app.has_role('operations_lead')   -- Ops Lead: decision of 27 Nov 2026
                               or not app.is_maturity_event(ea.project_id))),
    'committees',      (select coalesce(jsonb_agg(jsonb_build_object('event', p.name, 'role', cm.role) order by p.starts_at), '[]')
                        from public.project_committee_members cm join public.projects p on p.id = cm.project_id
                        where cm.person_id = p_person),
    -- Migration 43: action points and milestones given to them as a committee member.
    'committee_tasks', (select coalesce(jsonb_agg(t.x order by t.due_on nulls last), '[]') from (
                          select a.due_on, jsonb_build_object('project', p.name, 'task', a.description, 'due_on', a.due_on, 'status', a.status) as x
                            from public.event_plan_actions a join public.projects p on p.id = a.project_id
                           where a.person_id = p_person
                          union all
                          select m.due_on, jsonb_build_object('project', p.name, 'task', m.title, 'due_on', m.due_on, 'done_on', m.done_on)
                            from public.project_milestones m join public.projects p on p.id = m.project_id
                           where m.person_id = p_person) t)
  ) into v;
  perform app.audit('export_person', 'people', p_person);
  return v;
end $$;
revoke all on function public.export_person(uuid) from public, anon;
grant execute on function public.export_person(uuid) to authenticated, service_role;
