-- -------------------------------------------------------------------------------------
-- Migration 89: pastoral care page, cover for a Team Lead's rota, and decisions waiting
-- (Paul, 29 Dec 2026: "Yes, fix them", on the gaps found while writing the guide by role).
--
--   1. Pastoral notes are written through a function, add_pastoral_note(), as they are read
--      through one. Before, the table took inserts directly, and nothing in the app wrote
--      them. Who may write is unchanged: app.can_see_pastoral (Pastoral Lead, Resident
--      Pastor, G-Squad Coordinator, and Purpose Heads where the church setting allows).
--   2. A Deputy Team Lead who is the proxy of their Team Lead fills the team's rota and marks
--      Sunday check-in while the Team Lead is away. Before, "covering" a Team Lead gave
--      nothing. Only the Deputy: they already see the team, so all that covering adds to read is
--      "who can serve" (each member's hours and limits), which filling the rota needs. Another proxy's rights are unchanged.
--      Time off is still never decided by a proxy (review 53, P02): the app's words now say so.
--   3. my_waiting_decisions(): the projects and goals waiting for the caller, by the same
--      checks the approval itself uses, so "Needs your attention" can list them.
-- -------------------------------------------------------------------------------------

-- ---------------------------------------------------------------- 1. writing a pastoral note
create or replace function public.add_pastoral_note(p_person uuid, p_note text, p_follow_up_on date default null)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_note text := btrim(coalesce(p_note, ''));
  v_id uuid;
begin
  -- Same rule as reading. It also refuses a person of another church.
  if not app.can_see_pastoral(p_person) then
    raise exception 'Not allowed to add pastoral notes for this person' using errcode = '42501';
  end if;
  -- An anonymised record keeps no personal text (anonymise_person deletes its notes).
  if exists (select 1 from public.people p where p.id = p_person and p.anonymised_at is not null) then
    raise exception 'This member''s record has been anonymised' using errcode = '23514';
  end if;
  if length(v_note) not between 1 and 4000 then
    raise exception 'Write a note of up to 4,000 characters' using errcode = '23514';
  end if;
  if p_follow_up_on < app.london_today() then
    raise exception 'Choose a follow-up date from today' using errcode = '23514';
  end if;
  -- The author is always the caller. The table's audit trigger logs that a note was added,
  -- never its words.
  insert into public.pastoral_notes (church_id, person_id, author_id, note, follow_up_on)
  values (app.current_church_id(), p_person, (select auth.uid()), v_note, p_follow_up_on)
  returning id into v_id;
  return v_id;
end $$;
revoke all on function public.add_pastoral_note(uuid, text, date) from public, anon;
grant execute on function public.add_pastoral_note(uuid, text, date) to authenticated;

-- The function is now the only way in: no direct access of any kind to the table.
drop policy pastoral_insert on public.pastoral_notes;
revoke insert on public.pastoral_notes from authenticated;

-- ---------------------------------------------------------------- 2. covering a team's rota
-- True while the caller is the team's Deputy AND the proxy of its Team Lead, whose approved
-- time off is running (app.acting_assignments: the role was handed over and is still held).
create or replace function app.covers_team_rota(p_unit uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select app.is_unit_deputy_of(p_unit)
     and exists (select 1 from app.acting_assignments() x where x.role = 'unit_lead' and x.unit_id = p_unit)
$$;
revoke all on function app.covers_team_rota(uuid) from public, anon;
grant execute on function app.covers_team_rota(uuid) to authenticated;

-- As migration 7, plus the covering Deputy. Every other rule on a slot (limits, holidays,
-- membership, approvals) is in the table's triggers and applies to them too.
drop policy assignments_write on public.assignments;
create policy assignments_write on public.assignments for insert to authenticated
  with check (church_id = (select app.current_church_id())
              and (app.is_unit_lead_of(unit_id) or (select app.has_role('operations_lead')) or app.covers_team_rota(unit_id)));
drop policy assignments_update on public.assignments;
create policy assignments_update on public.assignments for update to authenticated
  using (church_id = (select app.current_church_id())
         and (app.is_unit_lead_of(unit_id) or (select app.has_role('operations_lead')) or app.covers_team_rota(unit_id)))
  with check (church_id = (select app.current_church_id())
         and (app.is_unit_lead_of(unit_id) or (select app.has_role('operations_lead')) or app.covers_team_rota(unit_id)));

-- What a proxy does in someone's place is logged (review 53, P07).
-- SECURITY REVIEW 110 M01: any change, not only of status, and also one that moves a slot out
-- of the covered team (a Deputy may lead another team as well).
create or replace function app.log_rota_cover() returns trigger
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_unit uuid := new.unit_id;
begin
  if app.is_system() or app.has_role('operations_lead') then return null; end if;
  if tg_op = 'UPDATE' then
    if (to_jsonb(new) - 'updated_at') = (to_jsonb(old) - 'updated_at') then return null; end if;
    v_unit := old.unit_id;   -- whose slot it was
  end if;
  if (not app.is_unit_lead_of(v_unit) and app.covers_team_rota(v_unit))
     or (not app.is_unit_lead_of(new.unit_id) and app.covers_team_rota(new.unit_id)) then
    perform app.log_acting('assignments', new.id, case when tg_op = 'UPDATE' and new.unit_id <> old.unit_id then 'moved' else new.status::text end);
  end if;
  return null;
end $$;
revoke all on function app.log_rota_cover() from public, anon, authenticated;
create trigger log_rota_cover after insert or update on public.assignments
  for each row execute function app.log_rota_cover();

-- SECURITY REVIEW 110 M02: who booked a slot is recorded by the database, not taken from the
-- caller. Before, the column only had a default, so another leader could be named.
create or replace function app.assigned_by_fixed() returns trigger
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  new.assigned_by := case when tg_op = 'INSERT' then (select auth.uid()) else old.assigned_by end;
  return new;
end $$;
revoke all on function app.assigned_by_fixed() from public, anon, authenticated;
create trigger assigned_by_fixed before insert or update on public.assignments
  for each row execute function app.assigned_by_fixed();

-- "Who can serve", as migration 30, plus the covering Deputy.
create or replace function public.rota_candidates(p_unit uuid, p_date date)
returns table(person_id uuid, first_name text, surname text, church_role_id uuid, slots_used integer, slot_limit integer,
              on_holiday boolean, serving_that_day boolean, hours_used numeric, hours_limit numeric, sundays_served integer, sundays_allowed integer)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not exists (select 1 from public.units u where u.id = p_unit and u.church_id = app.current_church_id())
     or not (app.is_unit_lead_of(p_unit) or app.is_purpose_head_of_unit(p_unit) or app.covers_team_rota(p_unit)
             or app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])) then
    raise exception 'Not allowed to rota this unit' using errcode = '42501';
  end if;
  return query
    select p.id, p.first_name, p.surname, m.church_role_id,
           app.slots_in_month(p.id, p_date),
           app.personal_limit(p.id),
           app.on_holiday(p.id, p_date),
           exists (select 1 from public.assignments a
                   where a.person_id = p.id and a.serve_date = p_date and a.status in ('planned', 'served')),
           app.hours_in_month(p.id, p_date),
           app.hours_limit(p.id),
           app.sundays_served(p.id, p_date),
           app.sundays_allowed(p.church_id, p_date)
    from public.unit_memberships m
    join public.people p on p.id = m.person_id
    where m.unit_id = p_unit and m.status = 'active'
      and p.status = 'active' and p.anonymised_at is null
    order by 9, p.surname, p.first_name;   -- fewest hours this month first
