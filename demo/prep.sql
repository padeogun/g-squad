-- =====================================================================================
-- Sets the made-up church at the start of the demo story (demo/story.mjs). Run only by
-- demo/build-db.mjs, on the throwaway demo database it builds, never on Supabase.
-- Everything is found by name or date, never by a fixed id, so it works on any day.
-- =====================================================================================
begin;
set local session_replication_role = replica; -- skips guards: this only arranges sample rows

-- Each made-up leader gets a member record, so they appear in teams and can cover for others.
with p as (
  insert into people (church_id, first_name, surname, email, phones, date_joined)
  select a.church_id, split_part(replace(a.display_name, 'Pastor ', ''), ' ', 1), split_part(replace(a.display_name, 'Pastor ', ''), ' ', 2),
         split_part(u.email, '@', 1) || '@leaders.g-squad.test', array['07700 9001' || right(a.id::text, 2)], current_date - 400
    from app_users a join auth.users u on u.id = a.id where u.email like '%@g-squad.test'
  returning id, email)
update app_users a set person_id = p.id
  from p join auth.users u on split_part(u.email, '@', 1) = split_part(p.email, '@', 1) where a.id = u.id;

-- One leader, one job: the sample load also made these two Purpose Heads.
update role_assignments r set is_active = false from auth.users u where u.id = r.user_id and u.email = 'ops@g-squad.test' and r.role = 'purpose_head';
update role_assignments r set purpose_id = (select id from purposes where name = 'Maturity') from auth.users u where u.id = r.user_id and u.email = 'coord@g-squad.test' and r.role = 'purpose_head';

-- The Team Lead and Deputy are members of the Ushers.
insert into unit_memberships (church_id, person_id, unit_id, church_role_id, is_team_leader, joined_on)
select a.church_id, a.person_id, un.id, (select id from church_roles where default_key = case when u.email like 'tl@%' then 'team_lead' else 'deputy_team_lead' end),
       u.email like 'tl@%', current_date - 300
  from app_users a join auth.users u on u.id = a.id, units un where u.email in ('tl@g-squad.test', 'deputy@g-squad.test') and un.name = 'Ushers';
-- The sample load names another Deputy for the Ushers; one per team is enough for the story.
update unit_memberships m set church_role_id = (select id from church_roles where name = 'Usher')
  from people p where p.id = m.person_id and p.first_name = 'Chidi' and p.surname = 'Nwosu';

-- The church has been using the app for four months, so the figures mean something.
update church_settings set went_live_at = now() - interval '125 days', handed_over_at = now() - interval '120 days';

-- Tidy wording for a shared screen: the demo bar already says the people are made up.
update goals set statement = replace(statement, ' (sample)', '');
update projects set description = upper(left(regexp_replace(description, '^Sample data: ', ''), 1)) || substr(regexp_replace(description, '^Sample data: ', ''), 2);
-- Pastoral and safeguarding notes keep their "Sample data" label (demo security review, D05).
do $$ declare r record; begin
  for r in select c.table_name t, c.column_name k from information_schema.columns c join information_schema.tables b using (table_schema, table_name)
            where c.table_schema = 'public' and b.table_type = 'BASE TABLE' and c.data_type = 'text' and c.column_name in ('name', 'title', 'headline', 'theme', 'question', 'prompt') loop
    execute format('update public.%I set %I = regexp_replace(%I, '' \((sample[^)]*)\)'', '''', ''g'') where %I like ''%%(sample%%''', r.t, r.k, r.k, r.k);
  end loop;
end $$;
-- The team's own training evening belongs to its Team Lead, with enough notice to be approved.
update projects set owner_user_id = (select id from app_users where display_name = 'Ruth Bankole'), starts_at = starts_at + interval '21 days', ends_at = ends_at + interval '21 days'
 where name = 'Ushers training evening';
-- The coming Sundays are booked afresh below, so the gaps are the ones the story needs.
delete from assignments a using projects p where p.id = a.project_id and p.is_sunday_service and p.starts_at > now();
update one_to_ones set notes = null where notes = 'Sample data';

-- The Ushers' one-to-ones were held by their own Team Lead.
update one_to_ones o set lead_user_id = a.id from app_users a, units u
 where u.id = o.unit_id and u.name = 'Ushers' and a.display_name = 'Ruth Bankole';
commit;
select app.sync_leadership_team(id) from churches where slug = 'tec-manchester';

