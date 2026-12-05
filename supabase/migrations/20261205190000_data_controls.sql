-- -------------------------------------------------------------------------------------
-- Migration 59 (Paul, 5 Dec 2026): in-app buttons to load and remove the sample data, and
-- to reset all data ready for go-live.
--
-- Why in the database: CLAUDE.md, access lives in the database. The buttons only ask; every
-- rule (who may, the typed phrase, "never once live") is checked here.
--
-- Why through an Edge Function (data-controls): the load and removal must run as a system
-- change (app.is_system(): no signed-in user), exactly as the "Sample data" workflow does,
-- or the guards written for leaders would refuse half of it. So the browser calls the
-- function, the function checks the caller's sign-in, and calls public.run_data_action with
-- the service key, naming the caller. run_data_action then checks that caller's role here.
--
--   * One copy of the sample SQL. The load and removal bodies moved out of
--     supabase/sample-data.sql and sample-data-remove.sql into app.sample_data_load and
--     app.sample_data_remove below (unchanged apart from the lines marked "Migration 59"),
--     and those files now call them. The workflow keeps working as before.
--   * Who: the G-Squad Coordinator only (one per church, migration 56), as for bulk upload.
--   * Confirmation: a typed phrase per action, checked here as well as on screen.
--   * Go-live reset (Paul's choice of what stays, 5 Dec 2026): keeps the church's set-up
--     (settings, purposes, teams, rota roles, stages and lists, communities, templates,
--     report sections, KYC settings), every leader's sign-in, roles and own member record
--     with their team places, and the audit log. Removes every other member and everything
--     recorded (projects and events, Sundays, serving, one-to-ones, notes, faith fields,
--     attendance, newsletters, goals, programmes, feedback, requests, notices).
--   * It then marks the church live (church_settings.went_live_at). That can never be undone
--     (a trigger refuses any change once set), and once set sample data is never loaded
--     again and neither button does anything: real data is never wiped by a button.
-- -------------------------------------------------------------------------------------

-- 1. When the church went live -----------------------------------------------------------
alter table public.church_settings add column went_live_at timestamptz;
comment on column public.church_settings.went_live_at is
  'Migration 59: set once by the go-live reset; never changed after. Sample data is refused once set.';

-- Set only by the system (the go-live reset, through the Edge Function), and never changed
-- once set, by anyone. A leader who may edit settings cannot set or clear it.
create or replace function app.went_live_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- A new settings row may not arrive already marked live, except from the system.
  if tg_op = 'INSERT' then
    if new.went_live_at is not null and not app.is_system() then
      raise exception 'Only the go-live reset marks the church as live' using errcode = '42501';
    end if;
    return new;
  end if;
  if new.went_live_at is distinct from old.went_live_at then
    if old.went_live_at is not null then
      raise exception 'The church has gone live; that date cannot be changed' using errcode = '42501';
    end if;
    if not app.is_system() then
      raise exception 'Only the go-live reset marks the church as live' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
revoke all on function app.went_live_guard() from public, anon, authenticated;
create trigger church_settings_went_live_guard before insert or update on public.church_settings
  for each row execute function app.went_live_guard();

-- One at a time per church, then "never once live" (SECURITY REVIEW 67 X03/X04). Called at
-- the start of the load, the removal and the reset, so every route (button, workflow, SQL)
-- waits for any other run to finish and then sees whether the church has gone live: a load
-- racing a reset, or a removal queued behind one, finds the church live and stops.
create or replace function app.data_controls_lock(p_church uuid) returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('gsquad-data-controls:' || coalesce(p_church::text, ''), 0));
  if exists (select 1 from public.church_settings where church_id = p_church and went_live_at is not null) then
    raise exception 'This church has gone live: sample data and the reset are switched off for good' using errcode = '42501';
  end if;
end $$;
revoke all on function app.data_controls_lock(uuid) from public, anon, authenticated;
grant execute on function app.data_controls_lock(uuid) to service_role;

-- 2. Load the sample data (body moved from supabase/sample-data.sql) ----------------------
create or replace function app.sample_data_load(p_church uuid) returns void
language plpgsql security definer set search_path = ''
as $fn$
declare
  v_church uuid := p_church;   -- was the slug lookup; the caller names the church
  v_purpose uuid;
  v_unit uuid;
  v_role uuid;
  v_person uuid;
  v_project uuid;
  v_grid uuid;
  v_sunday date;
  v_owner uuid;   -- the leader shown as owner of the sample projects
  v_community uuid;
  v_row uuid;
  v_prompt uuid;
  v_issue uuid;
  v_day date;
  v_month date;
  i int;
  -- 30 invented people: first name, surname, area.
  v_names text[][] := array[
    ['Amara','Okafor','Salford'], ['Ben','Hartley','Eccles'], ['Chidi','Nwosu','Pendleton'],
    ['Dara','Whitfield','Swinton'], ['Efe','Adeyemi','Salford'], ['Femi','Lawson','Worsley'],
    ['Grace','Mensah','Eccles'], ['Hannah','Brook','Salford'], ['Ife','Balogun','Ordsall'],
    ['Joel','Pritchard','Swinton'], ['Kemi','Ajayi','Salford'], ['Liam','Forde','Walkden'],
    ['Maya','Osei','Pendleton'], ['Nadia','Clarke','Eccles'], ['Ola','Bankole','Salford'],
    ['Priya','Shah','Ordsall'], ['Quinn','Harper','Worsley'], ['Ruth','Asante','Salford'],
    ['Sam','Ellison','Swinton'], ['Tobi','Akande','Eccles'], ['Uche','Eze','Salford'],
    ['Vera','Lindqvist','Walkden'], ['Wale','Ogun','Pendleton'], ['Xena','Moreau','Salford'],
    ['Yemi','Coker','Ordsall'], ['Zara','Patel','Eccles'], ['Ade','Martins','Salford'],
    ['Bisi','Johnson','Swinton'], ['Caleb','Reid','Worsley'], ['Dami','Ilori','Salford']];
  -- Six teams and two rota roles each. Matches the units already in the live database; on an
  -- empty database (the local check) the teams are created first.
  v_units text[][] := array[
    ['Ushers','Ministry','Usher','Head usher'],
    ['Hospitality','Ministry','Host','Kitchen'],
    ['Elevation Priests of Praise (EPOP)','Worship','Vocalist','Instrumentalist'],
    ['Missions','Missions','Outreach team','Prayer partner'],
    ['412 Nation','Membership','Welcome team','Follow-up caller'],
    ['Maturity','Maturity','Class helper','Small group host']];
  v_unit_ids uuid[] := '{}';
  v_people uuid[] := '{}';
  v_sundays date[] := '{}';
  v_coming date[];   -- the four sample Sundays ahead (5 Dec 2026: only Sundays with no grid yet)
  v_past date[];     -- the eight sample Sundays past, newest first (likewise)
