-- =====================================================================================
-- G-Squad Planner: made-up sample data for trying every function before go-live.
--
-- Why this file exists: until go-live (CLAUDE.md: privacy notice given, supplier terms filed)
-- the database may hold fictional data only, yet most screens are empty without members, Sundays and projects. This fills
-- them with invented people so each role's screens have something to work on.
--
-- How it runs: by hand only, from GitHub > Actions > "Sample data" > Run workflow (never by
-- the normal deploy). Safe to run twice: it stops if the sample people are already there.
-- Removed again by supabase/sample-data-remove.sql before real data goes in (slice 7).
--
-- How sample rows are recognised (so removal touches nothing else):
--   people        email ends in @g-squad.example (".example" is reserved: no mail can reach it)
--   projects      description starts with 'Sample data'
--   church roles  description starts with 'Sample data'
--   Greatness Communities and leadership questions   name ends with '(sample)'
--   feedback, an order-of-service template, a member deletion request, weekly attendance
--   figures, service times, report-section team links (rows with no sample owner): an audit
--   row ('sample_data_row' / 'sample_data_link', no actor, source this file) per row
-- Everything else (faith fields, notes, flags, plans, inputs, serving, the newsletter issue)
-- belongs to a sample person or a sample project and goes when that does.
--
-- Runs as the database owner, so the triggers treat it as a system change (app.is_system()):
-- the guards and audit triggers still run, and the hours columns are filled by the database.
-- All names are invented. Nothing here describes a real person.
--
-- SECURITY REVIEW 21 (K03): one transaction, so a failure part-way (say in the roles step)
-- leaves nothing half loaded.
-- =====================================================================================

begin;
-- Migration 39: sample roles granted or taken back here are not told to the Resident Pastor
-- (this transaction only; app.tell_resident_pastor checks it).
select set_config('gsquad.sample_data', 'on', true);

-- Migration 59: the load itself now lives in the database (app.sample_data_load), so the
-- in-app button and this workflow run one reviewed copy. Sections 1 to 8 are there.
select app.sample_data_load((select id from public.churches where slug = 'tec-manchester'));

-- 9. The tester's sign-in gets the leader roles (scoped roles take a sample team).
-- __TEST_EMAIL__ is replaced by scripts/sample-data-prepare.sh after it checks the address is
-- a plain email (letters, digits and . _ % + - only), so no quote can reach this SQL. Left as
-- is, nothing matches and no role is given.
--
-- SECURITY REVIEW 21:
--   K02  The Resident Pastor role is given only when the workflow's "Also give the tester the
--        Resident Pastor role" box is ticked (__GIVE_RESIDENT_PASTOR__ becomes 'yes'). In the
--        app only the Resident Pastor gives that role; here the database owner does, so it is
--        opt-in, and the workflow is off unless an admin switches it on.
--   K05  The audit trigger logs these grants with no actor (the database owner made them), so
--        nobody could tell who gave them. Each role given also writes an audit row naming the
--        GitHub user and run. sample-data-remove.sql uses those rows to take the roles back.
--   Paul's decision (25 Oct 2026): one test sign-in per role is needed too (admin@ as the
--        Resident Pastor, operations@ as a Team Lead), so the workflow chooses a set of roles:
--        __ROLE_SET__ becomes 'all', 'resident_pastor' or 'team_lead'. "Resident Pastor only"
--        still needs the K02 box ticked.
--   Paul's decision (13 Nov 2026): a test sign-in for every role, so the choice is now any
--        one role (see v_roles below). Still a fixed list checked by the script.
--   K06  The Team Lead role went to Ushers even when Ushers already had a Team Lead, and the
--        one-Team-Lead rule then stopped the whole load. It now goes to the first sample team
--        without one (or is skipped).
do $$
declare
  v_church uuid := (select id from public.churches where slug = 'tec-manchester');
  v_user uuid := (select u.id from auth.users u join public.app_users a on a.id = u.id
                  where lower(u.email) = lower('__TEST_EMAIL__') and a.church_id = v_church);
  v_give_rp boolean := '__GIVE_RESIDENT_PASTOR__' = 'yes';
  -- Which roles: every role, or just one so a single role's view can be checked. Left as
  -- the placeholder (or anything unexpected), it means every role, as before.
  v_set text := case when '__ROLE_SET__' in ('resident_pastor', 'purpose_head', 'gsquad_coordinator', 'operations_lead',
                                             'teci_coordinator', 'team_lead', 'deputy_team_lead', 'pastoral_lead',
                                             'safeguarding_lead',
                                             'newsletter_editor', 'finance') then '__ROLE_SET__' else 'all' end;
  -- The access roles each choice gives (13 Nov 2026: a test sign-in for every role). The
  -- Coordinator and Operations Lead functions are held by a Purpose Head (migration 22), so
  -- those two choices give Purpose Head as well. "all" leaves out Deputy Team Lead: one
  -- sign-in holding every role would see nothing a Deputy alone sees differently.
  -- Migration 42 (2 Dec 2026): nobody holds two of Resident Pastor, G-Squad Coordinator and
  -- Operations Lead, so "all" gives the Coordinator only of those three (test the other two
  -- with their own sign-ins).
  v_roles text[] := case v_set
    when 'all' then array['gsquad_coordinator', 'teci_coordinator', 'pastoral_lead', 'safeguarding_lead',
                          'newsletter_editor', 'finance', 'purpose_head', 'unit_lead']
    when 'team_lead' then array['unit_lead']
    when 'deputy_team_lead' then array['deputy_unit_lead']
    when 'gsquad_coordinator' then array['purpose_head', 'gsquad_coordinator']
    when 'operations_lead' then array['purpose_head', 'operations_lead']
    else array[v_set] end;
  v_unit uuid;
  v_deputy_unit uuid;
  v_purpose uuid := (select purpose_id from public.units where church_id = v_church and name = 'Ushers');
  v_given int;