-- From here the app's own guards and triggers run (hours, audit), as they would live.
do $$
declare
  c uuid := (select id from churches where slug = 'tec-manchester');
  tl uuid := (select id from app_users where display_name = 'Ruth Bankole');
  ops uuid := (select id from app_users where display_name = 'Grace Okafor');
  ph uuid := (select id from app_users where display_name = 'Esther Nwosu');
  ushers uuid := (select id from units where name = 'Ushers');
  ev uuid := 'd0000000-0000-4000-8000-000000000001'; -- fixed: the demo bar links to it
  yr int := extract(year from current_date + 60)::int; -- the coming year's goals
  day date := (date_trunc('week', current_date + 49) + interval '5 days')::date; -- a Saturday about 7 weeks on
  s record;
  r record;
  n int := 0;
begin
  -- 1. The coming Sundays: every team needs people, and the Ushers still have gaps to fill.
  for s in select p.id, (p.starts_at at time zone 'Europe/London')::date as d from projects p
            where p.is_sunday_service and p.starts_at > now() order by p.starts_at loop
    n := n + 1;
    insert into team_demand (church_id, project_id, unit_id, church_role_id, on_date, slots_needed)
    select c, s.id, u.id, cr.id, s.d, v.slots
      from (values ('Ushers', 'Head usher', 1), ('Ushers', 'Usher', 3), ('Hospitality', 'Host', 1), ('Hospitality', 'Kitchen', 1),
                   ('Elevation Priests of Praise (EPOP)', 'Vocalist', 1), ('Elevation Priests of Praise (EPOP)', 'Instrumentalist', 1)) v(unit, role, slots)
      join units u on u.name = v.unit join church_roles cr on cr.unit_id = u.id and cr.name = v.role;
    -- The first two Sundays are partly booked. Later ones are left open.
    for r in select * from (values (1, 'Efe', 'Ushers', 'Head usher'), (1, 'Dara', 'Ushers', 'Usher'),
                                   (1, 'Ife', 'Hospitality', 'Host'), (1, 'Joel', 'Hospitality', 'Kitchen'),
                                   (1, 'Liam', 'Elevation Priests of Praise (EPOP)', 'Vocalist'), (1, 'Ola', 'Elevation Priests of Praise (EPOP)', 'Instrumentalist'),
                                   (2, 'Amara', 'Ushers', 'Head usher'), (2, 'Femi', 'Hospitality', 'Kitchen'),
                                   (2, 'Nadia', 'Elevation Priests of Praise (EPOP)', 'Vocalist')) v(wk, who, unit, role) where wk = n loop
      insert into assignments (church_id, project_id, person_id, unit_id, church_role_id, serve_date, assigned_by)
      select c, s.id, p.id, u.id, cr.id, s.d, tl from people p, units u, church_roles cr
       where p.first_name = r.who and p.email like '%@g-squad.example' and u.name = r.unit and cr.unit_id = u.id and cr.name = r.role
         and not exists (select 1 from assignments a where a.person_id = p.id and a.serve_date = s.d);
    end loop;
  end loop;

  -- 2. Last Sunday: the Ushers' bookings are still waiting to be checked in.
  select p.id, (p.starts_at at time zone 'Europe/London')::date as d into s from projects p
   where p.is_sunday_service and p.starts_at < now() order by p.starts_at desc limit 1;
  set local session_replication_role = replica;
  update projects set status = 'approved' where id = s.id; -- not closed yet, as on a real Monday
  set local session_replication_role = origin;
  insert into team_demand (church_id, project_id, unit_id, church_role_id, on_date, slots_needed)
  select c, s.id, ushers, cr.id, s.d, 3 from church_roles cr where cr.unit_id = ushers and cr.name = 'Usher'
  on conflict do nothing;
  insert into assignments (church_id, project_id, person_id, unit_id, church_role_id, serve_date, assigned_by)
  select c, s.id, p.id, ushers, cr.id, s.d, tl from people p, church_roles cr
   where p.first_name in ('Ben', 'Dara', 'Amara') and p.email like '%@g-squad.example' and cr.unit_id = ushers and cr.name = 'Usher'
     and not exists (select 1 from assignments a where a.person_id = p.id and a.serve_date = s.d);
  update assignments set status = 'planned' where unit_id = ushers and serve_date = s.d;

  -- 3. A Team Lead's event, complete and ready to submit.
  insert into projects (id, church_id, unit_id, level, name, description, starts_at, ends_at, status, owner_user_id, is_event, site_id)
  values (ev, c, ushers, 'unit', 'Ushers family afternoon', 'An afternoon to thank the ushers and their families for the year: food, games and a short time of prayer.',
          (day + time '14:00') at time zone 'Europe/London', (day + time '17:00') at time zone 'Europe/London', 'draft', tl, true, (select id from sites limit 1));
  insert into event_plans (church_id, project_id, size, complexity, purpose_why, spiritual_outcome, alignment, target_audience, calendar_check,
                           venue_kind, venue_name, funding, budget_estimate_gbp, required_resources, childcare_needed)
  values (c, ev, 'small', 'moderate', 'To thank the ushers and their families for a year of faithful serving.', 'Ushers feel valued and refreshed for the year ahead.',
          'Supports the goal that no one goes through a hard time alone.', 'Ushers, their partners and children (about 40 people).', 'confirmed',
          'internal', 'Church hall', 'ministry_budget', 250, 'Tables and chairs, games, food for 40, PA for a short welcome.', true)
  on conflict (project_id) do update set size = excluded.size, complexity = excluded.complexity, purpose_why = excluded.purpose_why,
    spiritual_outcome = excluded.spiritual_outcome, alignment = excluded.alignment, target_audience = excluded.target_audience,
    calendar_check = excluded.calendar_check, venue_kind = excluded.venue_kind, venue_name = excluded.venue_name, funding = excluded.funding,
    budget_estimate_gbp = excluded.budget_estimate_gbp, required_resources = excluded.required_resources, childcare_needed = excluded.childcare_needed;
  insert into project_focus (church_id, project_id, area, is_primary, intended_outcome, target_count) values
    (c, ev, 'pastoral_care', true, 'Ushers and their families feel known and cared for.', 40),
    (c, ev, 'assimilation', false, 'New ushers meet the wider team and their families.', null);
  insert into project_goals (church_id, project_id, goal_id, added_by)
  select c, ev, id, tl from goals where unit_id is null and focus_area = 'pastoral_care' and goal_year = extract(year from day);
  insert into event_plan_actions (church_id, project_id, section_no, description, owner_user_id, due_on, money_kind, estimated_gbp) values
    (c, ev, 5, 'Food and drinks for 40', tl, day - 7, 'cost', 160), (c, ev, 5, 'Games hire', tl, day - 14, 'cost', 90);
  insert into event_safeguarding (church_id, project_id, notes, updated_by)
  values (c, ev, 'Sample data: children stay with their own parents. Two DBS-checked leaders at the games. First aider: to be named a week before.', tl);

  insert into service_grids (church_id, project_id, service_date, is_sunday, status) values (c, ev, day, false, 'draft') returning id into r;
  insert into service_segments (church_id, grid_id, position, title, starts_at, duration_minutes, led_by_unit_id)
  select c, r.id, v.pos, v.title, v.at::time, v.mins, ushers
    from (values (1, 'Welcome and opening prayer', '14:00', 15), (2, 'Games', '14:15', 90), (3, 'Food together', '15:45', 45), (4, 'Thank-you and closing prayer', '16:30', 30)) v(pos, title, at, mins);

  -- 4. Goals for the coming year: one church goal for the Resident Pastor, one team goal for the Purpose Head.
  insert into goals (church_id, unit_id, goal_year, statement, focus_area, measure, baseline, target, status, created_by, q1_target, q2_target, q3_target) values
    (c, null, yr, 'Every member has a one-to-one every quarter', 'pastoral_care', '% of members', 60, 95, 'submitted', ops, 70, 80, 90),
    (c, ushers, yr, 'Every usher trained to welcome guests with additional needs', 'assimilation', 'ushers trained', 2, 8, 'submitted', tl, 4, 6, 7);
  insert into goal_supports (church_id, team_goal_id, church_goal_id)
  select c, t.id, g.id from goals t, goals g where t.unit_id = ushers and t.goal_year = yr and g.unit_id is null and g.goal_year = yr and g.focus_area = 'assimilation';

  -- 5. A Purpose Head's time off, for the Resident Pastor to decide.
  insert into absences (church_id, user_id, starts_on, ends_on, proxy_user_id, status, approver_role, approver_unit_ids, approver_purpose_ids)
  values (c, ph, current_date + 45, current_date + 52, tl, 'pending', 'resident_pastor', '{}', '{}');

  -- 6. The note about each team's leaders opens on every page until it is closed. It stays for the
  -- Resident Pastor, whose view opens the session, and is already closed for everyone else. The date
  -- is ahead of today so that it does not come back during the weeks the demo is in use.
  insert into team_role_notes (user_id, church_id, last_closed_at)
  select au.id, c, now() + interval '30 days' from app_users au
   where au.church_id = c
     and not exists (select 1 from role_assignments ra where ra.user_id = au.id and ra.role = 'resident_pastor')
  on conflict (user_id) do update set last_closed_at = excluded.last_closed_at;
end $$;