begin
  if v_church is null then
    raise exception 'Run supabase/seed.sql first: the church is missing';
  end if;
  -- Migration 59: once the go-live reset has run, the church is live for good and sample
  -- data is never loaded again (whoever asks: the button, the workflow or the owner).
  -- Locked first, so a load cannot race a reset (review 67 X03).
  perform app.data_controls_lock(v_church);
  -- SECURITY REVIEW 21 (K03): once the G-Squad Coordinator (migration 41) has switched on sending to members
  -- (at go-live), this is a live church: invented people must never be mixed in again.
  if exists (select 1 from public.church_settings where church_id = v_church and newsletter_live) then
    raise exception 'Sending to members is switched on, so this church is live: sample data is not loaded';
  end if;
  -- SECURITY REVIEW 29 (R05): go-live is now the checklist, not the newsletter switch, so real
  -- members may be imported before sending is switched on. More than 10 people who are neither
  -- sample people nor leaders means a real import has begun: refuse rather than mix them.
  if (select count(*) from public.people p
       where p.church_id = v_church
         and (p.email is null or p.email not like '%@g-squad.example')
         and not exists (select 1 from public.app_users u where u.person_id = p.id)) > 10 then
    raise exception 'Real members are in this church, so it is live: sample data is not loaded';
  end if;
  -- SECURITY REVIEW 67 (X08): this church's sample people only.
  if exists (select 1 from public.people where church_id = v_church and email like '%@g-squad.example') then
    raise notice 'Sample data is already loaded; nothing changed';
    return;
  end if;
  -- Projects need an owner: the Operations Lead, else the G-Squad Coordinator, else any leader.
  select a.id into v_owner from public.app_users a
  left join public.role_assignments r on r.user_id = a.id and r.is_active
  where a.church_id = v_church and a.is_active
  order by (r.role = 'operations_lead') desc nulls last, (r.role = 'gsquad_coordinator') desc nulls last, a.created_at
  limit 1;
  if v_owner is null then
    raise exception 'Invite at least one leader before loading sample data';
  end if;

  -- 1. Teams and their rota roles ------------------------------------------------------
  for i in 1 .. array_length(v_units, 1) loop
    select id into v_unit from public.units where church_id = v_church and name = v_units[i][1];
    if v_unit is null then
      select id into v_purpose from public.purposes where church_id = v_church and name = v_units[i][2];
      if v_purpose is null then
        insert into public.purposes (church_id, name) values (v_church, v_units[i][2]) returning id into v_purpose;
      end if;
      insert into public.units (church_id, purpose_id, name, target_headcount)
      values (v_church, v_purpose, v_units[i][1], 8) returning id into v_unit;
    end if;
    v_unit_ids := v_unit_ids || v_unit;
    insert into public.church_roles (church_id, unit_id, name, description, is_rota_role)
    select v_church, v_unit, r, 'Sample data', true
    from unnest(array[v_units[i][3], v_units[i][4]]) r
    where not exists (select 1 from public.church_roles c where c.unit_id = v_unit and c.name = r);
  end loop;

  -- 2. People (fictional; undeliverable .example addresses) ---------------------------
  for i in 1 .. array_length(v_names, 1) loop
    insert into public.people (church_id, first_name, surname, email, area, date_joined,
                               birth_day, birth_month, celebration_opt_in, newsletter_subscribed,
                               available_hours_month)
    values (v_church, v_names[i][1], v_names[i][2],
            lower(v_names[i][1] || '.' || v_names[i][2]) || '@g-squad.example', v_names[i][3],
            -- Most joined over a year ago; the last three are new (shows the 90-day flag).
            case when i > 27 then current_date - 30 else current_date - (200 + i * 20) end,
            1 + (i * 7) % 28, 1 + (i % 12), i % 3 <> 0, true,
            case when i % 5 = 0 then 6 else 12 end)
    returning id into v_person;
    v_people := v_people || v_person;
  end loop;

  -- 3. Team memberships: five per team, the first of each five is its Team Leader.
  --    Six people also join a second team, so "serving in several teams" shows.
  for i in 1 .. 30 loop
    v_unit := v_unit_ids[1 + ((i - 1) / 5)];
    select id into v_role from public.church_roles where unit_id = v_unit and description = 'Sample data'
      order by name limit 1 offset ((i - 1) % 2);
    insert into public.unit_memberships (church_id, person_id, unit_id, church_role_id, is_team_leader, joined_on)
    values (v_church, v_people[i], v_unit, v_role, (i - 1) % 5 = 0,
            case when i > 27 then current_date - 20 else current_date - 180 end);
  end loop;
  for i in 2 .. 30 by 5 loop
    v_unit := v_unit_ids[1 + (i / 5 + 1) % 6];
    select id into v_role from public.church_roles where unit_id = v_unit and description = 'Sample data'
      order by name limit 1;
    insert into public.unit_memberships (church_id, person_id, unit_id, church_role_id, joined_on)
    values (v_church, v_people[i], v_unit, v_role, current_date - 120)
    on conflict do nothing;
  end loop;

  -- 4. Sunday services: the next four free Sundays (no grid yet), each with a short draft grid.
  v_sunday := current_date + (7 - extract(isodow from current_date)::int);
  if v_sunday = current_date then v_sunday := v_sunday + 7; end if;
  -- 5 Dec 2026: a Sunday can have only one grid, and testers had already started Sundays of
  -- their own on the test site (6 Dec, 25 Oct), which stopped the whole load. Sample Sundays
  -- are now the nearest ones with no grid yet, ahead and behind; testers' Sundays are left alone.
  select array_agg(d order by d) into v_coming
  from (select v_sunday + 7 * k as d from generate_series(0, 51) k
        where not exists (select 1 from public.service_grids g
                          where g.church_id = v_church and g.is_sunday and g.service_date = v_sunday + 7 * k)
        order by k limit 4) x;
  select array_agg(d order by d desc) into v_past
  from (select v_sunday - 7 * k as d from generate_series(1, 52) k
        where not exists (select 1 from public.service_grids g
                          where g.church_id = v_church and g.is_sunday and g.service_date = v_sunday - 7 * k)
        order by k limit 8) x;
  -- SECURITY REVIEW 66 (V01): a clear stop if testers have taken nearly every Sunday.
  if coalesce(array_length(v_coming, 1), 0) < 4 or coalesce(array_length(v_past, 1), 0) < 8 then
    raise exception 'Too few Sundays without a grid of their own (4 ahead and 8 behind are needed): sample data is not loaded';
  end if;
  for i in 0 .. 3 loop
    insert into public.projects (church_id, owner_user_id, name, description, level, is_sunday_service, status, starts_at, ends_at)
    values (v_church, v_owner, 'Sunday service ' || to_char(v_coming[i + 1], 'FMDD Mon YYYY'), 'Sample data',
            'church', true, 'approved',
            (v_coming[i + 1] + time '10:00') at time zone 'Europe/London',
            (v_coming[i + 1] + time '12:40') at time zone 'Europe/London')
    returning id into v_project;
    insert into public.service_grids (church_id, project_id, service_date, theme)
    values (v_church, v_project, v_coming[i + 1], case i when 0 then 'BUILD: Ministers, not just volunteers' end)
    returning id into v_grid;
    insert into public.service_segments (church_id, grid_id, position, title, starts_at, duration_minutes, led_by_unit_id, led_by_text)
    values (v_church, v_grid, 1, 'Praise and worship', '10:00', 30, v_unit_ids[3], null),
           (v_church, v_grid, 2, 'Welcome and notices', '10:30', 10, v_unit_ids[5], null),
           (v_church, v_grid, 3, 'The Word', '10:40', 60, null, 'Resident Pastor'),
           (v_church, v_grid, 4, 'Response and prayer', '11:40', 20, v_unit_ids[4], null);
    v_sundays := v_sundays || v_coming[i + 1];

    -- Serving on this Sunday: an uneven spread on purpose, so Fair share has a story to tell.
    -- People 1, 6, 11 (Team Leaders) serve three of the four Sundays (the busiest fifth);
    -- most others serve once; a few are not asked at all.
    insert into public.assignments (church_id, project_id, person_id, unit_id, church_role_id, serve_date)
    select v_church, v_project, m.person_id, m.unit_id, m.church_role_id, v_coming[i + 1]
    from public.unit_memberships m
    join unnest(v_people) with ordinality p(id, n) on p.id = m.person_id
    where m.status = 'active' and m.unit_id = v_unit_ids[1 + ((p.n::int - 1) / 5)]
      and ((p.n in (1, 6, 11) and i < 3)
           or (p.n not in (1, 6, 11) and p.n % 4 = i and p.n % 7 <> 0)
           -- People 2, 3, 16 and 17 serve a second Sunday as well.
           or (p.n in (2, 3, 16, 17) and (p.n + 1) % 4 = i));
  end loop;

  -- 5. A church event and a team activity, each asking teams for people (Volunteers needed).
  insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at)
  values (v_church, v_owner, 'Community fun day', 'Sample data: an outreach day in the park', 'church', 'approved',
          ((v_sunday + 13) + time '11:00') at time zone 'Europe/London',
          ((v_sunday + 13) + time '15:00') at time zone 'Europe/London')
  returning id into v_project;
  insert into public.team_demand (church_id, project_id, unit_id, church_role_id, on_date, slots_needed, hours)
  select v_church, v_project, u, null, v_sunday + 13, 3, 4 from unnest(array[v_unit_ids[2], v_unit_ids[4]]) u;
  -- One Hospitality member is named already; the rest are left for the Team Lead to fill.
  -- (People 1, 6 and 11 are at the 9-hour limit, so the rota shows them as full.)
  insert into public.assignments (church_id, project_id, person_id, unit_id, serve_date)
  values (v_church, v_project, v_people[7], v_unit_ids[2], v_sunday + 13);
  -- Every event has a run of show (migration 32): a draft one for the fun day, to finalise
  -- and approve when testing.
  insert into public.service_grids (church_id, project_id, service_date, theme)
  values (v_church, v_project, v_sunday + 13, 'Love your neighbour') returning id into v_grid;
  insert into public.service_segments (church_id, grid_id, position, title, starts_at, duration_minutes, led_by_unit_id, led_by_text)
  values (v_church, v_grid, 1, 'Set up the gazebos and stalls', '10:00', 60, v_unit_ids[2], null),
         (v_church, v_grid, 2, 'Welcome and opening prayer', '11:00', 15, null, 'Resident Pastor'),
         (v_church, v_grid, 3, 'Games, food and face painting', '11:15', 180, v_unit_ids[4], null),
         (v_church, v_grid, 4, 'Pack down', '14:15', 45, v_unit_ids[2], null);

  insert into public.projects (church_id, owner_user_id, name, description, level, unit_id, status, starts_at, ends_at)
  values (v_church, v_owner, 'Ushers training evening', 'Sample data: a team event waiting for its Purpose Head (start its run of show first)',
          'unit', v_unit_ids[1], 'submitted',
          ((v_sunday + 3) + time '19:00') at time zone 'Europe/London',
          ((v_sunday + 3) + time '21:00') at time zone 'Europe/London');

  insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at)
  values (v_church, v_owner, 'Christmas carol service', 'Sample data: a church event waiting for a decision',
          'church', 'submitted',
          (make_date(extract(year from current_date)::int, 12, 20) + time '18:00') at time zone 'Europe/London',
          (make_date(extract(year from current_date)::int, 12, 20) + time '20:00') at time zone 'Europe/London');

  -- 6. Holidays: two people away on the second Sunday (the rota shows them as away).
  insert into public.holidays (church_id, person_id, starts_on, ends_on)
  values (v_church, v_people[8], v_sundays[2] - 3, v_sundays[2] + 3),
         (v_church, v_people[19], v_sundays[2] - 1, v_sundays[2] + 6);

  -- 7. One-to-ones this quarter for half the members (recorded by the owning leader).
  for i in 1 .. 30 by 2 loop
    insert into public.one_to_ones (church_id, lead_user_id, person_id, unit_id, quarter_start, held_on, feeling, support_needed,
                                    development_goal, value_lived_id)
    values (v_church, v_owner, v_people[i], v_unit_ids[1 + ((i - 1) / 5)], date_trunc('quarter', current_date)::date,
            greatest(date_trunc('quarter', current_date)::date, current_date - (i % 20)),
            (array['thriving','doing_well','doing_well','finding_it_hard','overstretched']::public.serving_feeling[])[1 + i % 5],
            (array['none','training','none','fewer_slots','pastoral_check_in']::public.support_need[])[1 + i % 5],
            'Grow in leading others',
            (select id from public.core_values where church_id = v_church and is_active order by sort_order limit 1 offset (i % 6)));
  end loop;

  -- 8. Values in action: three recognitions (one agreed for the newsletter).
  insert into public.recognitions (church_id, recognised_by, person_id, unit_id, value_id, description, recognised_on,
                                   offered_to_newsletter, person_agreed)
  values
    (v_church, v_owner, v_people[2], v_unit_ids[1], (select id from public.core_values where church_id = v_church and name = 'Service' limit 1),
     'Stayed after the service to reset the hall without being asked.', current_date - 5, true, true),
    (v_church, v_owner, v_people[7], v_unit_ids[2], (select id from public.core_values where church_id = v_church and name = 'Love' limit 1),
     'Made sure every new guest had someone to sit with.', current_date - 9, false, false),
    (v_church, v_owner, v_people[13], v_unit_ids[3], (select id from public.core_values where church_id = v_church and name = 'Excellence' limit 1),
     'Prepared the new song arrangement a week early.', current_date - 12, false, false);

  -- ===================================================================================
  -- Sections 9 to 20 (13 Nov 2026, Paul: "a test version to test all the functions").
  -- Sections 1 to 8 left whole screens empty (faith fields, TECi, communities, pastoral
  -- notes, event plans, inputs, safeguarding, serving approvals, the newsletter, history).
  -- Everything below hangs off a sample person or a sample project, or carries "(sample)" in
  -- its name, so sample-data-remove.sql can find it.
  -- ===================================================================================

  -- 9. Member details: phones, a second email, marriage and anniversary, TECi stage.
  --    Phones are in 07700 900xxx, the range Ofcom keeps for drama: no real phone can ring.
  for i in 1 .. 30 loop
    update public.people set
      phones = case when i % 3 = 1 then array['07700 900' || lpad((100 + i)::text, 3, '0')] else phones end,
      other_emails = case when i in (4, 9) then array[lower(v_names[i][1] || '.' || v_names[i][2]) || '.work@g-squad.example'] else other_emails end,
      marital_status = case when i % 4 = 0 then 'married' when i % 4 = 1 then 'single' end::public.marital_status,
      anniversary_day = case when i % 4 = 0 then 1 + (i * 3) % 28 end,
      anniversary_month = case when i % 4 = 0 then 1 + ((i + extract(month from current_date)::int) % 12) end,
      -- One name with Yoruba tone marks, to check the service grid PDF prints it properly.
      other_names = case i when 9 then 'Ọláolúwa' when 4 then 'Rose' end,
      -- Stages 1 to 5 across the members. Two in three are verified by the TECi Coordinator;
      -- the rest, and the three new members (stage 1), wait on the TECi page to be verified.
      teci_stage_id = (select t.id from public.teci_stages t where t.church_id = v_church
                       and t.stage_no = case when i > 27 then 1 else 1 + (i % 5) end),
      teci_verified_at = case when i <= 27 and i % 3 <> 0 then now() - interval '30 days' end
    where id = v_people[i];
  end loop;

  -- 10. Faith fields for 24 of the 30 (the rest are blank, as a new entry would be). Written
  --     here by the database owner because public.set_person_faith needs a signed-in leader;
  --     in the app these are still read and written only through the logged functions.
  --     Two water baptisms fall in the last month, so the monthly report and the newsletter
  --     have a baptism count to show.
  insert into public.person_faith (church_id, person_id, salvation_date, water_baptism, water_baptism_date,
                                   holy_spirit_baptism, holy_spirit_baptism_date, speaks_in_tongues)
  select v_church, p.id, current_date - (400 + p.n::int * 45), p.n % 2 = 0,
         case when p.n in (2, 4) then current_date - 10 when p.n % 2 = 0 then current_date - (300 + p.n::int * 20) end,
         p.n % 3 = 0, case when p.n % 3 = 0 then current_date - (200 + p.n::int * 15) end, p.n % 6 = 0
  from unnest(v_people) with ordinality p(id, n)
  where p.n <= 24
  on conflict (person_id) do update set
    salvation_date = excluded.salvation_date, water_baptism = excluded.water_baptism,
    water_baptism_date = excluded.water_baptism_date, holy_spirit_baptism = excluded.holy_spirit_baptism,
    holy_spirit_baptism_date = excluded.holy_spirit_baptism_date, speaks_in_tongues = excluded.speaks_in_tongues;

  -- 11. Team roles and leadership stages: a Deputy Team Lead in three teams, a Welfare and
  --     Pastoral Coordinator in two (the church's default roles, migration 22), and a
  --     leadership stage for eight people.
  update public.unit_memberships m set church_role_id = r.id
    from public.church_roles r, unnest(v_people) with ordinality p(id, n)
   where r.church_id = v_church and m.person_id = p.id and m.unit_id = v_unit_ids[1 + ((p.n::int - 1) / 5)]
     and ((p.n in (3, 8, 13) and r.default_key = 'deputy_team_lead')
          or (p.n in (4, 18) and r.default_key = 'welfare_pastoral'));
  update public.unit_memberships m set leadership_stage_id = s.id
    from public.leadership_stages s, unnest(v_people) with ordinality p(id, n)
   where s.church_id = v_church and m.person_id = p.id and m.unit_id = v_unit_ids[1 + ((p.n::int - 1) / 5)]
     and p.n % 4 = 3 and s.sort_order = 1 + (p.n::int / 4) % 4;

  -- 12. Greatness Communities (named "(sample)" so removal finds them), their support roles
  --     and a few members in each. One support role is left unfilled.
  for i in 1 .. 3 loop
    insert into public.greatness_communities (church_id, type_id, name)
    select v_church, t.id, (array['Founders Table (sample)', 'Creatives Collective (sample)', 'Eccles Neighbours (sample)'])[i]
    from public.community_types t
    where t.church_id = v_church
      and t.name = (array['Business and Career', 'Art and Media', 'Geography or Location Based'])[i]
    returning id into v_community;
    if v_community is not null then
      insert into public.community_support_roles (church_id, community_id, role_name, person_id)
      values (v_church, v_community, 'Community Lead', v_people[i * 4]),
             (v_church, v_community, 'Host', v_people[i * 4 + 1]),
             (v_church, v_community, 'Prayer Lead', null);
      update public.people set greatness_community_id = v_community
       where id = any (v_people[i * 4 : i * 4 + 4]);
    end if;
    v_community := null;
  end loop;

  -- 13. Someone who has left and someone taking a break (neither has serving booked: 14 and 28
  --     are never on the Sunday rota above), so the status filters and "left" rules show.
  update public.unit_memberships set status = 'ended', ended_on = current_date - 14 where person_id = v_people[14];
  update public.people set status = 'left', date_left = current_date - 14 where id = v_people[14];
  update public.people set status = 'paused' where id = v_people[28];

  -- 14. Pastoral care: two notes (one with a follow-up date) and three check-in flags (one
  --     raised by a leader, one for a new member, one already closed).
  insert into public.pastoral_notes (church_id, person_id, author_id, note, follow_up_on)
  values (v_church, v_people[5], v_owner, 'Sample data: asked for prayer about a house move. Offered a lighter rota for a month.', current_date + 14),
         (v_church, v_people[15], v_owner, 'Sample data: back after a long break and glad to be serving again.', null);
  insert into public.checkin_flags (church_id, person_id, source, status, raised_by, raised_at, closed_by, closed_at)
  values (v_church, v_people[5], 'manual', 'open', v_owner, now() - interval '3 days', null, null),
         (v_church, v_people[29], 'new_90_days', 'open', null, now() - interval '1 day', null, null),
         (v_church, v_people[10], 'manual', 'closed', v_owner, now() - interval '40 days', v_owner, now() - interval '30 days');

  -- 15. Eight past Sundays, so "active / inactive", Fair share, the monthly report and the
  --     dashboards have history. Each was served, then closed (a booking cannot be added to a
  --     closed project, so the Sunday is marked done after its serving is recorded).
  --     The spread keeps everyone inside the 9-hour limit together with section 4: most
  --     people served one Sunday in four; the three busy Team Leads served only the two
  --     oldest odd weeks; people 7, 14, 21 and 28 were never asked (they show as inactive).
  --     Checked for any start date: no one passes their monthly hours in any calendar month.
  for i in 1 .. 8 loop
    insert into public.projects (church_id, owner_user_id, name, description, level, is_sunday_service, status, starts_at, ends_at)
    values (v_church, v_owner, 'Sunday service ' || to_char(v_past[i], 'FMDD Mon YYYY'), 'Sample data',
            'church', true, 'approved',
            (v_past[i] + time '10:00') at time zone 'Europe/London',
            (v_past[i] + time '12:40') at time zone 'Europe/London')
    returning id into v_project;
    insert into public.service_grids (church_id, project_id, service_date, theme)
    values (v_church, v_project, v_past[i], 'BUILD (sample week ' || i || ')')
    returning id into v_grid;
    insert into public.service_segments (church_id, grid_id, position, title, starts_at, duration_minutes, led_by_unit_id, led_by_text)
    values (v_church, v_grid, 1, 'Praise and worship', '10:00', 30, v_unit_ids[3], null),
           (v_church, v_grid, 2, 'Welcome and notices', '10:30', 10, v_unit_ids[5], null),
           (v_church, v_grid, 3, 'The Word', '10:40', 60, null, 'Resident Pastor'),
           (v_church, v_grid, 4, 'Response and prayer', '11:40', 20, v_unit_ids[4], null);
    -- SECURITY REVIEW 24 (A03): approved after its parts are in. Adding a part to an approved
    -- grid withdraws the approval (the database's own rule), which left these past Sundays
    -- waiting for the Resident Pastor.
    update public.service_grids set status = 'approved',
           finalised_at = ((v_past[i] - 3) + time '18:00') at time zone 'Europe/London',
           approved_at = ((v_past[i] - 2) + time '18:00') at time zone 'Europe/London'
     where id = v_grid;
    insert into public.assignments (church_id, project_id, person_id, unit_id, church_role_id, serve_date, status)
    select v_church, v_project, m.person_id, m.unit_id,
           (select c.id from public.church_roles c where c.unit_id = m.unit_id and c.description = 'Sample data'
             order by c.name limit 1 offset ((p.n::int - 1) % 2)),
           v_past[i],
           -- One no-show, so that status has an example.
           case when p.n = 9 and i = 5 then 'no_show' else 'served' end::public.assignment_status
    from public.unit_memberships m
    join unnest(v_people) with ordinality p(id, n) on p.id = m.person_id
    where m.status = 'active' and m.unit_id = v_unit_ids[1 + ((p.n::int - 1) / 5)]
      and ((p.n in (1, 6, 11) and i in (5, 7))
           -- Person 18 is left out: their hours are kept for the three events of section 17e.
           or (p.n not in (1, 6, 11, 18) and p.n % 7 <> 0 and p.n % 4 = i % 4));
    update public.projects set status = 'done' where id = v_project;
  end loop;

  -- 16. The Sundays ahead: the first keeps its draft grid (to finalise), now with sub-points,
  --     a named person leading and the reusable blocks; the second is finalised and waits for
  --     the Resident Pastor's approval.
  update public.service_segments s set sub_points = array['Call to worship', 'Two songs of praise', 'One song of worship']
    from public.service_grids g where g.id = s.grid_id and g.service_date = v_sundays[1] and g.is_sunday and s.position = 1
     and g.project_id in (select id from public.projects where description like 'Sample data%');
  update public.service_segments s set led_by_person_id = v_people[9], led_by_unit_id = null
    from public.service_grids g where g.id = s.grid_id and g.service_date = v_sundays[1] and g.is_sunday and s.position = 2
     and g.project_id in (select id from public.projects where description like 'Sample data%');
  insert into public.service_grid_blocks (church_id, grid_id, block_id, position)
  select v_church, g.id, b.id, row_number() over (order by b.name)
  from public.service_grids g, public.reusable_blocks b
  where g.service_date = v_sundays[1] and g.is_sunday and b.church_id = v_church
    and g.project_id in (select id from public.projects where description like 'Sample data%')
  on conflict do nothing;
  update public.service_grids g set status = 'finalised', finalised_at = now()
   where g.service_date = v_sundays[2] and g.is_sunday
     and g.project_id in (select id from public.projects where description like 'Sample data%');

  -- 17. Events at every stage, with the High-level Event Planning form, action points, inputs
  --     (requested, overdue, received), safeguarding notes and volunteers needed.
  --  a. Community fun day (approved in section 5): a full plan with the budget approved.
  select id into v_project from public.projects where church_id = v_church and name = 'Community fun day' and description like 'Sample data%';
  insert into public.event_plans (church_id, project_id, size, complexity, purpose_why, spiritual_outcome, alignment, target_audience,
                                  has_planning_committee, committee_members, calendar_check, venue_kind, venue_name,
                                  budget_estimate_gbp, budget_status, budget_decided_by, budget_decided_at, funding,
                                  required_resources, resource_gaps, setup_minutes, packdown_minutes, main_attraction, engagement,
                                  side_activities, media_plan, logistics_plan, childcare_needed, risk_assessment_needed,
                                  comms_plan_done, comms_strategy, assets_status, signup_method, followup_plan, guest_journey,
                                  hospitality, decor, on_day_lead_person_id, qc_checklist)
  values (v_church, v_project, 'medium', 'moderate', 'Meet our neighbours and serve families near the church.',
          'Guests hear the gospel simply and are invited to Sunday.', 'BUILD: ministers, not just volunteers.', 'Families within a mile of the venue',
          true, 'Missions and Hospitality Team Leads (sample)', 'confirmed', 'external', 'Peel Park (sample)',
          450, 'approved', v_owner, now() - interval '5 days', 'ministry_budget',
          'Gazebos, tables, PA, games kit, food for 150', 'Second gazebo still to borrow', 60, 45, 'Family games and a free barbecue',
          'Welcome desk and prayer corner', 'Face painting, bouncy castle', 'Two photographers; short film for the Brief',
          'Van from 9am; set up by 10.30', true, true, true, 'Flyers door to door, social posts two weeks ahead', 'in_progress',
          'No sign-up: open invitation', 'Follow-up callers ring every guest who leaves a number within 3 days',
          'Welcome desk, games, food, prayer corner, invitation card', 'Barbecue and soft drinks; halal and vegetarian options',
          'TEC banners and bunting', v_people[16], 'Risk assessment signed; first aid kit; lost child point briefed');
  insert into public.event_plan_actions (church_id, project_id, section_no, description, owner_user_id, due_on, status)
  values (v_church, v_project, 6, 'Borrow a second gazebo', v_owner, v_sunday + 6, 'open'),
         (v_church, v_project, 9, 'Print 500 flyers', v_owner, v_sunday - 2, 'done'),
         (v_church, v_project, 8, 'Brief the lost child point team', v_owner, v_sunday + 12, 'open');
  insert into public.project_inputs (church_id, project_id, title, requested_from_user_id, unit_id, due_on, is_required, status, body, received_at, requested_by)
  values (v_church, v_project, 'Risk assessment', v_owner, null, current_date - 6, true, 'requested', null, null, v_owner),
         (v_church, v_project, 'First aid cover confirmed', v_owner, null, current_date - 2, true, 'requested', null, null, v_owner),
         (v_church, v_project, 'Food order for 150', v_owner, v_unit_ids[2], v_sunday + 8, false, 'requested', null, null, v_owner);
  -- SECURITY REVIEW 24 (A04): every input starts as requested (the database's own rule), so the
  -- received one is marked received afterwards, as the person asked would do.
  update public.project_inputs set status = 'received', body = 'Sample data: risk assessment completed and filed.',
         received_at = now() - interval '7 days'
   where project_id = v_project and title = 'Risk assessment';
  insert into public.event_safeguarding (church_id, project_id, notes, updated_by)
  values (v_church, v_project, 'Sample data: children stay with their own adults; two DBS-checked leaders at the lost child point.', v_owner);
  -- Missions' three places: one filled (person 18), two open (a shortfall on My Unit).
  insert into public.assignments (church_id, project_id, person_id, unit_id, serve_date)
  values (v_church, v_project, v_people[18], v_unit_ids[4], v_sunday + 13);

  --  b. Christmas carol service (waiting for a decision): a large event with the budget still
  --     to decide (R16) and more people asked for than two teams have (shortfall, R6).
  select id, (starts_at at time zone 'Europe/London')::date into v_project, v_day
  from public.projects where church_id = v_church and name = 'Christmas carol service' and description like 'Sample data%';
  insert into public.event_plans (church_id, project_id, size, complexity, purpose_why, target_audience, has_planning_committee,
                                  calendar_check, venue_kind, venue_name, budget_estimate_gbp, budget_status, funding,
                                  childcare_needed, risk_assessment_needed)
  values (v_church, v_project, 'large', 'high', 'Invite the city to hear the Christmas story.', 'Members, friends and families',
          true, 'not_checked', 'internal', 'Main hall', 1200, 'pending', 'ministry_budget', true, true);
  insert into public.team_demand (church_id, project_id, unit_id, church_role_id, on_date, slots_needed, hours)
  values (v_church, v_project, v_unit_ids[3], null, v_day, 12, 3),
         (v_church, v_project, v_unit_ids[1], null, v_day, 8, 3);
  insert into public.event_safeguarding (church_id, project_id, notes, updated_by)
  values (v_church, v_project, 'Sample data: creche in the side room, sign-in and sign-out sheet.', v_owner);

  --  c. Ushers training evening (waiting for its Purpose Head): a small team event.
  select id into v_project from public.projects where church_id = v_church and name = 'Ushers training evening' and description like 'Sample data%';
  insert into public.event_plans (church_id, project_id, size, complexity, purpose_why, calendar_check, venue_kind, budget_status, funding)
  values (v_church, v_project, 'small', 'low', 'Refresh the welcome and seating routine before Christmas.', 'confirmed', 'internal', 'not_needed', 'free');

  --  d. A draft, to take through submit and approval from the start.
  insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at)
  values (v_church, v_owner, 'Youth worship night', 'Sample data: a draft to complete and submit', 'church', 'draft',
          ((v_sunday + 40) + time '18:30') at time zone 'Europe/London',
          ((v_sunday + 40) + time '21:00') at time zone 'Europe/London');

  --  e. Winter coat drive (approved, two weeks) and a Missions prayer walk on the morning of
  --     the fun day. Person 18 is on the fun day and the coat drive already, so the prayer
  --     walk booking waits for the G-Squad Coordinator (more than 2 events at the same time).
  --     Hours are short (1 hour each) so approving it keeps person 18 inside the 9 hours.
  insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at, approved_at)
  values (v_church, v_owner, 'Winter coat drive', 'Sample data: collecting and sorting coats for local families', 'church', 'approved',
          ((v_sunday + 8) + time '09:00') at time zone 'Europe/London',
          ((v_sunday + 20) + time '17:00') at time zone 'Europe/London', now() - interval '4 days')
  returning id into v_project;
  insert into public.team_demand (church_id, project_id, unit_id, church_role_id, on_date, slots_needed, hours)
  values (v_church, v_project, v_unit_ids[4], null, v_sunday + 10, 3, 1);
  insert into public.assignments (church_id, project_id, person_id, unit_id, serve_date)
  values (v_church, v_project, v_people[18], v_unit_ids[4], v_sunday + 10);
  insert into public.service_grids (church_id, project_id, service_date, theme)
  values (v_church, v_project, v_sunday + 8, 'Warm this winter') returning id into v_grid;
  insert into public.service_segments (church_id, grid_id, position, title, starts_at, duration_minutes, led_by_unit_id, led_by_text)
  values (v_church, v_grid, 1, 'Collection point opens', '09:00', 180, v_unit_ids[4], null),
         (v_church, v_grid, 2, 'Sorting and bagging', '12:00', 120, v_unit_ids[4], null);

  insert into public.projects (church_id, owner_user_id, name, description, level, unit_id, status, starts_at, ends_at, approved_at)
  values (v_church, v_owner, 'Missions prayer walk', 'Sample data: a team event before the fun day', 'unit', v_unit_ids[4], 'approved',
          ((v_sunday + 13) + time '09:00') at time zone 'Europe/London',
          ((v_sunday + 13) + time '11:30') at time zone 'Europe/London', now() - interval '2 days')
  returning id into v_project;
  insert into public.team_demand (church_id, project_id, unit_id, church_role_id, on_date, slots_needed, hours)
  values (v_church, v_project, v_unit_ids[4], null, v_sunday + 13, 4, 1);
  insert into public.assignments (church_id, project_id, person_id, unit_id, serve_date, status)
  values (v_church, v_project, v_people[18], v_unit_ids[4], v_sunday + 13, 'pending_approval')
  returning id into v_row;
  -- SECURITY REVIEW 24 (A05): the request row the booking guard writes for a signed-in Team
  -- Lead, so the Coordinator's list shows when it was asked and how many events overlap.
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, v_owner, 'serving_approval_requested', 'assignments', v_row,
          jsonb_build_object('kind', 'project', 'person_id', v_people[18], 'project_id', v_project,
                             'unit_id', v_unit_ids[4], 'overlapping', 2));

  --  f. A finished event with its review, a cancelled one, and one from the network (for
  --     information only).
  insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at, approved_at)
  values (v_church, v_owner, 'Prayer breakfast', 'Sample data: a finished event with its review', 'church', 'approved',
          ((v_sunday - 36) + time '08:00') at time zone 'Europe/London',
          ((v_sunday - 36) + time '10:00') at time zone 'Europe/London', now() - interval '60 days')
  returning id into v_project;
  insert into public.event_plans (church_id, project_id, size, complexity, purpose_why, calendar_check, venue_kind, budget_estimate_gbp,
                                  budget_status, budget_decided_by, budget_decided_at, funding, review_impact, review_accounts_done,
                                  review_operational, review_feedback, review_completed_at)
  values (v_church, v_project, 'small', 'low', 'Pray for the term ahead.', 'confirmed', 'internal', 80, 'approved', v_owner,
          now() - interval '50 days', 'ministry_budget', '42 people came; six first-time guests.', true,
          'Set-up took longer than planned; start 30 minutes earlier next time.', 'Guests asked for it to be termly.', now() - interval '30 days');
  insert into public.team_demand (church_id, project_id, unit_id, church_role_id, on_date, slots_needed, hours)
  values (v_church, v_project, v_unit_ids[2], null, v_sunday - 36, 2, 2);
  insert into public.assignments (church_id, project_id, person_id, unit_id, serve_date, status)
  values (v_church, v_project, v_people[8], v_unit_ids[2], v_sunday - 36, 'served'),
         (v_church, v_project, v_people[9], v_unit_ids[2], v_sunday - 36, 'served');
  update public.projects set status = 'done' where id = v_project;

  insert into public.projects (church_id, owner_user_id, name, description, level, unit_id, status, starts_at, ends_at, decision_note)
  values (v_church, v_owner, 'Autumn hike', 'Sample data: a cancelled team event', 'unit', v_unit_ids[5], 'cancelled',
          ((v_sunday - 15) + time '10:00') at time zone 'Europe/London',
          ((v_sunday - 15) + time '15:00') at time zone 'Europe/London', 'Cancelled: weather warning.');
  insert into public.projects (church_id, owner_user_id, name, description, level, status, origin, origin_note, starts_at, ends_at)
  values (v_church, v_owner, 'Network leaders'' day', 'Sample data: from the network, shown for information', 'church', 'draft',
          'network', 'Dates set by the network (sample).',
          ((v_sunday + 27) + time '09:30') at time zone 'Europe/London',
          ((v_sunday + 27) + time '16:00') at time zone 'Europe/London');

  --  g. A routine team activity (not an event, so no run of show): weekly rehearsal for four
  --     weeks, two hours each, with two people named for the first week.
  insert into public.projects (church_id, owner_user_id, name, description, level, unit_id, status, is_event, starts_at, ends_at, approved_at)
  values (v_church, v_owner, 'EPOP weekly rehearsal', 'Sample data: a routine team activity', 'unit', v_unit_ids[3], 'approved', false,
          ((v_sunday + 4) + time '19:00') at time zone 'Europe/London',
          ((v_sunday + 25) + time '21:00') at time zone 'Europe/London', now() - interval '6 days')
  returning id into v_project;
  insert into public.team_demand (church_id, project_id, unit_id, church_role_id, on_date, slots_needed, hours)
  select v_church, v_project, v_unit_ids[3], null, v_sunday + 4 + w * 7, 4, 2 from generate_series(0, 3) w;
  insert into public.assignments (church_id, project_id, person_id, unit_id, serve_date)
  values (v_church, v_project, v_people[12], v_unit_ids[3], v_sunday + 4),
         (v_church, v_project, v_people[13], v_unit_ids[3], v_sunday + 4);

  -- 18. A request to join a third team, waiting for the G-Squad Coordinator. Person 2 is in
  --     Ushers and Hospitality already (section 3).
  insert into public.unit_memberships (church_id, person_id, unit_id, status, joined_on)
  values (v_church, v_people[2], v_unit_ids[6], 'pending_approval', current_date)
  returning id into v_row;
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)   -- A05, as above
  values (v_church, v_owner, 'serving_approval_requested', 'unit_memberships', v_row,
          jsonb_build_object('kind', 'team', 'person_id', v_people[2], 'unit_id', v_unit_ids[6]));

  -- 19. One-to-ones in full: every focus area on this quarter's records, the restricted
  --     "walk with God" note on five of them, two leadership questions with answers, and last
  --     quarter's records for six people (history).
  update public.one_to_ones o set
    sense_of_family = 'Feels at home in the team; would like more time together outside Sundays.',
    competence = 'Confident in the role; ready to train a new member.',
    value_lived_note = 'Seen in how they covered for a teammate at short notice.',
    value_to_grow_id = (select c.id from public.core_values c where c.church_id = v_church and c.is_active
                         and c.id is distinct from o.value_lived_id order by c.sort_order desc limit 1),
    value_to_grow_note = 'Agreed one small step to practise before we next meet.',
    notes = 'Sample data'
  where o.person_id = any (v_people);
  insert into public.one_to_one_walk (church_id, one_to_one_id, notes, updated_by)
  select v_church, o.id, 'Sample data: reading through the Gospels; asked for a prayer partner.', v_owner
  from public.one_to_ones o join unnest(v_people) with ordinality p(id, n) on p.id = o.person_id
  where p.n in (1, 5, 9, 13, 17);
  for i in 1 .. 2 loop
    insert into public.one_to_one_prompts (church_id, question, starts_on, ends_on, created_by)
    values (v_church, (array['What would help you invite one person to church this quarter? (sample)',
                             'Which part of BUILD speaks to you most? (sample)'])[i],
            date_trunc('quarter', current_date)::date,
            (date_trunc('quarter', current_date) + interval '3 months - 1 day')::date, v_owner)
    returning id into v_prompt;
    insert into public.one_to_one_answers (church_id, one_to_one_id, prompt_id, answer)
    select v_church, o.id, v_prompt, (array['A simple invitation card to hand over.', 'Being a minister, not just a volunteer.'])[i]
    from public.one_to_ones o join unnest(v_people) with ordinality p(id, n) on p.id = o.person_id
    where p.n % 4 = 1;
  end loop;
  insert into public.one_to_ones (church_id, lead_user_id, person_id, unit_id, quarter_start, held_on, feeling, support_needed,
                                  development_goal, notes)
  select v_church, v_owner, p.id, v_unit_ids[1 + ((p.n::int - 1) / 5)],
         (date_trunc('quarter', current_date) - interval '3 months')::date,
         (date_trunc('quarter', current_date) - interval '20 days')::date,
         'doing_well', 'none', 'Shadow the Team Lead once a month', 'Sample data'
  from unnest(v_people) with ordinality p(id, n)
  where p.n in (1, 2, 6, 7, 11, 12);
  -- A fourth recognition, agreed for sharing at a G-Squad meeting.
  insert into public.recognitions (church_id, recognised_by, person_id, unit_id, value_id, description, recognised_on,
                                   offered_to_meeting, person_agreed)
  values (v_church, v_owner, v_people[17], v_unit_ids[4], (select id from public.core_values where church_id = v_church and name = 'Humility' limit 1),
          'Took the least visible job at the outreach and did it gladly.', current_date - 3, true, true);

  -- 20. Next month's issue of The Greatness Brief, as start_newsletter_issue would make it
  --     (that function needs a signed-in editor): the issue's own project, a draft with the
  --     editors' words, a win (agreed) and a notice, and a team update asked of each Team Lead
  --     who has signed in. Skipped if that month already has an issue. This month is left
  --     free, so "Start an issue" can be tried as well.
  v_month := (date_trunc('month', current_date) + interval '1 month')::date;
  if not exists (select 1 from public.newsletter_issues where church_id = v_church and issue_month = v_month) then
    insert into public.projects (church_id, owner_user_id, level, name, description, starts_at, ends_at)
    values (v_church, v_owner, 'church', 'The Greatness Brief: ' || trim(to_char(v_month, 'FMMonth YYYY')),
            'Sample data: the newsletter for ' || trim(to_char(v_month, 'FMMonth YYYY')) || '. Team updates for it are requested here.',
            (v_month::timestamp) at time zone 'Europe/London',
            ((v_month + interval '1 month')::timestamp at time zone 'Europe/London') - interval '1 second')
    returning id into v_project;
    insert into public.newsletter_issues (church_id, project_id, issue_month, send_on, headline, standfirst, pastor_word, pastor_name)
    values (v_church, v_project, v_month, v_month, 'Built to serve (sample issue)',
            'A made-up issue for testing: gatherings, new members, birthdays and wins.',
            'This season we are building people, not just filling rotas. Thank you for serving.', 'Resident Pastor (sample)')
    returning id into v_issue;
    insert into public.newsletter_items (church_id, issue_id, kind, position, title, body, names_a_person, agreement_ticked, created_by)
    values (v_church, v_issue, 'win', 1, 'A warm welcome', 'Ben stayed after the service to reset the hall without being asked.', true, true, v_owner),
           (v_church, v_issue, 'notice', 2, 'Rota requests', 'Holiday dates for January go to your Team Lead by the 20th.', false, false, v_owner);
    insert into public.project_inputs (church_id, project_id, title, requested_from_user_id, unit_id, due_on, is_required, requested_by)
    select v_church, v_project, 'Team update for The Greatness Brief, ' || trim(to_char(v_month, 'FMMonth YYYY')),
           ra.user_id, u.id, current_date + 7, false, v_owner
    from public.units u
    join public.role_assignments ra on ra.unit_id = u.id and ra.role = 'unit_lead' and ra.is_active and ra.church_id = v_church
    where u.church_id = v_church and u.is_active;
  end if;

  -- 21. The four focus areas (migration 33). Aims for the events at every stage (the draft
  --     "Youth worship night" is left without, to name them when testing), the finished
  --     prayer breakfast rated with its counts, each team's conversation this quarter and
  --     last, and a growth area and next step on this quarter's one-to-ones. Team notes end
  --     in "(sample)" so removal finds them; the rest hangs off sample projects and people.
  insert into public.project_focus (church_id, project_id, area, is_primary, intended_outcome, target_count)
  select v_church, p.id, f.area::public.focus_area, f.is_primary, f.outcome, f.target
  from public.projects p
  join (values
    ('Community fun day', 'soul_winning', true, 'Neighbours hear the gospel and are invited to Sunday', 60),
    ('Community fun day', 'assimilation', false, 'Every first-time guest contacted within 48 hours', null),
    ('Community fun day', 'pastoral_care', false, 'Prayer offered at the welcome tent', null),
    ('Christmas carol service', 'soul_winning', true, 'Guests respond to the Christmas message', 25),
    ('Christmas carol service', 'assimilation', false, 'Guests connected to a Greatness Community in January', 10),
    ('Ushers training evening', 'assimilation', true, 'Every usher can welcome a guest and introduce them to a host', null),
    ('Ushers training evening', 'pastoral_care', false, 'The team prays for one another', null),
    ('Winter coat drive', 'pastoral_care', true, 'Families in need are served with dignity', 80),
    ('Winter coat drive', 'soul_winning', false, 'Every family invited to the carol service', null),
    ('Missions prayer walk', 'discipleship', true, 'Members grow in praying for their streets', null),
    ('Prayer breakfast', 'discipleship', true, 'Members commit to a weekly prayer habit', 30),
    ('Prayer breakfast', 'assimilation', false, 'First-time guests leave knowing a host by name', null)
  ) as f(name, area, is_primary, outcome, target) on f.name = p.name
  where p.church_id = v_church and p.description like 'Sample data%';

  select id into v_project from public.projects where church_id = v_church and name = 'Prayer breakfast' and description like 'Sample data%';
  insert into public.project_focus_review (church_id, project_id, area, rating, story, reviewed_by, reviewed_at)
  values (v_church, v_project, 'discipleship', 3, '31 people signed up for the Wednesday prayer line.', v_owner, now() - interval '30 days'),
         (v_church, v_project, 'assimilation', 2, 'Four of six guests were contacted within 48 hours; two have come back.', v_owner, now() - interval '30 days');
  insert into public.project_outcomes (church_id, project_id, first_time_guests, decisions_for_christ, guests_contacted_48h,
                                       connected_to_community, next_step_signups, care_followups, updated_by)
  values (v_church, v_project, 6, 1, 4, 2, 31, 3, v_owner);

  insert into public.unit_focus_reflections (church_id, unit_id, quarter_start, area, went_well, next_step, updated_by)
  select v_church, u.id, q.quarter_start, a.area::public.focus_area,
         a.went_well || ' (sample)', a.next_step || ' (sample)', v_owner
  from unnest(v_unit_ids) with ordinality u(id, n)
  cross join (values (date_trunc('quarter', current_date)::date), ((date_trunc('quarter', current_date) - interval '3 months')::date)) q(quarter_start)
  join (values
    (1, 'discipleship', 'Three of us started the Greatness Track.', 'Pair each new member with someone further on.'),
    (2, 'assimilation', 'New members sat with the team at lunch after service.', 'Introduce newcomers to another team each month.'),
    (3, 'pastoral_care', 'We noticed when someone missed two Sundays and called them.', 'Celebrate birthdays at the team huddle.'),
    (4, 'soul_winning', 'Two of us invited a friend to the carol service.', 'Pray for one person each by name this quarter.')
  ) as a(k, area, went_well, next_step) on (u.n + a.k) % 2 = 0
  -- SECURITY REVIEW 25 (S06): a note a tester wrote for the same team, quarter and area (kept by
  -- removal) is left as it is; before, it made the whole load fail.
  on conflict (unit_id, quarter_start, area) do nothing;

  update public.one_to_ones o set
    growth_area = (array['discipleship','assimilation','pastoral_care','soul_winning']::public.focus_area[])[1 + (p.n::int % 4)],
    growth_step = (array['Join the Wednesday prayer line',
                         'Have lunch with someone from another team',
                         'Check in on a teammate who has been away',
                         'Invite one friend to the carol service'])[1 + (p.n::int % 4)],
    last_step = case when p.n in (1, 2, 6, 7, 11, 12)
                     then (array['done','in_progress','not_yet']::public.growth_progress[])[1 + (p.n::int % 3)] end
  from unnest(v_people) with ordinality p(id, n)
  where o.person_id = p.id and o.quarter_start = date_trunc('quarter', current_date)::date;

  -- 22. Settling in, courses and mentors (migration 34). People 29 and 30 joined a month ago:
  --     29 is well on the way (welcomed, values session, first serve with a buddy, 30-day
  --     conversation; buddy is their Team Lead, person 26); 30 has only been welcomed and has
  --     no buddy yet, so My Unit shows what is outstanding. (28 is new too, but taking a
  --     break.) Courses completed across the team, leadership training for the Team Leads, an
  --     apprentice beside the Ushers' Team Lead, and one "each one disciples one" pairing.
  --     All of it hangs off sample people, so removal takes it with them.
  insert into public.assimilation_steps (church_id, person_id, step, done_on, recorded_by)
  select v_church, v_people[x.n], x.step::public.assimilation_step, current_date - x.days_ago, v_owner
  from (values (29, 'welcomed', 28), (29, 'values_session', 21), (29, 'first_serve_with_buddy', 14),
               (29, 'day_30_conversation', 1), (30, 'welcomed', 27)) as x(n, step, days_ago)
  on conflict do nothing;
  insert into public.member_mentors (church_id, person_id, mentor_person_id, kind, started_on, set_by)
  values (v_church, v_people[29], v_people[26], 'buddy', current_date - 28, v_owner),
         (v_church, v_people[2], v_people[1], 'apprentice', current_date - 90, v_owner),
         (v_church, v_people[7], v_people[5], 'discipleship', current_date - 60, v_owner)
  on conflict do nothing;
  insert into public.course_completions (church_id, person_id, course_type_id, completed_on, recorded_by)
  select v_church, v_people[p.n], t.id, current_date - (400 - p.n * 7 - t.sort_order * 3), v_owner
  from generate_series(1, 27) as p(n)
  join public.course_types t on t.church_id = v_church and t.is_active
  where (t.name = 'New converts class' and p.n <= 22)
     or (t.name = 'Discipleship class' and p.n <= 16)
     or (t.name = 'Greatness Track Program' and p.n % 3 = 1)
     or (t.name = 'Leadership training' and p.n in (1, 6, 11, 16, 21, 26))
  on conflict do nothing;
  -- One completed this quarter, so the dashboard has a course to count.
  insert into public.course_completions (church_id, person_id, course_type_id, completed_on, recorded_by)
  select v_church, v_people[29], t.id, current_date - 3, v_owner
  from public.course_types t where t.church_id = v_church and t.name = 'Discipleship class'
  on conflict do nothing;

  -- 23. Leadership stage history, pathway stages (migration 35). The stages set above were
  --     written down today by the database; date those first entries to when the member
  --     joined the team. Then person 3 moves up a stage this week and person 11 last quarter,
  --     so the Maturity report has moves to count. Pathway: most of the sample G-Squad have
  --     reached Sending, some are still at Depth or Community, two moved on this quarter, and
  --     the newest member (29) is at Foundation; 30 has none recorded yet. All of it hangs
  --     off sample people, so removal takes it with them.
  update public.leadership_stage_changes c set changed_on = m.joined_on
    from public.unit_memberships m
   where c.membership_id = m.id and c.from_stage_id is null and m.person_id = any (v_people);
  update public.unit_memberships m set leadership_stage_id = s.id
    from public.leadership_stages s
   where s.church_id = v_church and m.person_id in (v_people[3], v_people[11])
     and s.sort_order = (select l.sort_order + 1 from public.leadership_stages l where l.id = m.leadership_stage_id);
  update public.leadership_stage_changes c set changed_on = current_date - 3
   where c.person_id = v_people[3] and c.from_stage_id is not null;
  update public.leadership_stage_changes c set changed_on = (date_trunc('quarter', current_date) - interval '20 days')::date
   where c.person_id = v_people[11] and c.from_stage_id is not null;
  insert into public.person_pathway (church_id, person_id, stage_id, reached_on, recorded_by)
  select v_church, v_people[p.n], s.id, current_date - (900 - s.stage_no * 120 - p.n), v_owner
  from generate_series(1, 27) as p(n)
  join public.pathway_stages s on s.church_id = v_church
  where s.stage_no <= case when p.n % 7 = 0 then 3 when p.n % 5 = 0 then 4 else 5 end
    and s.stage_no >= 2;
  -- Two moved on this quarter: person 10 reaches Sending, person 14 reaches Depth.
  insert into public.person_pathway (church_id, person_id, stage_id, reached_on, recorded_by)
  select v_church, v_people[x.n], s.id, current_date - x.days_ago, v_owner
  from (values (10, 5, 6), (14, 4, 9), (29, 2, 20)) as x(n, stage_no, days_ago)
  join public.pathway_stages s on s.church_id = v_church and s.stage_no = x.stage_no;

  -- 24. Event attendance, maturity habits and planning committees (migration 36). The prayer
  --     breakfast becomes a Prayer event and ten members are checked in. A weekly Bible study
  --     run by the Ushers team this quarter, with members checked in on three Wednesdays.
  --     Three members on the carol service's planning committee, two on the fun day's. All of
  --     it hangs off sample projects and people, so removal takes it with them.
  update public.projects p set type_id = t.id
    from public.project_types t
   where p.church_id = v_church and p.name = 'Prayer breakfast' and p.description like 'Sample data%'
     and t.church_id = v_church and t.name = 'Prayer';
  insert into public.event_attendance (church_id, project_id, person_id, attended_on, recorded_by)
  select v_church, p.id, v_people[n], (p.starts_at at time zone 'Europe/London')::date, v_owner
  from public.projects p, generate_series(1, 10) n
  where p.church_id = v_church and p.name = 'Prayer breakfast' and p.description like 'Sample data%';
  insert into public.projects (church_id, owner_user_id, name, description, level, unit_id, status, starts_at, ends_at, approved_at, type_id)
  select v_church, v_owner, 'Wednesday Bible study', 'Sample data: a weekly Bible study this quarter', 'unit', v_unit_ids[1], 'approved',
         (date_trunc('quarter', current_date)::date + time '19:00') at time zone 'Europe/London',
         ((date_trunc('quarter', current_date) + interval '3 months - 1 day')::date + time '21:00') at time zone 'Europe/London',
         now() - interval '30 days', t.id
  from public.project_types t where t.church_id = v_church and t.name = 'Bible study'
  returning id into v_project;
  insert into public.event_attendance (church_id, project_id, person_id, attended_on, recorded_by)
  select v_church, v_project, v_people[n], d, v_owner
  from generate_series(1, 7) n,
       (select (current_date - (extract(isodow from current_date)::int + 4) % 7 - 7 * k)::date as d from generate_series(0, 2) k) w
  where w.d >= date_trunc('quarter', current_date)::date and (n <= 4 or w.d < current_date - 7);
  insert into public.project_committee_members (church_id, project_id, person_id, role, added_by)
  select v_church, p.id, v_people[x.n], x.role, v_owner
  from public.projects p
  join (values ('Christmas carol service', 1, 'Chair'), ('Christmas carol service', 2, 'Music'), ('Christmas carol service', 11, 'Hospitality'),
               ('Community fun day', 4, 'Chair'), ('Community fun day', 5, null)) as x(name, n, role) on x.name = p.name
  where p.church_id = v_church and p.description like 'Sample data%';

  -- 25. Goal-based projects, a special Sunday, team programmes and a programme report
  --     (migration 37). Programmes and the report sit on the church's own teams, so they are
  --     marked "(sample)" for removal; the projects are sample projects as above.
  insert into public.unit_programmes (church_id, unit_id, name, description, report_area)
  values (v_church, v_unit_ids[6], 'Discipleship classes', 'Classes for new believers (sample)', 'maturity'),
         (v_church, v_unit_ids[6], 'Team prayer', 'Praying together each week (sample)', null),
         (v_church, v_unit_ids[4], 'Outdoor evangelism', 'Monthly outreach in the city centre (sample)', 'evangelism'),
         (v_church, v_unit_ids[5], 'Welcome and onboarding', 'Welcoming visitors and following up within 48 hours (sample)', 'assimilation'),
         (v_church, v_unit_ids[3], 'Rehearsals', 'Weekly rehearsal (sample)', null),
         (v_church, v_unit_ids[3], 'Ministering in services', 'Leading worship on Sundays (sample)', null)
  on conflict (unit_id, name) do nothing;
  -- This month's linked activities, with counts, so the reports have something to show.
  insert into public.projects (church_id, owner_user_id, name, description, level, unit_id, status, starts_at, ends_at, approved_at, programme_id)
  select v_church, v_owner, x.name, 'Sample data: ' || x.what, 'unit', v_unit_ids[x.u], 'in_progress',
         (date_trunc('month', current_date)::date + 2 + time '10:00') at time zone 'Europe/London',
         (date_trunc('month', current_date)::date + 2 + time '13:00') at time zone 'Europe/London',
         now() - interval '20 days', up.id
  from (values ('New believers class', 'a discipleship class', 6, 'Discipleship classes'),
               ('City centre outreach', 'an outreach session', 4, 'Outdoor evangelism')) as x(name, what, u, prog)
  -- SECURITY REVIEW 30 (G07): only the sample programme (its "(sample)" description), never a
  -- tester's programme of the same name.
  join public.unit_programmes up on up.unit_id = v_unit_ids[x.u] and up.name = x.prog and up.description like '%(sample)';
  insert into public.project_outcomes (church_id, project_id, decisions_for_christ, first_time_guests)
  select v_church, p.id, case p.name when 'New believers class' then 1 else 3 end, case p.name when 'City centre outreach' then 12 end
  from public.projects p where p.church_id = v_church and p.description like 'Sample data%' and p.programme_id is not null;
  -- Two goal-based projects: one waiting for the Resident Pastor, one under way at the
  -- Maturity purpose's level, each with milestones and a planning committee.
  insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at, is_event, is_goal)
  values (v_church, v_owner, 'Building fit-out', 'Sample data: a goal-based project with a committee', 'church', 'submitted',
          (date_trunc('year', current_date) + interval '1 year')::date at time zone 'Europe/London',
          (date_trunc('year', current_date) + interval '1 year 9 months')::date at time zone 'Europe/London', false, true)
  returning id into v_project;
  insert into public.project_milestones (church_id, project_id, title, output, due_on, sort_order)
  values (v_church, v_project, 'Design agreed', 'Signed-off floor plan', (date_trunc('year', current_date) + interval '1 year 2 months')::date, 1),
         (v_church, v_project, 'Contractor chosen', 'Signed contract', (date_trunc('year', current_date) + interval '1 year 4 months')::date, 2),
         (v_church, v_project, 'Space in use', 'First Sunday in the new space', (date_trunc('year', current_date) + interval '1 year 9 months')::date, 3);
  insert into public.project_committee_members (church_id, project_id, person_id, role, added_by)
  values (v_church, v_project, v_people[6], 'Chair', v_owner), (v_church, v_project, v_people[7], 'Budget', v_owner);
  insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at, approved_at, is_event, is_goal, purpose_id)
  select v_church, v_owner, 'Discipleship pathway rollout', 'Sample data: a goal-based project at the purpose level', 'church', 'in_progress',
         (current_date - 60) at time zone 'Europe/London', (current_date + 120) at time zone 'Europe/London', now() - interval '55 days',
         false, true, u.purpose_id
  from public.units u where u.id = v_unit_ids[6] and u.purpose_id is not null
  returning id into v_project;
  if v_project is not null then
    insert into public.project_milestones (church_id, project_id, title, output, due_on, done_on, sort_order)
    values (v_church, v_project, 'Stages agreed', 'Five stages in the app', current_date - 30, current_date - 28, 1),
           (v_church, v_project, 'Every team briefed', 'Team Leads trained', current_date + 45, null, 2);
  end if;
  -- The next sample Sunday is special (guest speaker), with a planning committee.
  update public.projects set is_special_sunday = true
   where id = (select p.id from public.projects p where p.church_id = v_church and p.is_sunday_service
                 and p.description like 'Sample data%' and p.starts_at > now() order by p.starts_at limit 1)
  returning id into v_project;
  -- (Review 30 G07: only when there is such a Sunday.)
  insert into public.project_committee_members (church_id, project_id, person_id, role, added_by)
  select v_church, v_project, v_people[8], 'Guest care', v_owner where v_project is not null;
  -- Last month's Maturity report, submitted.
  insert into public.programme_reports (church_id, unit_id, area, report_month, figures, commentary, status, submitted_by, submitted_at, ever_submitted)
  values (v_church, v_unit_ids[6], 'maturity', (date_trunc('month', current_date) - interval '1 month')::date,
          '{"classes_held": 4, "people_completing": 7, "decisions_other": 1}', 'Two classes moved online (sample)', 'submitted', v_owner, now(), true)
  on conflict (unit_id, area, report_month) do nothing;

  -- 25a. Areas added since 2 Dec (migrations 43 to 58), so every screen has rows to test
  --      (Paul, 4 Dec 2026: "a complete test with fully loaded sample data across all
  --      functions and roles"). Leader-account records (time off, sign-in changes, restore and
  --      leader-deletion requests, the Leadership team) are left out on purpose: they belong to
  --      real test sign-ins and are tried as actions in testing, never pre-made.
  --
  --      How removal finds these rows (sample-data-remove.sql):
  --        KYC session and invitations   a sample project; invitations to .example addresses
  --        newsletter team   a sample person
  --        feedback, template, member deletion request, weekly attendance figures, service
  --          times, report-section team links: each one made here gets an audit row
  --          ('sample_data_row' / 'sample_data_link'); removal deletes only rows named there,
  --          and church-wide figures only if no leader has changed them since (a changed
  --          figure is kept and counted for a person to check).

  -- Weekly service attendance (migration 44) for the eight past sample Sundays, every
  -- section. An existing (real or typed-in) row for the same Sunday and section is kept.
  with made as (
    insert into public.service_attendance (church_id, service_date, section, males, females, infants, cars,
                                           male_teachers, female_teachers, youtube_viewers, instagram_viewers,
                                           other_channel, other_viewers)
    select v_church, v_past[w], s.section::public.service_section,
           case when s.section in ('service_experience') then 38 + w * 2
                when s.section in ('junior_church', 'teenz_nation') then 6 + w % 3
                when s.section = 'assimilation' then 2 + w % 3
                when s.section = 'new_believers' then w % 2 end,
           case when s.section in ('service_experience') then 45 + w * 3
                when s.section in ('junior_church', 'teenz_nation') then 7 + w % 2
                when s.section = 'assimilation' then 3 + w % 2
                when s.section = 'new_believers' then (w + 1) % 2 end,
           case when s.section = 'service_experience' then 5 + w % 4 end,
           case when s.section = 'service_experience' then 22 + w end,
           case when s.section in ('junior_church', 'teenz_nation') then 1 end,
           case when s.section in ('junior_church', 'teenz_nation') then 2 end,
           case when s.section = 'communications' then 60 + w * 5 end,
           case when s.section = 'communications' then 25 + w * 2 end,
           case when s.section = 'communications' and w % 2 = 0 then 'Facebook Live' end,
           case when s.section = 'communications' and w % 2 = 0 then 12 + w end
    from generate_series(1, 8) w,
         unnest(array['service_experience', 'junior_church', 'teenz_nation', 'communications', 'assimilation', 'new_believers']) s(section)
    on conflict (church_id, service_date, section) do nothing
    returning id, service_date
  )
  -- SECURITY REVIEW 65 (W04): the Sunday is kept in the audit row, so removal can count any
  -- figures left on sample Sundays (say a tester corrected one, or a backup brought them back).
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  select v_church, null, 'sample_data_row', 'service_attendance', id,
         jsonb_build_object('source', 'supabase/sample-data.sql', 'service_date', service_date)
  from made;

  -- Actual start and end of each past sample Sunday (migration 57), a few minutes either way.
  with made as (
    insert into public.service_timings (church_id, service_date, actual_start, actual_end)
    select v_church, v_past[w], time '10:00' + make_interval(mins => (w * 3) % 11),
           time '12:30' + make_interval(mins => (w * 7) % 25)
    from generate_series(1, 8) w
    on conflict (church_id, service_date) do nothing
    returning id
  )
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  select v_church, null, 'sample_data_row', 'service_timings', id, jsonb_build_object('source', 'supabase/sample-data.sql')
  from made;

  -- Report sections a sample team fills (migration 44): only sections with no team yet, so
  -- a tester's Team Lead or Deputy of Ushers, 412 Nation or Maturity can enter figures.
  with linked as (
    update public.service_report_sections s set unit_id = x.unit_id
      from (values ('service_experience', v_unit_ids[1]), ('assimilation', v_unit_ids[5]),
                   ('new_believers', v_unit_ids[6])) as x(section, unit_id)
     where s.church_id = v_church and s.section::text = x.section and s.unit_id is null
    returning s.id, s.unit_id
  )
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  select v_church, null, 'sample_data_link', 'service_report_sections', id,
         jsonb_build_object('unit_id', unit_id, 'source', 'supabase/sample-data.sql')
  from linked;

  -- An order-of-service template (migration 57), as the Operations Lead would save it.
  -- SECURITY REVIEW 65 (W06): names are unique whatever their case, so a tester's template of
  -- the same name is checked for first (a clash would stop the whole load).
  v_row := null;
  if not exists (select 1 from public.service_templates
                 where church_id = v_church and lower(btrim(name)) = 'standard sunday (sample)') then
    insert into public.service_templates (church_id, name, created_by)
    values (v_church, 'Standard Sunday (sample)', v_owner)
    returning id into v_row;
    -- SECURITY REVIEW 65 (W07): found again by its audit row, not by its name alone.
    insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
    values (v_church, null, 'sample_data_row', 'service_templates', v_row, jsonb_build_object('source', 'supabase/sample-data.sql'));
  end if;
  if v_row is not null then
    insert into public.service_template_segments (church_id, template_id, position, title, sub_points, starts_at, duration_minutes, led_by_unit_id, led_by_text)
    values (v_church, v_row, 1, 'Praise and worship', '{}', '10:00', 30, v_unit_ids[3], null),
           (v_church, v_row, 2, 'Welcome and notices', array['Visitors welcome', 'Coming events'], '10:30', 10, v_unit_ids[5], null),
           (v_church, v_row, 3, 'The Word', '{}', '10:40', 60, null, 'Resident Pastor'),
           (v_church, v_row, 4, 'Response and prayer', '{}', '11:40', 20, v_unit_ids[4], null);
  end if;

  -- A Know Your Church session two days ago (migrations 46 and 49) with three invitations:
  -- a sample member and a new contact that went out (the TECi Coordinator can mark them
  -- attended) and one WhatsApp-only invitation that failed. Marked sent, never pending, so
  -- nothing here is picked up and sent; every address is .example and every phone is in the
  -- range set aside for drama (07700 900xxx).
  insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at, approved_at, type_id)
  select v_church, v_owner, 'Know Your Church', 'Sample data: a Know Your Church session', 'church', 'approved',
         ((current_date - 2) + time '12:45') at time zone 'Europe/London',
         ((current_date - 2) + time '14:00') at time zone 'Europe/London',
         now() - interval '10 days', t.id
  from public.project_types t where t.church_id = v_church and t.is_teci_kyc and t.is_builtin
  limit 1
  returning id into v_project;
  if v_project is not null then
    insert into public.kyc_invitations (church_id, project_id, person_id, invitee_name, invitee_email, invitee_phone,
                                        channels, channels_sent, attempts, status, sent_at, error_detail, created_by)
    select v_church, v_project, v_people[30], p.first_name || ' ' || p.surname, p.email, null,
           array['email'], array['email'], 1, 'sent', now() - interval '5 days', null, v_owner
    from public.people p where p.id = v_people[30];
    insert into public.kyc_invitations (church_id, project_id, person_id, invitee_name, invitee_email, invitee_phone,
                                        channels, channels_sent, attempts, status, sent_at, error_detail, created_by)
    values (v_church, v_project, null, 'Jordan Blake', 'jordan.blake@g-squad.example', '07700 900990',
            array['email', 'whatsapp'], array['email', 'whatsapp'], 1, 'sent', now() - interval '5 days', null, v_owner),
           (v_church, v_project, null, 'Sade Kolawole', null, '07700 900991',
            array['whatsapp'], '{}', 1, 'failed', now() - interval '5 days', 'Sample data: WhatsApp sending is not set up', v_owner);
  end if;

  -- In-app feedback (migrations 46 and 57): two open, one marked done with its fix.
  -- SECURITY REVIEW 65 (W07): each has an audit row, so removal never goes by the text alone
  -- (a real leader's feedback could end the same way).
  with made as (
  insert into public.app_feedback (church_id, submitted_by, page_path, category, body, status, fix_note, done_at, done_by)
  values (v_church, v_owner, '/sundays', 'bug', 'The grid PDF cut off the last segment on my phone (sample)', 'open', null, null, null),
         (v_church, v_owner, '/people', 'suggestion', 'Could the member list show each person''s team? (sample)', 'done',
          'Team now shows beside each name (sample)', now() - interval '2 days', v_owner),
         (v_church, v_owner, '/newsletter', 'question', 'Who sees the Brief before it is sent? (sample)', 'open', null, null, null)
  returning id
  )
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  select v_church, null, 'sample_data_row', 'app_feedback', id, jsonb_build_object('source', 'supabase/sample-data.sql')
  from made;

  -- A member deletion request waiting for the Operations Lead (migration 54).
  -- SECURITY REVIEW 65 (W02): asked by a Team Lead's sign-in other than v_owner (only the
  -- Coordinator or a Team Lead may ask, and nobody decides their own request), so the Operations
  -- Lead can try approving it. With no such sign-in there is no request.
  -- (W01): approving it anonymises the person, whose email then no longer marks them as sample
  -- data, so the request has an audit row and removal takes the request and that person.
  with made as (
    insert into public.deletion_requests (church_id, kind, person_id, subject_name, reason, requested_by, status)
    select v_church, 'member', p.id, p.first_name || ' ' || p.surname, 'Moved away and asked to be removed (sample)', ra.user_id, 'pending'
    from public.people p,
         lateral (select r.user_id from public.role_assignments r join public.app_users a on a.id = r.user_id and a.is_active
                  where r.church_id = v_church and r.is_active and r.role = 'unit_lead' and r.user_id <> v_owner
                  order by a.created_at limit 1) ra
    where p.id = v_people[27]
    returning id, person_id
  )
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  select v_church, null, 'sample_data_row', 'deletion_requests', id,
         jsonb_build_object('source', 'supabase/sample-data.sql', 'person_id', person_id)
  from made;

  -- The newsletter team (migration 51): two members who help with The Greatness Brief.
  insert into public.newsletter_team (church_id, person_id, contribution, added_by)
  values (v_church, v_people[8], 'photos', v_owner), (v_church, v_people[16], 'proof-reading', v_owner)
  on conflict (church_id, person_id) do nothing;

  -- 26. The goals framework (migration 38): church goals for this year and next, one per focus
  --     area; team goals for the Maturity and Missions teams serving them; every sample event and
  --     goal-based project serves its year's church goal for its primary aim (Discipleship if
  --     none); a quarter's progress. Goals are marked "(sample)" for removal.
  insert into public.goals (church_id, goal_year, statement, focus_area, measure, baseline, target, status, approved_by, approved_at)
  select v_church, y.y, x.statement || ' (sample)', x.area::public.focus_area, x.measure, x.baseline, x.target, 'approved', v_owner, now()
  from (values (extract(year from current_date)::int), (extract(year from current_date)::int + 1)) as y(y)
  cross join (values ('Grow Greatness Communities from 6 to 10', 'discipleship', 'groups', 6, 10),
                     ('Every visitor contacted within 48 hours', 'assimilation', 'visitors contacted', null, null),
                     ('No one goes through a hard time alone', 'pastoral_care', null, null, null),
                     ('Monthly outreach in every quarter', 'soul_winning', 'outreach sessions', 4, 12)) as x(statement, area, measure, baseline, target);
  insert into public.goals (church_id, unit_id, goal_year, statement, focus_area, measure, target, status, approved_by, approved_at)
  values (v_church, v_unit_ids[6], extract(year from current_date)::int, 'Run four new believers classes (sample)', 'discipleship', 'classes', 4, 'approved', v_owner, now()),
         (v_church, v_unit_ids[4], extract(year from current_date)::int, 'Train ten outreach leaders (sample)', 'soul_winning', 'leaders trained', 10, 'submitted', null, null);
  insert into public.goal_supports (church_id, team_goal_id, church_goal_id)
  select v_church, t.id, c.id from public.goals t join public.goals c
    on c.church_id = v_church and c.unit_id is null and c.goal_year = t.goal_year and c.focus_area = t.focus_area and c.statement like '%(sample)'
  where t.church_id = v_church and t.unit_id is not null and t.statement like '%(sample)';
  insert into public.project_goals (church_id, project_id, goal_id)
  select v_church, p.id, g.id
  from public.projects p
  join public.goals g on g.church_id = v_church and g.unit_id is null and g.statement like '%(sample)'
   and g.goal_year = extract(year from (p.starts_at at time zone 'Europe/London'))::int
   and g.focus_area = coalesce((select f.area from public.project_focus f where f.project_id = p.id and f.is_primary), 'discipleship')
  where p.church_id = v_church and p.description like 'Sample data%' and (p.is_goal or (p.is_event and not p.is_sunday_service))
  on conflict do nothing;
  insert into public.goal_progress (church_id, goal_id, quarter, value, note, recorded_by)
  select v_church, g.id, date_trunc('quarter', current_date)::date, 8, 'Two groups launched this quarter (sample)', v_owner
  from public.goals g where g.church_id = v_church and g.unit_id is null and g.focus_area = 'discipleship'
   and g.goal_year = extract(year from current_date)::int and g.statement like '%(sample)';

  raise notice 'Sample data loaded: % people, % Sundays ahead, 8 Sundays past', array_length(v_people, 1), array_length(v_sundays, 1);