begin
  if v_user is null then
    raise notice 'No signed-up leader with that email yet: invite them in the app first, then run this again';
    return;
  end if;
  if exists (select 1 from public.church_settings where church_id = v_church and newsletter_live) then
    raise exception 'Sending to members is switched on, so this church is live: no test roles are given';
  end if;
  -- The first sample team (in the order sample-data.sql lists them) with no other Team Lead.
  select u.id into v_unit
  from unnest(array['Ushers','Hospitality','Elevation Priests of Praise (EPOP)','Missions','412 Nation','Maturity'])
       with ordinality t(name, n)
  join public.units u on u.church_id = v_church and u.name = t.name
  where not exists (select 1 from public.role_assignments ra
                    where ra.unit_id = u.id and ra.role = 'unit_lead' and ra.is_active and ra.user_id <> v_user)
    -- SECURITY REVIEW 24 (A02): nor a team this sign-in is already Deputy of (nobody is both).
    and not exists (select 1 from public.role_assignments ra
                    where ra.unit_id = u.id and ra.role = 'deputy_unit_lead' and ra.is_active and ra.user_id = v_user)
  order by t.n limit 1;
  -- A Deputy Team Lead's team: the first sample team this sign-in does not lead (nobody is
  -- both Team Lead and Deputy of one team). Ushers, unless they lead it.
  select u.id into v_deputy_unit
  from unnest(array['Ushers','Hospitality','Elevation Priests of Praise (EPOP)','Missions','412 Nation','Maturity'])
       with ordinality t(name, n)
  join public.units u on u.church_id = v_church and u.name = t.name
  where not exists (select 1 from public.role_assignments ra
                    where ra.unit_id = u.id and ra.role = 'unit_lead' and ra.is_active and ra.user_id = v_user)
  order by t.n limit 1;

  with wanted as (
    select x.r::public.app_role as role, x.p as purpose_id, x.u as unit_id
    from (values ('resident_pastor', null::uuid, null::uuid), ('gsquad_coordinator', null, null),
                 ('operations_lead', null, null), ('teci_coordinator', null, null),
                 ('pastoral_lead', null, null), ('safeguarding_lead', null, null),
                 ('newsletter_editor', null, null), ('finance', null, null),
                 ('purpose_head', v_purpose, null), ('unit_lead', null, v_unit),
                 ('deputy_unit_lead', null, v_deputy_unit)) as x(r, p, u)
    where x.r = any (v_roles)
      and (x.r <> 'resident_pastor' or v_give_rp)
      and (x.r <> 'unit_lead' or v_unit is not null)
      and (x.r <> 'deputy_unit_lead' or v_deputy_unit is not null)
      and (x.r <> 'purpose_head' or v_purpose is not null)
      -- Migration 42: skip a senior role this sign-in can't hold alongside one it already has
      -- (the database would refuse it and stop the whole load).
      and not (x.r in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')
               and exists (select 1 from public.role_assignments ra
                           where ra.user_id = v_user and ra.is_active and ra.role::text <> x.r
                             and ra.role in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')))
      -- Migration 56: one Coordinator and one Operations Lead per church. If someone else holds
      -- it, skip it (the database would refuse it and stop the whole load); the notice says so.
      and not (x.r in ('gsquad_coordinator', 'operations_lead')
               and exists (select 1 from public.role_assignments ra
                           where ra.church_id = v_church and ra.role::text = x.r and ra.is_active
                             and ra.user_id <> v_user))
  ), given as (
    insert into public.role_assignments (church_id, user_id, role, purpose_id, unit_id)
    select v_church, v_user, w.role, w.purpose_id, w.unit_id
    from wanted w
    -- Purpose Head first: the Coordinator and Operations Lead functions need it to be there.
    where not exists (select 1 from public.role_assignments ra
                      where ra.user_id = v_user and ra.role = w.role and ra.is_active)
    order by (w.role = 'purpose_head') desc
    returning id, role
  ), logged as (
    -- Ids and labels only (audit_log never holds personal free text).
    insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
    select v_church, null, 'sample_data_grant', 'role_assignments', g.id,
           jsonb_build_object('role', g.role, 'source', 'supabase/sample-data.sql',
                              'github_user', '__RUN_BY__', 'github_run', '__RUN_ID__')
    from given g
    returning 1
  )
  select count(*) into v_given from logged;
  raise notice 'Gave the test sign-in % leader role(s)%', v_given,
    case when v_give_rp then ', including Resident Pastor' else ' (not Resident Pastor)' end;
  if exists (select 1 from public.role_assignments ra
             where ra.church_id = v_church and ra.is_active and ra.user_id <> v_user
               and ra.role::text = any (v_roles) and ra.role in ('gsquad_coordinator', 'operations_lead')) then
    raise notice 'Someone else already holds the G-Squad Coordinator or Operations Lead role (one at a time), so it was not given';
  end if;
  if v_unit is null then
    raise notice 'Every sample team already has a Team Lead, so the Team Lead role was not given';
  end if;
end $$;

commit;

-- What the workflow log shows (notices from the blocks above may not reach it).
select (select count(*) from public.people where email like '%@g-squad.example') as sample_people,
       (select count(*) from public.projects where description like 'Sample data%') as sample_projects,
       (select count(distinct ra.role) from public.role_assignments ra
          join auth.users u on u.id = ra.user_id
         where lower(u.email) = lower('__TEST_EMAIL__') and ra.is_active) as tester_roles;
