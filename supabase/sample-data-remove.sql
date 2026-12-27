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

-- Migration 59: the removal itself now lives in the database (app.sample_data_remove), so
-- the in-app button and this workflow run one reviewed copy. "true": this workflow also
-- takes back the roles a test load gave (K07); the button leaves roles alone. The GitHub
-- user and run go in as values (checked by scripts/sample-data-prepare.sh first).
select app.sample_data_remove((select id from public.churches where slug = 'tec-manchester'), true,
                              jsonb_build_object('github_user', '__RUN_BY__', 'github_run', '__RUN_ID__'));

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
       -- Migration 87: the year's risks, resources and support requests are never sample rows.
       (select count(*) from public.goal_plan_items) as goal_plan_items_to_check,
       -- 4 Dec 2026: weekly figures and service times left (typed in, or loaded then changed).
       (select count(*) from public.service_attendance) + (select count(*) from public.service_timings) as other_service_figures_to_check;