end $$;

-- The teams whose rota the caller covers today, so the screens offer the buttons.
create or replace function public.rota_units_i_cover() returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select distinct x.unit_id from app.acting_assignments() x
  where x.role = 'unit_lead' and app.covers_team_rota(x.unit_id)
$$;
revoke all on function public.rota_units_i_cover() from public, anon;
grant execute on function public.rota_units_i_cover() to authenticated;

-- ---------------------------------------------------------------- 3. decisions waiting
-- Projects and goals this leader may decide now, their own role's or as a proxy, by the very
-- functions that check the approval. Names and dates only: every leader reads these anyway.
create or replace function public.my_waiting_decisions()
returns table (kind text, item_id uuid, title text, unit_id uuid, owner_user_id uuid, goal_year smallint, starts_at timestamptz, waiting_since timestamptz)
language sql stable security definer set search_path = ''
as $$
  select 'project', p.id, p.name, p.unit_id, p.owner_user_id, null::smallint, p.starts_at, p.updated_at
  from public.projects p
  where p.church_id = app.current_church_id() and p.status = 'submitted' and app.can_approve_project_acting(p.id)
  union all
  -- Team goals wait once submitted. Church goals have no such step: they wait as drafts, unless
  -- the caller wrote the draft (nobody else is waiting on it).
  select case when g.unit_id is null then 'church_goal' else 'team_goal' end,
         g.id, g.statement, g.unit_id, g.created_by, g.goal_year, null::timestamptz, g.updated_at
  from public.goals g
  where g.church_id = app.current_church_id()
    and (g.status = 'submitted' or (g.unit_id is null and g.status = 'draft' and g.created_by is distinct from (select auth.uid())))
    and app.can_decide_goal_acting(g.unit_id)
$$;
revoke all on function public.my_waiting_decisions() from public, anon;
grant execute on function public.my_waiting_decisions() to authenticated;

-- ---------------------------------------------------------------- support view (migration 73)
-- The two new reads show only what the leader's own tables show already. add_pastoral_note is
-- left out, as get_pastoral_notes is.
create or replace function app.support_view_allowed_paths() returns text[]
language sql immutable set search_path = ''
as $$
  select array[
    '/rpc/absence_counts', '/rpc/absence_proxy_options', '/rpc/budget_alerts', '/rpc/can_change_signin_email',
    '/rpc/capacity_calendar', '/rpc/church_dashboard', '/rpc/combined_senior_roles', '/rpc/data_controls_status',
    '/rpc/event_attendance_candidates', '/rpc/fair_share', '/rpc/focus_areas_summary', '/rpc/goals_i_decide',
    '/rpc/goals_overview', '/rpc/grid_segment_leaders', '/rpc/leaders_carrying_too_much', '/rpc/maturity_report',
    '/rpc/my_acting_for', '/rpc/newsletter_issue_stats', '/rpc/newsletter_recipient_count', '/rpc/pending_invitations',
    '/rpc/programme_report_figures', '/rpc/project_money', '/rpc/project_readiness', '/rpc/rota_candidates',
    '/rpc/run_of_show_rights', '/rpc/serving_approvals', '/rpc/setup_status', '/rpc/support_people',
    '/rpc/team_engagement', '/rpc/unit_dashboard', '/rpc/unlinked_leaders', '/rpc/values_in_action_counts',
    '/rpc/volunteer_shortfalls',
    -- Migration 85
    '/rpc/handover_ops_lead_state',
    -- Migration 89
    '/rpc/my_waiting_decisions', '/rpc/rota_units_i_cover'
  ]
$$;
