-- =====================================================================================
-- G-Squad Planner: removes the made-up sample data loaded by supabase/sample-data.sql.
--
-- Why: real member data may go in only at go-live (CLAUDE.md), and it must not sit beside
-- invented people. Run this before go-live (slice 7) from GitHub > Actions > "Sample data"
-- > Run workflow, choosing "remove".
--
-- It deletes only rows it can recognise as sample data (see sample-data.sql):
--   people        email ends in @g-squad.example
--   projects      description starts with 'Sample data'
--   church roles  description starts with 'Sample data'
--   Greatness Communities and leadership questions   name ends with '(sample)'
-- Most related rows (memberships, serving, one-to-ones, holidays, grids) go with them through
-- the database's own "on delete cascade" links. Anything testers typed in by hand (new
-- members, projects) stays and is listed at the end for a person to check.
--
-- SECURITY REVIEW 21:
--   K07  The roles the load gave the tester used to stay. The app cannot take them away: nobody
--        changes their own roles, and only a Resident Pastor removes the Resident Pastor role,
--        so a tester who is the only Resident Pastor kept it for good. Now every role the load
--        gave (found by its 'sample_data_grant' audit row) is switched off here, and logged
--        with the GitHub user and run. Roles given in the app are not touched.
--   K08  Serving and requests that used a sample rota role were deleted whoever they belonged
--        to, and sample roles sit in real teams, so real serving history could go. Now only
--        sample people's and sample projects' rows go; anyone else's keep the row and just
--        lose the role name.
--   K03  One transaction: it removes everything or nothing.
-- =====================================================================================

begin;
-- Migration 39: sample roles granted or taken back here are not told to the Resident Pastor
-- (this transaction only; app.tell_resident_pastor checks it).
select set_config('gsquad.sample_data', 'on', true);

do $$
declare
  v_church uuid := (select id from public.churches where slug = 'tec-manchester');
  v_people int;
  v_projects int;
  v_roles int;
  v_kept int;
  v_ended int;
begin
  -- Areas added on 4 Dec 2026 (sample-data.sql section 25a).
  -- SECURITY REVIEW 65 (W03): rows made by the load are found by their audit rows, and only
  -- rows with no actor that name this load as their source count (app.audit is executable by
  -- signed-in leaders, though not reachable over the API; a forged marker would carry an actor).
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
  with sample_grants as (
    select ra.id, ra.user_id, ra.role from public.role_assignments ra
    where ra.church_id = v_church and ra.is_active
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
           jsonb_build_object('role', e.role, 'source', 'supabase/sample-data-remove.sql',
                              'github_user', '__RUN_BY__', 'github_run', '__RUN_ID__')
    from ended e
    returning 1
  )
  select count(*) into v_ended from logged;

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
end $$;

commit;

-- What the workflow log shows (notices may not reach it).
select (select count(*) from public.people where email like '%@g-squad.example') as sample_people_left,
       (select count(*) from public.projects where description like 'Sample data%') as sample_projects_left,
       (select count(*) from public.role_assignments ra
         where ra.is_active and exists (select 1 from public.audit_log l
                                        where l.action = 'sample_data_grant' and l.record_id = ra.id)) as test_roles_left,
       -- SECURITY REVIEW 24 (A01): a sample person whose email a tester changed (or who was
       -- anonymised), or a sample project whose description was edited, is no longer
       -- recognised and stays, with its faith or safeguarding rows. These two counts are
       -- everything left: before go-live each must be zero, or checked row by row.
       (select count(*) from public.people) as other_people_to_check,
       (select count(*) from public.projects) as other_projects_to_check,
       -- SECURITY REVIEW 25 (S06): team conversation notes (migration 33) are on real teams.
       (select count(*) from public.unit_focus_reflections) as other_team_notes_to_check,
       -- Migration 34: settling-in steps, courses and pairings on real people (the sample
       -- ones go with the sample people); expected 0 before go-live, or checked one by one.
       (select count(*) from public.assimilation_steps) + (select count(*) from public.course_completions)
         + (select count(*) from public.member_mentors)
         + (select count(*) from public.person_pathway)                                    -- migration 35: pathway too
         + (select count(*) from public.event_attendance)
         + (select count(*) from public.project_committee_members) as other_growth_records_to_check,   -- migration 36
       -- Migration 37: programmes and programme reports on real teams (checked before go-live).
       (select count(*) from public.unit_programmes) + (select count(*) from public.programme_reports) as other_programmes_to_check,
       -- Migration 38: goals that are not sample goals (checked before go-live).
       (select count(*) from public.goals) as other_goals_to_check,
       -- 4 Dec 2026: weekly figures and service times left (typed in, or loaded then changed).
       (select count(*) from public.service_attendance) + (select count(*) from public.service_timings) as other_service_figures_to_check;