end;
$fn$;
-- Never from the API: the Edge Function goes through public.run_data_action.
revoke all on function app.sample_data_load(uuid) from public, anon, authenticated;
grant execute on function app.sample_data_load(uuid) to service_role;

-- 3. Remove the sample data (body moved from supabase/sample-data-remove.sql) -------------
--   p_revoke_roles  true from the workflow (takes back the roles a test load gave); false
--                   from the button (leaves every role alone).
--   p_detail        who asked, added to each role taken back's audit row.
--   p_keep_user     (go-live reset) this leader's roles are never taken back: the
--                   Coordinator pressing the button keeps the role they pressed it with.
create or replace function app.sample_data_remove(p_church uuid, p_revoke_roles boolean, p_detail jsonb,
                                                  p_keep_user uuid default null)
returns void
language plpgsql security definer set search_path = ''
as $fn$
declare
  v_church uuid := p_church;   -- was the slug lookup; the caller names the church
  v_people int;
  v_projects int;
  v_roles int;
  v_kept int;
  v_ended int;
begin
  -- SECURITY REVIEW 67 (X04): never after go-live, where the sample patterns could match
  -- real rows; and one run at a time.
  perform app.data_controls_lock(v_church);
  -- Areas added on 4 Dec 2026 (sample-data.sql section 25a).
  -- SECURITY REVIEW 65 (W03): rows made by the load are found by their audit rows, and only
  -- rows with no actor that name this load as their source count (app.audit is executable by
  -- signed-in leaders, though not reachable over the API; a forged marker would carry an actor).
  -- Migration 59: dropped first, so the function can run twice in one transaction.
  drop table if exists pg_temp.sample_rows;
  create temp table sample_rows on commit drop as
    select l.table_name, l.record_id, l.detail from public.audit_log l
    where l.church_id = v_church and l.action in ('sample_data_row', 'sample_data_link')
      and l.actor_id is null and l.detail->>'source' = 'supabase/sample-data.sql';
  -- KYC invitations protect their project from deletion ("on delete restrict"), so a single
  -- invitation a tester sent from a sample event used to stop the whole removal. Invitations
  -- on sample projects, to a sample (.example) address, or naming a sample person (W05) go first.
  delete from public.kyc_invitations k using public.projects p
   where k.project_id = p.id and p.church_id = v_church and p.description like 'Sample data%';
  delete from public.kyc_invitations k
   where k.church_id = v_church
     and (k.invitee_email like '%@g-squad.example'
          or k.person_id in (select id from public.people where church_id = v_church and email like '%@g-squad.example'));
  -- Requests to delete a sample member (the request names the person; no foreign key).
  delete from public.deletion_requests d using public.people p
   where d.kind = 'member' and d.person_id = p.id and p.church_id = v_church and p.email like '%@g-squad.example';
  -- W01: the loaded request, if a tester approved it: the person was anonymised (no email any
  -- more), so the person it named goes too, but only once anonymised.
  delete from public.people p
   where p.church_id = v_church and p.anonymised_at is not null
     and p.id in (select (detail->>'person_id')::uuid from sample_rows where table_name = 'deletion_requests');
  delete from public.deletion_requests where church_id = v_church
     and id in (select record_id from sample_rows where table_name = 'deletion_requests');
  delete from public.app_feedback where church_id = v_church
     and id in (select record_id from sample_rows where table_name = 'app_feedback');
  delete from public.service_templates where church_id = v_church
     and id in (select record_id from sample_rows where table_name = 'service_templates');
  -- Church-wide figures the load made, only while no leader has changed them in the app (the
  -- app's changes set updated_by / recorded_by): a changed row may now hold real figures, so it
  -- is kept and counted below for a person to check.
  delete from public.service_attendance a
   where a.church_id = v_church and a.updated_by is null
     and a.id in (select record_id from sample_rows where table_name = 'service_attendance');
  delete from public.service_timings t
   where t.church_id = v_church and t.recorded_by is null
     and t.id in (select record_id from sample_rows where table_name = 'service_timings');
  -- A report section goes back to having no team, if it still has the team the load gave it.
  update public.service_report_sections s set unit_id = null
    from sample_rows r
   where s.church_id = v_church and r.table_name = 'service_report_sections' and r.record_id = s.id
     and (r.detail->>'unit_id')::uuid = s.unit_id;
  -- W04: figures still on a sample Sunday (corrected by a tester, or brought back from a
  -- backup with new ids) are named by date, so a person can check them before go-live.
  if exists (select 1 from public.service_attendance a where a.church_id = v_church
             and a.service_date in (select (detail->>'service_date')::date from sample_rows where table_name = 'service_attendance')) then
    raise notice 'Weekly figures are still recorded on sample Sundays: %. Check them before go-live.',
      (select string_agg(distinct to_char(a.service_date, 'DD Mon YYYY'), ', ') from public.service_attendance a
        where a.church_id = v_church
          and a.service_date in (select (detail->>'service_date')::date from sample_rows where table_name = 'service_attendance'));
  end if;

  -- Sample projects and people first: their serving, requests, memberships, grids, holidays,
  -- one-to-ones and recognitions go with them ("on delete cascade").
  -- The sample newsletter issue goes before its project (an issue protects its project from
  -- deletion); its items, deliveries, replies and reactions go with it. Issues a tester
  -- started in the app have their own projects and stay.
  delete from public.newsletter_issues i using public.projects p
   where i.project_id = p.id and p.church_id = v_church and p.description like 'Sample data%';

  delete from public.projects where church_id = v_church and description like 'Sample data%';
  get diagnostics v_projects = row_count;
  -- (Their focus areas, ratings and counts, migration 33, go with them: "on delete cascade".)

  -- Sample team conversations on the four focus areas (migration 33) sit on the church's own
  -- teams, so they are found by their "(sample)" ending rather than by the team.
  delete from public.unit_focus_reflections
   where church_id = v_church and (went_well like '%(sample)' or next_step like '%(sample)');
  -- Migration 37: sample programmes and programme reports are on the church's own teams too,
  -- found by their "(sample)" ending (their linked sample projects have gone above).
  delete from public.programme_reports where church_id = v_church and commentary like '%(sample)';
  delete from public.unit_programmes where church_id = v_church and description like '%(sample)';
  -- Migration 38: sample goals (their links from sample projects went with the projects).
  delete from public.project_goals where goal_id in (select id from public.goals where church_id = v_church and statement like '%(sample)');
  -- SECURITY REVIEW 31 (H02): and a tester's team goal linked to a sample church goal loses that
  -- link (the tester's goal stays, counted below), so removal is not blocked.
  delete from public.goal_supports where team_goal_id in (select id from public.goals where church_id = v_church and statement like '%(sample)')
                                      or church_goal_id in (select id from public.goals where church_id = v_church and statement like '%(sample)');
  delete from public.goals where church_id = v_church and statement like '%(sample)' and unit_id is not null;
  delete from public.goals where church_id = v_church and statement like '%(sample)';

  -- A run of show a tester wrote may name a sample person as leading a part. Deleting the
  -- person would blank that (and a part must be led by someone), so the name is kept as text.
  update public.service_segments s
     set led_by_text = left(coalesce(s.led_by_text, p.first_name || ' ' || p.surname), 200), led_by_person_id = null
    from public.people p
   where s.led_by_person_id = p.id and p.church_id = v_church and p.email like '%@g-squad.example';

  delete from public.people where church_id = v_church and email like '%@g-squad.example';
  get diagnostics v_people = row_count;

  -- Greatness Communities and leadership questions made by the load carry "(sample)" in their
  -- name. Their support roles go with the community, and members a tester put in one are
  -- simply left without a community. Answers to a sample question go with the question (an
  -- answer cannot outlive its question), including any a tester typed.
  delete from public.greatness_communities where church_id = v_church and name like '%(sample)';
  delete from public.one_to_one_answers a using public.one_to_one_prompts q
   where a.prompt_id = q.id and q.church_id = v_church and q.question like '%(sample)';
  delete from public.one_to_one_prompts where church_id = v_church and question like '%(sample)';

  -- Whatever still uses a sample rota role belongs to someone else (typed in by a tester, or
  -- real). It would block the role's deletion ("restrict"), so it keeps its row and loses only
  -- the role name, rather than being deleted.
  update public.assignments a set church_role_id = null
    from public.church_roles r
   where a.church_role_id = r.id and r.church_id = v_church and r.description like 'Sample data%';
  get diagnostics v_kept = row_count;
  update public.team_demand d set church_role_id = null
    from public.church_roles r
   where d.church_role_id = r.id and r.church_id = v_church and r.description like 'Sample data%';

  -- Memberships keep their person but lose a sample role ("set null"), then the roles go.
  delete from public.church_roles where church_id = v_church and description like 'Sample data%';
  get diagnostics v_roles = row_count;

  -- K07: switch off the roles the load gave, and log who did it. A Purpose Head or Resident
  -- Pastor role is kept while the same person still holds a Coordinator or Operations Lead
  -- role given in the app (the database requires one); the notice below says so.
  -- Migration 59: the in-app button leaves every role as it is (a leader's own Coordinator
  -- role may have come from a test load, and nobody may take their own role away); the
  -- workflow still takes the test roles back.
  v_ended := 0;
  if p_revoke_roles then
    with sample_grants as (
      select ra.id, ra.user_id, ra.role from public.role_assignments ra
      where ra.church_id = v_church and ra.is_active
        and ra.user_id is distinct from p_keep_user   -- review 67 X02
        and exists (select 1 from public.audit_log l
                    where l.action = 'sample_data_grant' and l.table_name = 'role_assignments'
                      and l.record_id = ra.id)
    ), ended as (
      update public.role_assignments ra set is_active = false
        from sample_grants g
       where ra.id = g.id
         and not (g.role in ('purpose_head', 'resident_pastor')
                  and exists (select 1 from public.role_assignments f
                              where f.user_id = g.user_id and f.is_active
                                and f.role in ('gsquad_coordinator', 'operations_lead')
                                and f.id not in (select id from sample_grants))
                  and not exists (select 1 from public.role_assignments h
                                  where h.user_id = g.user_id and h.is_active
                                    and h.role in ('purpose_head', 'resident_pastor')
                                    and h.id not in (select id from sample_grants)))
      returning ra.id, ra.role
    ), logged as (
      insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
      select v_church, null, 'sample_data_revoke', 'role_assignments', e.id,
             -- Migration 59: who asked comes from the caller (GitHub user and run, or the
             -- leader who pressed the button), never pasted into this SQL.
             jsonb_build_object('role', e.role, 'source', 'supabase/sample-data-remove.sql') || coalesce(p_detail, '{}'::jsonb)
      from ended e
      returning 1
    )
    select count(*) into v_ended from logged;
  end if;

  raise notice 'Removed % sample people, % sample projects, % sample roles; switched off % test role(s)',
    v_people, v_projects, v_roles, v_ended;
  if v_kept > 0 then
    raise notice '% serving row(s) of other people used a sample role: kept, without the role name', v_kept;
  end if;
  if exists (select 1 from public.role_assignments ra
             where ra.church_id = v_church and ra.is_active
               and exists (select 1 from public.audit_log l
                           where l.action = 'sample_data_grant' and l.record_id = ra.id)) then
    raise notice 'A test Purpose Head or Resident Pastor role was kept because the same person holds a Coordinator or Operations Lead role given in the app. Sort that out in Leaders.';
  end if;
  -- SECURITY REVIEW 25 (S06): team notes sit on the church's real teams, so a note a tester
  -- typed (or a sample note with both lines rewritten) stays; it is counted here too.
  raise notice 'Left for a person to check: % other people, % other projects, % team notes',
    (select count(*) from public.people where church_id = v_church),
    (select count(*) from public.projects where church_id = v_church),
    (select count(*) from public.unit_focus_reflections where church_id = v_church);
end;
$fn$;
revoke all on function app.sample_data_remove(uuid, boolean, jsonb, uuid) from public, anon, authenticated;
grant execute on function app.sample_data_remove(uuid, boolean, jsonb, uuid) to service_role;

-- 4. Go-live reset -------------------------------------------------------------------------
-- Removes the sample data first (its rows in the set-up lists: sample rota roles,
-- communities, questions, templates), then everything recorded, then every member who is
-- not a leader, and marks the church live. One transaction: all or nothing.
create or replace function app.go_live_reset(p_church uuid, p_actor uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $fn$
declare
  -- Activity tables emptied for this church, in an order the "restrict" links allow
  -- (invitations and issues before projects; goal links before goals). Rows in tables not
  -- named here that hang off these go with them ("on delete cascade").
  v_tables text[] := array[
    'kyc_invitations', 'newsletter_deliveries', 'newsletter_rsvps', 'newsletter_reactions',
    'newsletter_snapshots', 'newsletter_items', 'newsletter_issues', 'email_link_tokens',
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
$fn$;
revoke all on function app.go_live_reset(uuid, uuid) from public, anon, authenticated;
grant execute on function app.go_live_reset(uuid, uuid) to service_role;

-- SECURITY REVIEW 67 (X06): a sent issue's items may be removed by the go-live reset only
-- (a system change with the transaction's gsquad.data_reset flag). Otherwise as migration 27.
create or replace function app.issue_item_changed() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_issue uuid := coalesce(new.issue_id, old.issue_id);
  i public.newsletter_issues;
begin
  if tg_op = 'DELETE' and app.is_system() and current_setting('gsquad.data_reset', true) = 'on' then
    return old;
  end if;
  select * into i from public.newsletter_issues where id = v_issue;
  if i.status = 'sent' then
    raise exception 'A sent issue cannot be changed' using errcode = '23514';
  end if;
  if tg_op = 'UPDATE' and new.issue_id <> old.issue_id then
    raise exception 'An item cannot move to another issue' using errcode = '42501';
  end if;
  if exists (select 1 from public.newsletter_deliveries d where d.issue_id = v_issue and d.person_id is not null)
     or (i.send_started_at is not null and i.send_started_at > now() - interval '15 minutes') then
    raise exception 'This issue is being sent and cannot be changed' using errcode = '23514';
  end if;
  if i.status in ('awaiting_pastor', 'approved') then
    update public.newsletter_issues
       set status = 'awaiting_coordinator',
           coordinator_approved_by = null, coordinator_approved_at = null,
           pastor_approved_by = null, pastor_approved_at = null
     where id = v_issue;
  end if;
  return coalesce(new, old);
end $$;
revoke all on function app.issue_item_changed() from public, anon, authenticated;
grant execute on function app.issue_item_changed() to service_role;

-- 5. The one way in: the data-controls Edge Function, with the service key ---------------
-- The phrases a person types to confirm, checked here (the screen shows them too).
create or replace function app.data_action_phrase(p_action text) returns text
language sql immutable set search_path = ''
as $$
  select case p_action
    when 'load_sample' then 'LOAD SAMPLE DATA'
    when 'remove_sample' then 'REMOVE SAMPLE DATA'
    when 'go_live_reset' then 'RESET ALL DATA FOR GO-LIVE'
  end
$$;
grant execute on function app.data_action_phrase(text) to authenticated, service_role;

create or replace function public.run_data_action(p_actor uuid, p_action text, p_phrase text)
returns jsonb
language plpgsql security definer set search_path = ''
as $fn$
declare
  v_church uuid;
  v_phrase text := app.data_action_phrase(p_action);
  v_result jsonb := '{}'::jsonb;
begin
  -- Only the service key reaches this (grants below); this check holds even if a grant is
  -- ever widened by mistake: a signed-in leader calling it directly is refused.
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  if v_phrase is null then
    raise exception 'Unknown action' using errcode = '22023';
  end if;
  -- The caller (named by the Edge Function from their verified sign-in) must be an active
  -- leader holding the active G-Squad Coordinator role, and it is their church that changes.
  select u.church_id into v_church
  from public.app_users u
  join public.role_assignments ra on ra.user_id = u.id and ra.is_active and ra.role = 'gsquad_coordinator'
  where u.id = p_actor and u.is_active
  limit 1;
  if v_church is null then
    raise exception 'Only the G-Squad Coordinator can do this' using errcode = '42501';
  end if;
  if upper(btrim(coalesce(p_phrase, ''))) <> v_phrase then
    raise exception 'Type % to confirm', v_phrase using errcode = '22023';
  end if;
  -- One at a time per church, and never once live: a double press waits for the first.
  perform app.data_controls_lock(v_church);
  -- Migration 39: sample roles are not told to the Resident Pastor (this transaction only).
  perform set_config('gsquad.sample_data', 'on', true);

  begin
    if p_action = 'load_sample' then
      perform app.sample_data_load(v_church);
    elsif p_action = 'remove_sample' then
      perform app.sample_data_remove(v_church, false, jsonb_build_object('removed_by', p_actor));
    else
      v_result := app.go_live_reset(v_church, p_actor);
    end if;
  exception when raise_exception then
    -- SECURITY REVIEW 67 (X06): the sample SQL's own refusals (plain "raise exception", for
    -- example "Real members are in this church") carry no code; give them one, so the Edge
    -- Function passes the sentence to the Coordinator. Any other error stays hidden.
    raise exception '%', sqlerrm using errcode = '22023';
  end;

  v_result := v_result || jsonb_build_object(
    'action', p_action,
    'sample_people', (select count(*) from public.people where church_id = v_church and email like '%@g-squad.example'),
    'sample_projects', (select count(*) from public.projects where church_id = v_church and description like 'Sample data%'),
    'people', (select count(*) from public.people where church_id = v_church),
    'went_live_at', (select went_live_at from public.church_settings where church_id = v_church));
  -- Who pressed it, and what came of it (ids and counts only, never names).
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, p_actor, 'data_control_' || p_action, 'church_settings', v_church, v_result);
  return v_result;
end;
$fn$;
revoke all on function public.run_data_action(uuid, text, text) from public, anon, authenticated;
grant execute on function public.run_data_action(uuid, text, text) to service_role;

-- 6. What the screen shows the Coordinator -----------------------------------------------
create or replace function public.data_controls_status()
returns table (went_live_at timestamptz, sample_people bigint, sample_projects bigint, other_people bigint)
language plpgsql stable security definer set search_path = ''
as $fn$
declare
  v_church uuid := app.current_church_id();
begin
  if not app.has_role('gsquad_coordinator') then
    raise exception 'Only the G-Squad Coordinator can see this' using errcode = '42501';
  end if;
  return query
  select (select s.went_live_at from public.church_settings s where s.church_id = v_church),
         (select count(*) from public.people p where p.church_id = v_church and p.email like '%@g-squad.example'),
         (select count(*) from public.projects p where p.church_id = v_church and p.description like 'Sample data%'),
         (select count(*) from public.people p where p.church_id = v_church
            and (p.email is null or p.email not like '%@g-squad.example'));
end;
$fn$;
revoke all on function public.data_controls_status() from public, anon;
grant execute on function public.data_controls_status() to authenticated;
