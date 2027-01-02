-- =====================================================================================
-- Automated checks for the schema: church isolation, role scopes, restricted data, and the
-- business rules. Runs on a throwaway local database (see run_tests.sh). Each check records
-- PASS or FAIL in test.results; the script ends by failing if any check failed.
-- Fixture data is fictional.
-- =====================================================================================
\set ON_ERROR_STOP 1
set client_min_messages = warning;

-- ---------- test helpers -------------------------------------------------------------
create schema test;
create table test.results (n serial, name text, ok boolean, detail text);
create table test.ids (name text primary key, id uuid not null);
grant usage on schema test to authenticated, service_role, anon;
grant select, insert on test.results to authenticated, service_role, anon;
grant usage on sequence test.results_n_seq to authenticated, service_role, anon;
grant select on test.ids to authenticated, service_role, anon;

create function test.id(p text) returns uuid language sql stable as $$ select id from test.ids where name = p $$;
-- A day p_days ago, but never before this quarter began. The reports count the current quarter,
-- so a fixture dated simply "two days ago" fell into the last one on the first days of each quarter.
create function test.days_ago(p_days int) returns date language sql stable as
  $$ select greatest(current_date - p_days, date_trunc('quarter', current_date)::date) $$;
create function test.ok(cond boolean, name text) returns void language sql as
  $$ insert into test.results (name, ok) values (name, coalesce(cond, false)) $$;
-- Passes when the statement raises an error.
create function test.throws(stmt text, name text) returns void language plpgsql as $$
begin
  begin
    execute stmt;
  exception when others then
    insert into test.results (name, ok, detail) values (name, true, sqlerrm);
    return;
  end;
  insert into test.results (name, ok, detail) values (name, false, 'no error raised');
end $$;
-- The error a statement raises ('' if it runs). Defined here as well, as migration 56's checks
-- use it before the migration 42 section (which re-creates it unchanged).
create function test.err(stmt text) returns text language plpgsql as $$
begin
  execute stmt; return '';
exception when others then return sqlerrm;
end $$;
-- Passes when the statement runs without error.
create function test.lives(stmt text, name text) returns void language plpgsql as $$
begin
  execute stmt;
  insert into test.results (name, ok) values (name, true);
exception when others then
  insert into test.results (name, ok, detail) values (name, false, sqlerrm);
end $$;
grant execute on all functions in schema test to authenticated, service_role, anon;

-- Sign in as a fixture user (sets the JWT "sub" claim used by auth.uid()).
create function test.login(p text) returns void language sql as
  $$ select set_config('request.jwt.claim.sub', coalesce(test.id(p)::text, ''), false) $$;
-- (Some checks switch user inside a block that already runs as authenticated.)
grant execute on function test.login(text) to authenticated;

-- ---------- fixture (as the database owner: triggers treat this as a system change) ----
do $$
declare
  a uuid := (select id from public.churches where slug = 'tec-manchester');
  b uuid;
begin
  insert into test.ids values ('churchA', a);
  insert into public.churches (name, slug) values ('Other Church', 'other-church') returning id into b;
  insert into public.church_settings (church_id) values (b) on conflict do nothing;   -- created automatically since migration 12
  insert into test.ids values ('churchB', b);
end $$;

-- Migration 53: every leader is a G-Squad member. Test only: an account added during set-up
-- (a system insert) gets its own member record, linked, so role checks see a member.
create or replace function test.link_new_leader() returns trigger language plpgsql as $tl$
declare v uuid;
begin
  if app.is_system() and new.person_id is null then
    insert into public.people (church_id, first_name, surname, date_joined)
    values (new.church_id, 'Leader', new.display_name, current_date - 400) returning id into v;
    update public.app_users set person_id = v where id = new.id;
  end if;
  return null;
end $tl$;
create trigger zz_test_link_new_leader after insert on public.app_users
  for each row execute function test.link_new_leader();

do $$
declare
  a uuid := test.id('churchA');
  b uuid := test.id('churchB');
  u text;
  v uuid;
begin
  -- Leader accounts.
  foreach u in array array['rp','ops','coord','teci','ul_a','ul_b','ph','editor','pastoral','finance','b_ops'] loop
    v := gen_random_uuid();
    insert into auth.users (id, email) values (v, u || '@example.org');
    insert into public.app_users (id, church_id, display_name)
    values (v, case when u = 'b_ops' then b else a end, initcap(u));
    insert into test.ids values (u, v);
  end loop;

  -- Purposes and units.
  insert into public.purposes (church_id, name) values (a, 'Purpose One') returning id into v;  insert into test.ids values ('P1', v);
  insert into public.purposes (church_id, name) values (a, 'Purpose Two') returning id into v;  insert into test.ids values ('P2', v);
  insert into public.units (church_id, purpose_id, name, regular_monthly_need) values (a, test.id('P1'), 'Production', 0) returning id into v; insert into test.ids values ('A1', v);
  insert into public.units (church_id, purpose_id, name, regular_monthly_need) values (a, test.id('P2'), 'Ushering', 0)   returning id into v; insert into test.ids values ('A2', v);
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P2'), 'Hospitality') returning id into v; insert into test.ids values ('A3', v);
  -- Spare units, each given its own Team Lead by a later check (one Team Lead per team).
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P2'), 'Car park') returning id into v; insert into test.ids values ('A4', v);
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P2'), 'Media')    returning id into v; insert into test.ids values ('A5', v);
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P2'), 'Kids')     returning id into v; insert into test.ids values ('A6', v);
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P2'), 'Prayer')   returning id into v; insert into test.ids values ('A7', v);
  insert into public.purposes (church_id, name) values (b, 'B Purpose') returning id into v; insert into test.ids values ('PB', v);
  insert into public.units (church_id, purpose_id, name) values (b, test.id('PB'), 'B Unit') returning id into v; insert into test.ids values ('B1', v);

end $$;

-- Roles.
insert into public.role_assignments (church_id, user_id, role, purpose_id, unit_id)
select test.id('churchA'), test.id(x.u), x.r::public.app_role, x.p, x.un
from (values
  ('rp','resident_pastor', null::uuid, null::uuid),
  ('ops','operations_lead', null, null),
  ('coord','gsquad_coordinator', null, null),
  ('teci','teci_coordinator', null, null),
  ('ul_a','unit_lead', null, test.id('A1')),
  ('ul_b','unit_lead', null, test.id('A2')),
  ('ph','purpose_head', test.id('P1'), null),
  ('editor','newsletter_editor', null, null),
  ('pastoral','pastoral_lead', null, null),
  ('finance','finance', null, null)
) as x(u, r, p, un)
on conflict do nothing;
insert into public.role_assignments (church_id, user_id, role)
values (test.id('churchB'), test.id('b_ops'), 'operations_lead') on conflict do nothing;

-- People: p1 in A1, p2 in A2, p3 in A1 and A2. Fictional names and example.org emails.
do $$
declare a uuid := test.id('churchA'); v uuid;
begin
  insert into public.people (church_id, first_name, surname, email, birth_day, birth_month, celebration_opt_in, date_joined)
  values (a, 'Ada', 'Test', 'ada@example.org', 12, extract(month from current_date + interval '1 month')::int, true, current_date - 400) returning id into v;
  insert into test.ids values ('p1', v);
  insert into public.people (church_id, first_name, surname, email, birth_day, birth_month, celebration_opt_in, date_joined)
  values (a, 'Ben', 'Sample', 'ben@example.org', 3, extract(month from current_date + interval '1 month')::int, false, current_date - 400) returning id into v;
  insert into test.ids values ('p2', v);
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (a, 'Cy', 'Example', 'cy@example.org', current_date - 400) returning id into v;
  insert into test.ids values ('p3', v);
  insert into public.people (church_id, first_name, surname)
  values (test.id('churchB'), 'Bea', 'Elsewhere') returning id into v;
  insert into test.ids values ('pB', v);

  insert into public.unit_memberships (church_id, person_id, unit_id) values
    (a, test.id('p1'), test.id('A1')), (a, test.id('p2'), test.id('A2')),
    (a, test.id('p3'), test.id('A1')), (a, test.id('p3'), test.id('A2'));
  insert into public.unit_memberships (church_id, person_id, unit_id)
  values (test.id('churchB'), test.id('pB'), test.id('B1'));

  insert into public.person_faith (person_id, church_id, water_baptism, water_baptism_date)
  values (test.id('p1'), a, true, date_trunc('month', current_date)::date + 2);
end $$;

-- A month-long Sunday rota project three months ahead, already approved (system change).
insert into public.projects (church_id, level, name, starts_at, ends_at, status, is_sunday_service, owner_user_id)
values (test.id('churchA'), 'church', 'Sunday rota',
        date_trunc('month', current_date) + interval '3 months',
        date_trunc('month', current_date) + interval '4 months' - interval '1 second',
        'approved', true, test.id('ops'));
insert into test.ids select 'rota', id from public.projects where name = 'Sunday rota';
-- SECURITY REVIEW 19 (Z04): it has no service grid, so (like any event) a slot needs a place:
-- A1 is asked for one person, any role, on each day of the month.
insert into public.team_demand (church_id, project_id, unit_id, on_date, slots_needed)
select test.id('churchA'), test.id('rota'), test.id('A1'), d::date, 1
from generate_series(date_trunc('month', current_date) + interval '3 months',
                     date_trunc('month', current_date) + interval '4 months' - interval '1 day', interval '1 day') d;

-- Migration 32: an event is approved only once its run of show is started. The checks below
-- were written before that rule and approve many events, so here every new event starts its
-- run of show at once, as its owner would. The rule itself is checked in section 32, which
-- switches this off. Not for Sundays (create_sunday_service makes theirs) or the Brief.
create function test.auto_run_of_show() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.is_event and not new.is_sunday_service and new.name not like 'The Greatness Brief%' then
    insert into public.service_grids (church_id, project_id, service_date)
    values (new.church_id, new.id, (new.starts_at at time zone 'Europe/London')::date);
  end if;
  return null;
end $$;
create trigger zz_test_auto_run_of_show after insert on public.projects
  for each row execute function test.auto_run_of_show();

-- Migration 33: an event needs a primary focus area to be approved, and each aimed area rated
-- to close. Until section 33 every event gets one at once (rated, so the earlier checks can
-- close it), with the write guards off so the fixture can add a rating to a draft. Section 33
-- switches both back on and checks the rules themselves.
alter table public.project_focus disable trigger project_focus_write_guard;
alter table public.project_focus_review disable trigger project_focus_write_guard;
create function test.auto_focus() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.is_event and not new.is_sunday_service then
    insert into public.project_focus (church_id, project_id, area, is_primary, intended_outcome)
    values (new.church_id, new.id, 'discipleship', true, 'Test fixture');
    insert into public.project_focus_review (church_id, project_id, area, rating)
    values (new.church_id, new.id, 'discipleship', 3);
  end if;
  return null;
end $$;
create trigger zz_test_auto_focus after insert on public.projects
  for each row execute function test.auto_focus();
-- Migration 38: an event or goal-based project serves a goal before it is submitted. Until
-- section 38 every church has an approved church goal for each year, and every new event or
-- goal-based project is linked at once to its start year's (with the link guard off). Section 38
-- switches this off and checks the rules themselves.
insert into public.goals (church_id, goal_year, statement, focus_area, status, approved_at)
select c.id, y, 'Test fixture goal ' || y, 'discipleship', 'approved', now()
from public.churches c cross join generate_series(2025, 2032) y;
alter table public.project_goals disable trigger project_goals_guard;
create function test.auto_goal() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.is_goal or (new.is_event and not new.is_sunday_service) then
    insert into public.project_goals (church_id, project_id, goal_id)
    select new.church_id, new.id, g.id from public.goals g
     where g.church_id = new.church_id and g.unit_id is null and g.statement like 'Test fixture goal%'
       and g.goal_year = extract(year from (new.starts_at at time zone 'Europe/London'))::int;
  end if;
  return null;
end $$;
create trigger zz_test_auto_goal after insert on public.projects
  for each row execute function test.auto_goal();

-- =====================================================================================
-- 1. Church isolation and anonymous access
-- =====================================================================================
select test.login('b_ops');
set role authenticated;
-- Migration 53: plus the leaders' own member records (every leader is a member).
select test.ok((select count(*) from public.people) = 1 + (select count(*) from public.app_users where person_id is not null), 'Other church sees only its own person');
-- Migration 58: plus its own Leadership team.
select test.ok((select count(*) from public.units where not is_leadership) = 1
               and (select count(*) from public.units where is_leadership) = 1, 'Other church sees only its own unit');
select test.ok((select count(*) from public.projects) = 0, 'Other church sees no TEC projects');
select test.throws(format('insert into public.people (church_id, first_name, surname, created_by) values (%L, %L, %L, %L)',
                          test.id('churchA'), 'X', 'Y', test.id('b_ops')),
                   'Other church cannot insert a person into TEC');
select test.throws(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)', test.id('pB'), test.id('A1')),
                   'Composite foreign key stops linking a person to another church''s unit');
reset role;

select test.login('');
set role anon;
select test.throws('select count(*) from public.people', 'Anonymous visitor cannot read people');
select test.throws('select count(*) from public.projects', 'Anonymous visitor cannot read projects');
reset role;

-- =====================================================================================
-- 2. Who sees which people
-- =====================================================================================
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) from public.people) = 2, 'Unit Lead sees only own unit members (p1, p3)');
select test.ok(not exists (select 1 from public.people where id = test.id('p2')), 'Unit Lead cannot see another unit''s member');
reset role;

select test.login('ph'); set role authenticated;
select test.ok((select count(*) from public.people) = 2, 'Purpose Head sees people in units of their purpose');
reset role;

select test.login('editor'); set role authenticated;
select test.ok((select count(*) from public.people) = 0, 'Newsletter editor sees no contact details');
reset role;

select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.people) = 3 + (select count(*) from public.app_users where person_id is not null), 'Operations Lead sees every TEC member');
reset role;

-- =====================================================================================
-- 3. Faith fields
-- =====================================================================================
select test.login('ul_a'); set role authenticated;
select test.ok((select water_baptism from public.get_person_faith(test.id('p1'))), 'Unit Lead reads faith fields of own member');
select test.throws(format('select * from public.get_person_faith(%L)', test.id('p2')), 'Unit Lead cannot read faith fields outside own unit');
reset role;

select test.login('ops'); set role authenticated;
select test.throws(format('select * from public.get_person_faith(%L)', test.id('p1')), 'Operations Lead cannot read faith fields');
select test.throws(format('select public.set_person_faith(%L, null, true, null, false, null, false, null)', test.id('p2')),
                   'Operations Lead cannot write faith fields');
reset role;

select test.login('rp'); set role authenticated;
select test.throws('select count(*) from public.person_faith', 'No one reads the faith table directly');
reset role;

-- Decision of 23 Oct 2026 (migration 16): faith fields are recorded by the G-Squad Coordinator
-- and the person's Team Lead only; the TECi Coordinator and Resident Pastor read them.
select test.login('teci'); set role authenticated;
select test.throws(format('select public.set_person_faith(%L, null, true, null, false, null, false, null)', test.id('p2')),
                   'M16: TECi Coordinator cannot record faith fields');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format('select public.set_person_faith(%L, %L, false, null, true, %L, false, null)',
                         test.id('p2'), current_date - 30, date_trunc('month', current_date)::date + 1),
                  'G-Squad Coordinator records faith fields');
reset role;

select test.ok(exists (select 1 from public.audit_log where action = 'view_faith' and record_id = test.id('p1')),
               'Every faith-field read is in the audit log');

select test.login('editor'); set role authenticated;
select test.ok((select water_baptisms from public.baptism_counts(current_date)) = 1, 'Editors get baptism counts, never names');
reset role;

-- =====================================================================================
-- 4. Pastoral notes and one-to-ones
-- =====================================================================================
select test.login('pastoral'); set role authenticated;
select test.lives(format('select public.add_pastoral_note(%L, %L)', test.id('p1'), 'Check-in held.'),
                  'Pastoral lead writes a note');
select test.ok((select count(*) from public.get_pastoral_notes(test.id('p1'))) = 1, 'Pastoral lead reads notes through the logged function');
select test.throws('select count(*) from public.pastoral_notes', 'Pastoral notes cannot be read directly');
reset role;

select test.login('ul_a'); set role authenticated;
select test.throws(format('select * from public.get_pastoral_notes(%L)', test.id('p1')), 'Unit Lead cannot read pastoral notes');
select test.lives(format('insert into public.one_to_ones (person_id, unit_id, quarter_start, held_on, feeling) values (%L, %L, %L, %L, %L)',
                         test.id('p1'), test.id('A1'), date_trunc('quarter', current_date)::date, current_date, 'doing_well'),
                  'Unit Lead records a one-to-one for own member');
select test.throws(format('insert into public.one_to_ones (person_id, unit_id, quarter_start, held_on, feeling) values (%L, %L, %L, %L, %L)',
                          test.id('p2'), test.id('A1'), date_trunc('quarter', current_date)::date, current_date, 'doing_well'),
                   'Unit Lead cannot record a one-to-one for someone outside the unit');
reset role;

select test.login('coord'); set role authenticated;
select test.ok((select count(*) from public.one_to_ones) = 1, 'G-Squad Coordinator reads one-to-ones');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select count(*) from public.one_to_ones) = 1, 'Purpose Head reads one-to-ones for their units');
reset role;
select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.one_to_ones) = 0, 'Operations Lead cannot read one-to-ones');
reset role;
select test.login('ul_b'); set role authenticated;
select test.ok((select count(*) from public.one_to_ones) = 0, 'Another Unit Lead cannot read them');
reset role;

-- =====================================================================================
-- 5. Assignments: R1 / R2 limit with override, R10 holidays, own-unit rule
-- =====================================================================================
select test.login('ul_a'); set role authenticated;
do $$
declare d date := (date_trunc('month', current_date) + interval '3 months')::date; s date;
begin
  s := d + ((7 - extract(isodow from d)::int) % 7);   -- first Sunday of that month
  perform test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L,%L,%L,%L)',
                            test.id('rota'), test.id('p1'), test.id('A1'), s), 'Slot 1 of 3');
  perform test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L,%L,%L,%L)',
                            test.id('rota'), test.id('p1'), test.id('A1'), s + 7), 'Slot 2 of 3');
  perform test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L,%L,%L,%L)',
                            test.id('rota'), test.id('p1'), test.id('A1'), s + 14), 'Slot 3 of 3');
  perform test.throws(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L,%L,%L,%L)',
                             test.id('rota'), test.id('p1'), test.id('A1'), s + 21), 'R2: a fourth slot is refused for a Unit Lead');
  perform test.throws(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L,%L,%L,%L)',
                             test.id('rota'), test.id('p2'), test.id('A1'), s), 'Unit Lead cannot assign someone outside the unit');
end $$;
reset role;

select test.login('ops'); set role authenticated;
do $$
declare d date := (date_trunc('month', current_date) + interval '3 months')::date; s date;
begin
  s := d + ((7 - extract(isodow from d)::int) % 7);
  perform test.throws(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L,%L,%L,%L)',
                             test.id('rota'), test.id('p1'), test.id('A1'), s + 21), 'R2: Ops Lead needs a written reason to override');
  perform test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date, override_reason) values (%L,%L,%L,%L,%L)',
                            test.id('rota'), test.id('p1'), test.id('A1'), s + 21, 'Covering a sudden absence'), 'R2: Ops Lead override with reason');
  -- R10 holiday. Holidays are recorded by the Team Lead (migration 16: the Operations Lead no
  -- longer edits member records), so switch to p3's Unit Lead for this one insert.
  perform test.login('ul_a');
  perform test.lives(format('insert into public.holidays (person_id, starts_on, ends_on) values (%L,%L,%L)', test.id('p3'), s, s + 1),
                     'Holiday recorded');
  perform test.login('ops');
  perform test.throws(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L,%L,%L,%L)',
                             test.id('rota'), test.id('p3'), test.id('A1'), s), 'R10: no slot while on holiday');
end $$;
reset role;
select test.ok(exists (select 1 from public.audit_log where action = 'override_limit'), 'R2: override is logged');

-- Personal limit from available hours: 6 hours at 3 hours a slot = 2.
-- (A fixture change as the database owner: sign out first so the guards treat it as system.)
select test.login('nobody');
update public.people set available_hours_month = 6 where id = test.id('p2');
select test.ok(app.personal_limit(test.id('p2')) = 2, 'R10: available hours lower the personal limit');

-- =====================================================================================
-- 6. R3: a third unit needs the G-Squad Coordinator (migration 32; was the Resident Pastor)
-- =====================================================================================
select test.login('ops'); set role authenticated;
insert into public.unit_memberships (person_id, unit_id) values (test.id('p3'), test.id('A3'));
select test.ok((select status from public.unit_memberships where person_id = test.id('p3') and unit_id = test.id('A3')) = 'pending_approval',
               'R3: third unit starts pending approval');
select test.throws(format('update public.unit_memberships set status = %L where person_id = %L and unit_id = %L',
                          'active', test.id('p3'), test.id('A3')), 'R3: Ops Lead cannot approve the third unit');
reset role;
-- Migration 32: the G-Squad Coordinator approves (the Resident Pastor is kept in the loop only).
select test.login('rp'); set role authenticated;
select test.throws(format('update public.unit_memberships set status = %L where person_id = %L and unit_id = %L',
                          'active', test.id('p3'), test.id('A3')), 'R3: the Resident Pastor no longer approves the third unit');
reset role;
select test.login('coord'); set role authenticated;
select public.decide_serving_approval('team',
  (select id from public.unit_memberships where person_id = test.id('p3') and unit_id = test.id('A3')), true);
select test.ok((select status from public.unit_memberships where person_id = test.id('p3') and unit_id = test.id('A3')) = 'active',
               'R3: the G-Squad Coordinator approves the third unit');
reset role;

-- =====================================================================================
-- 7. Projects: approval rules R6, R9, R14, R15, R16
-- =====================================================================================
select test.login('ul_a'); set role authenticated;
insert into public.projects (level, unit_id, name, starts_at, ends_at, status)
values ('unit', test.id('A1'), 'Production training', now() + interval '70 days', now() + interval '70 days 3 hours', 'approved');
select test.ok((select status from public.projects where name = 'Production training') = 'draft', 'A new project is always a draft');
update public.projects set status = 'submitted' where name = 'Production training';
select test.throws($q$update public.projects set status = 'approved' where name = 'Production training'$q$,
                   'Unit Lead cannot approve their own project');
reset role;
-- Demand far beyond capacity (R6).
insert into public.team_demand (church_id, project_id, unit_id, on_date, slots_needed)
select church_id, id, test.id('A1'), (now() + interval '70 days')::date, 50 from public.projects where name = 'Production training';
select test.login('ph'); set role authenticated;
select test.throws($q$update public.projects set status = 'approved' where name = 'Production training'$q$,
                   'R6: shortfall blocks approval without an action');
update public.projects set status = 'approved', shortfall_action = 'recruit' where name = 'Production training';
select test.ok((select status from public.projects where name = 'Production training') = 'approved',
               'R6: Purpose Head approves once an action is recorded');
select test.ok((select approved_by from public.projects where name = 'Production training') = test.id('ph'), 'Approver recorded automatically');
reset role;

-- An event with the High-level Event Planning form.
select test.login('ops'); set role authenticated;
insert into public.projects (level, name, starts_at, ends_at)
values ('church', 'Harvest outreach', now() + interval '70 days', now() + interval '70 days 4 hours');
insert into public.event_plans (project_id, size, complexity)
select id, 'large', 'high' from public.projects where name = 'Harvest outreach';
select test.throws($q$update public.projects set status = 'submitted' where name = 'Harvest outreach'$q$,
                   'R15: High complexity needs a planning committee');
update public.event_plans set has_planning_committee = true where project_id = (select id from public.projects where name = 'Harvest outreach');
update public.projects set status = 'submitted' where name = 'Harvest outreach';
select test.throws($q$update public.event_plans set budget_status = 'approved' where project_id = (select id from public.projects where name = 'Harvest outreach')$q$,
                   'R16: the event owner cannot approve their own budget');
reset role;
select test.login('ops'); set role authenticated;   -- migration 25: church projects are approved by the Operations Lead
select test.throws($q$update public.projects set status = 'approved' where name = 'Harvest outreach'$q$,
                   'R16: approval waits for the budget');
reset role;
-- Migration 64: a budget is approved only with a costed action point behind it.
select test.login('finance'); set role authenticated;
select test.throws($q$update public.event_plans set budget_status = 'approved' where project_id = (select id from public.projects where name = 'Harvest outreach')$q$,
                   'M64: Finance cannot approve a budget with no costed action point');
reset role;
select test.login('ops'); set role authenticated;
insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp)
select church_id, id, 6, 'Hire the marquee', 'cost', 400 from public.projects where name = 'Harvest outreach';
reset role;
select test.login('finance'); set role authenticated;
update public.event_plans set budget_status = 'approved' where project_id = (select id from public.projects where name = 'Harvest outreach');
select test.ok((select budget_decided_by from public.event_plans e join public.projects p on p.id = e.project_id where p.name = 'Harvest outreach') = test.id('finance'),
               'R16: Finance approves the budget, recorded automatically');
select test.throws($q$update public.event_plans set main_attraction = 'x' where project_id = (select id from public.projects where name = 'Harvest outreach')$q$,
                   'Finance can only change the budget');
reset role;
-- R14: move the event to 20 days away; a Large event needs 8 weeks.
select test.login('ops'); set role authenticated;
update public.projects set starts_at = now() + interval '20 days', ends_at = now() + interval '20 days 4 hours' where name = 'Harvest outreach';
reset role;
select test.login('ops'); set role authenticated;   -- migration 25: church projects are approved by the Operations Lead
select test.throws($q$update public.projects set status = 'approved' where name = 'Harvest outreach'$q$,
                   'R14: a Large event needs 8 weeks lead time');
reset role;
select test.login('ops'); set role authenticated;
update public.projects set starts_at = now() + interval '70 days', ends_at = now() + interval '70 days 4 hours' where name = 'Harvest outreach';
reset role;
select test.login('ops'); set role authenticated;   -- migration 25: church projects are approved by the Operations Lead
select test.lives($q$update public.projects set status = 'approved' where name = 'Harvest outreach'$q$, 'The Operations Lead approves the rescheduled church event (their own: allowed, flagged)');
reset role;

-- R9 inputs and the review.
select test.login('ops'); set role authenticated;
insert into public.project_inputs (project_id, title, requested_from_user_id, unit_id, due_on)
select id, 'Volunteer plan', test.id('ul_a'), test.id('A1'), current_date - 1 from public.projects where name = 'Harvest outreach';
select test.ok((select display_status from public.v_project_inputs where title = 'Volunteer plan') = 'overdue', 'R9: overdue the day after the due date');
update public.projects set status = 'in_progress' where name = 'Harvest outreach';
select test.throws($q$update public.projects set status = 'done' where name = 'Harvest outreach'$q$, 'R9: cannot close with a required input outstanding');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws($q$update public.project_inputs set title = 'Changed' where title = 'Volunteer plan'$q$,
                   'The person asked cannot change the request itself');
update public.project_inputs set body = '6 volunteers confirmed', status = 'received' where title = 'Volunteer plan';
reset role;
select test.login('ops'); set role authenticated;
select test.throws($q$update public.projects set status = 'done' where name = 'Harvest outreach'$q$, 'Event cannot close before its review');
update public.event_plans set review_completed_at = now() where project_id = (select id from public.projects where name = 'Harvest outreach');
select test.lives($q$update public.projects set status = 'done' where name = 'Harvest outreach'$q$, 'Event closes once inputs and review are done');
reset role;

-- =====================================================================================
-- 8. R11: Sunday Service Grid
-- =====================================================================================
select test.login('ops'); set role authenticated;
do $$
declare d date := (date_trunc('month', current_date) + interval '3 months')::date; s date;
begin
  s := d + ((7 - extract(isodow from d)::int) % 7);
  insert into public.service_grids (project_id, service_date, theme) values (test.id('rota'), s, 'Relevance');
end $$;
insert into public.service_segments (grid_id, position, title, starts_at, duration_minutes, led_by_unit_id)
select id, 1, 'Pre-service prayer', '10:00', 25, test.id('A1') from public.service_grids where is_sunday;
update public.service_grids set status = 'finalised' where is_sunday;
select test.throws($q$update public.service_grids set status = 'approved' where is_sunday$q$, 'R11: Ops Lead cannot approve the grid');
reset role;
select test.login('rp'); set role authenticated;
update public.service_grids set status = 'approved' where is_sunday;
select test.ok((select status from public.service_grids where is_sunday) = 'approved', 'R11: Resident Pastor approves the grid');
reset role;
select test.login('ops'); set role authenticated;
insert into public.service_segments (grid_id, position, title, starts_at, duration_minutes, led_by_text)
select id, 2, 'Welcome', '10:27', 10, 'Guest host' from public.service_grids where is_sunday;
select test.ok((select version from public.service_grids where is_sunday) = 2 and (select status from public.service_grids where is_sunday) = 'finalised',
               'R11: a later change raises the version and needs re-approval');
select test.ok((select ends_at from public.v_service_segments where position = 1) = '10:25'::time, 'End time worked out from start and duration');
reset role;

-- =====================================================================================
-- 9. Newsletter: R17 approval order, R18 named items, counts only
-- =====================================================================================
select test.login('editor'); set role authenticated;
select test.throws($q$insert into public.projects (level, name, starts_at, ends_at) values ('church', 'x', now(), now())$q$,
                   'Editors cannot create projects');
reset role;
select test.login('ops'); set role authenticated;
insert into public.projects (level, name, starts_at, ends_at)
values ('church', 'The Greatness Brief', date_trunc('month', now()) + interval '1 month', date_trunc('month', now()) + interval '2 months' - interval '1 second');
reset role;
select test.login('editor'); set role authenticated;
-- SECURITY REVIEW 18 (Y06): issues are started only through start_newsletter_issue.
select test.throws($q$insert into public.newsletter_issues (project_id, issue_month, headline, status)
                      select id, (date_trunc('month', now()) + interval '1 month')::date, 'Your finance and the Ministry', 'approved'
                      from public.projects where name = 'The Greatness Brief'$q$,
                   'Y06: editors cannot attach an issue to an existing project');
reset role;
select test.login('');   -- the issue for the checks below (system change)
insert into public.newsletter_issues (church_id, project_id, issue_month, headline)
select church_id, id, (date_trunc('month', now()) + interval '1 month')::date, 'Your finance and the Ministry'
from public.projects where name = 'The Greatness Brief';
select test.ok((select status from public.newsletter_issues) = 'draft', 'A new issue is always a draft');
select test.login('editor'); set role authenticated;
insert into public.newsletter_items (issue_id, kind, body, names_a_person)
select id, 'win', 'We welcomed twins to a family in the church.', true from public.newsletter_issues;
select test.throws($q$update public.newsletter_issues set status = 'awaiting_coordinator'$q$, 'R18: a named item needs agreement first');
update public.newsletter_items set agreement_ticked = true;
update public.newsletter_issues set status = 'awaiting_coordinator';
select test.throws($q$update public.newsletter_issues set status = 'awaiting_pastor'$q$, 'R17: editors cannot approve');
reset role;
select test.login('rp'); set role authenticated;
select test.throws($q$update public.newsletter_issues set status = 'approved'$q$, 'R17: the Resident Pastor cannot approve before the Coordinator');
reset role;
select test.login('coord'); set role authenticated;
-- SECURITY REVIEW 18 (Y01): an approval names the version of the content it approves.
select test.throws($q$update public.newsletter_issues set status = 'awaiting_pastor'$q$, 'Y01: an approval without the content version is refused');
select test.throws($q$update public.newsletter_issues set status = 'awaiting_pastor', approved_version = md5('stale')$q$,
                   'Y01: ... and one for an out-of-date version');
update public.newsletter_issues set status = 'awaiting_pastor', approved_version = public.newsletter_issue_content(id) ->> 'version';
reset role;
select test.login('rp'); set role authenticated;
update public.newsletter_issues set status = 'approved', approved_version = public.newsletter_issue_content(id) ->> 'version';
select test.ok((select status from public.newsletter_issues) = 'approved', 'R17: Coordinator then Resident Pastor approve');
reset role;
select test.login('editor'); set role authenticated;
update public.newsletter_issues set headline = 'A new headline';
select test.ok((select status from public.newsletter_issues) = 'awaiting_coordinator' and
               (select pastor_approved_by from public.newsletter_issues) is null,
               'R17: an edit after approval restarts approval');
select test.throws($q$update public.newsletter_issues set status = 'sent'$q$, 'Only the email job sends');
-- Migration 61: the Brief as cards. Layout names, https-only links, and the new fields are content.
update public.newsletter_issues set layout = array['wins','pastor','gatherings'];
select test.ok((select layout from public.newsletter_issues) = array['wins','pastor','gatherings'], 'M63: editors arrange the cards');
select test.throws($q$update public.newsletter_issues set layout = array['pastor','pastor']$q$, 'M63: a card appears once');
select test.throws($q$update public.newsletter_issues set layout = array['<script>']$q$, 'M63: only known card names');
select test.throws($q$update public.newsletter_issues set layout = array['item:not-an-id']$q$, 'M63: own cards by id only');
select test.throws($q$update public.newsletter_issues set ask_title = 'Go', ask_label = 'Go', ask_url = 'javascript:alert(1)'$q$, 'M63: no javascript: links');
select test.throws($q$update public.newsletter_issues set ask_title = 'Go', ask_label = 'Go', ask_url = 'http://example.org'$q$, 'M63: https links only');
select test.throws($q$update public.newsletter_issues set ask_title = 'Go', ask_label = 'Go', ask_url = 'https://a.org/x y'$q$, 'M63: no spaces in links');
select test.throws($q$update public.newsletter_issues set ask_title = 'Go', ask_label = 'Go'$q$, 'M63: a button needs a link');
select test.throws($q$update public.newsletter_issues set ask_body = 'Words'$q$, 'M63: the ask needs a title');
select test.throws($q$update public.newsletter_issues set layout = '{{pastor,wins},{teams,baptisms}}'$q$, 'Z02: a flat card list only');
select test.throws($q$update public.newsletter_issues set ask_title = 'Go', ask_label = 'Go', ask_url = 'https://a.org/' || chr(160) || 'x'$q$, 'Z01: no non-ASCII characters in links');
select test.throws($q$update public.newsletter_issues set ask_title = 'Go', ask_label = 'Go', ask_url = 'https://tec.org@other.example/'$q$, 'Z06: no @ in links');
select test.throws($q$update public.newsletter_issues set ask_title = ''$q$, 'Z04: no empty ask title');
select test.throws($q$update public.newsletter_issues set ask_title = 'Line one' || chr(10) || 'line two'$q$, 'Z04: one-line fields stay on one line');
update public.newsletter_issues set preheader = 'Pastor''s word and two gatherings', ask_title = 'Join the workshop',
       ask_body = 'Saturday 11am', ask_label = 'Save my place', ask_url = 'https://example.org/workshop';
insert into public.newsletter_items (issue_id, kind, title, body, link_label, link_url)
select id, 'notice', 'Car park', 'Use the side entrance.', 'See the map', 'https://example.org/map' from public.newsletter_issues;
select test.throws($q$insert into public.newsletter_items (issue_id, kind, body, link_label, link_url)
                      select id, 'win', 'A win', 'Read', 'https://example.org' from public.newsletter_issues$q$, 'M63: only own cards carry a button');
select test.ok((select (c -> 'ask' ->> 'url') = 'https://example.org/workshop' and c ->> 'preheader' like 'Pastor%'
                       and c -> 'layout' = '["wins","pastor","gatherings"]'::jsonb
                       and exists (select 1 from jsonb_array_elements(c -> 'items') x where x ->> 'link_url' = 'https://example.org/map')
                from (select public.newsletter_issue_content(id) as c from public.newsletter_issues) q),
               'M63: the content carries the layout, the ask, preview text and card buttons');
reset role;
select test.login('coord'); set role authenticated;
select test.throws($q$update public.newsletter_issues set layout = array['pastor']$q$, 'M63: only editors arrange the cards');
select test.throws($q$update public.newsletter_issues set ask_title = 'Changed'$q$, 'M63: only editors change the ask');
update public.newsletter_issues set status = 'awaiting_pastor', approved_version = public.newsletter_issue_content(id) ->> 'version';
reset role;
select test.login('editor'); set role authenticated;
update public.newsletter_issues set layout = array['pastor','wins'];
select test.ok((select status from public.newsletter_issues) = 'awaiting_coordinator' and
               (select coordinator_approved_by from public.newsletter_issues) is null,
               'M63: moving cards after approval restarts approval');
update public.newsletter_items set names_a_person = true, agreement_ticked = true where title = 'Car park';
select test.throws($q$update public.newsletter_items set names_a_person = false where title = 'Car park'$q$, 'Z05: a named item stays marked');
delete from public.newsletter_items where title = 'Car park';
update public.newsletter_issues set layout = null, preheader = null, ask_title = null, ask_body = null, ask_label = null, ask_url = null;
-- Migration 62: the poll. Two or three short options, no repeats; editors only; it is content.
select test.throws($q$update public.newsletter_issues set poll_question = 'Next month?', poll_options = array['Only one']$q$, 'M62: at least two options');
select test.throws($q$update public.newsletter_issues set poll_question = 'Next month?', poll_options = array['A','B','C','D']$q$, 'M62: at most three options');
select test.throws($q$update public.newsletter_issues set poll_question = 'Next month?', poll_options = array['Prayer','prayer ']$q$, 'M62: no repeated options');
select test.throws($q$update public.newsletter_issues set poll_question = 'Next month?', poll_options = array['A', E'B\nC']$q$, 'M62: options stay on one line');
select test.throws($q$update public.newsletter_issues set poll_options = array['A','B']$q$, 'M62: options need a question');
update public.newsletter_issues set poll_question = 'What should next month cover?',
       poll_options = array['Prayer and fasting','Careers and calling'], layout = array['pastor','poll'];
select test.ok((select c -> 'poll' ->> 'question' = 'What should next month cover?' and c -> 'poll' -> 'options' ->> 1 = 'Careers and calling'
                from (select public.newsletter_issue_content(id) as c from public.newsletter_issues) q),
               'M62: the poll is in the content approvers sign');
select test.throws('select count(*) from public.newsletter_poll_votes', 'M62: editors cannot read who chose what');
select test.throws($q$update public.newsletter_issues set poll_question = 'Next month?', poll_options = array['Prayer', 'Prayer' || chr(8203)]$q$, 'AA04: no invisible characters in options');
select test.lives($q$update public.newsletter_issues set layout = '{}'$q$, 'AA05: every card may be taken out');
update public.newsletter_issues set layout = null;
reset role;
select test.login('coord'); set role authenticated;
select test.throws($q$update public.newsletter_issues set poll_question = 'Changed'$q$, 'M62: only editors change the poll');
reset role;
select test.login('editor'); set role authenticated;
select test.ok((select count(*) from public.newsletter_celebrations((date_trunc('month', now()) + interval '1 month')::date)
                where kind = 'birthday') = 1, 'R18: only opted-in birthdays appear');
select test.ok(public.newsletter_recipient_count() = 3, 'Editors see a recipient count only');
select test.throws('select count(*) from public.newsletter_rsvps', 'Editors cannot read who RSVPed');
select test.throws($q$select public.redeem_email_link('x')$q$, 'Signed-in users cannot redeem email links');
reset role;

-- Email links, as the Edge Function (service role).
insert into public.email_link_tokens (token_hash, church_id, person_id, issue_id, purpose, target_project, expires_at)
select sha256(convert_to('valid-token-0123456789abcdef0123456789', 'UTF8')), test.id('churchA'), test.id('p1'), i.id, 'rsvp', test.id('rota'), now() + interval '30 days'
from public.newsletter_issues i;
insert into public.email_link_tokens (token_hash, church_id, person_id, issue_id, purpose, expires_at)
select sha256(convert_to('expired-token-0123456789abcdef012345678', 'UTF8')), test.id('churchA'), test.id('p1'), i.id, 'unsubscribe', now() - interval '1 day'
from public.newsletter_issues i;
select test.login(''); set role service_role;
select test.ok(public.redeem_email_link('valid-token-0123456789abcdef0123456789') = 'rsvp', 'A valid RSVP link records the RSVP');
select test.ok(public.redeem_email_link('expired-token-0123456789abcdef012345678') = 'invalid', 'An expired link does nothing');
select test.ok(public.redeem_email_link('made-up-token-0123456789abcdef01234567') = 'invalid', 'An unknown link does nothing');
reset role;
select test.ok((select newsletter_subscribed from public.people where id = test.id('p1')), 'Expired unsubscribe link left the subscription alone');

-- =====================================================================================
-- 10. Admin, audit, people's rights
-- =====================================================================================
select test.login('ul_a'); set role authenticated;
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('ul_a'), 'operations_lead'),
                   'A Unit Lead cannot give themselves a role');
update public.church_settings set serving_limit_per_month = 9;
select test.ok((select count(*) from public.audit_log) = 0, 'A Unit Lead cannot read the audit log');
select test.throws(format('update public.people set teci_stage_id = (select id from public.teci_stages where stage_no = 2) where id = %L', test.id('p1')),
                   'Only the TECi Coordinator sets a TECi stage');
reset role;
select test.ok((select serving_limit_per_month from public.church_settings where church_id = test.id('churchA')) = 3,
               'A Unit Lead cannot change church settings');

select test.login('teci'); set role authenticated;
select test.lives(format('update public.people set teci_stage_id = (select id from public.teci_stages where stage_no = 2) where id = %L', test.id('p1')),
                  'TECi Coordinator sets a TECi stage');
select test.throws(format('update public.people set surname = %L where id = %L', 'Changed', test.id('p1')),
                   'TECi Coordinator cannot edit other member details');
reset role;

select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.audit_log) > 0, 'Operations Lead reads the audit log');
select test.throws('delete from public.audit_log', 'No one can delete audit entries');
select test.ok(public.export_person(test.id('p1')) -> 'faith' = 'null'::jsonb, 'Export by the Ops Lead leaves faith fields out');
select test.lives(format('select public.anonymise_person(%L)', test.id('p2')), 'Ops Lead anonymises on request');
reset role;
select test.ok((select first_name = 'Former' and email is null and anonymised_at is not null from public.people where id = test.id('p2')),
               'Anonymised record keeps no personal details');
select test.ok(not exists (select 1 from public.person_faith where person_id = test.id('p2')), 'Anonymising removes faith fields');

select test.login('rp'); set role authenticated;
select test.ok(public.export_person(test.id('p1')) -> 'faith' <> 'null'::jsonb, 'Export by the Resident Pastor includes faith fields');
select test.ok((select count(*) from public.capacity_calendar(extract(year from current_date)::int)) = 84, 'Capacity calendar: 7 units x 12 months');
select test.ok((select count(*) from public.v_engagement) = 3 + (select count(*) from public.app_users where person_id is not null), 'Engagement view works under RLS');
reset role;

select test.ok(app.raise_automatic_flags() >= 0, 'Nightly flag job runs');
select test.ok(app.anonymise_expired_people() >= 0, 'Nightly anonymisation job runs');

-- =====================================================================================
-- 11. Security review fixes (23 Oct 2026). Fnn refers to SECURITY_LOG.md.
-- =====================================================================================

-- F01: role assignments.
select test.login('ops'); set role authenticated;
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('ops'), 'resident_pastor'),
                   'F01: Ops Lead cannot grant themselves Resident Pastor');
select test.throws(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)', test.id('ops'), 'unit_lead', test.id('A2')),
                   'F01: Ops Lead cannot give themselves a Unit Lead role');
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('editor'), 'gsquad_coordinator'),
                   'F01: Ops Lead cannot grant a faith-reading role to someone else');
select test.throws(format('update public.role_assignments set role = %L where user_id = %L', 'resident_pastor', test.id('finance')),
                   'F01: Ops Lead cannot turn an existing role into Resident Pastor');
select test.lives(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)', test.id('finance'), 'unit_lead', test.id('A4')),
                  'F01: Ops Lead still assigns Unit Leads to other people');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('editor'), 'pastoral_lead'),
                  'F01: Resident Pastor grants a faith-reading role');
select test.lives(format('update public.role_assignments set is_active = false where user_id = %L and role = %L', test.id('editor'), 'pastoral_lead'),
                  'F01: Resident Pastor removes it again');
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('rp'), 'pastoral_lead'),
                   'F01: Resident Pastor cannot change their own roles either');
reset role;

-- F02: only the Resident Pastor lets Purpose Heads read pastoral notes.
select test.login('ops'); set role authenticated;
select test.throws('update public.church_settings set purpose_heads_read_pastoral = true',
                   'F02: Ops Lead cannot let Purpose Heads read pastoral notes');
reset role;
select test.login('rp'); set role authenticated;
select test.lives('update public.church_settings set purpose_heads_read_pastoral = true', 'F02: Resident Pastor can change that setting');
select test.throws('update public.church_settings set serving_limit_per_month = 5', 'F02: Resident Pastor cannot change the other settings');
select test.lives('update public.church_settings set purpose_heads_read_pastoral = false', 'F02: Resident Pastor switches it off again');
reset role;

-- F03: the logged reads must run in a read-write transaction on PostgREST.
select test.ok((select bool_and(provolatile = 'v') from pg_proc
                where oid in ('public.get_person_faith(uuid)'::regprocedure, 'public.get_pastoral_notes(uuid)'::regprocedure)),
               'F03: logged faith and pastoral reads are VOLATILE');

-- F04: audit log never names changed faith columns, and the Ops Lead cannot see faith audit rows.
select test.login('coord'); set role authenticated;
select public.set_person_faith(test.id('p1'), current_date - 400, true, date_trunc('month', current_date)::date + 2, true, current_date - 10, false, null);
reset role;
select test.ok((select detail from public.audit_log where table_name = 'person_faith' and action = 'update' order by id desc limit 1) = '{}'::jsonb,
               'F04: a faith-field change is logged without column names');
select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.audit_log where table_name in ('person_faith', 'pastoral_notes') or action in ('view_faith', 'view_pastoral')) = 0,
               'F04: Ops Lead cannot see faith or pastoral audit entries');
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select count(*) from public.audit_log where action = 'view_faith') > 0, 'F04: Resident Pastor sees faith audit entries');
reset role;

-- F05: a Unit Lead cannot pull an arbitrary person into their unit.
select test.login('ul_b'); set role authenticated;
select test.throws(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)', test.id('p1'), test.id('A2')),
                   'F05: Unit Lead cannot add someone else''s member to their unit');
reset role;
select test.login('ul_a'); set role authenticated;
insert into public.people (first_name, surname) values ('Dee', 'Newcomer');
select test.lives(format('insert into public.unit_memberships (person_id, unit_id) select id, %L from public.people where first_name = %L',
                         test.id('A1'), 'Dee'), 'F05: Unit Lead adds a person they entered');
reset role;

-- F06 / F10: R18 re-checked at every approval step; approval stamps cannot be pre-filled.
select test.login('editor'); set role authenticated;
insert into public.newsletter_items (issue_id, kind, body, names_a_person)
select id, 'win', 'A late named item.', true from public.newsletter_issues;
reset role;
select test.login('coord'); set role authenticated;
select test.throws($q$update public.newsletter_issues set status = 'awaiting_pastor'$q$,
                   'F06: an unagreed named item added after submission blocks approval');
reset role;
select test.login('editor'); set role authenticated;
delete from public.newsletter_items where body = 'A late named item.';
reset role;
select test.login('coord'); set role authenticated;
update public.newsletter_issues set status = 'awaiting_pastor', pastor_approved_by = test.id('coord'),
                                   approved_version = public.newsletter_issue_content(id) ->> 'version';
select test.ok((select pastor_approved_by from public.newsletter_issues) is null, 'F10: Coordinator cannot pre-fill the pastor''s approval');
reset role;

-- F07: a membership pending the Resident Pastor's approval does not open faith fields.
select test.login('');   -- fixture set-up below is a system change
do $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email) values (v, 'ul_c@example.org');
  insert into public.app_users (id, church_id, display_name) values (v, test.id('churchA'), 'Ul_c');
  insert into test.ids values ('ul_c', v);
  insert into public.role_assignments (church_id, user_id, role, unit_id) values (test.id('churchA'), v, 'unit_lead', test.id('A3'));
  insert into public.unit_memberships (church_id, person_id, unit_id, status)
  values (test.id('churchA'), test.id('p1'), test.id('A3'), 'pending_approval');
end $$;
select test.login('ul_c'); set role authenticated;
select test.throws(format('select * from public.get_person_faith(%L)', test.id('p1')),
                   'F07: Unit Lead of a pending membership cannot read faith fields');
select test.lives(format('select * from public.get_person_faith(%L)', test.id('p3')),
                  'F07: Unit Lead of an active membership still can');
reset role;

-- F08: anonymous callers are never treated as system changes.
create function test.sys() returns boolean language sql security definer as $$ select app.is_system() $$;
grant execute on function test.sys() to anon, authenticated, service_role;
select test.login(''); set role anon;
select test.ok(not test.sys(), 'F08: an anonymous caller is not a system change');
reset role;
set role service_role;
select test.ok(test.sys(), 'F08: the service role is a system change');
reset role;

-- F09: the anonymising marker cannot be used for ordinary edits.
select test.login('ul_a'); set role authenticated;
select set_config('gsquad.anonymising', 'on', false);
select test.throws(format('update public.people set surname = %L where id = %L', 'Changed', test.id('p1')),
                   'F09: the anonymising marker only allows anonymising');
select set_config('gsquad.anonymising', 'off', false);
reset role;

-- F10: approval records cannot be forged.
select test.login('ops'); set role authenticated;
update public.projects set status = 'in_progress', approved_by = test.id('ops') where id = test.id('rota');
select test.ok((select approved_by from public.projects where id = test.id('rota')) is null,
               'F10: moving a project on keeps the original approval record');
update public.service_grids set approved_by = test.id('ops'), approved_at = now() where is_sunday;
select test.ok((select approved_by from public.service_grids where is_sunday) is null, 'F10: Ops Lead cannot write a grid approver');
reset role;

-- F11: R16, "not needed" with a budget estimate is a budget decision.
select test.login('ops'); set role authenticated;
insert into public.projects (level, name, starts_at, ends_at)
values ('church', 'Budget check', now() + interval '90 days', now() + interval '90 days 2 hours');
select test.throws($q$insert into public.event_plans (project_id, size, complexity, budget_estimate_gbp, budget_status)
                      select id, 'small', 'low', 500, 'not_needed' from public.projects where name = 'Budget check'$q$,
                   'F11: owner cannot mark a costed budget as not needed');
reset role;

-- F12: export log scope is a code, never free text.
select test.login('ops'); set role authenticated;
select test.throws($q$select public.log_export('Export of Ada Test''s record', 1)$q$, 'F12: free-text export scope is refused');
select test.lives($q$select public.log_export('people_unit', 5)$q$, 'F12: a short export code is logged');
reset role;

-- F13: the email-link redeemer refuses any signed-in identity, whatever the grants.
select test.login('ops');
select test.throws($q$select public.redeem_email_link('valid-token-0123456789abcdef0123456789')$q$,
                   'F13: redeem_email_link refuses a signed-in caller even with EXECUTE');
select test.login('');
set role service_role;
select test.ok(public.redeem_email_link('bad token with spaces 0123456789abcdef') = 'invalid', 'F13: malformed tokens are rejected');
reset role;

-- F15: event plan actions are added by the project's manager only.
select test.login('editor'); set role authenticated;
select test.throws(format($q$insert into public.event_plan_actions (project_id, section_no, description, owner_user_id)
                             select id, 1, 'x', %L from public.projects where name = 'Harvest outreach'$q$, test.id('editor')),
                   'F15: anyone else cannot add action points to a project');
reset role;
select test.login('ops'); set role authenticated;
-- (Migration 64, review 75 B04: Harvest outreach has finished by now, and a finished event's
-- action points are fixed, so the check uses a project still open.)
select test.lives($q$insert into public.event_plan_actions (project_id, section_no, description)
                    select id, 1, 'Book venue' from public.projects where name = 'Production training'$q$,
                  'F15: the project manager adds action points');
reset role;

-- F16: a one-to-one cannot move to another unit.
select test.login('');
insert into public.role_assignments (church_id, user_id, role, unit_id) values (test.id('churchA'), test.id('ul_a'), 'unit_lead', test.id('A5'));
select test.login('ul_a'); set role authenticated;
select test.throws(format('update public.one_to_ones set unit_id = %L', test.id('A5')), 'F16: a one-to-one cannot move to another unit');
reset role;

-- F17: input bounds (as the G-Squad Coordinator, who may edit member records).
select test.login('coord'); set role authenticated;
select test.throws(format('update public.people set preferred_times = array_fill(%L::text, array[11]) where id = %L', 'Sunday', test.id('p1')),
                   'F17: preferred_times is bounded');
reset role;
-- Project inputs and service segments are the Operations Lead's to edit.
select test.login('ops'); set role authenticated;
select test.throws($q$update public.project_inputs set link_url = 'https://example.org/a b' where title = 'Volunteer plan'$q$,
                   'F17: link URLs cannot contain spaces');
select test.throws($q$update public.service_segments set sub_points = array_fill('x'::text, array[21])$q$,
                   'F17: sub_points is bounded');
reset role;

-- F18: functions created by later migrations are not executable by anon or PUBLIC by default.
create function public.zz_probe() returns integer language sql as 'select 1';
select test.ok(not has_function_privilege('anon', 'public.zz_probe()', 'execute'), 'F18: a new public function is not open to anon');
drop function public.zz_probe();

-- F14: export holds everything; anonymising wipes free-text override reasons.
select test.login('rp'); set role authenticated;
select test.ok(public.export_person(test.id('p1')) ? 'checkin_flags', 'F14: subject access export includes check-in flags');
reset role;
select test.login('ops'); set role authenticated;
select public.anonymise_person(test.id('p1'));
reset role;
select test.ok(not exists (select 1 from public.assignments where person_id = test.id('p1') and override_reason is not null),
               'F14: anonymising wipes override reasons');

-- =====================================================================================
-- 11. Core values (ASHLIE): reference form, one-to-one reflection, Values in Action (R19, R20)
-- =====================================================================================
select test.login('editor'); set role authenticated;
select test.ok((select count(*) from public.core_values) = 6, 'ASHLIE: the six core values are seeded and readable');
select test.ok((select string_agg(letter, '' order by sort_order) from public.core_values) = 'ASHLIE', 'ASHLIE: values are in order');
reset role;

select test.login('ops'); set role authenticated;
update public.core_values set name = 'Changed' where letter = 'A';
reset role;
select test.ok((select name from public.core_values where letter = 'A') = 'Accountability', 'ASHLIE: only the Resident Pastor edits core values');

-- One-to-one reflection: a value lived out and a value to grow in. (p1 was anonymised by an
-- earlier check, so these use p3, an active member of A1.)
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.one_to_ones (person_id, unit_id, quarter_start, held_on, feeling) values (%L, %L, %L, %L, %L)',
                         test.id('p3'), test.id('A1'), date_trunc('quarter', current_date)::date, current_date, 'thriving'),
                  'ASHLIE: one-to-one for p3');
select test.lives(format('update public.one_to_ones set value_lived_id = (select id from public.core_values where letter = %L), value_lived_note = %L, value_to_grow_id = (select id from public.core_values where letter = %L) where person_id = %L',
                         'S', 'Covered three Sundays at short notice', 'E', test.id('p3')),
                  'ASHLIE: one-to-one records a value lived and a value to grow in');
select test.throws(format('update public.one_to_ones set value_lived_id = null, value_lived_note = %L where person_id = %L', 'A note with no value', test.id('p3')),
                   'ASHLIE: a reflection note needs its value');
reset role;

-- Values in Action recognitions.
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.recognitions (person_id, unit_id, value_id, description, recognised_on, offered_to_newsletter, person_agreed) values (%L, %L, (select id from public.core_values where letter = %L), %L, %L, true, true)',
                         test.id('p3'), test.id('A1'), 'L', 'Stayed after service to help a first-time guest find the reception.', (date_trunc('month', current_date) - interval '10 days')::date),
                  'R19: a Unit Lead recognises a member of their unit');
select test.lives(format('insert into public.recognitions (person_id, unit_id, value_id, description, recognised_on) values (%L, %L, (select id from public.core_values where letter = %L), %L, %L)',
                         test.id('p3'), test.id('A1'), 'A', 'Owned the sound desk checklist every week.', (date_trunc('month', current_date) - interval '12 days')::date),
                  'R19: a recognition can stay private');
select test.ok((select recognised_by from public.recognitions where value_id = (select id from public.core_values where letter = 'L')) = test.id('ul_a'),
               'R19: the author is recorded automatically');
select test.throws(format('insert into public.recognitions (person_id, unit_id, value_id, description) values (%L, %L, (select id from public.core_values where letter = %L), %L)',
                          test.id('p3'), test.id('A2'), 'S', 'Served well.'),
                   'R19: a Unit Lead cannot recognise in another unit');
select test.throws(format('insert into public.recognitions (person_id, unit_id, value_id, description) values (%L, %L, (select id from public.core_values where letter = %L), %L)',
                          test.id('pB'), test.id('A1'), 'S', 'Served well.'),
                   'R19: cannot recognise someone who is not in the unit');
select test.throws(format('insert into public.recognitions (person_id, unit_id, value_id, description, offered_to_newsletter) values (%L, %L, (select id from public.core_values where letter = %L), %L, true)',
                          test.id('p3'), test.id('A1'), 'H', 'Served quietly behind the scenes.'),
                   'R19: cannot offer to the newsletter without the member''s agreement');
select test.throws(format('insert into public.recognitions (person_id, unit_id, value_id, description, recognised_on) values (%L, %L, (select id from public.core_values where letter = %L), %L, %L)',
                          test.id('p3'), test.id('A1'), 'H', 'Not yet happened.', current_date + 7),
                   'R19: recognitions are for service already given');
select test.throws(format('update public.recognitions set person_id = %L', test.id('p1')),
                   'R19: the person on a recognition cannot change');
reset role;

select test.login('ul_b'); set role authenticated;
select test.ok((select count(*) from public.recognitions) = 0, 'R19: another Unit Lead does not see the recognitions');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select count(*) from public.recognitions) = 2, 'R19: the unit''s Purpose Head sees them');
reset role;
select test.login('editor'); set role authenticated;
select test.ok((select count(*) from public.recognitions) = 0, 'R19: editors cannot read recognitions directly');
select test.ok((select count(*) from public.newsletter_recognitions(current_date)) = 1, 'R19: editors get only agreed, offered recognitions');
select test.ok((select display_name from public.newsletter_recognitions(current_date)) = 'Cy E.', 'R19: newsletter shows first name and initial only');
select test.throws($q$select * from public.values_in_action_counts(current_date - 365, current_date)$q$, 'R20: editors cannot run value counts');
reset role;

select test.login('coord'); set role authenticated;
select test.ok((select count(*) from public.values_in_action_counts(current_date - 365, current_date)) = 6, 'R20: counts come back per value, all six');
select test.ok((select sum(recognitions) from public.values_in_action_counts(current_date - 365, current_date)) = 2, 'R20: counts total the recognitions');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws($q$select * from public.values_in_action_counts(current_date - 365, current_date)$q$, 'R20: a Unit Lead cannot count church-wide');
select test.lives(format('select * from public.values_in_action_counts(%L, %L, %L)', current_date - 365, current_date, test.id('A1')), 'R20: a Unit Lead counts their own unit');
reset role;
select test.login('ul_b'); set role authenticated;
select test.throws(format('select * from public.values_in_action_counts(%L, %L, %L)', current_date - 365, current_date, test.id('A1')), 'R20: a Unit Lead cannot count another unit');
reset role;
select test.ok(not exists (select 1 from information_schema.columns where table_schema = 'public' and column_name ilike '%score%'),
               'R20: no score or rating column anywhere');

-- People's rights.
select test.login('ops'); set role authenticated;
select test.ok(jsonb_array_length(public.export_person(test.id('p3')) -> 'recognitions') = 2, 'Export includes recognitions');
select test.lives(format('select public.anonymise_person(%L)', test.id('p3')), 'Anonymise a recognised member');
reset role;
select test.ok(not exists (select 1 from public.recognitions where person_id = test.id('p3')), 'Anonymising removes recognitions');

-- Security review 2 (G01 to G05, see SECURITY_LOG.md). p1 to p3 are anonymised by now, so add
-- p4, an active member of A1 (as the database owner: a system change).
select test.login('');
do $$
declare v uuid;
begin
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Dee', 'Fixture', 'dee@example.org', current_date - 200) returning id into v;
  insert into test.ids values ('p4', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
end $$;

-- G02: a leader cannot recognise themselves (link ul_a's account to p4 for this check only).
select test.login('');
update public.app_users set person_id = test.id('p4') where id = test.id('ul_a');
select test.login('ul_a'); set role authenticated;
select test.throws(format('insert into public.recognitions (person_id, unit_id, value_id, description, recognised_on) values (%L, %L, (select id from public.core_values where letter = %L), %L, %L)',
                          test.id('p4'), test.id('A1'), 'S', 'Recognising myself.', current_date - 1),
                   'G02: a leader cannot recognise themselves');
reset role; select test.login('');
update public.app_users set person_id = (select id from public.people where first_name = 'Leader' and surname = 'Ul_A') where id = test.id('ul_a');  -- migration 53: leaders stay linked

-- G03: a retired value cannot be used for a new recognition.
update public.core_values set is_active = false where letter = 'H';
select test.login('ul_a'); set role authenticated;
select test.throws(format('insert into public.recognitions (person_id, unit_id, value_id, description, recognised_on) values (%L, %L, (select id from public.core_values where letter = %L), %L, %L)',
                          test.id('p4'), test.id('A1'), 'H', 'Tagged with a retired value.', current_date - 1),
                   'G03: a recognition needs a current core value');
reset role; select test.login('');
update public.core_values set is_active = true where letter = 'H';

-- G01: withdrawing agreement does not depend on the author still holding a unit role.
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.recognitions (person_id, unit_id, value_id, description, recognised_on, offered_to_newsletter, offered_to_meeting, person_agreed) values (%L, %L, (select id from public.core_values where letter = %L), %L, %L, true, true, true)',
                         test.id('p4'), test.id('A1'), 'S', 'Set up the stage in the rain.', (date_trunc('month', current_date) - interval '5 days')::date),
                  'G01: recognition for p4, offered with agreement');
reset role; select test.login('');
insert into test.ids select 'rec4', id from public.recognitions where person_id = test.id('p4') and description = 'Set up the stage in the rain.';
select test.login('editor'); set role authenticated;
select test.ok((select count(*) from public.newsletter_recognitions(current_date)) = 1, 'G01: offered recognition reaches the newsletter feed');
select test.throws(format('select public.withdraw_recognition_sharing(%L)', test.id('rec4')), 'G01: an editor cannot withdraw sharing');
reset role;
select test.login('ul_b'); set role authenticated;
select test.throws(format('select public.withdraw_recognition_sharing(%L)', test.id('rec4')), 'G01: a lead of another unit cannot withdraw sharing');
reset role;
select test.login('b_ops'); set role authenticated;
select test.throws(format('select public.withdraw_recognition_sharing(%L)', test.id('rec4')), 'G01: another church cannot withdraw sharing');
reset role;
-- The author loses the Unit Lead role, so can no longer edit, but can still withdraw sharing.
select test.login('');
update public.role_assignments set is_active = false where user_id = test.id('ul_a') and role = 'unit_lead';
select test.login('ul_a'); set role authenticated;
select test.throws(format('update public.recognitions set description = %L where id = %L', 'Edited after leaving the role.', test.id('rec4')),
                   'G01: a former Unit Lead cannot edit their recognition');
select test.lives(format('select public.withdraw_recognition_sharing(%L)', test.id('rec4')), 'G01: a former Unit Lead can still withdraw sharing');
reset role; select test.login('');
update public.role_assignments set is_active = true where user_id = test.id('ul_a') and role = 'unit_lead';
select test.ok((select not (offered_to_newsletter or offered_to_meeting or person_agreed) from public.recognitions where id = test.id('rec4')),
               'G01: withdrawing clears agreement and both offers');
select test.login('editor'); set role authenticated;
select test.ok((select count(*) from public.newsletter_recognitions(current_date)) = 0, 'G01: a withdrawn recognition leaves the newsletter feed');
reset role;
-- The unit's Purpose Head (not the author) can also withdraw.
select test.login('');
update public.recognitions set offered_to_meeting = true, person_agreed = true where id = test.id('rec4');
select test.login('ph'); set role authenticated;
select test.lives(format('select public.withdraw_recognition_sharing(%L)', test.id('rec4')), 'G01: the unit''s Purpose Head can withdraw sharing');
reset role;
select test.ok((select not person_agreed from public.recognitions where id = test.id('rec4')), 'G01: Purpose Head withdrawal took effect');

-- G04: changes to recognitions (including the agreement tick) are audited, without values.
select test.ok(exists (select 1 from public.audit_log where table_name = 'recognitions' and record_id = test.id('rec4')
                       and action = 'update' and detail -> 'columns' ? 'person_agreed'),
               'G04: changes to agreement are audited by column name');
select test.ok(not exists (select 1 from public.audit_log where table_name = 'recognitions' and detail::text ilike '%stage in the rain%'),
               'G04: the audit log never holds recognition text');

-- G05: only the editable columns can be updated through the API.
select test.login('ul_a'); set role authenticated;
select test.throws(format('update public.recognitions set created_at = now() - interval %L where id = %L', '1 year', test.id('rec4')),
                   'G05: created_at cannot be rewritten');
select test.lives(format('update public.recognitions set description = %L where id = %L', 'Set up the stage in heavy rain.', test.id('rec4')),
                  'G05: the author can still edit the wording');
reset role;

-- =====================================================================================
-- 12. Recognition retention (12 months, decision of 23 Oct 2026)
-- =====================================================================================
insert into public.recognitions (church_id, person_id, unit_id, value_id, description, recognised_on, recognised_by)
select test.id('churchA'), test.id('p4'), test.id('A1'), v.id, 'Old recognition, past retention.', current_date - interval '13 months', test.id('ul_a')
from public.core_values v where v.letter = 'I';
insert into public.recognitions (church_id, person_id, unit_id, value_id, description, recognised_on, recognised_by)
select test.id('churchA'), test.id('p4'), test.id('A1'), v.id, 'Recent recognition, within retention.', current_date - interval '11 months', test.id('ul_a')
from public.core_values v where v.letter = 'I';
select test.ok((select recognition_retention_months from public.church_settings where church_id = test.id('churchA')) = 12,
               'Retention: recognitions are kept 12 months by default');
select app.housekeeping();
select test.ok(not exists (select 1 from public.recognitions where description = 'Old recognition, past retention.'),
               'Retention: housekeeping deletes recognitions older than 12 months');
select test.ok(exists (select 1 from public.recognitions where description = 'Recent recognition, within retention.'),
               'Retention: housekeeping keeps recognitions within 12 months');
select test.login('ul_a'); set role authenticated;
select test.throws('select app.housekeeping()', 'Retention: signed-in users cannot run the housekeeping job');
reset role;

-- Security review 3 (H01 to H03, see SECURITY_LOG.md).
select test.ok(not has_function_privilege('anon', 'app.housekeeping()', 'execute')
               and not has_function_privilege('authenticated', 'app.housekeeping()', 'execute')
               and has_function_privilege('service_role', 'app.housekeeping()', 'execute'),
               'Retention: only the service role (and the owner, for pg_cron) can run housekeeping');

-- Who can change the period. Only the Operations Lead, within 6 to 36 months (H02), audited.
select test.login('ops'); set role authenticated;
select test.throws(format('update public.church_settings set recognition_retention_months = 5 where church_id = %L', test.id('churchA')),
                   'H02: retention below 6 months is refused');
select test.throws(format('update public.church_settings set recognition_retention_months = 37 where church_id = %L', test.id('churchA')),
                   'H02: retention above 36 months is refused');
select test.lives(format('update public.church_settings set recognition_retention_months = 24 where church_id = %L', test.id('churchA')),
                  'Retention: the Operations Lead can change the period');
reset role;
select test.ok((select recognition_retention_months from public.church_settings where church_id = test.id('churchA')) = 24,
               'Retention: the Operations Lead''s change took effect');
select test.ok(exists (select 1 from public.audit_log where table_name = 'church_settings' and actor_id = test.id('ops')
                       and detail -> 'columns' ? 'recognition_retention_months'),
               'Retention: a change to the period is audited with who made it');
select test.login('rp'); set role authenticated;
select test.throws(format('update public.church_settings set recognition_retention_months = 6 where church_id = %L', test.id('churchA')),
                   'Retention: the Resident Pastor cannot change the period');
reset role;
select test.login('ul_a'); set role authenticated;
update public.church_settings set recognition_retention_months = 6 where church_id = test.id('churchA');
reset role;
select test.login('b_ops'); set role authenticated;
update public.church_settings set recognition_retention_months = 6 where church_id = test.id('churchA');
reset role;
select test.ok((select recognition_retention_months from public.church_settings where church_id = test.id('churchA')) = 24,
               'Retention: a Unit Lead or another church''s Operations Lead cannot change the period');
select test.login('ops'); set role authenticated;
update public.church_settings set recognition_retention_months = 12 where church_id = test.id('churchA');
reset role;

-- H01: the date of service cannot be moved after the day the recognition was written.
select test.login('');
do $$
declare v uuid;
begin
  insert into public.recognitions (church_id, person_id, unit_id, value_id, description, recognised_on, recognised_by, created_at)
  select test.id('churchA'), test.id('p4'), test.id('A1'), cv.id, 'Written long ago.', current_date - 400, test.id('ul_a'), now() - interval '400 days'
  from public.core_values cv where cv.letter = 'L' returning id into v;
  insert into test.ids values ('rec_old', v);
end $$;
select test.login('ul_a'); set role authenticated;
select test.throws(format('update public.recognitions set recognised_on = current_date where id = %L', test.id('rec_old')),
                   'H01: an author cannot move the date of service forward to keep a recognition');
select test.lives(format('update public.recognitions set recognised_on = current_date - 401 where id = %L', test.id('rec_old')),
                  'H01: an author can still correct the date to an earlier day');
reset role;

-- Boundary: exactly 12 months old is kept until the next night; one day more is deleted, and
-- the job's delete is audited with no actor and no text.
select test.login('');
do $$
declare v uuid;
begin
  insert into public.recognitions (church_id, person_id, unit_id, value_id, description, recognised_on, recognised_by)
  select test.id('churchA'), test.id('p4'), test.id('A1'), cv.id, 'Exactly twelve months.', (current_date - interval '12 months')::date, test.id('ul_a')
  from public.core_values cv where cv.letter = 'L';
  insert into public.recognitions (church_id, person_id, unit_id, value_id, description, recognised_on, recognised_by)
  select test.id('churchA'), test.id('p4'), test.id('A1'), cv.id, 'Twelve months and a day.', (current_date - interval '12 months')::date - 1, test.id('ul_a')
  from public.core_values cv where cv.letter = 'L' returning id into v;
  insert into test.ids values ('rec_boundary', v);
end $$;

-- H03: a church with no settings row still has its recognitions purged (12-month default).
do $$
declare b uuid := test.id('churchB'); v uuid;
begin
  -- Unit B1 exists from the fixture; church B has no core values yet.
  insert into public.core_values (church_id, letter, name, behaviour, sort_order) values (b, 'S', 'Service', 'We serve.', 1) returning id into v;
  insert into test.ids values ('Bval', v);
  insert into public.people (church_id, first_name, surname, date_joined) values (b, 'Bea', 'Fixture', current_date - 800) returning id into v;
  insert into test.ids values ('pB_ret', v);
  insert into public.recognitions (church_id, person_id, unit_id, value_id, description, recognised_on, recognised_by)
  values (b, test.id('pB_ret'), test.id('B1'), test.id('Bval'), 'Other church, past retention.', current_date - 500, test.id('b_ops'));
  -- Simulates a church left without a row (before migration 12, or removed by hand); the
  -- church_settings_keep guard (I01) now refuses this, so it is switched off just for the setup.
  alter table public.church_settings disable trigger church_settings_keep;
  delete from public.church_settings where church_id = b;
  alter table public.church_settings enable trigger church_settings_keep;
end $$;

select app.housekeeping();
select test.ok(not exists (select 1 from public.recognitions where id = test.id('rec_old')),
               'H01: the corrected recognition is deleted when its time is up');
select test.ok(exists (select 1 from public.recognitions where description = 'Exactly twelve months.'),
               'Retention: a recognition exactly 12 months old is kept until the next night');
select test.ok(not exists (select 1 from public.recognitions where id = test.id('rec_boundary')),
               'Retention: a recognition 12 months and a day old is deleted');
select test.ok(exists (select 1 from public.audit_log where table_name = 'recognitions' and record_id = test.id('rec_boundary')
                       and action = 'delete' and actor_id is null),
               'Retention: the job''s deletions are audited (no actor)');
select test.ok(not exists (select 1 from public.audit_log where table_name = 'recognitions' and detail::text ilike '%twelve months%'),
               'Retention: the deletion audit holds no recognition text');
select test.ok(not exists (select 1 from public.recognitions where description = 'Other church, past retention.'),
               'H03: recognitions are purged even when a church has no settings row');
insert into public.church_settings (church_id) values (test.id('churchB'));

select test.ok((select labels ->> 'g_squad' from public.church_settings where church_id = test.id('churchA')) = 'G-Squad',
               'Seed sets the church''s labels on its settings row');
insert into public.churches (name, slug) values ('Third Church', 'third-church');
select test.ok(exists (select 1 from public.church_settings s join public.churches c on c.id = s.church_id where c.slug = 'third-church'),
               'A new church gets its settings row automatically, so nightly jobs cover it');

-- Security review 4 (I01 to I03, see SECURITY_LOG.md).
select test.ok(exists (select 1 from public.audit_log a join public.churches c on c.id = a.church_id
                       where c.slug = 'third-church' and a.table_name = 'church_settings' and a.action = 'insert' and a.actor_id is null),
               'Settings: the automatic settings row is audited (no actor)');
select test.ok(not has_function_privilege('anon', 'app.church_settings_default()', 'execute')
               and not has_function_privilege('authenticated', 'app.church_settings_default()', 'execute')
               and not has_function_privilege('anon', 'app.church_settings_keep()', 'execute')
               and not has_function_privilege('authenticated', 'app.church_settings_keep()', 'execute'),
               'Settings: API roles cannot call the settings trigger functions');
select test.login('ops'); set role authenticated;
select test.throws($q$insert into public.churches (name, slug) values ('Rogue Church', 'rogue-church')$q$,
                   'Settings: signed-in users cannot create churches (so cannot fire the settings trigger)');
delete from public.church_settings where church_id = test.id('churchA');
reset role;
select test.ok(exists (select 1 from public.church_settings where church_id = test.id('churchA')),
               'I01: the Operations Lead cannot delete the settings row');
select test.throws(format('delete from public.church_settings where church_id = %L', test.id('churchA')),
                   'I01: even the service role cannot delete a church''s settings row');
-- Migration 22: a new church starts with its default team roles; removing a church is an
-- admin (service role) job that clears its reference lists first.
select test.login('nobody');
delete from public.church_roles where church_id = (select id from public.churches where slug = 'third-church');
delete from public.units where church_id = (select id from public.churches where slug = 'third-church');   -- migration 58: its Leadership team
select test.lives($q$delete from public.churches where slug = 'third-church'$q$,
                  'I01/I04: a church can still be deleted, and its settings row goes with it (cascade)');
select test.ok(not exists (select 1 from public.church_settings s where not exists (select 1 from public.churches c where c.id = s.church_id)),
               'I01: no settings row is left without its church');
select test.ok(not exists (select 1 from public.churches c where not exists (select 1 from public.church_settings s where s.church_id = c.id)),
               'I01: every church has a settings row');

-- I02: a leaver in a church with no settings row is still anonymised (12-month default).
do $$
declare c uuid; v uuid;
begin
  insert into public.churches (name, slug) values ('Fourth Church', 'fourth-church') returning id into c;
  alter table public.church_settings disable trigger church_settings_keep;
  delete from public.church_settings where church_id = c;
  alter table public.church_settings enable trigger church_settings_keep;
  insert into public.people (church_id, first_name, surname, date_joined, status, date_left)
  values (c, 'Dee', 'Leaver', current_date - 900, 'left', current_date - 400) returning id into v;
  insert into test.ids values ('pD_left', v);
  insert into public.people (church_id, first_name, surname, date_joined, status, date_left)
  values (c, 'Eve', 'Recent', current_date - 900, 'left', current_date - 300) returning id into v;
  insert into test.ids values ('pD_recent', v);
end $$;
select app.anonymise_expired_people();
select test.ok((select anonymised_at is not null and surname = 'member' from public.people where id = test.id('pD_left')),
               'I02: anonymisation covers a church with no settings row (left over 12 months ago)');
select test.ok((select anonymised_at is null from public.people where id = test.id('pD_recent')),
               'I02: the 12-month default keeps a leaver of 10 months');
select test.ok(not has_function_privilege('anon', 'app.anonymise_expired_people()', 'execute')
               and not has_function_privilege('authenticated', 'app.anonymise_expired_people()', 'execute')
               and has_function_privilege('service_role', 'app.anonymise_expired_people()', 'execute'),
               'I02: only the service role (and the owner, for pg_cron) can run anonymisation');

-- I03: re-running the seed keeps labels the church has changed.
update public.church_settings set labels = '{"g_squad":"Our Team"}' where church_id = test.id('churchA');
insert into public.church_settings (church_id, labels)
values (test.id('churchA'), '{"g_squad":"G-Squad","unit":"unit","service":"service"}')
on conflict (church_id) do update set labels = excluded.labels
  where public.church_settings.labels = '{}'::jsonb;
select test.ok((select labels ->> 'g_squad' from public.church_settings where church_id = test.id('churchA')) = 'Our Team',
               'I03: re-running the seed does not overwrite the church''s own labels');

-- =====================================================================================
-- Slice 1 (migration 13): the G-Squad Coordinator invites leaders, within the F01 limits
-- =====================================================================================
-- A newly invited leader: Supabase Auth creates the auth.users row (the Edge Function does this
-- with the service role); the inviter then adds the app account and roles as themselves.
do $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email) values (v, 'new.lead@example.org');
  insert into test.ids values ('newlead', v);
end $$;

select test.login('coord'); set role authenticated;
select test.lives(format('insert into public.app_users (id, display_name) values (%L, %L)', test.id('newlead'), 'New Lead'),
                  'S1: Coordinator adds an invited leader''s account');
select test.ok((select church_id from public.app_users where id = test.id('newlead')) = test.id('churchA'),
               'S1: the new account joins the inviter''s church automatically');
-- Migration 53: link the new leader to a member record (as the Coordinator would on Leaders).
reset role; select test.login('');
insert into public.people (church_id, first_name, surname, date_joined) values (test.id('churchA'), 'Leader', 'Newlead', current_date - 400);
update public.app_users set person_id = (select id from public.people where surname = 'Newlead') where id = test.id('newlead');
select test.login('coord'); set role authenticated;
select test.lives(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)',
                         test.id('newlead'), 'unit_lead', test.id('A6')),
                  'S1: Coordinator makes the new leader a Unit Lead');
-- Migration 18: the Coordinator now gives and removes senior roles, except the Resident Pastor role.
select test.lives(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('newlead'), 'pastoral_lead'),
                  'M18: Coordinator gives a senior role');
select test.lives(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('newlead'), 'pastoral_lead'),
                  'M18: Coordinator removes a senior role');
-- Migration 22: the Operations Lead function is held by a Purpose Head or the Resident Pastor.
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('newlead'), 'operations_lead'),
                   'M22: Operations Lead cannot be given to someone who is not a Purpose Head');
select test.lives(format('insert into public.role_assignments (user_id, role, purpose_id) values (%L, %L, %L)', test.id('newlead'), 'purpose_head', test.id('P2')),
                  'M22: Coordinator makes them a Purpose Head first');
-- Migration 55 (review 58 U01): only the Resident Pastor appoints or removes the Operations Lead.
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('newlead'), 'operations_lead'),
                   'U01: the Coordinator cannot give the Operations Lead role');
reset role; select test.login('rp'); set role authenticated;
select test.ok(test.err(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('newlead'), 'operations_lead'))
               like 'There is already an Operations Lead%', 'M56: not while there is already an Operations Lead');
-- Handing over: the current holder's role ends first (test set-up, as the system).
reset role; select test.login('');
update public.role_assignments set is_active = false where user_id = test.id('ops') and role = 'operations_lead';
select test.login('rp'); set role authenticated;
select test.lives(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('newlead'), 'operations_lead'),
                  'U01: the Resident Pastor gives the Operations Lead role');
reset role; select test.login('coord'); set role authenticated;
select test.throws(format('update public.role_assignments set is_active = false where user_id = %L and role = %L', test.id('newlead'), 'purpose_head'),
                   'M22: their last Purpose Head role cannot be removed while they hold the Operations Lead function');
select test.throws(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('newlead'), 'operations_lead'),
                   'U01: the Coordinator cannot remove the Operations Lead role');
reset role; select test.login('rp'); set role authenticated;
select test.lives(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('newlead'), 'operations_lead'),
                  'U01: the Resident Pastor removes it');
reset role; select test.login('');
update public.role_assignments set is_active = true where user_id = test.id('ops') and role = 'operations_lead';
select test.login('rp'); set role authenticated;
reset role; select test.login('coord'); set role authenticated;
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('newlead'), 'resident_pastor'),
                   'M18: Coordinator cannot give the Resident Pastor role');
select test.throws(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('rp'), 'resident_pastor'),
                   'M18: Coordinator cannot remove the Resident Pastor role');
select test.throws(format('delete from public.role_assignments where user_id = %L', test.id('coord')),
                   'S1: Coordinator cannot change their own roles');
select test.ok((select count(distinct user_id) from public.role_assignments) >= 10,
               'S1: Coordinator sees every leader''s roles in their church');
select test.ok(not exists (select 1 from public.role_assignments where user_id = test.id('b_ops')),
               'S1: Coordinator sees no roles from another church');
select test.throws(format('update public.app_users set is_active = false where id = %L', test.id('rp')),
                   'M18: Coordinator cannot switch off the Resident Pastor''s account');
select test.throws(format('update public.app_users set church_id = %L where id = %L', test.id('churchB'), test.id('newlead')),
                   'S1: an account cannot be moved to another church');
select test.lives(format('update public.app_users set display_name = %L where id = %L', 'New Lead (Hospitality)', test.id('newlead')),
                  'S1: Coordinator can rename a leader''s account');
select test.ok((select display_name from public.app_users where id = test.id('newlead')) = 'New Lead (Hospitality)',
               'S1: ... and the new name is saved');
reset role;

select test.login('ops'); set role authenticated;
select test.throws(format('update public.app_users set is_active = false where id = %L', test.id('ops')),
                   'S1: Operations Lead cannot switch off their own account');
select test.throws(format('update public.app_users set is_active = false where id = %L', test.id('coord')),
                   'S1: Operations Lead cannot switch off a senior leader''s account');
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('newlead'), 'operations_lead'),
                   'U01: an Operations Lead cannot give the Operations Lead role (Resident Pastor only, migration 55)');
reset role;

select test.login('coord'); set role authenticated;
select test.lives(format('update public.app_users set is_active = false where id = %L', test.id('newlead')),
                  'S1: Coordinator can switch off a Unit Lead''s account');
select test.ok(not (select is_active from public.app_users where id = test.id('newlead')),
               'S1: ... and the account is really switched off');
reset role;

select test.login('ul_a'); set role authenticated;
select test.throws(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)',
                          test.id('ul_b'), 'unit_lead', test.id('A1')),
                   'S1: a Unit Lead cannot give roles');
reset role;

select test.login('rp'); set role authenticated;
select test.lives(format('update public.app_users set is_active = true where id = %L', test.id('newlead')),
                  'S1: Resident Pastor can switch an account back on');
select test.ok((select is_active from public.app_users where id = test.id('newlead')),
               'S1: ... and the account is really back on');
reset role;

-- =====================================================================================
-- Security review 6 (migration 14): account guard and role-row updates
-- =====================================================================================
-- K02: the Resident Pastor switches off the Pastoral Lead; nobody else may switch them back on
-- (that would hand the Pastoral Lead role back).
select test.login('rp'); set role authenticated;
select test.lives(format('update public.app_users set is_active = false where id = %L', test.id('pastoral')),
                  'K02: Resident Pastor switches off a senior leader''s account');
reset role;
-- (Migration 18: the Coordinator may now do this too, so only the Operations Lead is checked here.)
select test.login('ops'); set role authenticated;
select test.throws(format('update public.app_users set is_active = true where id = %L', test.id('pastoral')),
                   'K02: Operations Lead cannot switch a senior leader''s account back on');
reset role;
select test.ok(not (select is_active from public.app_users where id = test.id('pastoral')),
               'K02: ... and the account stays switched off');
select test.login('rp'); set role authenticated;
select test.lives(format('update public.app_users set is_active = true where id = %L', test.id('pastoral')),
                  'K02: Resident Pastor switches the senior leader''s account back on');
reset role;

-- K03: a Purpose Head is protected while Purpose Heads read pastoral notes.
select test.login('');
update public.church_settings set purpose_heads_read_pastoral = true where church_id = test.id('churchA');
select test.login('ops'); set role authenticated;
select test.throws(format('update public.app_users set is_active = false where id = %L', test.id('ph')),
                   'K03: Operations Lead cannot switch off a Purpose Head who reads pastoral notes');
select test.throws(format('delete from public.app_users where id = %L', test.id('ph')),
                   'K03: ... nor delete that account');
reset role;
select test.login('');
update public.church_settings set purpose_heads_read_pastoral = false where church_id = test.id('churchA');
select test.ok((select is_active from public.app_users where id = test.id('ph')), 'K03: ... and the Purpose Head is still active');

-- K04: nobody re-links their own account to a G-Squad record (G02 self-recognition check).
select test.login('coord'); set role authenticated;
select test.throws(format('update public.app_users set person_id = %L where id = %L', test.id('p1'), test.id('coord')),
                   'K04: Coordinator cannot change the record linked to their own account');
select test.lives(format('update public.app_users set display_name = %L where id = %L', 'Coord', test.id('coord')),
                  'K04: ... but can still rename their own account');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format('update public.app_users set person_id = %L where id = %L', test.id('p2'), test.id('ops')),
                   'K04: Operations Lead cannot change the link on their own account');
reset role;

-- Role rows: an UPDATE is checked like a removal plus a grant.
select test.login('coord'); set role authenticated;
select test.throws(format('update public.role_assignments set role = %L, unit_id = null where user_id = %L and role = %L',
                          'resident_pastor', test.id('ul_b'), 'unit_lead'),
                   'K/M18: Coordinator cannot turn a Unit Lead row into the Resident Pastor role');
select test.throws(format('update public.role_assignments set user_id = %L where user_id = %L and role = %L',
                          test.id('coord'), test.id('finance'), 'finance'),
                   'K: Coordinator cannot move someone''s role row to themselves');
select test.throws(format('update public.role_assignments set is_active = false where user_id = %L and role = %L',
                          test.id('rp'), 'resident_pastor'),
                   'K/M18: Coordinator cannot switch off the Resident Pastor role row');
select test.throws(format('update public.role_assignments set church_id = %L where user_id = %L',
                          test.id('churchB'), test.id('finance')),
                   'K: a role row cannot be moved to another church');
select test.throws(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)',
                          test.id('ul_b'), 'unit_lead', test.id('B1')),
                   'K: a role cannot point at another church''s unit');
reset role;

-- =====================================================================================
-- Slice 1b/1c (migration 15, Review 7): what the member screens do, end to end.
-- =====================================================================================
-- L01: the old app path (INSERT ... RETURNING on people) is refused by people_read.
select test.login('ul_a'); set role authenticated;
select test.throws($q$insert into public.people (first_name, surname) values ('Ret', 'Urning') returning id$q$,
                   'L01: INSERT ... RETURNING on people is refused (why the app uses create_member)');
-- A Unit Lead adds a member to their own unit, with faith fields, in one call.
select test.lives(format($q$select public.create_member(
    jsonb_build_object('first_name', 'Lia', 'surname', 'Newmember', 'email', '  Lia@Example.ORG ', 'phones', jsonb_build_array('07700 900501'),
                       'birth_day', 5, 'birth_month', 6, 'marital_status', 'single',
                       'anniversary_day', 1, 'anniversary_month', 1,
                       'id', %L, 'church_id', %L, 'created_by', %L, 'anonymised_at', now()),
    %L, null, false, null, jsonb_build_object('water_baptism', true, 'water_baptism_date', '2026-01-04'))$q$,
    test.id('p1'), test.id('churchB'), test.id('ops'), test.id('A1')),
  'L01: Unit Lead adds a member, their membership and faith fields to their own unit');
select test.ok((select water_baptism from public.get_person_faith(
                  (select id from public.people where surname = 'Newmember'))),
               'L01: ... and reads back the faith fields (active membership in their unit)');
reset role;
select test.ok((select p.created_by = test.id('ul_a') and p.church_id = test.id('churchA') and p.anonymised_at is null
                       and p.id <> test.id('p1') and p.email = 'lia@example.org'
                       and p.anniversary_day is null and p.status = 'active'
                from public.people p where p.surname = 'Newmember'),
               'L01: id, church, creator and anonymised_at in the payload are ignored; email lower-cased; no anniversary unless married');
select test.ok((select m.status = 'active' and m.unit_id = test.id('A1') from public.unit_memberships m
                join public.people p on p.id = m.person_id where p.surname = 'Newmember'),
               'L01: the membership is in the chosen unit and active');

select test.login('ul_a'); set role authenticated;
select test.throws(format($q$select public.create_member('{"first_name":"Dup","surname":"Email","email":"LIA@example.org","phones":["07700 900502"]}', %L)$q$, test.id('A1')),
                   'L01: an email already recorded (any case) is refused');
select test.throws(format($q$select public.create_member('{"first_name":"Ota","surname":"Atomic","email":"ota@example.org","phones":["07700 900503"]}', %L)$q$, test.id('A2')),
                   'L01: Unit Lead cannot add a member to another unit');
select test.throws(format($q$select public.create_member(jsonb_build_object('first_name','Teci','surname','Atomic','email','teci.atomic@example.org','phones',jsonb_build_array('07700 900504'),'teci_stage_id',%L), %L)$q$,
                          (select id from public.teci_stages where church_id = test.id('churchA') limit 1), test.id('A1')),
                   'L01: Unit Lead cannot set a TECi stage on a new member');
select test.throws(format('update public.people set teci_stage_id = %L where surname = %L',
                          (select id from public.teci_stages where church_id = test.id('churchA') limit 1), 'Newmember'),
                   'L01: Unit Lead cannot set a TECi stage on an existing member');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format($q$select public.create_member('{"first_name":"Fai","surname":"Atomic","email":"fai@example.org","phones":["07700 900505"]}', %L, null, false, null, '{"water_baptism":true}')$q$, test.id('A2')),
                   'L01: Operations Lead cannot record faith fields while adding a member');
select test.lives(format($q$select public.create_member('{"first_name":"Opa","surname":"Added","email":"opa@example.org","phones":["07700 900506"]}', %L)$q$, test.id('A2')),
                  'L01: Operations Lead adds a member to any unit (no faith fields)');
reset role;
select test.login('b_ops'); set role authenticated;
select test.throws(format($q$select public.create_member('{"first_name":"Cross","surname":"Atomic","email":"cross@example.org","phones":["07700 900507"]}', %L)$q$, test.id('A1')),
                   'L01: another church''s Operations Lead cannot add a member to this church''s unit');
reset role;
select test.ok(not exists (select 1 from public.people where surname in ('Atomic', 'Email')),
               'L01: a refused create_member leaves no person behind (one transaction)');

-- My Unit: a Unit Lead changes team role, stage and leader flag in their unit only.
select test.login('ul_a'); set role authenticated;
do $$
declare n int;
begin
  update public.unit_memberships
     set church_role_id = null, is_team_leader = true,
         leadership_stage_id = (select id from public.leadership_stages order by sort_order limit 1)
   where unit_id = test.id('A1') and person_id = (select id from public.people where surname = 'Newmember');
  get diagnostics n = row_count;
  perform test.ok(n = 1, 'My Unit: Unit Lead changes role, stage and leader flag in their own unit');
  update public.unit_memberships set is_team_leader = true where unit_id = test.id('A2');
  get diagnostics n = row_count;
  perform test.ok(n = 0, 'My Unit: Unit Lead cannot change a membership of another unit');
end $$;
select test.ok(not exists (select 1 from public.people where id = test.id('p2')),
               'Members: Unit Lead does not see a member of another unit');
reset role;

-- L02: anonymised records stay closed.
select app.anonymise((select id from public.people where surname = 'Added'));
select test.login('coord'); set role authenticated;
select test.throws(format($q$update public.people set first_name = 'Opa', email = 'opa@example.org' where id = %L$q$,
                          (select id from public.people where anonymised_at is not null and first_name = 'Former' limit 1)),
                   'L02: an anonymised record cannot be filled in again');
select test.throws(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)',
                          (select id from public.people where anonymised_at is not null and first_name = 'Former' limit 1), test.id('A3')),
                   'L02: an anonymised person cannot be added to a unit');
reset role;

-- =====================================================================================
-- Migration 16 (decisions of 23 Oct 2026): who edits member records; Unit Leads see their
-- current units only.
-- =====================================================================================
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$select public.create_member('{"first_name":"Mo","surname":"Mover","email":"mo.mover@example.org","phones":["07700 900508"]}', %L)$q$, test.id('A1')),
                  'M16: a Unit Lead still adds a new member to their own unit');
select test.lives(format($q$update public.people set area = 'M7' where surname = 'Mover'$q$), 'M16: their Team Lead edits the record');
select test.ok((select area from public.people where surname = 'Mover') = 'M7', 'M16: ... and the change is saved');
reset role;

select test.login('coord'); set role authenticated;
select test.lives($q$update public.people set area = 'M8' where surname = 'Mover'$q$, 'M16: the G-Squad Coordinator edits the record');
reset role;
select test.ok((select area from public.people where surname = 'Mover') = 'M8', 'M16: ... and the change is saved');

-- The Resident Pastor and Operations Lead can read the record but their edits change nothing.
select test.login('rp'); set role authenticated;
select test.ok(exists (select 1 from public.people where surname = 'Mover'), 'M16: Resident Pastor can still read the record');
update public.people set area = 'RP' where surname = 'Mover';
reset role;
select test.ok((select area from public.people where surname = 'Mover') = 'M8', 'M16: Resident Pastor cannot edit a member record');
select test.login('ops'); set role authenticated;
update public.people set area = 'OPS' where surname = 'Mover';
reset role;
select test.ok((select area from public.people where surname = 'Mover') = 'M8', 'M16: Operations Lead cannot edit a member record');

-- The TECi Coordinator sets the TECi stage only.
select test.login('teci'); set role authenticated;
select test.lives(format($q$update public.people set teci_stage_id = %L where surname = 'Mover'$q$,
                         (select id from public.teci_stages where church_id = test.id('churchA') and stage_no = 1)),
                  'M16: TECi Coordinator sets the TECi stage');
select test.throws($q$update public.people set area = 'TECI' where surname = 'Mover'$q$,
                   'M16: TECi Coordinator cannot change other fields');
reset role;
select test.login('coord'); set role authenticated;
select test.throws(format($q$update public.people set teci_stage_id = null where surname = 'Mover'$q$),
                   'M16: only the TECi Coordinator changes an existing TECi stage');
reset role;

-- Decision 2: once Mo moves from A1 to A2, A1's Unit Lead no longer sees or edits them.
select test.login('ops'); set role authenticated;
select test.lives($q$update public.unit_memberships set status = 'ended'
                    where person_id = (select id from public.people where surname = 'Mover')$q$,
                  'M16: Operations Lead ends the old membership');
select test.lives(format($q$insert into public.unit_memberships (person_id, unit_id)
                            select id, %L from public.people where surname = 'Mover'$q$, test.id('A2')),
                  'M16: Operations Lead adds them to another unit');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok(not exists (select 1 from public.people where surname = 'Mover'),
               'M16: the old Unit Lead no longer sees someone they entered after they move');
update public.people set area = 'OLD' where surname = 'Mover';
reset role;
select test.ok((select area from public.people where surname = 'Mover') = 'M8', 'M16: ... and cannot edit them');
select test.login('ul_b'); set role authenticated;
select test.ok(exists (select 1 from public.people where surname = 'Mover'), 'M16: the new Unit Lead sees them');
reset role;

-- A Unit Lead cannot pull an existing member of another unit into their own (F05 still holds),
-- even knowing their id (taken here as the owner, since the Unit Lead can no longer see them).
insert into test.ids select 'mover', id from public.people where surname = 'Mover';
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.unit_memberships (person_id, unit_id) values (%L, %L)$q$,
                          test.id('mover'), test.id('A1')),
                   'M16: a Unit Lead cannot add an existing member of another unit');
reset role;

-- =====================================================================================
-- Security review 8 (SECURITY REVIEW FIX Mnn in migration 16).
-- =====================================================================================
-- M01: the old Unit Lead cannot re-open Mo's ended membership of their unit to get them back.
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.unit_memberships set status = 'active' where person_id = %L and unit_id = %L$q$,
                          test.id('mover'), test.id('A1')),
                   'M01: a Unit Lead cannot re-open an ended membership');
select test.ok(not exists (select 1 from public.people where id = test.id('mover')), 'M01: ... and still cannot see them');
reset role;
-- Ending a membership and live-membership changes are still the Unit Lead's.
select test.login('ul_b'); set role authenticated;
select test.lives(format($q$update public.unit_memberships set is_team_leader = true where person_id = %L and unit_id = %L$q$,
                         test.id('mover'), test.id('A2')),
                  'M01: a Unit Lead still changes a live membership of their unit');
reset role;
-- The Operations Lead may bring someone back (as with adding to a unit, F05).
select test.login('ops'); set role authenticated;
select test.lives(format($q$update public.unit_memberships set status = 'active' where person_id = %L and unit_id = %L$q$,
                         test.id('mover'), test.id('A1')),
                  'M01: the Operations Lead can re-open an ended membership');
reset role;
-- ... but not for an anonymised person.
select test.login('nobody');
update public.unit_memberships set status = 'ended', ended_on = current_date
 where person_id = (select id from public.people where anonymised_at is not null and first_name = 'Former' limit 1)
   and status <> 'ended';
insert into test.ids select 'anon_person', id from public.people where anonymised_at is not null and first_name = 'Former' limit 1;
select test.login('ops'); set role authenticated;
select test.throws(format($q$update public.unit_memberships set status = 'active' where person_id = %L$q$, test.id('anon_person')),
                   'M01: an anonymised person''s membership cannot be re-opened');
reset role;

-- M02: no faith fields written onto an anonymised record, even by the G-Squad Coordinator.
select test.login('coord'); set role authenticated;
select test.throws(format('select public.set_person_faith(%L, null, true, null, false, null, false, null)', test.id('anon_person')),
                   'M02: faith fields cannot be recorded on an anonymised record');
reset role;
select test.ok(not exists (select 1 from public.person_faith where person_id = test.id('anon_person')),
               'M02: ... and nothing was written');

-- The TECi route gives no wider edit right to a TECi Coordinator who also leads some other unit.
select test.login('nobody');
insert into public.role_assignments (church_id, user_id, role, unit_id)
values (test.id('churchA'), test.id('teci'), 'unit_lead', test.id('A7'));
select test.login('teci'); set role authenticated;
select test.throws(format($q$update public.people set area = 'TECI2' where id = %L$q$, test.id('mover')),
                   'M16: TECi Coordinator who leads another unit still cannot edit this record');
reset role;
select test.login('nobody');
delete from public.role_assignments where user_id = test.id('teci') and role = 'unit_lead';

-- The Operations Lead adds members but does not record faith fields: the whole add is undone.
select test.login('ops'); set role authenticated;
select test.throws(format($q$select public.create_member('{"first_name":"Fa","surname":"Faithless","email":"fa@example.org","phones":["07700 900509"]}', %L, null, false, null, '{"water_baptism":true}')$q$,
                          test.id('A3')),
                   'M16: the Operations Lead cannot record faith fields when adding a member');
reset role;
select test.ok(not exists (select 1 from public.people where surname = 'Faithless'), 'M16: ... and no half-added member is left');

-- is_new_entry_of_caller: only the caller's OWN entry with no membership ever.
select test.login('ul_a'); set role authenticated;
select test.ok(not app.is_new_entry_of_caller(test.id('mover')), 'M16: someone entered long ago and placed in a unit is not a new entry');
reset role;
select test.login('ul_b'); set role authenticated;
select test.lives(format($q$insert into public.people (id, church_id, first_name, surname) values (%L, %L, 'Or', 'Phan')$q$,
                         '00000000-0000-4000-8000-0000000000f1', test.id('churchA')),
                  'M16: a Unit Lead enters a person directly');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.unit_memberships (person_id, unit_id) values (%L, %L)$q$,
                          '00000000-0000-4000-8000-0000000000f1', test.id('A1')),
                   'M16: another Unit Lead cannot claim that entry');
reset role;

-- Migration 17 (decision of 23 Oct 2026): anonymising ends every unit membership, so a
-- "Former member" no longer appears on the team list.
do $$
declare v uuid;
begin
  insert into public.people (church_id, first_name, surname) values (test.id('churchA'), 'Leaving', 'Soon') returning id into v;
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
  insert into test.ids values ('leaver', v);
end $$;
select test.login('nobody');
select app.anonymise(test.id('leaver'));
select test.ok(not exists (select 1 from public.unit_memberships where person_id = test.id('leaver') and status <> 'ended'),
               'M17: anonymising ends the person''s unit memberships');
select test.ok(not exists (select 1 from public.unit_memberships m join public.people p on p.id = m.person_id
                           where p.anonymised_at is not null and m.status <> 'ended'),
               'M17: no anonymised person has a live unit membership');
select test.login('ul_a'); set role authenticated;
select test.ok(not exists (select 1 from public.unit_memberships where unit_id = test.id('A1') and status <> 'ended'
                           and person_id = test.id('leaver')),
               'M17: the Former member is not on the Unit Lead''s team list');
reset role;

-- Security review 9: the same through the paths used for real, where the triggers on
-- unit_memberships run in full (not the owner/system shortcut above).
do $$
declare v uuid; w uuid;
begin
  insert into public.people (church_id, first_name, surname) values (test.id('churchA'), 'Erasure', 'Request') returning id into v;
  insert into public.unit_memberships (church_id, person_id, unit_id, joined_on) values (test.id('churchA'), v, test.id('A1'), current_date - 30);
  insert into public.unit_memberships (church_id, person_id, unit_id, status) values (test.id('churchA'), v, test.id('A2'), 'pending_approval');
  insert into test.ids values ('erasure', v);
  insert into public.people (church_id, first_name, surname, status, date_joined, date_left)
    values (test.id('churchA'), 'Long', 'Gone', 'left', current_date - 2000, current_date - 800) returning id into w;
  insert into public.unit_memberships (church_id, person_id, unit_id, joined_on) values (test.id('churchA'), w, test.id('A1'), current_date - 2000);
  insert into test.ids values ('longgone', w);
end $$;
select test.ok(not has_function_privilege('authenticated', 'app.anonymise(uuid)', 'execute')
               and not has_function_privilege('anon', 'app.anonymise(uuid)', 'execute'),
               'N01: app.anonymise is not callable by anon or signed-in users');
select test.ok(has_function_privilege('authenticated', 'public.anonymise_person(uuid)', 'execute')
               and not has_function_privilege('anon', 'public.anonymise_person(uuid)', 'execute'),
               'N01: anonymise_person stays open to signed-in users only (it checks the role itself)');
select test.login('ops'); set role authenticated;
select test.throws(format('select app.anonymise(%L)', test.id('erasure')), 'N01: the Ops Lead cannot call app.anonymise directly');
select test.lives(format('select public.anonymise_person(%L)', test.id('erasure')),
                  'N01: the Ops Lead anonymises a member with live and pending memberships');
reset role;
select test.ok((select count(*) = 2 and bool_and(status = 'ended' and ended_on = current_date)
                from public.unit_memberships where person_id = test.id('erasure')),
               'N01: anonymise_person ends active and pending memberships');
select test.ok(exists (select 1 from public.audit_log where action = 'anonymise_request' and record_id = test.id('erasure')),
               'N01: the erasure request is logged');
select test.login('ul_a'); set role authenticated;
select test.ok(not exists (select 1 from public.people where id = test.id('erasure')),
               'N01: the Unit Lead no longer sees the Former member at all');
reset role;
select test.login('nobody');
select app.anonymise_expired_people();
select test.ok((select status = 'ended' and ended_on = current_date - 800
                from public.unit_memberships where person_id = test.id('longgone')),
               'N02: the nightly job ends the membership, dated when the person left');

-- =====================================================================================
-- Migration 18 (decision of 23 Oct 2026): the G-Squad Coordinator has full access, except
-- the Resident Pastor role and account.
-- =====================================================================================
select test.login('coord'); set role authenticated;
select test.lives(format('select * from public.get_pastoral_notes(%L)', test.id('p1')), 'M18: Coordinator reads pastoral notes');
select test.lives(format('select public.add_pastoral_note(%L, %L)', test.id('p4'), 'Checked in after the service.'),
                  'M18: Coordinator adds a pastoral note');
select test.lives($q$update public.units set regular_monthly_need = 3 where name = 'Hospitality'$q$, 'M18: Coordinator edits a unit');
select test.ok((select regular_monthly_need from public.units where name = 'Hospitality' and church_id = test.id('churchA')) = 3,
               'M18: ... and the change is saved');
select test.lives($q$insert into public.purposes (name) values ('Coordinator purpose')$q$, 'M18: Coordinator adds a purpose');
select test.lives($q$update public.teci_stages set description = 'Foundations' where stage_no = 1$q$, 'M18: Coordinator edits a TECi stage');
select test.lives($q$insert into public.project_types (name) values ('Coordinator type')$q$, 'M18: Coordinator adds a project type');
select test.lives('update public.church_settings set serving_limit_per_month = 3', 'M18: Coordinator changes a church setting');
select test.lives('update public.church_settings set purpose_heads_read_pastoral = false', 'M18: Coordinator sets who reads pastoral notes');
select test.lives(format('update public.app_users set is_active = false where id = %L', test.id('pastoral')),
                  'M18: Coordinator switches off a senior leader''s account');
select test.lives(format('update public.app_users set is_active = true where id = %L', test.id('pastoral')),
                  'M18: ... and back on');
select test.throws(format('update public.app_users set is_active = false where id = %L', test.id('coord')),
                   'M18: Coordinator still cannot switch off their own account');
select test.throws(format('delete from public.role_assignments where user_id = %L', test.id('coord')),
                   'M18: Coordinator still cannot change their own roles');
reset role;

-- The Operations Lead's limits are unchanged: no pastoral notes, no senior roles.
select test.login('ops'); set role authenticated;
select test.throws(format('select * from public.get_pastoral_notes(%L)', test.id('p1')), 'M18: Operations Lead still cannot read pastoral notes');
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('finance'), 'pastoral_lead'),
                   'M18: Operations Lead still cannot give a senior role');
reset role;

-- =====================================================================================
-- Security review 10 (migration 18), SECURITY REVIEW FIX P03: the Resident Pastor safeguard
-- against every route tried in the review, the other new rights, the limits that stay, and
-- two Coordinators acting against each other.
-- =====================================================================================
-- Fixture (as the system): a former Resident Pastor whose role row was switched off; a
-- switched-off account that still holds an active Resident Pastor row; a second Coordinator;
-- an open check-in flag.
select test.login('');
do $$
declare v uuid; u text;
begin
  foreach u in array array['oldrp','coord2'] loop
    v := gen_random_uuid();
    insert into auth.users (id, email) values (v, u || '@example.org');
    insert into public.app_users (id, church_id, display_name) values (v, test.id('churchA'), initcap(u));
    insert into test.ids values (u, v);
  end loop;
  insert into public.role_assignments (church_id, user_id, role, is_active)
  values (test.id('churchA'), test.id('finance'), 'resident_pastor', false);
  insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('oldrp'), 'resident_pastor');
  update public.app_users set is_active = false where id = test.id('oldrp');
  -- Migration 56: one Coordinator only, so the second senior account is a Pastoral Lead.
  insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('coord2'), 'pastoral_lead');
  insert into public.checkin_flags (church_id, person_id, source, raised_by) values (test.id('churchA'), test.id('p1'), 'manual', test.id('ops'))
  returning id into v;
  insert into test.ids values ('flag1', v);
end $$;

select test.login('coord'); set role authenticated;
-- The Resident Pastor role and account: every route is refused.
select test.throws(format('update public.role_assignments set is_active = true where user_id = %L and role = %L', test.id('finance'), 'resident_pastor'),
                   'P03: Coordinator cannot switch a former Resident Pastor''s role row back on');
select test.throws(format('update public.app_users set is_active = true where id = %L', test.id('oldrp')),
                   'P03: Coordinator cannot switch on an account that holds the Resident Pastor role');
select test.throws(format('delete from public.app_users where id = %L', test.id('rp')),
                   'P03: Coordinator cannot delete the Resident Pastor''s account');
select test.throws(format('update public.role_assignments set user_id = %L where user_id = %L and role = %L', test.id('teci'), test.id('rp'), 'resident_pastor'),
                   'P03: Coordinator cannot move the Resident Pastor role row to someone else');
select test.throws(format('update public.role_assignments set role = %L where user_id = %L and role = %L', 'resident_pastor', test.id('coord2'), 'pastoral_lead'),
                   'P03: Coordinator cannot turn another senior role into the Resident Pastor role');
-- What stays outside the Coordinator's access.
select test.ok((select count(*) from public.audit_log) = 0, 'P03: Coordinator still cannot read the audit log');
with u as (update public.core_values set name = 'Changed' where letter = 'A' returning 1)
select test.ok(count(*) = 0, 'P03: Coordinator cannot change the ASHLIE core values (Resident Pastor only)') from u;
select test.throws(format('select public.export_person(%L)', test.id('p1')), 'P03: export_person stays with the Operations Lead and Resident Pastor');
select test.throws(format('select public.anonymise_person(%L)', test.id('p1')), 'P03: anonymise_person stays with the Operations Lead');
-- The other new rights.
with u as (update public.checkin_flags set status = 'closed' where id = test.id('flag1') returning closed_by)
select test.ok(count(*) = 1 and bool_and(closed_by = test.id('coord')), 'P03: Coordinator closes a check-in flag (recorded as closer)') from u;
select test.lives($q$insert into public.church_roles (name) values ('Coordinator role')$q$, 'P03: Coordinator adds a team role');
select test.lives($q$insert into public.leadership_stages (sort_order, name) values (49, 'Coordinator stage')$q$, 'P03: Coordinator adds a leadership stage');
select test.lives($q$insert into public.reusable_blocks (name, body) values ('Coordinator block', 'Text')$q$, 'P03: Coordinator adds a reusable block');
reset role;

-- Other roles' limits are unchanged.
select test.login('ops'); set role authenticated;
with u as (update public.checkin_flags set status = 'open' where id = test.id('flag1') returning 1)
select test.ok(count(*) = 0, 'P03: Operations Lead still cannot re-open or close check-in flags') from u;
with u as (update public.teci_stages set description = 'Ops' where stage_no = 1 returning 1)
select test.ok(count(*) = 0, 'P03: Operations Lead still cannot edit TECi stages') from u;
select test.throws(format('update public.app_users set is_active = false where id = %L', test.id('coord2')),
                   'P03: Operations Lead still cannot switch off a senior leader''s account');
reset role;
select test.login('pastoral'); set role authenticated;
with u as (update public.checkin_flags set status = 'open' where id = test.id('flag1') returning 1)
select test.ok(count(*) = 1, 'P03: Pastoral Lead still re-opens and closes check-in flags') from u;
reset role;

-- Migration 56: only one G-Squad Coordinator and one Operations Lead at a time.
select test.login('rp'); set role authenticated;
select test.ok(test.err(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('coord2'), 'gsquad_coordinator'))
               like 'There is already a G-Squad Coordinator%', 'M56: a second G-Squad Coordinator cannot be appointed');
reset role; select test.login('');
select test.ok(test.err(format($q$insert into public.role_assignments (church_id, user_id, role) values (%L, %L, 'gsquad_coordinator')$q$,
                               test.id('churchA'), test.id('coord2'))) like 'There is already a G-Squad Coordinator%',
               'M56: ... not even by a system change');
-- Review 59 V05: moving another church's holder row in is refused too.
select test.ok(test.err(format($q$update public.role_assignments set church_id = %L where church_id = %L and role = 'operations_lead' and is_active$q$,
                               test.id('churchA'), test.id('churchB'))) like 'There is already an Operations Lead%',
               'M56: ... nor by moving an Operations Lead row in from another church');
-- The Resident Pastor can always switch the Coordinator off and on again.
select test.login('rp'); set role authenticated;
select test.lives(format('update public.app_users set is_active = false where id = %L', test.id('coord')),
                  'P03: the Resident Pastor switches off the Coordinator''s account');
reset role;
select test.login('coord'); set role authenticated;
select test.throws(format('select * from public.get_pastoral_notes(%L)', test.id('p1')),
                   'P03: a switched-off Coordinator loses pastoral notes at once');
with u as (delete from public.role_assignments where user_id = test.id('coord2') returning 1)
select test.ok(count(*) = 0, 'P03: a switched-off Coordinator cannot strike back') from u;
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('update public.app_users set is_active = true where id = %L', test.id('coord')),
                  'P03: the Resident Pastor switches the Coordinator back on');
select test.lives(format('delete from public.role_assignments where user_id = %L', test.id('coord2')),
                  'P03: ... and removes the other senior role');
reset role;

-- =====================================================================================
-- Migration 19 (slice 2): setting up a Sunday, and who can serve.
-- =====================================================================================
do $$
declare d date := (date_trunc('month', current_date) + interval '6 months')::date;
begin
  -- First Sunday six months ahead (well away from the R2 checks earlier in this file).
  perform set_config('test.sun6', (d + ((7 - extract(isodow from d)::int) % 7))::text, false);
end $$;

select test.login('ops'); set role authenticated;
select test.lives(format('select public.create_sunday_service(%L)', current_setting('test.sun6')),
                  'S2: Operations Lead sets up a Sunday (project and grid together)');
select test.ok((select p.is_sunday_service and p.level = 'church' and p.status = 'draft'
                  and (p.starts_at at time zone 'Europe/London')::time = '10:00'
                from public.service_grids g join public.projects p on p.id = g.project_id
                where g.service_date = current_setting('test.sun6')::date),
               'S2: the Sunday is a church-level draft starting at 10:00 local time');
select test.throws(format('select public.create_sunday_service(%L)', current_setting('test.sun6')),
                   'S2: only one service grid per Sunday');
select test.throws(format('select public.create_sunday_service(%L)', current_setting('test.sun6')::date + 1),
                   'S2: a service grid must be on a Sunday');
reset role;

select test.login('ul_a'); set role authenticated;
select test.throws(format('select public.create_sunday_service(%L)', current_setting('test.sun6')::date + 7),
                   'S2: a Unit Lead cannot set up a Sunday');
select test.ok((select count(*) from public.rota_candidates(test.id('A1'), current_setting('test.sun6')::date)) >= 1,
               'S2: a Unit Lead sees who can serve in their unit');
select test.ok(not exists (select 1 from public.rota_candidates(test.id('A1'), current_setting('test.sun6')::date) c
                           where c.slot_limit is null or c.slots_used is null),
               'S2: every candidate has slots used and a limit');
select test.throws(format('select * from public.rota_candidates(%L, %L)', test.id('A2'), current_setting('test.sun6')),
                   'S2: a Unit Lead cannot list another unit''s candidates');
select test.throws(format('select * from public.rota_candidates(%L, %L)', test.id('B1'), current_setting('test.sun6')),
                   'S2: no one lists another church''s unit');
reset role;
select test.login('editor'); set role authenticated;
select test.throws(format('select * from public.rota_candidates(%L, %L)', test.id('A1'), current_setting('test.sun6')),
                   'S2: a newsletter editor cannot list candidates');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format('select * from public.rota_candidates(%L, %L)', test.id('A1'), current_setting('test.sun6')),
                  'S2: the G-Squad Coordinator can list candidates');
reset role;
select test.ok(not has_function_privilege('anon', 'public.rota_candidates(uuid, date)', 'execute')
               and not has_function_privilege('anon', 'public.create_sunday_service(date, time, time, text, uuid)', 'execute'),
               'S2: neither Sunday function is open to anon');

-- Reordering and versions (migration 19).
select test.login('ops'); set role authenticated;
do $$
declare g uuid := (select id from public.service_grids where is_sunday and service_date = current_setting('test.sun6')::date);
begin
  insert into public.service_segments (grid_id, position, title, starts_at, duration_minutes, led_by_text) values
    (g, 1, 'Welcome', '10:00', 25, 'Hosts'), (g, 2, 'Worship', '10:25', 20, 'EPOP'), (g, 3, 'Sermon', '10:45', 60, 'Pastor');
  update public.service_grids set status = 'finalised' where id = g;
  perform set_config('test.g6', g::text, false);
end $$;
select test.lives(format('select public.reorder_segments(%L, array(select id from public.service_segments where grid_id = %L order by position desc))',
                         current_setting('test.g6'), current_setting('test.g6')),
                  'S2: Operations Lead reorders segments in one step');
select test.ok((select title from public.service_segments where grid_id = current_setting('test.g6')::uuid and position = 1) = 'Sermon',
               'S2: ... and the new order is saved');
select test.ok((select version from public.service_grids where id = current_setting('test.g6')::uuid) = 2,
               'S2: reordering a finalised grid raises the version once, not once per segment');
select test.throws(format('select public.reorder_segments(%L, array(select id from public.service_segments where grid_id = %L limit 2))',
                          current_setting('test.g6'), current_setting('test.g6')),
                   'S2: a reorder must list every segment');
reset role;
select test.login('ul_a'); set role authenticated;
-- SECURITY REVIEW FIX Q06: refused with an error, not a silent "success" that changed nothing.
select test.throws(format('select public.reorder_segments(%L, array(select id from public.service_segments where grid_id = %L order by position desc))',
                          current_setting('test.g6'), current_setting('test.g6')),
                   'Q06: a Unit Lead''s reorder is refused with an error');
reset role;
select test.ok((select title from public.service_segments where grid_id = current_setting('test.g6')::uuid and position = 1) = 'Sermon',
               'S2: a Unit Lead cannot reorder the grid');

-- Rota and check-in on a Sunday set up with create_sunday_service (slice 2 screens).
-- A fresh member of A1, so earlier checks (moves, anonymising) don't affect this one.
select test.login('ul_a'); set role authenticated;
select public.create_member('{"first_name":"Rota","surname":"Tester","email":"rota.tester@example.org","phones":["07700 900510"]}', test.id('A1'));
reset role;
insert into test.ids select 'rt1', id from public.people where surname = 'Tester' and first_name = 'Rota';
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values ((select project_id from public.service_grids where id = %L), %L, %L, %L)',
                         current_setting('test.g6'), test.id('rt1'), test.id('A1'), current_setting('test.sun6')),
                  'S2: a Unit Lead fills a slot on the new Sunday from their own unit');
select test.ok(exists (select 1 from public.rota_candidates(test.id('A1'), current_setting('test.sun6')::date) c
                       where c.person_id = test.id('rt1') and c.serving_that_day and c.slots_used >= 1),
               'S2: who-can-serve shows them as serving that day');
select test.throws(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values ((select project_id from public.service_grids where id = %L), %L, %L, %L)',
                          current_setting('test.g6'), test.id('p2'), test.id('A1'), current_setting('test.sun6')),
                   'S2: a Unit Lead cannot rota someone outside their unit');
-- SECURITY REVIEW FIX Q09: served / no-show only on or after the day.
select test.throws(format($q$update public.assignments set status = 'served' where person_id = %L and serve_date = %L$q$,
                          test.id('rt1'), current_setting('test.sun6')),
                   'Q09: a slot months ahead cannot be marked served');
reset role;

-- Check-in on the Sunday just gone (set up for the purpose, with rt1 on its rota).
do $$
begin
  perform set_config('test.sunpast', (current_date - extract(isodow from current_date)::int)::text, false);
end $$;
select test.login('ops'); set role authenticated;
select test.lives(format('select public.create_sunday_service(%L)', current_setting('test.sunpast')),
                  'S2: Operations Lead sets up last Sunday (for check-in)');
reset role;
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values ((select project_id from public.service_grids where is_sunday and service_date = %L), %L, %L, %L)',
                         current_setting('test.sunpast'), test.id('rt1'), test.id('A1'), current_setting('test.sunpast')),
                  'S2: a Unit Lead puts a member on last Sunday''s rota');
select test.lives(format($q$update public.assignments set status = 'served' where person_id = %L and serve_date = %L$q$,
                         test.id('rt1'), current_setting('test.sunpast')),
                  'S2: the Unit Lead checks them in as served');
select test.lives(format($q$update public.assignments set status = 'planned' where person_id = %L and serve_date = %L$q$,
                         test.id('rt1'), current_setting('test.sunpast')),
                  'S2: ... and can undo the check-in');
reset role;
select test.login('ul_b'); set role authenticated;
update public.assignments set status = 'no_show' where person_id = test.id('rt1') and serve_date = current_setting('test.sunpast')::date;
reset role;
select test.ok((select status from public.assignments where person_id = test.id('rt1') and serve_date = current_setting('test.sunpast')::date) = 'planned',
               'S2: another unit''s lead cannot check in this unit''s slots');
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.assignments set status = 'no_show' where person_id = %L and serve_date = %L$q$,
                         test.id('rt1'), current_setting('test.sunpast')),
                  'S2: the Unit Lead records a no-show');
reset role;

-- =====================================================================================
-- Security review 11 (slice 2): grid versions (R11), deletes, slot rules.
-- =====================================================================================
-- A second Sunday (seven months ahead), finalised with one segment, then approved.
do $$
declare d date := (date_trunc('month', current_date) + interval '7 months')::date;
begin
  perform set_config('test.sun7', (d + ((7 - extract(isodow from d)::int) % 7))::text, false);
end $$;
select test.login('ops'); set role authenticated;
do $$
declare g uuid := public.create_sunday_service(current_setting('test.sun7')::date);
begin
  insert into public.service_segments (grid_id, position, title, starts_at, duration_minutes, led_by_text)
  values (g, 1, 'Welcome', '10:00', 10, 'Hosts');
  update public.service_grids set status = 'finalised' where id = g;
  perform set_config('test.g7', g::text, false);
end $$;
reset role;
-- Approves a grid as the Resident Pastor.
create function test.approve(g uuid) returns void language plpgsql as $$
begin
  perform test.login('rp');
  set local role authenticated;
  update public.service_grids set status = 'approved' where id = g;
  reset role;
end $$;
select test.approve(current_setting('test.g6')::uuid);
select test.approve(current_setting('test.g7')::uuid);
select set_config('test.v6', (select version from public.service_grids where id = current_setting('test.g6')::uuid)::text, false);
select set_config('test.v7', (select version from public.service_grids where id = current_setting('test.g7')::uuid)::text, false);

select test.login('ops'); set role authenticated;
-- Q02: saving a segment without changing it is not a change.
update public.service_segments set title = title, duration_minutes = duration_minutes where grid_id = current_setting('test.g6')::uuid;
select test.ok((select status = 'approved' and version = current_setting('test.v6')::int
                from public.service_grids where id = current_setting('test.g6')::uuid),
               'Q02: an update that changes nothing leaves an approved grid approved');
-- ... but a real change still makes one new version.
update public.service_segments set title = title || '!' where grid_id = current_setting('test.g6')::uuid;
select test.ok((select status = 'finalised' and version = current_setting('test.v6')::int + 1 and approved_by is null
                from public.service_grids where id = current_setting('test.g6')::uuid),
               'Q02: a real change to an approved grid still needs re-approval (one new version)');
reset role;
select test.approve(current_setting('test.g6')::uuid);
select set_config('test.v6', (select version from public.service_grids where id = current_setting('test.g6')::uuid)::text, false);

-- Q01: moving a segment from one approved grid to another changes BOTH grids.
select test.login('ops'); set role authenticated;
update public.service_segments set grid_id = current_setting('test.g7')::uuid, position = 2
 where grid_id = current_setting('test.g6')::uuid and position = 3;
reset role;
select test.ok((select status = 'finalised' and version = current_setting('test.v6')::int + 1
                from public.service_grids where id = current_setting('test.g6')::uuid),
               'Q01: taking a segment out of an approved grid needs re-approval of that grid');
select test.ok((select status = 'finalised' and version = current_setting('test.v7')::int + 1
                from public.service_grids where id = current_setting('test.g7')::uuid),
               'Q01: ... and of the grid it moved to');

-- Q04: back to draft starts the next version.
select set_config('test.v7', (select version from public.service_grids where id = current_setting('test.g7')::uuid)::text, false);
select test.login('ops'); set role authenticated;
update public.service_grids set status = 'draft' where id = current_setting('test.g7')::uuid;
update public.service_grids set status = 'finalised' where id = current_setting('test.g7')::uuid;
reset role;
select test.ok((select version = current_setting('test.v7')::int + 1 from public.service_grids where id = current_setting('test.g7')::uuid),
               'Q04: a grid sent back to draft and finalised again has a new version number');

-- Q05: changing a reusable block's text sends coming grids it is attached to back for approval,
-- even when the Coordinator makes the change.
select test.login('ops'); set role authenticated;
insert into public.service_grid_blocks (grid_id, block_id, position)
values (current_setting('test.g7')::uuid, (select id from public.reusable_blocks where name = 'Coordinator block'), 1);
reset role;
select test.approve(current_setting('test.g7')::uuid);
select set_config('test.v7', (select version from public.service_grids where id = current_setting('test.g7')::uuid)::text, false);
select test.login('coord'); set role authenticated;
select test.lives($q$update public.reusable_blocks set body = 'New wording' where name = 'Coordinator block'$q$,
                  'Q05: the Coordinator can still edit a block attached to an approved grid');
reset role;
select test.ok((select status = 'finalised' and version = current_setting('test.v7')::int + 1 and approved_by is null
                from public.service_grids where id = current_setting('test.g7')::uuid),
               'Q05: ... and the grid it prints in needs re-approval');
select test.login('coord'); set role authenticated;
update public.reusable_blocks set body = body where name = 'Coordinator block';
reset role;
select test.ok((select version = current_setting('test.v7')::int + 1 from public.service_grids where id = current_setting('test.g7')::uuid),
               'Q05: saving a block unchanged does not');
-- The bump route cannot be used to approve or to edit anything else.
select test.login('coord'); set role authenticated;
with u as (update public.service_grids set version = version + 1 where id = current_setting('test.g7')::uuid returning 1)
select test.ok(count(*) = 0, 'Q05: the Coordinator still cannot update a grid directly') from u;
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format($q$update public.service_grids set status = 'finalised', version = version + 1, theme = 'Changed' where id = %L$q$,
                          current_setting('test.g7')),
                   'Q05: a "new version" update that also edits the grid is still the Operations Lead''s');
reset role;

-- Q03: an approved grid and served history cannot be deleted through the Sunday's project.
select test.approve(current_setting('test.g7')::uuid);
select test.login('ops'); set role authenticated;
select test.throws(format('delete from public.projects where id = (select project_id from public.service_grids where id = %L)',
                          current_setting('test.g7')),
                   'Q03: deleting a Sunday''s draft project cannot remove its approved grid');
with d as (delete from public.projects where id = (select project_id from public.service_grids where is_sunday and service_date = current_setting('test.sunpast')::date) returning 1)
select test.ok(count(*) = 0, 'Q03: a project with served or no-show slots cannot be deleted') from d;
reset role;
select test.ok(exists (select 1 from public.service_grids where id = current_setting('test.g7')::uuid)
               and exists (select 1 from public.assignments where person_id = test.id('rt1') and serve_date = current_setting('test.sunpast')::date),
               'Q03: ... both are still there');
select test.login('ops'); set role authenticated;
select test.lives(format('select public.create_sunday_service(%L)', current_setting('test.sun7')::date + 7),
                  'Q03: (a fresh Sunday)');
with d as (delete from public.projects where id = (select project_id from public.service_grids where is_sunday and service_date = current_setting('test.sun7')::date + 7) returning 1)
select test.ok(count(*) = 1, 'Q03: an unused draft Sunday can still be deleted') from d;
reset role;

-- Q07: project dates are UK dates. An event from 00:30 to 02:00 UK time on a summer Saturday
-- starts on Friday evening UTC.
set timezone = 'UTC';
select test.login('ops'); set role authenticated;
insert into public.projects (name, level, starts_at, ends_at)
values ('Night of worship', 'church', timestamptz '2027-06-12 00:30 Europe/London', timestamptz '2027-06-12 02:00 Europe/London');
-- SECURITY REVIEW 19 (Z04): a booking fills a place on an approved project, so the event is
-- approved and asks A1 for someone (system change).
reset role; select test.login('');
update public.projects set status = 'approved' where name = 'Night of worship';
insert into public.team_demand (church_id, project_id, unit_id, on_date, slots_needed)
select church_id, id, test.id('A1'), '2027-06-12', 1 from public.projects where name = 'Night of worship';
select test.login('ops'); set role authenticated;
select test.throws(format($q$insert into public.assignments (project_id, person_id, unit_id, serve_date) values ((select id from public.projects where name = 'Night of worship'), %L, %L, '2027-06-11')$q$,
                          test.id('rt1'), test.id('A1')),
                   'Q07: the day before (UK) is outside the event');
select test.lives(format($q$insert into public.assignments (project_id, person_id, unit_id, serve_date) values ((select id from public.projects where name = 'Night of worship'), %L, %L, '2027-06-12')$q$,
                         test.id('rt1'), test.id('A1')),
                  'Q07: the UK date of the event is inside it');
reset role;
reset timezone;

-- Q08: a Unit Lead cannot move a live slot to another project without the checks.
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.assignments set project_id = (select id from public.projects where name = 'Night of worship') where person_id = %L and serve_date = %L$q$,
                          test.id('rt1'), current_setting('test.sun6')),
                   'Q08: moving a slot to a project whose dates do not include it is refused');
reset role;

-- =====================================================================================
-- Migration 20 (slice 3): dashboards.
-- =====================================================================================
select test.login('ul_a'); set role authenticated;
select test.lives('select public.church_dashboard()', 'S3: a Unit Lead sees the church dashboard');
select test.ok((select (public.church_dashboard() ->> 'volunteers')::int) >= 1, 'S3: the church dashboard counts volunteers');
select test.ok(not (public.church_dashboard()::text ~* '(email|surname|first_name|salvation|baptism|note)'),
               'S3: the church dashboard carries no names or personal fields');
select test.lives(format('select public.unit_dashboard(%L)', test.id('A1')), 'S3: a Unit Lead sees their unit''s dashboard');
select test.throws(format('select public.unit_dashboard(%L)', test.id('A2')), 'S3: a Unit Lead cannot see another unit''s dashboard');
select test.ok(not (public.unit_dashboard(test.id('A1'))::text ~* '(email|surname|salvation|baptism|feeling|notes)'),
               'S3: the unit dashboard carries no names, faith fields or one-to-one content');
select test.ok(jsonb_array_length(public.unit_dashboard(test.id('A1')) -> 'members') >= 1, 'S3: the unit dashboard lists member figures');
reset role;
select test.login('editor'); set role authenticated;
select test.throws('select public.church_dashboard()', 'S3: a newsletter editor does not see the church dashboard');
select test.throws(format('select public.unit_dashboard(%L)', test.id('A1')), 'S3: ... nor a unit dashboard');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format('select public.unit_dashboard(%L)', test.id('B1')), 'S3: no one sees another church''s unit');
select test.lives(format('select public.unit_dashboard(%L)', test.id('A2')), 'S3: the Operations Lead sees any unit in their church');
reset role;
select test.ok(not has_function_privilege('anon', 'public.church_dashboard()', 'execute')
               and not has_function_privilege('anon', 'public.unit_dashboard(uuid)', 'execute'),
               'S3: neither dashboard is open to anon');

-- Security review 12.
-- R01: one-to-one dates and counts follow the one-to-ones read rule (writer, the unit's Purpose
-- Head, Coordinator, Resident Pastor). The Operations Lead cannot read one-to-ones, so the
-- dashboards must not tell them when (or whether) one was held.
-- (Earlier checks anonymised p1 and p3, which removed their one-to-ones, so ul_a writes a
-- fresh one for a current member of A1.)
insert into test.ids
select 's3_member', m.person_id from public.unit_memberships m join public.people p on p.id = m.person_id
where m.unit_id = test.id('A1') and m.status = 'active' and p.status = 'active' and p.anonymised_at is null
order by p.first_name limit 1;
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.one_to_ones (person_id, unit_id, quarter_start, held_on, feeling) values (%L, %L, %L, %L, %L)',
                         test.id('s3_member'), test.id('A1'), date_trunc('quarter', current_date)::date, current_date, 'doing_well'),
                  'S3/R01 fixture: the Unit Lead records a one-to-one');
reset role;
select test.login('ops'); set role authenticated;
select test.ok(not exists (select 1 from jsonb_array_elements(public.unit_dashboard(test.id('A1')) -> 'members') m
                           where m ->> 'last_one_to_one' is not null),
               'S3/R01: the Operations Lead sees no one-to-one dates on a unit dashboard');
select test.ok(public.unit_dashboard(test.id('A1')) -> 'one_to_ones_quarter' = 'null'::jsonb
               and public.unit_dashboard(test.id('A1')) -> 'one_to_ones_visible' = 'false'::jsonb,
               'S3/R01: ... nor a one-to-one count (null, and marked not visible, rather than a misleading 0)');
select test.ok(not exists (select 1 from jsonb_array_elements(public.church_dashboard() -> 'units_table') u
                           where u -> 'one_to_ones_quarter' <> 'null'::jsonb),
               'S3/R01: ... nor one-to-one counts per unit on the church dashboard');
reset role;
-- Migration 22 (no co-leads): a second Team Lead of A1 is refused, even as a system change.
-- The Deputy Team Lead of A1 sees the unit but no one-to-one dates or counts.
select test.login('nobody');   -- fixture changes below are system changes, not a user's
select test.throws(format('insert into public.role_assignments (church_id, user_id, role, unit_id) values (%L, %L, %L, %L)',
                          test.id('churchA'), test.id('ul_b'), 'unit_lead', test.id('A1')),
                   'M22: a team has one Team Lead (no co-leads)');
insert into public.role_assignments (church_id, user_id, role, unit_id) values (test.id('churchA'), test.id('ul_b'), 'deputy_unit_lead', test.id('A1'));
select test.login('ul_b'); set role authenticated;
select test.ok(not exists (select 1 from jsonb_array_elements(public.unit_dashboard(test.id('A1')) -> 'members') m
                           where m ->> 'last_one_to_one' is not null)
               and public.unit_dashboard(test.id('A1')) -> 'one_to_ones_quarter' = 'null'::jsonb
               and public.unit_dashboard(test.id('A1')) -> 'one_to_ones_visible' = 'false'::jsonb,
               'M22: the Deputy Team Lead opens the unit dashboard but sees no one-to-one dates or counts');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok(exists (select 1 from jsonb_array_elements(public.unit_dashboard(test.id('A1')) -> 'members') m
                       where m ->> 'person_id' = test.id('s3_member')::text and m ->> 'last_one_to_one' is not null)
               and (public.unit_dashboard(test.id('A1')) ->> 'one_to_ones_quarter')::int >= 1,
               'S3/R01: the writing Unit Lead still sees their one-to-one date and count');
reset role;
select test.login('coord'); set role authenticated;
select test.ok((select (u ->> 'one_to_ones_quarter')::int from jsonb_array_elements(public.church_dashboard() -> 'units_table') u
                where u ->> 'unit_id' = test.id('A1')::text) >= 1,
               'S3/R01: the G-Squad Coordinator still sees one-to-one counts per unit');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select u -> 'one_to_ones_quarter' from jsonb_array_elements(public.church_dashboard() -> 'units_table') u
                where u ->> 'unit_id' = test.id('A2')::text) = 'null'::jsonb
               and (select (u ->> 'one_to_ones_quarter')::int from jsonb_array_elements(public.church_dashboard() -> 'units_table') u
                    where u ->> 'unit_id' = test.id('A1')::text) >= 1,
               'S3/R01: a Purpose Head sees one-to-one counts for their own units only');
reset role;
-- R02: the new helpers bypass row-level security and take any id, so only the dashboards
-- (running as the owner) may call them.
select test.ok(not has_function_privilege('authenticated', 'app.engagement_of(uuid)', 'execute')
               and not has_function_privilege('authenticated', 'app.unit_open_slots(uuid, date, date)', 'execute'),
               'S3/R02: signed-in users cannot call the dashboard helpers directly');
select test.login('nobody');
-- R03: the church dashboard counts open check-ins only for current members (not anonymised
-- or left), the same people as every other figure on it.
insert into public.checkin_flags (church_id, person_id, source, raised_by)
select test.id('churchA'), p.id, 'manual', test.id('ops') from public.people p
where p.church_id = test.id('churchA') and p.status = 'left' and p.anonymised_at is null limit 1;
select test.login('ops'); set role authenticated;
select test.ok((public.church_dashboard() ->> 'checkins_open')::int
               = (select count(*) from public.checkin_flags f join public.people p on p.id = f.person_id
                  where p.church_id = test.id('churchA') and f.status = 'open' and p.status <> 'left' and p.anonymised_at is null)
               and exists (select 1 from public.checkin_flags f join public.people p on p.id = f.person_id
                           where f.status = 'open' and p.status = 'left'),
               'S3/R03: check-ins of people who have left are not counted');
reset role;

-- ---------- Migration 22: team roles, Deputy Team Lead, Purpose Head rule, TECi ----------
-- ul_b is the Deputy Team Lead of A1 (set above). s3_member is an active member of A1.
select test.login('nobody');
create temp table m22_expect as
  select (select count(*) from public.assignments where unit_id = test.id('A1')) as a1_assignments,
         (select area from public.people where id = test.id('s3_member')) as area;
grant select on m22_expect to authenticated;
select test.login('ul_b'); set role authenticated;
select test.ok(exists (select 1 from public.people where id = test.id('s3_member')),
               'M22: the Deputy sees the members of their team');
select test.ok(exists (select 1 from public.unit_memberships where unit_id = test.id('A1') and person_id = test.id('s3_member')),
               'M22: ... and their memberships');
select test.lives(format('select * from public.get_person_faith(%L)', test.id('s3_member')),
                  'M22: ... and their faith journey (logged)');
select test.ok((select count(*) from public.assignments where unit_id = test.id('A1')) = (select a1_assignments from m22_expect),
               'M22: ... and the team''s rota');
select test.ok(not exists (select 1 from public.one_to_ones where unit_id = test.id('A1')),
               'M22: ... but not its one-to-ones');
select test.lives('select public.church_dashboard()', 'M22: the Deputy sees the Church Dashboard, like the Team Lead');
select test.lives('select * from public.capacity_calendar(2027)', 'M22: ... and the capacity calendar');
-- View-only: updates find no rows, inserts are refused.
update public.people set area = 'DEPUTY' where id = test.id('s3_member');
update public.unit_memberships set leadership_stage_id = null where unit_id = test.id('A1');
reset role;
select test.login('nobody');
select test.ok((select area from public.people where id = test.id('s3_member')) is not distinct from (select area from m22_expect),
               'M22: the Deputy cannot edit a member record');
select test.ok(exists (select 1 from public.unit_memberships where unit_id = test.id('A1') and leadership_stage_id is not null)
               or not exists (select 1 from public.leadership_stages),
               'M22: ... nor change memberships');
select test.login('ul_b'); set role authenticated;
select test.throws(format($q$insert into public.checkin_flags (person_id, source, status, raised_by) values (%L, 'manual', 'open', %L)$q$,
                          test.id('s3_member'), test.id('ul_b')),
                   'M22: the Deputy does not raise check-in flags');
select test.throws(format($q$insert into public.one_to_ones (person_id, unit_id, lead_user_id, quarter_start, held_on, feeling) values (%L, %L, %L, date_trunc('quarter', current_date)::date, current_date, 'doing_well')$q$,
                          test.id('s3_member'), test.id('A1'), test.id('ul_b')),
                   'M22: ... nor write one-to-ones');
select test.throws(format('select public.set_person_faith(%L, null, false, null, false, null, false, null)', test.id('s3_member')),
                   'M22: ... nor record faith fields');
reset role;

-- Role rules, as the G-Squad Coordinator.
select test.login('coord'); set role authenticated;
select test.throws(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)', test.id('ph'), 'unit_lead', test.id('A1')),
                   'M22: a team cannot be given a second Team Lead');
select test.throws(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)', test.id('ul_a'), 'deputy_unit_lead', test.id('A1')),
                   'M22: the Team Lead is not also the Deputy of the same team');
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('pastoral'), 'gsquad_coordinator'),
                   'M22: the G-Squad Coordinator function needs a Purpose Head or the Resident Pastor');
reset role; select test.login('');
update public.role_assignments set is_active = false where user_id = test.id('ops') and role = 'operations_lead';
select test.login('rp'); set role authenticated;
select test.lives(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('ph'), 'operations_lead'),
                  'M22: a Purpose Head can be given the Operations Lead function (by the Resident Pastor, migration 55)');
reset role; select test.login('coord'); set role authenticated;
select test.throws(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('ph'), 'purpose_head'),
                   'M22: ... and keeps their Purpose Head role while they hold it');
reset role; select test.login('rp'); set role authenticated;
select test.lives(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('ph'), 'operations_lead'),
                  'M22: the function can be removed first');
reset role; select test.login('');
update public.role_assignments set is_active = true where user_id = test.id('ops') and role = 'operations_lead';
select test.login('rp'); set role authenticated;
reset role; select test.login('coord'); set role authenticated;
reset role;

-- Default team roles.
select test.ok((select count(*) from public.church_roles where church_id = test.id('churchA') and default_key is not null) = 4
               and (select count(*) from public.church_roles where church_id = test.id('churchB') and default_key is not null) = 4,
               'M22: every church has the four default team roles');
select test.login('coord'); set role authenticated;
select test.throws($q$update public.church_roles set name = 'Captain' where default_key = 'team_lead'$q$,
                   'M22: a default role cannot be renamed');
select test.throws($q$update public.church_roles set is_active = false where default_key = 'member'$q$,
                   'M22: ... or switched off');
select test.throws($q$delete from public.church_roles where default_key = 'welfare_pastoral'$q$,
                   'M22: ... or deleted');
select test.throws($q$insert into public.church_roles (name, default_key) values ('Extra lead', 'team_lead')$q$,
                   'M22: no one makes their own default roles');
select test.lives($q$update public.church_roles set description = 'Leads and cares for the team' where default_key = 'team_lead'$q$,
                  'M22: a default role''s description can change');
select test.lives($q$insert into public.church_roles (name, permanence) values ('Harvest steward', 'project')$q$,
                  'M22: a project (temporary) role can be added');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where name = 'Harvest steward')
                             where unit_id = %L and person_id = %L$q$, test.id('A1'), test.id('s3_member')),
                   'M22: a project role is not a standing team role');
-- Migration 70: Team Lead is a leadership role, so the Operations Lead gives the label now.
reset role; select test.login('ops'); set role authenticated;
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'team_lead')
                            where unit_id = %L and person_id = %L$q$, test.id('A1'), test.id('s3_member')),
                  'M22: the Team Lead label is given in the team');
select test.ok((select is_team_leader from public.unit_memberships where unit_id = test.id('A1') and person_id = test.id('s3_member')),
               'M22: ... and the team leader flag follows it');
select test.throws(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'team_lead')
                             where unit_id = %L and person_id <> %L and status <> 'ended'$q$, test.id('A1'), test.id('s3_member')),
                   'M22: a second member cannot also be labelled Team Lead');
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'member')
                            where unit_id = %L and person_id = %L$q$, test.id('A1'), test.id('s3_member')),
                  'M22: changing the label back to Member');
select test.ok(not (select is_team_leader from public.unit_memberships where unit_id = test.id('A1') and person_id = test.id('s3_member')),
               'M22: ... clears the team leader flag');
reset role;

-- TECi: verification and adding TECi graduates who are not in a team yet.
select test.login('teci'); set role authenticated;
select test.throws('select public.church_dashboard()', 'M22: the TECi Coordinator does not see the Church Dashboard');
select test.lives(format($q$update public.people set teci_stage_id = (select id from public.teci_stages where church_id = %L and stage_no = 1),
                            teci_verified_at = '2000-01-01' where id = %L$q$, test.id('churchA'), test.id('s3_member')),
                  'M22: the TECi Coordinator sets and verifies a stage');
select test.ok((select teci_verified_by = test.id('teci') and teci_verified_at > now() - interval '1 minute'
                from public.people where id = test.id('s3_member')),
               'M22: ... recorded as them, now (a supplied date is ignored)');
select test.lives(format($q$update public.people set teci_stage_id = (select id from public.teci_stages where church_id = %L and stage_no = 2)
                            where id = %L$q$, test.id('churchA'), test.id('s3_member')),
                  'M22: changing the stage without verifying');
select test.ok((select teci_verified_at is null and teci_verified_by is null from public.people where id = test.id('s3_member')),
               'M22: ... clears the old verification');
select test.lives(format($q$select public.create_member('{"first_name":"Tola","surname":"Graduate","teci_stage_id":"%s","teci_verified_at":"2000-01-01"}', null)$q$,
                         (select id from public.teci_stages where church_id = test.id('churchA') and stage_no = 1)),
                  'M22: the TECi Coordinator adds a TECi graduate who is not in a team yet');
select test.ok((select teci_verified_by = test.id('teci') from public.people where surname = 'Graduate'),
               'M22: ... verified by them');
select test.ok(not exists (select 1 from public.unit_memberships m join public.people p on p.id = m.person_id where p.surname = 'Graduate'),
               'M22: ... with no team');
select test.throws($q$select public.create_member('{"first_name":"No","surname":"Stage"}', null)$q$,
                   'M22: ... but only with the TECi stage they have completed');
select test.throws(format($q$select public.create_member('{"first_name":"In","surname":"Team","email":"in.team@example.org","phones":["07700 900511"],"teci_stage_id":"%s"}', %L)$q$,
                          (select id from public.teci_stages where church_id = test.id('churchA') and stage_no = 1), test.id('A1')),
                   'M22: the TECi Coordinator does not add people to teams');
reset role;
select test.login('coord'); set role authenticated;   -- an editor of the record, but not the TECi Coordinator
select test.throws(format($q$update public.people set teci_verified_at = now() where id = %L$q$, test.id('s3_member')),
                   'M22: only the TECi Coordinator verifies a TECi stage');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws($q$select public.create_member('{"first_name":"No","surname":"Team"}', null)$q$,
                   'M22: a Team Lead still adds members to a team');
reset role;

-- ---------- Security review 13 ----------------------------------------------------------
-- S01: a Team Lead who becomes the Deputy of the same team stops reading the one-to-ones they
-- wrote (ul_a wrote one for s3_member above). Restored afterwards.
select test.login('nobody');
update public.role_assignments set is_active = false where user_id = test.id('ul_a') and role = 'unit_lead' and unit_id = test.id('A1');
insert into public.role_assignments (church_id, user_id, role, unit_id) values (test.id('churchA'), test.id('ul_a'), 'deputy_unit_lead', test.id('A1'));
select test.login('ul_a'); set role authenticated;
select test.ok(not exists (select 1 from public.one_to_ones where unit_id = test.id('A1')),
               'S13/S01: a former Team Lead who is now the Deputy no longer reads the one-to-ones they wrote');
select test.ok(not exists (select 1 from jsonb_array_elements(public.unit_dashboard(test.id('A1')) -> 'members') m
                           where m ->> 'last_one_to_one' is not null),
               'S13/S01: ... nor their dates on the unit dashboard');
reset role;
select test.login('nobody');
delete from public.role_assignments where user_id = test.id('ul_a') and role = 'deputy_unit_lead' and unit_id = test.id('A1');
update public.role_assignments set is_active = true where user_id = test.id('ul_a') and role = 'unit_lead' and unit_id = test.id('A1');
select test.login('ul_a'); set role authenticated;
select test.ok(exists (select 1 from public.one_to_ones where unit_id = test.id('A1')),
               'S13/S01: ... and reads them again as the Team Lead');
reset role;

-- S02: one Team Lead label per team even when the trigger's check is skipped or raced (a
-- system change skips it; two requests at once both pass it). The unique index decides.
select test.login('nobody');
select test.throws(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where church_id = %L and default_key = 'team_lead')
                             where unit_id = %L and status <> 'ended'$q$, test.id('churchA'), test.id('A1')),
                   'S13/S02: two live memberships of a team cannot both carry the Team Lead label');
-- S05: no membership is flagged team leader without the Team Lead label.
select test.ok(not exists (select 1 from public.unit_memberships m
                           where m.is_team_leader and not exists (select 1 from public.church_roles r
                                                                  where r.id = m.church_role_id and r.default_key = 'team_lead')),
               'S13/S05: the team leader flag always matches the Team Lead label');
-- S03: the Purpose Head rule serialises changes per person (two sessions are needed to race
-- it, so this checks the lock is there; the race itself was reproduced by hand).
select test.ok((select prosrc ~ 'pg_advisory_xact_lock' from pg_proc where oid = 'app.role_rules()'::regprocedure),
               'S13/S03: role changes for one person are serialised');

-- S04: the TECi route records a name, email and stage only.
select test.login('teci'); set role authenticated;
select test.throws(format($q$select public.create_member('{"first_name":"Too","surname":"Much","birth_day":3,"birth_month":4,"marital_status":"married","teci_stage_id":"%s"}', null)$q$,
                          (select id from public.teci_stages where church_id = test.id('churchA') and stage_no = 1)),
                   'S13/S04: the TECi Coordinator cannot record birthdays or family details');
select test.throws(format($q$insert into public.people (first_name, surname, area, teci_stage_id) values ('Too', 'Much', 'Salford', %L)$q$,
                          (select id from public.teci_stages where church_id = test.id('churchA') and stage_no = 1)),
                   'S13/S04: ... nor other details by a direct insert');
select test.lives(format($q$select public.create_member('{"first_name":"Just","surname":"Enough","email":"just.enough@example.org","teci_stage_id":"%s"}', null)$q$,
                         (select id from public.teci_stages where church_id = test.id('churchA') and stage_no = 1)),
                  'S13/S04: ... but records a name, email and stage');
reset role;
select test.login('ops'); set role authenticated;
select test.lives(format($q$select public.create_member('{"first_name":"Ops","surname":"Graduate","area":"Rochdale","teci_stage_id":"%s"}', null)$q$,
                         (select id from public.teci_stages where church_id = test.id('churchA') and stage_no = 1)),
                  'S13/S04: the Operations Lead''s full member entry is unchanged');
reset role;

-- S07: the default role names are kept for the default roles.
select test.login('coord'); set role authenticated;
select test.throws(format($q$insert into public.church_roles (name, unit_id) values ('team lead', %L)$q$, test.id('A1')),
                   'S13/S07: a team''s own role cannot be called Team Lead');
select test.lives(format($q$insert into public.church_roles (name, unit_id) values ('Vision mixer', %L)$q$, test.id('A1')),
                  'S13/S07: a team''s own role with its own name is fine');
select test.throws($q$update public.church_roles set name = 'Deputy Team Lead' where name = 'Vision mixer'$q$,
                   'S13/S07: ... but it cannot be renamed to a default role''s name');
reset role;

-- ---------- Migration 23: bulk upload of members ----------
select test.login('coord'); set role authenticated;
select test.ok((public.import_members(format($j$[
    {"row": 2, "person": {"first_name": "Bulk", "surname": "One", "email": "bulk.one@example.org", "phones": ["07700 900521"]}, "unit_id": "%s",
     "church_role_id": "%s"},
    {"row": 3, "person": {"first_name": "Bulk", "surname": "Two", "email": "bulk.two@example.org", "phones": ["07700 900522"]}, "unit_id": "%s",
     "faith": {"water_baptism": true, "water_baptism_date": "2026-06-01"}}
  ]$j$, test.id('A1'), (select id from public.church_roles where church_id = test.id('churchA') and default_key = 'member'), test.id('A2'))::jsonb) ->> 'added')::int = 2,
  'M23: the G-Squad Coordinator uploads members into any team');
select test.ok((select count(*) from public.people where surname in ('One', 'Two') and first_name = 'Bulk') = 2
               and exists (select 1 from public.unit_memberships m join public.people p on p.id = m.person_id
                           where p.surname = 'One' and m.unit_id = test.id('A1')),
               'M23: ... each with their team membership');
select test.lives(format('select * from public.get_person_faith(%L)', (select id from public.people where first_name = 'Bulk' and surname = 'Two')),
                  'M23: ... and faith fields through the logged function');
-- All or nothing: one bad row and nothing is saved, with the row named.
select test.throws(format($q$select public.import_members('[
    {"row": 2, "person": {"first_name": "Good", "surname": "Row", "email": "good.row@example.org", "phones": ["07700 900523"]}, "unit_id": "%s"},
    {"row": 3, "person": {"first_name": "", "surname": "Bad"}, "unit_id": "%s"}]'::jsonb)$q$, test.id('A1'), test.id('A1')),
  'M23: a bad row stops the whole upload');
select test.ok(not exists (select 1 from public.people where first_name = 'Good' and surname = 'Row'),
               'M23: ... and the good rows are not saved');
do $$
declare d text;
begin
  perform public.import_members(format('[{"row": 7, "person": {"first_name": "X"}, "unit_id": "%s"}]', test.id('A1'))::jsonb);
exception when others then
  get stacked diagnostics d = pg_exception_detail;
  perform test.ok((d::jsonb -> 0 ->> 'row')::int = 7, 'M23: the error lists the spreadsheet row that failed');
end $$;
select test.ok((public.import_members(format('[{"row": 2, "person": {"first_name": "Bulk", "surname": "Again", "email": "BULK.ONE@example.org", "phones": ["07700 900524"]}, "unit_id": "%s"}]', test.id('A1'))::jsonb, true) ->> 'skipped')::int = 1,
               'M23: someone already recorded (same email) is skipped when asked');
select test.throws(format('select public.import_members(%L::jsonb)',
                          (select jsonb_agg(jsonb_build_object('person', jsonb_build_object('first_name', 'N', 'surname', 'S' || g), 'unit_id', test.id('A1'))) from generate_series(1, 501) g)),
                   'M23: at most 500 rows per upload');
reset role;

-- Migration 60: a Team Lead no longer uploads in bulk, even into their own team (they add
-- members one at a time); the row is complete, so only the role stops it.
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$select public.import_members('[{"row": 2, "person": {"first_name": "Lead", "surname": "Upload", "email": "lead.upload@example.org", "phones": ["07700 900525"]}, "unit_id": "%s"}]'::jsonb)$q$, test.id('A1')),
                   'M60: a Team Lead cannot upload members in bulk, even into their own team');
select test.ok(test.err(format($q$select public.import_members('[{"row": 2, "person": {"first_name": "Other", "surname": "Team"}, "unit_id": "%s"}]'::jsonb)$q$, test.id('A2')))
                 = 'Only the G-Squad Coordinator uploads members in bulk',
               'M60: ... refused before any row is read');
reset role;

-- Migration 60: the Operations Lead no longer uploads in bulk either (they add one at a time).
select test.login('ops'); set role authenticated;
select test.throws(format($q$select public.import_members('[{"row": 2, "person": {"first_name": "Ops", "surname": "Upload", "email": "ops.upload@example.org", "phones": ["07700 900526"]}, "unit_id": "%s"}]'::jsonb)$q$, test.id('A1')),
                   'M60: the Operations Lead cannot upload members in bulk');
reset role;
select test.login('editor'); set role authenticated;
select test.throws(format($q$select public.import_members('[{"row": 2, "person": {"first_name": "No", "surname": "Right"}, "unit_id": "%s"}]'::jsonb)$q$, test.id('A1')),
                   'M23: a newsletter editor cannot upload members');
reset role;
set role anon;
select test.throws($q$select public.import_members('[]'::jsonb)$q$, 'M23: signed-out visitors cannot call the upload');
reset role;

-- ---------- Security review 14: bulk upload ----------
-- T01: every person added by an upload is in the audit log (who, record, unit; no personal data).
select test.login('coord'); set role authenticated;
select public.import_members(format('[{"row": 2, "person": {"first_name": "Audit", "surname": "One", "email": "audit.one@example.org", "phones": ["07700 900527"]}, "unit_id": "%s"},
                                      {"row": 3, "person": {"first_name": "Audit", "surname": "Two", "email": "audit.two@example.org", "phones": ["07700 900528"]}, "unit_id": "%s"}]',
                                    test.id('A1'), test.id('A2'))::jsonb);
reset role;
select test.ok((select count(*) from public.audit_log a join public.people p on p.id = a.record_id
                where a.action = 'import_member' and a.table_name = 'people' and p.first_name = 'Audit'
                  and a.actor_id = test.id('coord') and a.detail ? 'unit_id' and not a.detail ? 'first_name') = 2,
               'S14/T01: each person added by an upload is audited, without personal data');
-- T03: an odd "row" value still gives the row list, not a bare cast error.
select test.login('coord'); set role authenticated;
do $$
declare d text;
begin
  perform public.import_members(format('[{"row": 2.5, "person": {"first_name": "X"}, "unit_id": "%s"},
                                         {"row": 1e12, "person": {"first_name": "Y"}, "unit_id": "%s"},
                                         {"row": "7", "person": {"first_name": "Z"}, "unit_id": "%s"}]',
                                       test.id('A1'), test.id('A1'), test.id('A1'))::jsonb);
exception when others then
  get stacked diagnostics d = pg_exception_detail;
  perform test.ok(coalesce(d, '') like '[%' and (select array_agg((e->>'row')::int order by (e->>'row')::int) from jsonb_array_elements(d::jsonb) e) = array[1, 2, 3],
                  'S14/T03: a row number that is not a whole spreadsheet row falls back to its position');
end $$;
-- Skipping does not swallow a refusal: a Team Lead uploading into another team still fails.
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$select public.import_members('[{"row": 2, "person": {"first_name": "Skip", "surname": "Guard"}, "unit_id": "%s"}]'::jsonb, true)$q$, test.id('A2')),
                   'S14: skipping existing people does not skip a refusal');
reset role;
-- With skipping on, a failed upload names only the rows that need fixing, not the duplicates.
select test.login('coord'); set role authenticated;
do $$
declare d text;
begin
  perform public.import_members(format('[{"row": 2, "person": {"first_name": "Dup", "surname": "Probe", "email": "bulk.one@example.org", "phones": ["07700 900529"]}, "unit_id": "%s"},
                                         {"row": 3, "person": {"first_name": "", "surname": "Bad"}, "unit_id": "%s"}]',
                                       test.id('A1'), test.id('A1'))::jsonb, true);
exception when others then
  get stacked diagnostics d = pg_exception_detail;
  perform test.ok(jsonb_array_length(d::jsonb) = 1 and (d::jsonb -> 0 ->> 'row')::int = 3,
                  'S14: with skipping on, a failed upload does not say which rows were already recorded');
end $$;
-- The Coordinator now adds memberships: R3 (third unit) and anonymised records still hold.
select public.import_members(format('[{"row": 2, "person": {"first_name": "Three", "surname": "Units", "email": "three.units@example.org", "phones": ["07700 900530"]}, "unit_id": "%s"}]', test.id('A1'))::jsonb);
insert into public.unit_memberships (church_id, person_id, unit_id)
  select test.id('churchA'), id, test.id('A2') from public.people where first_name = 'Three' and surname = 'Units';
insert into public.unit_memberships (church_id, person_id, unit_id)
  select test.id('churchA'), id, test.id('A3') from public.people where first_name = 'Three' and surname = 'Units';
select test.ok((select m.status from public.unit_memberships m join public.people p on p.id = m.person_id
                where p.first_name = 'Three' and p.surname = 'Units' and m.unit_id = test.id('A3')) = 'active',
               'S14: a third unit added by the Coordinator is approved by them at once (R3, migration 32)');
select test.throws(format($q$insert into public.unit_memberships (church_id, person_id, unit_id) values (%L, %L, %L)$q$,
                          test.id('churchA'), test.id('p2'), test.id('A4')),
                   'S14: the Coordinator cannot put an anonymised record in a unit');
reset role;

-- ---------- Migration 24: projects and events (slice 4) ----------
-- A unit project in A1 (purpose P1, Purpose Head 'ph'), owned by its Team Lead.
select test.login('ul_a'); set role authenticated;
insert into public.projects (level, unit_id, name, starts_at, ends_at)
values ('unit', test.id('A1'), 'M24 sound workshop', now() + interval '60 days', now() + interval '60 days 3 hours');
select test.ok((public.project_readiness((select id from public.projects where name = 'M24 sound workshop')) ->> 'can_manage')::boolean
               and not (public.project_readiness((select id from public.projects where name = 'M24 sound workshop')) ->> 'can_approve')::boolean,
               'M24: readiness tells the owner they manage the project but do not approve it');
select test.throws(format($q$insert into public.team_demand (project_id, unit_id, on_date, slots_needed)
                             values ((select id from public.projects where name = 'M24 sound workshop'), %L, current_date + 90, 2)$q$, test.id('A1')),
                   'M24: volunteers cannot be needed on a day outside the project');
select test.lives(format($q$insert into public.team_demand (project_id, unit_id, on_date, slots_needed)
                            values ((select id from public.projects where name = 'M24 sound workshop'), %L,
                                    ((now() + interval '60 days') at time zone 'Europe/London')::date, 1)$q$, test.id('A1')),
                  'M24: ... and can on a day of it');
update public.projects set status = 'submitted' where name = 'M24 sound workshop';
select test.throws($q$update public.projects set decision_note = 'Approve me' where name = 'M24 sound workshop'$q$,
                   'M24: the owner cannot write the decision note');
reset role;

select test.login('ph'); set role authenticated;
select test.ok((public.project_readiness((select id from public.projects where name = 'M24 sound workshop')) ->> 'can_approve')::boolean,
               'M24: readiness tells the Purpose Head they approve it');
select test.lives($q$update public.projects set status = 'draft', decision_note = 'Add the equipment list first' where name = 'M24 sound workshop'$q$,
                  'M24: the Purpose Head sends a submitted unit project back, with a note');
select test.ok((select status = 'draft' and decision_note = 'Add the equipment list first' from public.projects where name = 'M24 sound workshop'),
               'M24: ... it is a draft again and the note is kept');
select test.throws($q$update public.projects set status = 'cancelled' where name = 'M24 sound workshop'$q$,
                   'M24: ... but the Purpose Head does not cancel it');
reset role;
select test.login('ul_a'); set role authenticated;
update public.projects set status = 'submitted' where name = 'M24 sound workshop';
reset role;
select test.login('ph'); set role authenticated;
-- (A shortfall action as well: from mid-November the workshop (+60 days) falls in the same
-- month as 'Production training' (+70 days, 50 places), so R6 applies; the date-dependence was
-- found on 12 Nov 2026.)
select test.lives($q$update public.projects set status = 'approved', decision_note = 'Approved', shortfall_action = 'recruit' where name = 'M24 sound workshop'$q$,
                  'M24: the Purpose Head approves it after changes');
reset role;
select test.login('ul_b'); set role authenticated;   -- leads another unit, not P1's Purpose Head
update public.projects set status = 'draft' where name = 'Production training';   -- finds no row it may change
reset role;
select test.ok((select status from public.projects where name = 'Production training') = 'approved',
               'M24: someone else cannot send a project back');
select test.login('editor'); set role authenticated;
select test.throws($q$select public.project_readiness((select id from public.projects where name = 'M24 sound workshop'))$q$,
                   'M24: readiness is not shown to roles outside planning');
reset role;

-- The event review's completion time is the database's.
select test.login('ops'); set role authenticated;
update public.event_plans set review_completed_at = '2000-01-01'
where project_id = (select id from public.projects where name = 'Harvest outreach');
select test.ok((select review_completed_at > now() - interval '1 minute' from public.event_plans e
                join public.projects p on p.id = e.project_id where p.name = 'Harvest outreach'),
               'M24: marking the review complete records now, not the time sent');
select test.ok((public.project_readiness((select id from public.projects where name = 'Harvest outreach')) -> 'lead_time' ->> 'weeks_needed')::int = 8,
               'M24: readiness gives the lead time a Large event needs');
reset role;
set role anon;
select test.throws($q$select public.project_readiness(gen_random_uuid())$q$, 'M24: signed-out visitors cannot call readiness');
reset role;

-- ---------- Security review 15: projects and events ----------
-- 'M24 sound workshop' is approved by the Purpose Head ('ph'), owned by its Team Lead ('ul_a'),
-- with one volunteer slot on its first day.
select test.login('ul_a'); set role authenticated;
update public.projects set status = 'in_progress', ends_at = ends_at + interval '1 day' where name = 'M24 sound workshop';
select test.ok((select status = 'submitted' and approved_by is null from public.projects where name = 'M24 sound workshop'),
               'U01: changing the dates while moving an approved project on sends it back for approval');
select test.ok((select decision_note is null from public.projects where name = 'M24 sound workshop'),
               'U05: ... and the last approval note is not carried into the new submission');
reset role;
select test.login('rp'); set role authenticated;   -- not the approver of a unit project
select test.throws($q$update public.projects set shortfall_action = 'borrow' where name = 'M24 sound workshop'$q$,
                   'U06: the Resident Pastor cannot record the shortfall action on a unit project they do not approve');
reset role;
select test.login('ph'); set role authenticated;
select test.lives($q$update public.projects set status = 'approved' where name = 'M24 sound workshop'$q$,
                  'U01: ... and the Purpose Head approves the new dates');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws($q$update public.projects set ends_at = ends_at + interval '1 hour', decision_note = 'Approved by the Purpose Head'
                      where name = 'M24 sound workshop'$q$,
                   'U05: the owner cannot write the decision note alongside a date change');
reset role;
select test.login('ph'); set role authenticated;
select test.throws($q$update public.projects set decision_note = 'Rewritten later' where name = 'M24 sound workshop'$q$,
                   'U05: the approver cannot rewrite the note after approving');
select test.throws($q$update public.projects set shortfall_action = 'move' where name = 'M24 sound workshop'$q$,
                   'U06: the shortfall action cannot be changed after approval');
reset role;
select test.login('ops'); set role authenticated;
select test.throws($q$update public.projects set status = 'submitted' where name = 'Harvest outreach'$q$,
                   'U03: a finished project cannot be reopened by submitting it again');
reset role;

-- U02: the event plan after approval.
select test.login('ul_a'); set role authenticated;
insert into public.event_plans (project_id, size, complexity)
select id, 'small', 'low' from public.projects where name = 'M24 sound workshop';
select test.ok((select status = 'submitted' and approved_by is null from public.projects where name = 'M24 sound workshop'),
               'U02: adding the event plan to an approved project sends it back for approval');
-- Migration 64: no budget needed means saying where the funding comes from.
select test.throws($q$update public.event_plans set budget_status = 'not_needed' where project_id = (select id from public.projects where name = 'M24 sound workshop')$q$,
                   'M64: an event with no budget must state its funding source');
update public.event_plans set budget_status = 'not_needed', complexity = 'high', funding_source_note = 'Media team''s own equipment; no spend'
where project_id = (select id from public.projects where name = 'M24 sound workshop');
select test.throws($q$update public.event_plans set funding_source_note = ' ' where project_id = (select id from public.projects where name = 'M24 sound workshop')$q$,
                   'M64: ... and cannot blank it while no budget is needed');
reset role;
select test.login('ph'); set role authenticated;
select test.throws($q$update public.projects set status = 'approved' where name = 'M24 sound workshop'$q$,
                   'U02: R15 is checked again at approval (High complexity, no committee)');
reset role;
select test.login('ul_a'); set role authenticated;
update public.event_plans set has_planning_committee = true
where project_id = (select id from public.projects where name = 'M24 sound workshop');
reset role;
select test.login('ph'); set role authenticated;
select test.lives($q$update public.projects set status = 'approved' where name = 'M24 sound workshop'$q$,
                  'U02: ... and approves once the committee is in place');
reset role;
select test.login('finance'); set role authenticated;
update public.event_plans set budget_status = 'rejected'
where project_id = (select id from public.projects where name = 'M24 sound workshop');
select test.ok((select status = 'submitted' from public.projects where name = 'M24 sound workshop'),
               'U02: Finance rejecting the budget of an approved event sends it back for approval');
reset role;
select test.login('ul_a'); set role authenticated;   -- migration 64: cost the plan first
insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp)
select church_id, id, 6, 'Spare cables', 'cost', 30 from public.projects where name = 'M24 sound workshop';
reset role;
select test.login('finance'); set role authenticated;
update public.event_plans set budget_status = 'approved'
where project_id = (select id from public.projects where name = 'M24 sound workshop');
reset role;
select test.login('ph'); set role authenticated;
update public.projects set status = 'approved' where name = 'M24 sound workshop';
reset role;
select test.login('ul_a'); set role authenticated;
update public.event_plans set main_attraction = 'Live mixing demo'
where project_id = (select id from public.projects where name = 'M24 sound workshop');
select test.ok((select status = 'approved' from public.projects where name = 'M24 sound workshop'),
               'U02: other plan changes keep the approval');
reset role;

-- U04: action points.
select test.login('ul_a'); set role authenticated;
insert into public.event_plan_actions (project_id, section_no, description, owner_user_id)
select id, 6, 'Hire the mixing desk', test.id('ul_b') from public.projects where name = 'M24 sound workshop';
reset role;
select test.login('ul_b'); set role authenticated;
select test.throws($q$update public.event_plan_actions set description = 'Nothing to do' where description = 'Hire the mixing desk'$q$,
                   'U04: the person given an action point cannot rewrite it');
select test.throws($q$update public.event_plan_actions set project_id = (select id from public.projects where name = 'Harvest outreach')
                      where description = 'Hire the mixing desk'$q$,
                   'U04: ... or move it to another project');
select test.lives($q$update public.event_plan_actions set status = 'done' where description = 'Hire the mixing desk'$q$,
                  'U04: ... but can mark it done');
reset role;

-- U07: an input's receipt time follows its status.
select test.login('ul_a'); set role authenticated;
insert into public.project_inputs (project_id, title, requested_from_user_id, due_on)
select id, 'Equipment list', test.id('ul_b'), current_date + 7 from public.projects where name = 'M24 sound workshop';
reset role;
select test.login('ul_b'); set role authenticated;
update public.project_inputs set body = 'Desk, two monitors', status = 'received' where title = 'Equipment list';
update public.project_inputs set received_at = '2000-01-01' where title = 'Equipment list';
select test.ok((select received_at > now() - interval '1 minute' from public.project_inputs where title = 'Equipment list'),
               'U07: a received input cannot be back-dated');
reset role;

-- U08: volunteers needed stay within the project's dates.
select test.login('ul_a'); set role authenticated;
select test.throws($q$update public.projects set starts_at = starts_at + interval '30 days', ends_at = ends_at + interval '30 days'
                      where name = 'M24 sound workshop'$q$,
                   'U08: the dates cannot move away from the days volunteers are needed');
reset role;

-- ---------- Migration 25: approvals, safeguarding notes, shortfalls, phones and emails ----------
-- 1. Approvals: the Operations Lead approves church projects; the Resident Pastor owns none.
select test.login('rp'); set role authenticated;
select test.throws($q$insert into public.projects (level, name, starts_at, ends_at) values ('church', 'RP project', now() + interval '90 days', now() + interval '90 days 2 hours')$q$,
                   'M25: the Resident Pastor does not own projects');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format('update public.projects set owner_user_id = %L where name = %L', test.id('rp'), 'Harvest outreach'),
                   'M25: a project cannot be handed to the Resident Pastor');
insert into public.projects (level, name, starts_at, ends_at)
values ('church', 'M25 carol service', now() + interval '100 days', now() + interval '100 days 2 hours');
update public.projects set status = 'submitted' where name = 'M25 carol service';
select test.ok((public.project_readiness((select id from public.projects where name = 'M25 carol service')) ->> 'self_approval')::boolean,
               'M25: readiness flags that the Operations Lead would approve their own project');
reset role;
select test.login('ph'); set role authenticated;
update public.projects set status = 'approved' where name = 'M25 carol service';   -- finds no row it may change
reset role;
select test.ok((select status from public.projects where name = 'M25 carol service') = 'submitted',
               'M25: a Purpose Head does not approve church projects');
select test.login('ops'); set role authenticated;
select test.lives($q$update public.projects set status = 'approved' where name = 'M25 carol service'$q$,
                  'M25: the Operations Lead approves a church project, their own included');
select test.ok((select approved_by = owner_user_id from public.projects where name = 'M25 carol service'),
               'M25: ... recorded as self-approved (approver = owner)');
reset role;

-- 2. Safeguarding notes: restricted and logged.
select test.login('ops'); set role authenticated;
select test.lives(format('select public.set_event_safeguarding(%L, %L)', (select id from public.projects where name = 'Harvest outreach'), 'Two DBS-checked leaders at the children''s area'),
                  'M25: the event owner records safeguarding notes');
select test.throws('select * from public.event_safeguarding', 'M25: no one reads the safeguarding table directly');
select test.throws('select safeguarding_notes from public.event_plans', 'M25: the old open column is gone');
reset role;
select test.login('pastoral'); set role authenticated;
select test.ok(public.get_event_safeguarding((select id from public.projects where name = 'Harvest outreach')) like 'Two DBS%',
               'M25: the Pastoral Lead reads them');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('select public.get_event_safeguarding(%L)', (select id from public.projects where name = 'Harvest outreach')),
                  'M25: ... and the Resident Pastor');
select test.throws(format('select public.set_event_safeguarding(%L, %L)', (select id from public.projects where name = 'Harvest outreach'), 'x'),
                   'M25: ... but neither writes them');
reset role;
select test.login('ul_b'); set role authenticated;
select test.throws(format('select public.get_event_safeguarding(%L)', (select id from public.projects where name = 'Harvest outreach')),
                   'M25: a leader outside the event cannot read them');
reset role;
select test.login('nobody');
select test.ok((select count(*) from public.audit_log where action = 'view_safeguarding') >= 2,
               'M25: every view of safeguarding notes is logged');

-- 3. Volunteer shortfalls on the dashboards.
select test.login('ops'); set role authenticated;
insert into public.team_demand (project_id, unit_id, on_date, slots_needed)
select id, test.id('A1'), (starts_at at time zone 'Europe/London')::date, 400 from public.projects where name = 'M25 carol service';
reset role;
select test.login('coord'); set role authenticated;
select test.ok(exists (select 1 from public.volunteer_shortfalls() where project_name = 'M25 carol service' and unit_id = test.id('A1')),
               'M25: the Church Dashboard lists a coming project that is short of volunteers');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok(exists (select 1 from public.volunteer_shortfalls(test.id('A1')) where project_name = 'M25 carol service'),
               'M25: ... and My Unit shows it to the Team Lead of the short unit');
select test.throws(format('select * from public.volunteer_shortfalls(%L)', test.id('A2')),
                   'M25: ... but not another unit''s shortfalls');
reset role;
select test.login('editor'); set role authenticated;
select test.throws('select * from public.volunteer_shortfalls()', 'M25: roles outside the dashboard audience cannot list shortfalls');
reset role;

-- 4. Phones and emails.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.people set phones = '{"07700 900123","+44 161 496 0000"}', other_emails = '{"ada.work@example.org"}' where id = %L$q$, test.id('s3_member')),
                  'M25: a member has more phone numbers and email addresses');
select test.throws(format($q$update public.people set phones = '{"1111111","2222222","3333333","4444444"}' where id = %L$q$, test.id('s3_member')),
                   'M25: at most 3 phone numbers');
select test.throws(format($q$update public.people set phones = '{"call me"}' where id = %L$q$, test.id('s3_member')),
                   'M25: a phone number is digits (with +, spaces, brackets, dashes)');
select test.throws(format($q$update public.people set other_emails = '{"a@example.org","b@example.org","c@example.org"}' where id = %L$q$, test.id('s3_member')),
                   'M25: at most 3 email addresses in all');
select test.throws(format($q$update public.people set other_emails = '{"not-an-email"}' where id = %L$q$, test.id('s3_member')),
                   'M25: extra emails are checked like the main one');
select test.lives(format($q$select public.create_member('{"first_name":"Phone","surname":"Member","email":"phone.main@example.org","phones":[" 07700 900456 ",""],"other_emails":["Phone.Member@Example.org"]}', %L)$q$, test.id('A1')),
                  'M25: adding a member takes phones and extra emails');
select test.ok((select phones = '{"07700 900456"}' and other_emails = '{"phone.member@example.org"}' from public.people where surname = 'Member' and first_name = 'Phone'),
               'M25: ... trimmed, empty entries dropped, emails in lower case');
reset role;
select test.login('teci'); set role authenticated;
select test.throws(format($q$select public.create_member('{"first_name":"T","surname":"Phones","teci_stage_id":"%s","phones":["07700 900789"]}', null)$q$,
                          (select id from public.teci_stages where church_id = test.id('churchA') and stage_no = 1)),
                   'M25: the TECi route records no phone numbers (name, email and stage only)');
reset role;
select test.login('nobody');
select app.anonymise((select id from public.people where first_name = 'Phone' and surname = 'Member'));
select test.ok((select cardinality(phones) = 0 and cardinality(other_emails) = 0 from public.people where first_name = 'Former' and anonymised_at is not null
                and id = (select person_id from public.unit_memberships where person_id in (select id from public.people where anonymised_at is not null) order by joined_on desc limit 1)),
               'M25: anonymising wipes phone numbers and extra emails');

-- ---------- Security review 16 ----------
-- V01: the self-approval flag is recorded at approval, not worked out from today's owner.
-- (Read through to_jsonb so the checks report FAIL rather than stop if the column is missing.)
select test.login('ops'); set role authenticated;
update public.projects set owner_user_id = test.id('ph') where name = 'M25 carol service';
update public.projects set owner_user_id = test.id('ph') where name = 'M24 sound workshop';
reset role;
select test.ok(coalesce((select (to_jsonb(p) ->> 'self_approved')::boolean from public.projects p where name = 'M25 carol service'), false),
               'V01: a self-approved project stays flagged after its owner changes');
select test.ok(coalesce((select not (to_jsonb(p) ->> 'self_approved')::boolean and approved_by = owner_user_id
                         from public.projects p where name = 'M24 sound workshop'), false),
               'V01: ... and a project handed to its approver is not shown as self-approved');
select test.login('ph'); set role authenticated;
select test.throws($q$update public.projects set self_approved = false where name = 'M25 carol service'$q$,
                   'V01: the flag cannot be cleared by hand');
reset role;
select test.ok(coalesce((select (to_jsonb(p) ->> 'self_approved')::boolean from public.projects p where name = 'M25 carol service'), false),
               'V01: ... and is still set');

-- V02: no approval in the same request as a change of level or unit (the new level's approver
-- would decide a project the old level's approver never saw).
select test.login('ops'); set role authenticated;
insert into public.projects (level, unit_id, name, starts_at, ends_at)
values ('unit', test.id('A1'), 'V02 unit social', now() + interval '120 days', now() + interval '120 days 2 hours');
update public.projects set status = 'submitted' where name = 'V02 unit social';
select test.throws($q$update public.projects set level = 'church', unit_id = null, status = 'approved' where name = 'V02 unit social'$q$,
                   'V02: the Operations Lead cannot turn a submitted unit project into a church project and approve it in one step');
reset role;
select test.ok((select status = 'submitted' and approved_by is null from public.projects where name = 'V02 unit social'),
               'V02: ... it stays waiting for the Purpose Head');

-- V03: writes to safeguarding notes are audited against the event, never with the text.
select test.ok(exists (select 1 from public.audit_log a
                       where a.table_name = 'event_safeguarding' and a.action in ('insert', 'update', 'delete')
                         and a.record_id = (select id from public.projects where name = 'Harvest outreach')),
               'V03: a safeguarding write is audited against its event');
select test.ok(not exists (select 1 from public.audit_log a where a.table_name = 'event_safeguarding' and a.detail::text like '%DBS%'),
               'V03: ... without the text of the notes');
-- Sound: no direct writes, no other church, the system copy kept.
select test.login('ops'); set role authenticated;
select test.throws(format($q$insert into public.event_safeguarding (project_id, church_id, notes) values (%L, %L, 'x')$q$,
                          (select id from public.projects where name = 'M25 carol service'), test.id('churchA')),
                   'V03: no one writes the safeguarding table directly');
reset role;
select test.login('b_ops'); set role authenticated;
select test.throws(format('select public.get_event_safeguarding(%L)', (select id from public.projects where name = 'Harvest outreach')),
                   'V03: another church''s Operations Lead cannot read the notes');
select test.throws(format('select public.set_event_safeguarding(%L, %L)', (select id from public.projects where name = 'Harvest outreach'), 'x'),
                   'V03: ... or write them');
select test.ok(not exists (select 1 from public.volunteer_shortfalls() s
                           join public.projects p on p.id = s.project_id where p.church_id = test.id('churchA')),
               'V03: shortfalls never list another church''s projects');
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format('select public.create_sunday_service(%L)', current_setting('test.sun6')::date + 14),
                   'V03: the Resident Pastor cannot set up a Sunday (it would make them its owner)');
reset role;

-- V04 and V05: list entries are never empty or repeated.
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.people set phones = '{NULL}' where id = %L$q$, test.id('s3_member')),
                   'V04: a phone list cannot hold an empty (null) entry');
select test.throws(format($q$update public.people set other_emails = array[null, 'x@example.org'] where id = %L$q$, test.id('s3_member')),
                   'V04: ... nor an email list');
select test.throws(format($q$update public.people set phones = '{"07700 900123","07700 900123"}' where id = %L$q$, test.id('s3_member')),
                   'V05: the same phone number is not kept twice');
select test.throws(format($q$update public.people set email = 'dup.v05@example.org', other_emails = '{"dup.v05@example.org"}' where id = %L$q$, test.id('s3_member')),
                   'V05: an extra email cannot repeat the main email');
select test.lives(format($q$select public.create_member('{"first_name":"Dup","surname":"Lists","email":"Dup.Lists@example.org","phones":["07700 900111","07700 900111"],"other_emails":["dup.lists@example.org","Other.Dup@example.org","other.dup@example.org"]}', %L)$q$, test.id('A1')),
                  'V05: adding a member with repeated entries works');
select test.ok((select phones = '{"07700 900111"}' and other_emails = '{"other.dup@example.org"}' from public.people where first_name = 'Dup' and surname = 'Lists'),
               'V05: ... and keeps each phone and email once, the main email only as the main one');
reset role;

-- ---------- Migration 26: one-to-ones (slice 5) ----------
-- s3_member's one-to-one in A1 this quarter was written by ul_a (the Team Lead); ul_b is A1's
-- Deputy; 'ph' is A1's Purpose Head.
select test.login('nobody');
insert into test.ids select 'oto1', o.id from public.one_to_ones o
where o.person_id = test.id('s3_member') and o.unit_id = test.id('A1') order by o.held_on desc limit 1;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.one_to_ones set sense_of_family = 'Feels part of the team', competence = 'Confident on camera 2' where id = %L$q$, test.id('oto1')),
                  'M26: the Team Lead records sense of family and competence');
select test.lives(format('select public.set_one_to_one_walk(%L, %L)', test.id('oto1'), 'Reading through John; joined a prayer group'),
                  'M26: ... and their personal walk with God, held apart');
select test.ok(public.get_one_to_one_walk(test.id('oto1')) like 'Reading through John%', 'M26: the Team Lead who wrote it reads it back');
select test.throws('select * from public.one_to_one_walk', 'M26: no one reads the walk-with-God table directly');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format('select public.get_one_to_one_walk(%L)', test.id('oto1')), 'M26: the G-Squad Coordinator reads it');
select test.throws(format('select public.set_one_to_one_walk(%L, %L)', test.id('oto1'), 'x'), 'M26: ... but does not write it');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('select public.get_one_to_one_walk(%L)', test.id('oto1')), 'M26: the Resident Pastor reads it');
select test.ok(jsonb_array_length(public.export_person(test.id('s3_member')) -> 'one_to_one_walk') = 1,
               'M26: a subject access export includes it');
reset role;
select test.login('ph'); set role authenticated;
select test.ok(exists (select 1 from public.one_to_ones where id = test.id('oto1') and sense_of_family is not null),
               'M26: the Purpose Head reads the rest of the one-to-one');
select test.throws(format('select public.get_one_to_one_walk(%L)', test.id('oto1')), 'M26: ... but not the walk with God');
reset role;
select test.login('ul_b'); set role authenticated;
select test.throws(format('select public.get_one_to_one_walk(%L)', test.id('oto1')), 'M26: the Deputy Team Lead does not read it');
reset role;
select test.login('nobody');
select test.ok((select count(*) from public.audit_log where action = 'view_walk' and record_id = test.id('oto1')) >= 3,
               'M26: every view of the walk with God is logged');

-- Leadership questions and answers.
select test.login('ul_a'); set role authenticated;
select test.throws($q$insert into public.one_to_one_prompts (question, starts_on, ends_on) values ('Team Leads cannot ask', current_date, current_date + 30)$q$,
                   'M26: Team Leads do not set the leadership questions');
reset role;
select test.login('coord'); set role authenticated;
select test.lives($q$insert into public.one_to_one_prompts (question, starts_on, ends_on) values ('How are you finding the new service times?', date_trunc('quarter', current_date)::date, current_date + 60)$q$,
                  'M26: the G-Squad Coordinator sets a leadership question for a period');
insert into public.one_to_one_prompts (question, starts_on, ends_on) values ('An old question', current_date - 400, current_date - 300);
reset role;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.one_to_one_answers (one_to_one_id, prompt_id, answer)
                            values (%L, (select id from public.one_to_one_prompts where question like 'How are you finding%%'), 'The 10:00 start suits me')$q$, test.id('oto1')),
                  'M26: the Team Lead records the answer in the one-to-one');
select test.throws(format($q$insert into public.one_to_one_answers (one_to_one_id, prompt_id, answer)
                             values (%L, (select id from public.one_to_one_prompts where question = 'An old question'), 'x')$q$, test.id('oto1')),
                   'M26: ... only for questions asked when it was held');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select count(*) from public.one_to_one_answers where one_to_one_id = test.id('oto1')) = 1,
               'M26: answers are read by whoever reads the one-to-one');
select test.throws(format($q$insert into public.one_to_one_answers (one_to_one_id, prompt_id, answer)
                             values (%L, (select id from public.one_to_one_prompts where question like 'How are you finding%%'), 'y')$q$, test.id('oto1')),
                   'M26: ... and written only by the Team Lead who wrote it');
reset role;
select test.login('ul_b'); set role authenticated;
select test.ok((select count(*) from public.one_to_one_answers) = 0, 'M26: the Deputy Team Lead sees no answers');
reset role;
select test.login('coord'); set role authenticated;
select test.throws($q$delete from public.one_to_one_prompts where question like 'How are you finding%'$q$,
                   'M26: an answered question is switched off, not deleted');
reset role;

-- ---------- Security review 17 (one-to-ones) ------------------------------------------
-- W01: the audit log's entries about walk-with-God notes (who wrote, changed or viewed them)
-- are for the Resident Pastor only, like those about faith fields and pastoral notes.
select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.audit_log where table_name = 'one_to_one_walk' or action = 'view_walk') = 0,
               'W01: the Operations Lead does not see who wrote or viewed walk-with-God notes');
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select count(*) from public.audit_log where table_name = 'one_to_one_walk' or action = 'view_walk') >= 4,
               'W01: ... the Resident Pastor still does');
reset role;

-- W02: a one-to-one is never dated in the future, and its date cannot move outside the
-- period of a leadership question it already has an answer to. otoW is s3_member's one-to-one
-- in A1 last quarter (fixture, written by ul_a).
select test.login('nobody');
insert into public.one_to_ones (church_id, person_id, unit_id, lead_user_id, quarter_start, held_on, feeling)
values (test.id('churchA'), test.id('s3_member'), test.id('A1'), test.id('ul_a'),
        date_trunc('quarter', current_date - interval '3 months')::date,
        date_trunc('quarter', current_date - interval '3 months')::date + 10, 'doing_well');
insert into test.ids select 'otoW', o.id from public.one_to_ones o
where o.person_id = test.id('s3_member') and o.unit_id = test.id('A1')
  and o.quarter_start = date_trunc('quarter', current_date - interval '3 months')::date;
select test.login('ul_a'); set role authenticated;
select test.throws(format('update public.one_to_ones set held_on = current_date + 1 where id = %L', test.id('oto1')),
                   'W02: a one-to-one cannot be dated in the future');
select test.lives(format('update public.one_to_ones set held_on = held_on + 1 where id = %L', test.id('otoW')),
                  'W02: ... and with no answers its date moves freely within the quarter');
select test.lives(format('update public.one_to_ones set held_on = held_on - 1 where id = %L', test.id('otoW')),
                  'W02: ... (and back)');
reset role;
select test.login('coord'); set role authenticated;
insert into public.one_to_one_prompts (question, starts_on, ends_on)
select 'A one-day question', o.held_on, o.held_on from public.one_to_ones o where o.id = test.id('otoW');
reset role;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.one_to_one_answers (one_to_one_id, prompt_id, answer)
                            values (%L, (select id from public.one_to_one_prompts where question = 'A one-day question'), 'Answered on the day')$q$, test.id('otoW')),
                  'W02 fixture: the one-day question is answered');
select test.throws(format('update public.one_to_ones set held_on = held_on + 1 where id = %L', test.id('otoW')),
                   'W02: the date cannot move outside the period of a question already answered');
reset role;

-- W03: once answered, a leadership question keeps its wording, and its period always covers
-- the one-to-ones that answered it. The author is always the caller.
select test.login('coord'); set role authenticated;
select test.throws($q$update public.one_to_one_prompts set question = 'Something else entirely' where question like 'How are you finding%'$q$,
                   'W03: an answered question cannot be reworded');
select test.throws($q$update public.one_to_one_prompts set starts_on = starts_on - 1, ends_on = ends_on - 1 where question = 'A one-day question'$q$,
                   'W03: ... nor re-dated so its answers fall outside it');
select test.lives($q$update public.one_to_one_prompts set ends_on = ends_on + 10 where question = 'A one-day question'$q$,
                  'W03: ... but its period can grow');
select test.lives($q$update public.one_to_one_prompts set question = 'An old question, reworded' where question = 'An old question'$q$,
                  'W03: an unanswered question can still be reworded');
insert into public.one_to_one_prompts (question, starts_on, ends_on, created_by)
select 'Who asked?', current_date, current_date, test.id('ul_a');
select test.ok((select created_by from public.one_to_one_prompts where question = 'Who asked?') = test.id('coord'),
               'W03: a question is always recorded as set by the caller');
select test.throws(format($q$update public.one_to_one_prompts set created_by = %L where question = 'Who asked?'$q$, test.id('ul_a')),
                   'W03: ... and its author cannot be changed');
reset role;

-- =====================================================================================
-- X. Slice 6 (migration 27): starting, content, snapshot, sending, test list
-- =====================================================================================
insert into test.ids select 'iss1', id from public.newsletter_issues
  where issue_month = (date_trunc('month', now()) + interval '1 month')::date;

-- X01: starting an issue makes its project, the issue and a team update per Team Lead.
select test.login('ul_a'); set role authenticated;
select test.throws($q$select public.start_newsletter_issue((date_trunc('month', now()) + interval '2 months')::date)$q$,
                   'X01: a Team Lead cannot start an issue');
reset role;
select test.login('rp'); set role authenticated;
select test.throws($q$select public.start_newsletter_issue((date_trunc('month', now()) + interval '2 months')::date)$q$,
                   'X01: ... nor the Resident Pastor (approves, does not own projects)');
reset role;
select test.login('editor'); set role authenticated;
select test.throws($q$select public.start_newsletter_issue((date_trunc('month', now()) - interval '1 month')::date)$q$,
                   'X01: an issue cannot be started for a past month');
select test.throws($q$select public.start_newsletter_issue((date_trunc('month', now()) + interval '1 month')::date)$q$,
                   'X01: one issue per month');
select test.lives($q$select public.start_newsletter_issue((date_trunc('month', now()) + interval '2 months')::date)$q$,
                  'X01: an editor starts an issue');
reset role;
insert into test.ids select 'iss2', id from public.newsletter_issues
  where issue_month = (date_trunc('month', now()) + interval '2 months')::date;
select test.ok((select p.owner_user_id = test.id('editor') and p.level = 'church' and p.status = 'draft'
                from public.newsletter_issues i join public.projects p on p.id = i.project_id where i.id = test.id('iss2')),
               'X01: the issue has a draft church project owned by the editor');
select test.ok((select count(*) from public.project_inputs pi join public.newsletter_issues i on i.project_id = pi.project_id
                where i.id = test.id('iss2'))
               = (select count(*) from public.units u join public.role_assignments ra on ra.unit_id = u.id
                  where ra.role = 'unit_lead' and ra.is_active and u.is_active and u.church_id = test.id('churchA')),
               'X01: a team update is requested from every active Team Lead');
select test.ok((select bool_and(pi.due_on >= current_date + 7) from public.project_inputs pi
                join public.newsletter_issues i on i.project_id = pi.project_id where i.id = test.id('iss2')),
               'X01: team updates are due in good time');

-- X02: content for the app; a Team Lead gives their update; editors leave items out.
select test.login('ul_a'); set role authenticated;
select test.throws(format('select public.newsletter_issue_content(%L)', test.id('iss2')), 'X02: a Team Lead cannot read the issue content');
update public.project_inputs set body = 'Production trained three new camera operators.', status = 'received'
where requested_from_user_id = test.id('ul_a') and unit_id = test.id('A1')
  and project_id = (select id from public.projects where name like 'The Greatness Brief: %');   -- Team Leads cannot read issues
reset role;
select test.login('editor'); set role authenticated;
select test.ok(jsonb_array_length(public.newsletter_issue_content(test.id('iss2')) -> 'team_updates') = 1,
               'X02: a received team update appears in the content');
select test.ok(public.newsletter_issue_content(test.id('iss2')) ? 'baptisms', 'X02: baptism counts are in the content');
update public.newsletter_issues set excluded = array[(select id from public.project_inputs where body like 'Production trained%')]
where id = test.id('iss2');
select test.ok((public.newsletter_issue_content(test.id('iss2')) -> 'team_updates' -> 0 ->> 'excluded')::boolean,
               'X02: an excluded update is shown to editors as left out');
select test.throws($q$select count(*) from public.newsletter_snapshots$q$, 'X02: editors cannot read snapshots');
select test.throws($q$select count(*) from public.newsletter_deliveries$q$, 'X02: editors cannot read who received it');
select test.throws($q$update public.newsletter_issues set send_on = current_date - 1$q$, 'X02: a send date cannot be in the past');
reset role;

-- X03: the test list and the live switch.
select test.login('editor'); set role authenticated;
update public.church_settings set newsletter_test_recipients = '{editor@example.org}';
reset role;
select test.ok((select cardinality(newsletter_test_recipients) = 0 from public.church_settings where church_id = test.id('churchA')),
               'X03: an editor cannot set the test list');
select test.login('coord'); set role authenticated;
select test.throws($q$update public.church_settings set newsletter_test_recipients = '{Not An Email}'$q$, 'X03: test addresses must be valid');
select test.throws($q$update public.church_settings set newsletter_test_recipients = '{coord@example.org,someone@outside.example}'$q$,
                   'Y04: a test address must be a leader''s sign-in address');
select test.lives($q$update public.church_settings set newsletter_test_recipients = '{coord@example.org,editor@example.org}'$q$,
                  'X03: the Coordinator sets the test list');
reset role;
-- Migration 41: the Resident Pastor approves the Brief but does not switch on sending.
select test.login('rp'); set role authenticated;
select test.throws($q$update public.church_settings set newsletter_live = true$q$,
                   'M41: the Resident Pastor cannot switch on sending to members');
reset role;
-- SECURITY REVIEW 40 B03: test.throws passes on any error; check the refusal is the role's.
select test.ok((select detail like 'Only the G-Squad Coordinator switches on%' from test.results
                where name = 'M41: the Resident Pastor cannot switch on sending to members'),
               'B03: ... refused because only the Coordinator switches it on');
select test.login('ops'); set role authenticated;
select test.throws($q$update public.church_settings set newsletter_live = true$q$, 'X03: ... nor the Operations Lead');
reset role;
select test.ok((select count(*) from public.audit_log where table_name = 'church_settings' and detail -> 'columns' ? 'newsletter_test_recipients') >= 1,
               'X03: changes to the test list are logged');

-- X04: test sends: allowed readers, ten a day, logged.
select test.login('ul_a'); set role authenticated;
select test.throws(format('select public.newsletter_test_send(%L)', test.id('iss2')), 'X04: a Team Lead cannot send a test');
reset role;
select test.login('editor'); set role authenticated;
select test.ok(public.newsletter_test_send(test.id('iss2')) = '{coord@example.org,editor@example.org}', 'X04: a test send returns the test list');
select public.newsletter_test_send(test.id('iss2')) from generate_series(1, 9);
select test.throws(format('select public.newsletter_test_send(%L)', test.id('iss2')), 'X04: at most ten test sends a day per issue');
reset role;

-- X05: approval takes a snapshot; Send now; the job's functions are service-role only.
select test.login('editor'); set role authenticated;
update public.newsletter_issues set status = 'awaiting_coordinator' where id = test.id('iss2');
reset role;
select test.login('coord'); set role authenticated;
update public.newsletter_issues set status = 'awaiting_pastor', approved_version = public.newsletter_issue_content(id) ->> 'version'
where id = test.id('iss2');
select test.throws(format('update public.newsletter_issues set send_now_at = now() where id = %L', test.id('iss2')),
                   'X05: Send now only once approved');
reset role;
-- Y01: the Team Lead rewrites their update after the Coordinator approved.
select test.login('ul_a'); set role authenticated;
update public.project_inputs set body = 'Production trained three new camera operators. Also, something nobody approved.'
where body like 'Production trained%';
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format($q$update public.newsletter_issues set status = 'approved', approved_version = public.newsletter_issue_content(id) ->> 'version'
                             where id = %L$q$, test.id('iss2')),
                   'Y01: content changed after the Coordinator approved cannot get final approval');
reset role;
select test.login('ul_a'); set role authenticated;
update public.project_inputs set body = 'Production trained three new camera operators.' where body like 'Production trained%';
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format($q$update public.newsletter_issues set status = 'approved', approved_version = md5('what I saw yesterday') where id = %L$q$, test.id('iss2')),
                   'Y01: the Resident Pastor cannot approve a version they were not shown');
update public.newsletter_issues set status = 'approved', approved_version = public.newsletter_issue_content(id) ->> 'version'
where id = test.id('iss2');
reset role;
select test.ok((select status = 'approved' from public.newsletter_issues where id = test.id('iss2')),
               'Y01: the version the Coordinator approved gets final approval');
select test.ok((select count(*) from public.newsletter_snapshots where issue_id = test.id('iss2')) = 1, 'X05: final approval takes a snapshot');
select test.ok((select jsonb_array_length(content -> 'team_updates') from public.newsletter_snapshots where issue_id = test.id('iss2')) = 0,
               'X05: the snapshot leaves out what editors excluded');
select test.login('editor'); set role authenticated;
select test.throws(format('update public.newsletter_issues set send_now_at = now() where id = %L', test.id('iss2')),
                   'X05: an editor cannot press Send now');
select test.throws(format('update public.newsletter_issues set send_attempts = 3 where id = %L', test.id('iss2')),
                   'X05: nobody edits the sending record');
select test.throws('select * from public.newsletter_claim_due()', 'X05: signed-in users cannot claim issues to send');
select test.throws(format('select * from public.newsletter_next_recipients(%L)', test.id('iss2')), 'X05: ... nor list recipients and their links');
select test.throws(format('select public.newsletter_finish(%L)', test.id('iss2')), 'X05: ... nor mark an issue sent');
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format('update public.newsletter_issues set send_now_at = now() where id = %L', test.id('iss2')),
                   'M41: the Resident Pastor approves but cannot press Send now');
reset role;
select test.ok((select detail like 'Only the G-Squad Coordinator can send%' from test.results
                where name = 'M41: the Resident Pastor approves but cannot press Send now'),
               'B03: ... refused because only the Coordinator sends (the issue is approved)');
select test.login('coord'); set role authenticated;
select test.lives(format('update public.newsletter_issues set send_now_at = now() where id = %L', test.id('iss2')),
                  'X05: the Coordinator presses Send now');
reset role;

-- X06: the job sends to the test list only while real sending is off.
select test.login(''); set role service_role;
select test.ok((select count(*) from public.newsletter_claim_due() where issue_id = test.id('iss2') and not live) = 1,
               'X06: the job claims the due issue, in test mode');
select test.ok((select count(*) from public.newsletter_claim_due()) = 0, 'X06: a claimed issue is not claimed twice');
create temporary table x_tests as select * from public.newsletter_next_recipients(test.id('iss2'));
select test.ok((select array_agg(email order by email) from x_tests) = '{coord@example.org,editor@example.org}'
               and (select bool_and(person_id is null and links is null) from x_tests),
               'X06: in test mode only the test list is returned, with no personal links');
select test.ok(not exists (select 1 from public.newsletter_next_recipients(test.id('iss2'))),
               'Y03: recipients handed over are not handed over again in the same run');
reset role;
select test.ok((select count(*) from public.newsletter_deliveries where issue_id = test.id('iss2') and provider_id is null) = 2,
               'Y03: they are recorded as handed over, not yet confirmed');
select test.login('editor'); set role authenticated;
select test.throws(format($q$update public.newsletter_issues set headline = 'Changed mid-send' where id = %L$q$, test.id('iss2')),
                   'X06: an issue cannot be edited while it is being sent');
reset role;
select test.login(''); set role service_role;
select public.newsletter_record_deliveries(test.id('iss2'), '[{"test_address":"coord@example.org","provider_id":"t1"}]');
select test.ok(public.newsletter_finish(test.id('iss2'), null) = 'retry', 'X06: with someone left, the run is retried');
select test.throws(format('select * from public.newsletter_next_recipients(%L)', test.id('iss2')),
                   'X06: ... and a released claim gives no recipients until claimed again');
reset role;
select test.ok((select send_started_at is null and send_error is not null from public.newsletter_issues where id = test.id('iss2')),
               'X06: the claim is released with a note');
select test.login(''); set role service_role;
select test.ok((select count(*) from public.newsletter_claim_due() where issue_id = test.id('iss2')) = 1,
               'Y03: the next run claims it again and releases the unconfirmed recipient');
select test.ok((select array_agg(email) from public.newsletter_next_recipients(test.id('iss2'))) = '{editor@example.org}',
               'X06: a retry skips who already received it');
select public.newsletter_record_deliveries(test.id('iss2'), '[{"test_address":"editor@example.org","provider_id":"t2"}]');
select test.ok(public.newsletter_finish(test.id('iss2'), null) = 'sent', 'X06: when everyone has it, the issue is sent');
reset role;
select test.ok((select status = 'sent' and sent_as_test and sent_at is not null from public.newsletter_issues where id = test.id('iss2')),
               'X06: a test-mode issue is marked as sent to the test list');
select test.ok(not exists (select 1 from public.newsletter_snapshots where issue_id = test.id('iss2')),
               'Y09: the snapshot (person ids, names, birthdays) is deleted once sent');
select test.login('editor'); set role authenticated;
select test.ok((select total from public.newsletter_issue_stats(test.id('iss2')) where item = 'delivered') = 2, 'X06: editors see how many received it');
reset role;

-- X07 fixture: earlier sections anonymised p1 to p3, so two new members (system change).
select test.login('');
do $$
declare v uuid;
begin
  insert into public.people (church_id, first_name, surname, email, birth_day, birth_month, celebration_opt_in, date_joined)
  values (test.id('churchA'), 'Nia', 'Brief', 'nia@example.org', 9, extract(month from current_date + interval '1 month')::int, true, current_date - 100)
  returning id into v;
  insert into test.ids values ('pN1', v);
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Obi', 'Brief', 'obi@example.org', current_date - 100) returning id into v;
  insert into test.ids values ('pN2', v);
end $$;
-- SECURITY REVIEW 40 B02: sending to members cannot be switched on while sample people remain.
select test.login('');
insert into public.people (church_id, first_name, surname, email, date_joined)
values (test.id('churchA'), 'Sam', 'Sample', 'b02@g-squad.example', current_date - 10);
select test.login('coord'); set role authenticated;
select test.throws($q$update public.church_settings set newsletter_live = true$q$,
                   'B02: not switched on while sample people are in the church');
reset role;
select test.ok((select detail like 'Remove the sample data%' from test.results
                where name = 'B02: not switched on while sample people are in the church'),
               'B02: ... and says to remove the sample data');
select test.login('');
delete from public.people where email = 'b02@g-squad.example';
-- X07: live sending. Only the G-Squad Coordinator switches it on (migration 41).
select test.login('coord'); set role authenticated;
select test.lives($q$update public.church_settings set newsletter_live = true$q$, 'X07: the Coordinator switches on sending to members');
reset role;
-- The first issue (next month) is put back to the Resident Pastor's step (system change) and approved.
select test.login('');
update public.newsletter_issues set status = 'awaiting_pastor', send_on = current_date,
       approved_version = app.newsletter_content_version(id) where id = test.id('iss1');
select test.login('rp'); set role authenticated;
update public.newsletter_issues set status = 'approved', approved_version = public.newsletter_issue_content(id) ->> 'version'
where id = test.id('iss1');
reset role;
select test.ok((select count(*) from public.newsletter_snapshots s, jsonb_array_elements(s.content -> 'celebrations') c
                where s.issue_id = test.id('iss1') and c ->> 'kind' = 'birthday' and c ? 'person_id') = 1,
               'X07: the snapshot holds the opted-in birthday');
-- Nia withdraws her celebration opt-in after approval.
select test.login('');
update public.people set celebration_opt_in = false where id = test.id('pN1');
select test.login('coord'); set role authenticated;
update public.newsletter_issues set send_now_at = now() where id = test.id('iss1');
reset role;
select test.login(''); set role service_role;
select test.ok((select count(*) from public.newsletter_claim_due() where issue_id = test.id('iss1') and live) = 1,
               'X07: the job claims the issue for real sending');
select test.ok(jsonb_array_length(public.newsletter_send_content(test.id('iss1')) -> 'celebrations') = 0,
               'X07: a celebration withdrawn after approval is left out');
select test.ok(not (public.newsletter_send_content(test.id('iss1'))::text like '%person_id%'),
               'X07: the content sent has no person ids');
create temporary table x_recipients as select * from public.newsletter_next_recipients(test.id('iss1'), 100);
reset role;
select test.ok((select count(*) from x_recipients)
               = (select count(*) from public.people where church_id = test.id('churchA') and status = 'active'
                  and newsletter_subscribed and email is not null and anonymised_at is null),
               'X07: every subscribed member with an email is a recipient');
select test.ok((select bool_and(links ? 'unsubscribe' and jsonb_typeof(links -> 'react') = 'object') from x_recipients),
               'X07: each recipient gets their own unsubscribe and reaction links');
select test.ok((select count(*) from public.email_link_tokens where issue_id = test.id('iss1') and purpose = 'unsubscribe')
               = (select count(*) from x_recipients), 'X07: only link hashes are stored, one unsubscribe link each');
select test.login(''); set role service_role;
select test.ok((select public.peek_email_link(links ->> 'unsubscribe') ->> 'purpose' from x_recipients where person_id = test.id('pN2')) = 'unsubscribe',
               'X07: a link can be checked without using it');
select test.ok((select public.redeem_email_link(links ->> 'unsubscribe') from x_recipients where person_id = test.id('pN2')) = 'unsubscribe',
               'X07: an unsubscribe link works');
-- Migration 62: one vote link per option; choosing again changes the choice; counts only.
select test.ok((select bool_and(jsonb_typeof(links -> 'vote') = 'object' and (select count(*) from jsonb_object_keys(links -> 'vote')) = 2) from x_recipients),
               'M62: each recipient gets a link per poll option');
select test.ok((select public.peek_email_link(links -> 'vote' ->> '2') ->> 'option' from x_recipients where person_id = test.id('pN1')) = 'Careers and calling',
               'M62: a vote link says which option it chooses, without using it');
select test.ok((select public.redeem_email_link(links -> 'vote' ->> '1') from x_recipients where person_id = test.id('pN1')) = 'vote',
               'M62: a vote link records the choice');
select public.redeem_email_link(links -> 'vote' ->> '2') from x_recipients where person_id = test.id('pN1');
select test.ok((select count(*) from public.newsletter_poll_votes where issue_id = test.id('iss1')) = 1
               and (select poll_option from public.newsletter_poll_votes where person_id = test.id('pN1')) = 2,
               'M62: one choice per member; choosing again changes it');
select public.newsletter_record_deliveries(test.id('iss1'),
  (select jsonb_agg(jsonb_build_object('person_id', person_id, 'provider_id', 'p')) from x_recipients where person_id = test.id('pN1')));
reset role;
select test.ok(not (select newsletter_subscribed from public.people where id = test.id('pN2')), 'X07: ... and the member is unsubscribed');
select test.login('anon'); set role anon;
select test.throws($q$select public.peek_email_link('x')$q$, 'X07: anonymous callers cannot check links');
reset role;
select test.login('editor'); set role authenticated;
select test.throws(format($q$update public.newsletter_issues set headline = 'Too late' where id = %L$q$, test.id('iss1')),
                   'X07: once anyone has received it, the issue cannot change');
select test.ok((select total from public.newsletter_issue_stats(test.id('iss1')) where item = 'poll' and label = 'Careers and calling') = 1,
               'M62: editors see votes per option, counts only');
reset role;
select test.login('ops'); set role authenticated;
select test.throws('select count(*) from public.newsletter_poll_votes', 'AA07: the Operations Lead cannot read who chose what');
select test.ok((public.export_person(test.id('pN1')) -> 'newsletter_poll_votes' -> 0 ->> 'chose') = 'Careers and calling',
               'AA02: a member''s own choice is in their export, in words');
reset role;
select test.login('rp'); set role authenticated;
select test.throws('select count(*) from public.newsletter_poll_votes', 'AA07: the Resident Pastor cannot read who chose what');
reset role;
select test.login('editor'); set role authenticated;
reset role;
-- Y02: "Stop sending to members" part-way stops the issue; it never moves to the test list.
select test.login('coord'); set role authenticated;
update public.church_settings set newsletter_live = false;
reset role;
select test.login(''); set role service_role;
select test.throws(format('select * from public.newsletter_next_recipients(%L)', test.id('iss1')),
                   'Y02: no more members are handed over once sending to members is switched off');
select test.ok(public.newsletter_finish(test.id('iss1'), null) = 'retry', 'Y02: ... and the issue is not marked sent');
select test.ok((select count(*) from public.newsletter_claim_due() where issue_id = test.id('iss1')) = 0,
               'Y02: ... nor claimed again (not even for the test list)');
reset role;
select test.ok((select send_error = 'Sending to members was switched off' and send_live from public.newsletter_issues where id = test.id('iss1')),
               'Y02: the issue says why it stopped and stays a members'' issue');
select test.login('coord'); set role authenticated;
update public.church_settings set newsletter_live = true;
reset role;
select test.login(''); set role service_role;
select test.ok((select count(*) from public.newsletter_claim_due() where issue_id = test.id('iss1') and live) = 1,
               'Y02: switched back on, it carries on for members');
create temporary table x_again as select * from public.newsletter_next_recipients(test.id('iss1'), 100);
reset role;
select test.ok(not exists (select 1 from x_again where person_id in (test.id('pN1'), test.id('pN2')))
               and (select count(*) from x_again) = (select count(*) from x_recipients) - 2,
               'Y03: who already had it, and who unsubscribed, are not sent it again');
select test.login(''); set role service_role;
select public.newsletter_record_deliveries(test.id('iss1'),
  (select jsonb_agg(jsonb_build_object('person_id', person_id, 'provider_id', 'p')) from x_again));
select test.ok(public.newsletter_finish(test.id('iss1'), null) = 'sent', 'X07: the unsubscribed member is not waited for; the issue is sent');
reset role;
select test.ok((select status = 'sent' and not sent_as_test from public.newsletter_issues where id = test.id('iss1')), 'X07: sent to members');
select test.login('ops'); set role authenticated;
select test.ok(jsonb_array_length(public.export_person(test.id('pN1')) -> 'newsletter_deliveries') = 1,
               'X07: a subject access export lists the newsletters sent');
reset role;
select test.login('coord'); set role authenticated;
select test.lives($q$update public.church_settings set newsletter_live = false$q$, 'X07: the Coordinator can switch real sending off');
-- SECURITY REVIEW 40 B03: stopping stays open to the Resident Pastor and Operations Lead (a brake,
-- not a send); an editor, whom the database refuses, changes nothing.
update public.church_settings set newsletter_live = true;
reset role;
select test.login('rp'); set role authenticated;
select test.lives($q$update public.church_settings set newsletter_live = false$q$, 'B03: the Resident Pastor can still stop sending to members');
reset role;
select test.login('coord'); set role authenticated;
update public.church_settings set newsletter_live = true;
reset role;
select test.login('editor'); set role authenticated;
update public.church_settings set newsletter_live = false;
reset role;
select test.ok((select newsletter_live from public.church_settings where church_id = test.id('churchA')),
               'B03: an editor cannot stop sending');
select test.login('ops'); set role authenticated;
select test.lives($q$update public.church_settings set newsletter_live = false$q$, 'B03: the Operations Lead can still stop sending to members');
reset role;
select test.login('');
update public.people set celebration_opt_in = true where id = test.id('pN1');
update public.people set newsletter_subscribed = true where id = test.id('pN2');

-- =====================================================================================
-- Y. Security review 18 (slice 6)
-- =====================================================================================
select test.login('editor'); set role authenticated;
select public.start_newsletter_issue((date_trunc('month', now()) + interval '3 months')::date);
reset role;
insert into test.ids select 'iss3', id from public.newsletter_issues
  where issue_month = (date_trunc('month', now()) + interval '3 months')::date;
insert into test.ids select 'iss3p', project_id from public.newsletter_issues where id = test.id('iss3');

-- Y05: the issue's project collects team updates and nothing else.
select test.login('editor'); set role authenticated;
select test.throws(format($q$insert into public.team_demand (project_id, unit_id, on_date, slots_needed)
                             values (%L, %L, (date_trunc('month', now()) + interval '3 months')::date + 5, 2)$q$, test.id('iss3p'), test.id('A1')),
                   'Y05: the editor who owns an issue''s project cannot ask units for volunteers on it');
select test.throws(format($q$insert into public.event_plans (project_id, size, complexity) values (%L, 'small', 'low')$q$, test.id('iss3p')),
                   'Y05: ... nor add an event plan');
select test.throws(format($q$update public.projects set status = 'submitted' where id = %L$q$, test.id('iss3p')),
                   'Y05: ... nor submit it for approval onto the calendar');
select test.throws(format($q$update public.projects set starts_at = starts_at - interval '1 day' where id = %L$q$, test.id('iss3p')),
                   'Y05: ... nor move its dates');
select test.lives(format($q$update public.projects set description = 'Team updates for the issue.' where id = %L$q$, test.id('iss3p')),
                  'Y05: its description can still be changed');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format($q$insert into public.team_demand (project_id, unit_id, on_date, slots_needed)
                             values (%L, %L, (date_trunc('month', now()) + interval '3 months')::date + 5, 2)$q$, test.id('iss3p'), test.id('A1')),
                   'Y05: not by the Operations Lead either');
reset role;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.project_inputs set body = 'Y05 update', status = 'received'
                            where project_id = %L and requested_from_user_id = %L$q$, test.id('iss3p'), test.id('ul_a')),
                  'Y05: Team Leads still give their team update on it');
reset role;

-- Y07: an issue that reached nobody is not marked sent (a sent issue is final).
select test.login('');
update public.church_settings set newsletter_test_recipients = '{}', newsletter_live = false where church_id = test.id('churchA');
update public.newsletter_issues set status = 'approved', send_now_at = now() where id = test.id('iss3');
select test.login(''); set role service_role;
select test.ok((select count(*) from public.newsletter_claim_due() where issue_id = test.id('iss3') and not live) = 1, 'Y07: claimed in test mode');
select test.ok(not exists (select 1 from public.newsletter_next_recipients(test.id('iss3'))), 'Y07: with an empty test list nobody is handed over');
select test.ok(public.newsletter_finish(test.id('iss3'), null) = 'retry', 'Y07: ... and the issue is not marked sent');
reset role;
select test.ok((select status = 'approved' and send_error like 'There are no test addresses%' from public.newsletter_issues where id = test.id('iss3')),
               'Y07: the issue says why');

-- Y08: Send now once; Try again only after sending has given up.
select test.login('coord'); set role authenticated;
select test.throws(format('update public.newsletter_issues set send_now_at = now() where id = %L', test.id('iss3')),
                   'Y08: Send now cannot be pressed again while sending is still being tried');
reset role;
select test.login('');
update public.newsletter_issues set send_attempts = 5 where id = test.id('iss3');
select test.login('editor'); set role authenticated;
select test.throws(format('update public.newsletter_issues set send_now_at = now() where id = %L', test.id('iss3')),
                   'Y08: an editor cannot restart sending');
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format('update public.newsletter_issues set send_now_at = now() where id = %L', test.id('iss3')),
                   'M41: the Resident Pastor cannot try again either');
reset role;
select test.ok((select detail like 'Only the G-Squad Coordinator can send%' from test.results
                where name = 'M41: the Resident Pastor cannot try again either'),
               'B03: ... refused because only the Coordinator sends (after 5 attempts)');
select test.login('coord'); set role authenticated;
select test.lives(format('update public.newsletter_issues set send_now_at = now() where id = %L', test.id('iss3')),
                  'Y08: the Coordinator can try again once sending has given up');
reset role;
select test.ok((select send_attempts = 0 from public.newsletter_issues where id = test.id('iss3')), 'Y08: ... which starts the attempts again');
select test.login('');
update public.church_settings set newsletter_test_recipients = '{coord@example.org,editor@example.org}' where church_id = test.id('churchA');

-- Y04: an address that stops being a leader's sign-in address drops out of the test list.
update public.app_users set is_active = false where id = test.id('editor');
select test.login(''); set role service_role;
select test.ok((select count(*) from public.newsletter_claim_due() where issue_id = test.id('iss3')) = 1, 'Y04: claimed');
select test.ok((select array_agg(email) from public.newsletter_next_recipients(test.id('iss3'))) = '{coord@example.org}',
               'Y04: a switched-off leader account no longer receives test sends');
reset role;
update public.app_users set is_active = true where id = test.id('editor');

-- Y12: links of a member who has left do nothing, except unsubscribing.
update public.people set status = 'left', date_left = current_date where id = test.id('pN1');
select test.login(''); set role service_role;
select test.ok((select public.peek_email_link(links -> 'react' ->> 'heart') ->> 'purpose' from x_recipients where person_id = test.id('pN1')) = 'invalid',
               'Y12: a reaction link of a member who has left is not valid');
select test.ok((select public.redeem_email_link(links -> 'react' ->> 'heart') from x_recipients where person_id = test.id('pN1')) = 'invalid',
               'Y12: ... and records nothing');
select test.ok((select public.peek_email_link(links ->> 'unsubscribe') ->> 'purpose' from x_recipients where person_id = test.id('pN1')) = 'unsubscribe',
               'Y12: unsubscribing still works');
reset role;
select test.login('');
update public.people set status = 'active', date_left = null where id = test.id('pN1');

-- Grants: nothing new for anonymous callers; the sending functions for the service role only.
select test.ok(not has_function_privilege('anon', p.oid, 'execute'), 'Y: anon cannot run ' || p.oid::regprocedure)
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public', 'app')
  and p.proname in ('start_newsletter_issue','newsletter_issue_content','newsletter_claim_due','newsletter_send_content',
                    'newsletter_next_recipients','newsletter_record_deliveries','newsletter_release_deliveries','newsletter_finish',
                    'peek_email_link','redeem_email_link','newsletter_test_send','newsletter_issue_stats','newsletter_content',
                    'newsletter_content_version','newsletter_test_list','is_leader_email','email_link_usable','issue_project_only_inputs');
select test.ok(not has_function_privilege('authenticated', p.oid, 'execute'), 'Y: signed-in users cannot run ' || p.oid::regprocedure)
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public', 'app')
  and p.proname in ('newsletter_claim_due','newsletter_send_content','newsletter_next_recipients','newsletter_record_deliveries',
                    'newsletter_release_deliveries','newsletter_finish','peek_email_link','redeem_email_link','newsletter_content',
                    'newsletter_content_version','newsletter_test_list','is_leader_email','email_link_usable','issue_project_only_inputs');

-- =====================================================================================
-- Z. Migration 28: one limit for all serving, counted in hours
-- =====================================================================================
-- Fixture (system): Nia (pN1) joins Production (A1); an approved outreach five months ahead
-- needs Production people for 4 hours on two days and 1 hour on two others.
select test.login('');
insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), test.id('pN1'), test.id('A1'));
insert into public.projects (church_id, level, name, starts_at, ends_at, status, owner_user_id)
values (test.id('churchA'), 'church', 'Autumn outreach',
        date_trunc('month', current_date) + interval '5 months',
        date_trunc('month', current_date) + interval '6 months' - interval '1 second', 'approved', test.id('ops'));
insert into test.ids select 'zoutreach', id from public.projects where name = 'Autumn outreach';
create temporary table z_days as select (date_trunc('month', current_date) + interval '5 months')::date + n as d, n from generate_series(0, 9) n;
grant select on z_days to authenticated;
insert into public.team_demand (church_id, project_id, unit_id, on_date, slots_needed, hours)
select test.id('churchA'), test.id('zoutreach'), test.id('A1'), d, 2, case when n in (0, 1) then 4 when n in (2, 3) then 1 end
from z_days where n <= 4;

select test.login('ops'); set role authenticated;
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date, hours) values (%L, %L, %L, %L, 0.5)',
                         test.id('zoutreach'), test.id('pN1'), test.id('A1'), (select d from z_days where n = 0)),
                  'Z01: a 4-hour outreach slot is booked');
select test.ok((select hours from public.assignments where project_id = test.id('zoutreach') and serve_date = (select d from z_days where n = 0)) = 4,
               'Z01: its hours come from the volunteers-needed row, not the caller');
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L, %L, %L, %L)',
                         test.id('zoutreach'), test.id('pN1'), test.id('A1'), (select d from z_days where n = 1)),
                  'Z02: a second 4-hour slot (8 of 9 hours)');
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L, %L, %L, %L)',
                         test.id('zoutreach'), test.id('pN1'), test.id('A1'), (select d from z_days where n = 2)),
                  'Z02: a 1-hour activity still fits (9 of 9 hours)');
select test.throws(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L, %L, %L, %L)',
                          test.id('zoutreach'), test.id('pN1'), test.id('A1'), (select d from z_days where n = 3)),
                   'Z02: one more hour goes over the monthly limit, across all serving');
select test.throws(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L, %L, %L, %L)',
                          test.id('zoutreach'), test.id('pN1'), test.id('A1'), (select d from z_days where n = 4)),
                   'Z03: a slot with no hours given counts the church default (3 hours), also over');
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date, override_reason) values (%L, %L, %L, %L, %L)',
                         test.id('zoutreach'), test.id('pN1'), test.id('A1'), (select d from z_days where n = 3), 'Only trained sound engineer'),
                  'Z04: the Operations Lead can go over with a reason');
update public.assignments set hours = 0.5 where project_id = test.id('zoutreach') and serve_date = (select d from z_days where n = 0);
select test.ok((select hours from public.assignments where project_id = test.id('zoutreach') and serve_date = (select d from z_days where n = 0)) = 4,
               'Z05: nobody can change a slot''s hours directly');
select test.ok((select hours_used = 10 and hours_limit = 9 from public.rota_candidates(test.id('A1'), (select d from z_days where n = 5)) where person_id = test.id('pN1')),
               'Z06: who-can-serve shows hours used and the limit in hours');
select test.ok((select (public.church_dashboard() ->> 'over_limit')::int) >= 0, 'Z07: the Church Dashboard still answers');
reset role;
select test.ok((select count(*) from public.audit_log where action = 'override_limit' and detail ->> 'person_id' = test.id('pN1')::text and detail ? 'limit_hours'
                and detail ->> 'reason' = 'Only trained sound engineer') = 1,
               'Z04: the override is logged with hours');
select test.login('');
select test.ok(app.hours_in_month(test.id('pN1'), (select d from z_days where n = 0)) = 10, 'Z08: hours across the month add up');
select test.ok(app.hours_limit(test.id('pN1')) = 9, 'Z08: the default limit is 3 slots x 3 hours');
update public.people set available_hours_month = 5 where id = test.id('pN1');
select test.ok(app.hours_limit(test.id('pN1')) = 5, 'Z08: a member who gives fewer hours has a lower limit');
update public.people set available_hours_month = null where id = test.id('pN1');
select test.login('anon'); set role anon;
select test.throws($q$select app.hours_in_month(gen_random_uuid(), current_date)$q$, 'Z09: anonymous callers cannot use the hours helpers');
reset role;

-- ---------- Security review 19 (Z01-Z12) ----------------------------------------------
-- Fixture (system): Zed and Zoe join Production (A1). "Review outreach" (approved, owned by the
-- Purpose Head, seven months ahead) asks A1 for: day 0 anyone 1 h; day 1 Member 1 h and
-- Welfare 8 h; day 2 anyone (church default); day 3 anyone 4 h. "Review draft" (draft) and
-- "Review other team" (approved, asks A2 only) ask nothing of A1 that A1 may fill.
select test.login('');
insert into public.people (church_id, first_name, surname) values (test.id('churchA'), 'Zed', 'Reviewer'), (test.id('churchA'), 'Zoe', 'Reviewer');
insert into test.ids select 'pZ' || first_name, id from public.people where surname = 'Reviewer';
insert into public.unit_memberships (church_id, person_id, unit_id)
select test.id('churchA'), id, test.id('A1') from public.people where surname = 'Reviewer';
insert into test.ids select 'zrMember', id from public.church_roles where church_id = test.id('churchA') and name = 'Member';
insert into test.ids select 'zrWelfare', id from public.church_roles where church_id = test.id('churchA') and name = 'Welfare and Pastoral Coordinator';
insert into public.projects (church_id, level, name, starts_at, ends_at, status, owner_user_id)
select test.id('churchA'), 'church', x.name, date_trunc('month', current_date) + interval '7 months',
       date_trunc('month', current_date) + interval '8 months' - interval '1 second', x.status::public.project_status, test.id('ph')
from (values ('Review outreach', 'approved'), ('Review draft', 'draft'), ('Review other team', 'approved')) x(name, status);
insert into test.ids select 'zr' || replace(substr(name, 8), ' ', ''), id from public.projects where name like 'Review %';
create temporary table z2 as select n, (date_trunc('month', current_date) + interval '7 months')::date + n as d from generate_series(0, 9) n;
grant select on z2 to authenticated;
insert into public.team_demand (church_id, project_id, unit_id, church_role_id, on_date, slots_needed, hours) values
  (test.id('churchA'), test.id('zroutreach'), test.id('A1'), null,                (select d from z2 where n = 0), 2, 1),
  (test.id('churchA'), test.id('zroutreach'), test.id('A1'), test.id('zrMember'),  (select d from z2 where n = 1), 1, 1),
  (test.id('churchA'), test.id('zroutreach'), test.id('A1'), test.id('zrWelfare'), (select d from z2 where n = 1), 1, 8),
  (test.id('churchA'), test.id('zroutreach'), test.id('A1'), null,                (select d from z2 where n = 2), 2, null),
  (test.id('churchA'), test.id('zroutreach'), test.id('A1'), null,                (select d from z2 where n = 3), 2, 4),
  (test.id('churchA'), test.id('zrdraft'),    test.id('A1'), null,                (select d from z2 where n = 0), 2, 1),
  (test.id('churchA'), test.id('zrotherteam'), test.id('A2'), null,               (select d from z2 where n = 0), 2, 1);
create or replace function pg_temp.zbook(p_project text, p_person text, p_day int, p_role text default null) returns text
language sql as $$
  select format('insert into public.assignments (project_id, person_id, unit_id, church_role_id, serve_date) values (%L, %L, %L, %L, %L)',
                test.id(p_project), test.id(p_person), test.id('A1'), case when p_role is null then null else test.id(p_role) end,
                (select d from z2 where n = p_day))
$$;
create or replace function pg_temp.zhours(p_person text, p_day int) returns numeric
language sql as $$
  select hours from public.assignments where person_id = test.id(p_person) and serve_date = (select d from z2 where n = p_day) and status = 'planned'
$$;

grant execute on function pg_temp.zbook(text, text, int, text), pg_temp.zhours(text, int) to authenticated;
select test.login('ul_a'); set role authenticated;
select test.lives(pg_temp.zbook('zroutreach', 'pZZed', 2), 'Z01: (Zed takes a default slot, 3 h)');
select test.lives(pg_temp.zbook('zroutreach', 'pZZed', 1, 'zrMember'), 'Z02: Zed takes a 1-hour Member place (4 of 9 h)');
select test.ok(pg_temp.zhours('pZZed', 1) = 1, 'Z02: ... counted as 1 hour');
select test.throws(format('update public.assignments set church_role_id = %L where person_id = %L and serve_date = %L',
                          test.id('zrWelfare'), test.id('pZZed'), (select d from z2 where n = 1)),
                   'Z02: switching the booking to the 8-hour Welfare place in place is checked against the limit (11 of 9 h)');
select test.ok(pg_temp.zhours('pZZed', 1) = 1, 'Z02: ... and the booking keeps its 1 hour');
select test.lives(pg_temp.zbook('zroutreach', 'pZZed', 0), 'Z01: Zed takes a 1-hour place on day 0 (5 of 9 h)');
reset role;

-- Z01: the project owner (Purpose Head) changes the hours after people are booked.
select test.login('ph'); set role authenticated;
select test.throws(format('update public.team_demand set hours = 8 where project_id = %L and on_date = %L',
                          test.id('zroutreach'), (select d from z2 where n = 0)),
                   'Z01: raising a place to 8 hours that would take a booked person over the limit is refused');
select test.lives(format('update public.team_demand set hours = 4 where project_id = %L and on_date = %L',
                         test.id('zroutreach'), (select d from z2 where n = 0)),
                  'Z01: raising it to 4 hours (8 of 9 h) is allowed');
reset role;
select test.ok(pg_temp.zhours('pZZed', 0) = 4, 'Z01: ... and the booking now counts 4 hours');
select test.ok(exists (select 1 from public.audit_log where action = 'demand_hours' and detail ->> 'to' = '4.0'),
               'Z09: the change of hours on a booked place is logged');
select test.login('ph'); set role authenticated;
select test.lives(format('update public.team_demand set hours = 2 where project_id = %L and on_date = %L',
                         test.id('zroutreach'), (select d from z2 where n = 0)),
                  'Z01: lowering a place''s hours is allowed');
reset role;
select test.ok(pg_temp.zhours('pZZed', 0) = 2, 'Z01: ... and the booking follows it (2 h)');
select test.login('ph'); set role authenticated;
-- Z03: a second row for the same place with fewer hours does not lower the default place.
select test.lives(format('insert into public.team_demand (project_id, unit_id, on_date, slots_needed, hours) values (%L, %L, %L, 1, 0.5)',
                         test.id('zroutreach'), test.id('A1'), (select d from z2 where n = 2)),
                  'Z03: (owner adds a half-hour row beside the default-hours row on day 2)');
reset role;
select test.ok(pg_temp.zhours('pZZed', 2) = 3, 'Z03: the default-hours booking still counts 3 hours');
select test.login('ul_a'); set role authenticated;
select test.lives(pg_temp.zbook('zroutreach', 'pZZoe', 2), 'Z03: (Zoe books day 2)');
select test.ok(pg_temp.zhours('pZZoe', 2) = 3, 'Z03: ... counted at the larger of the two (3 h, not 0.5)');
select test.lives(pg_temp.zbook('zroutreach', 'pZZoe', 3, 'zrMember'), 'Z03: (Zoe books the 4-hour any-role place on day 3 naming a role)');
select test.ok(pg_temp.zhours('pZZoe', 3) = 4, 'Z03: ... counted at that place''s 4 hours, not the default 3');
-- Z04: a booking fills a place the team was asked for, on an approved project.
select test.throws(pg_temp.zbook('zrdraft', 'pZZoe', 0), 'Z04: no booking on a draft project');
select test.throws(pg_temp.zbook('zrotherteam', 'pZZoe', 0), 'Z04: no booking on a project that did not ask this team');
select test.throws(pg_temp.zbook('zroutreach', 'pZZoe', 5), 'Z04: no booking on a day with no place for the team');
select test.throws(format('update public.assignments set project_id = %L where person_id = %L and serve_date = %L',
                          test.id('zrdraft'), test.id('pZZed'), (select d from z2 where n = 0)),
                   'Z04: a booking cannot be moved onto a draft project');
reset role;
-- Z05: the guard holds a per-person lock for the month, so two bookings at once queue (the race
-- itself was re-run by hand with two sessions). The booking is rolled back.
do $$
declare v boolean := false;
begin
  begin
    perform test.login('ul_a');
    set local role authenticated;
    execute pg_temp.zbook('zroutreach', 'pZZoe', 0);
    reset role;
    v := exists (select 1 from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() and granted);
    raise exception 'roll back' using errcode = 'P0001';
  exception when sqlstate 'P0001' then null;
  end;
  perform test.ok(v, 'Z05: booking takes the person''s monthly lock until the transaction ends');
end $$;
-- Z06: removing a place keeps the hours of people booked for it.
select test.login('ph'); set role authenticated;
select test.lives(format('delete from public.team_demand where project_id = %L and on_date = %L', test.id('zroutreach'), (select d from z2 where n = 0)),
                  'Z06: (owner removes the day-0 place)');
reset role;
select test.ok(pg_temp.zhours('pZZed', 0) = 2, 'Z06: the booking keeps its 2 hours');
-- Z08: hours in half-hour steps; the church''s hours per slot within what a slot can hold.
select test.login('ph'); set role authenticated;
select test.throws(format('insert into public.team_demand (project_id, unit_id, on_date, slots_needed, hours) values (%L, %L, %L, 1, 0.7)',
                          test.id('zroutreach'), test.id('A1'), (select d from z2 where n = 4)),
                   'Z08: hours are in half-hour steps');
reset role;
select test.login('');
select test.throws(format('update public.church_settings set hours_per_slot = 20 where church_id = %L', test.id('churchA')),
                   'Z08: hours per slot cannot exceed 16 (a slot''s maximum)');
-- Z10: the hours helpers are for the database only.
select test.ok(not has_function_privilege('authenticated', 'app.hours_in_month(uuid, date, uuid)', 'execute')
               and not has_function_privilege('authenticated', 'app.hours_limit(uuid)', 'execute')
               and not has_function_privilege('authenticated', 'app.slot_hours(uuid, uuid, uuid, date)', 'execute')
               and not has_function_privilege('authenticated', 'app.place_hours(uuid, uuid, uuid, date)', 'execute'),
               'Z10: signed-in users cannot call the hours helpers directly');
select test.ok(not has_function_privilege('authenticated', 'app.demand_hours_sync()', 'execute'), 'Z10: nor the demand trigger');

-- =====================================================================================
-- F. Migrations 29-30: fair share, a Sunday off each month, leaders' load
-- =====================================================================================
-- Fixture (system): Obi (pN2) joins Production; the limit is raised to 10 slots for these
-- checks so only the Sunday rule decides; every Sunday eight months ahead gets a grid.
select test.login('');
insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), test.id('pN2'), test.id('A1'));
update public.church_settings set serving_limit_per_month = 10 where church_id = test.id('churchA');
create temporary table f_sundays as
  select d::date as d, row_number() over (order by d) as n
  from generate_series(date_trunc('month', current_date + interval '8 months'),
                       date_trunc('month', current_date + interval '8 months') + interval '1 month - 1 day', interval '1 day') d
  where extract(isodow from d) = 7;
grant select on f_sundays to authenticated;
select test.login('ops'); set role authenticated;
select public.create_sunday_service(d) from f_sundays;
select test.ok(app_sundays.allowed = (select count(*) from f_sundays) - 1, 'F01: Sundays allowed = the month''s Sundays less one')
from (select a.sundays_allowed as allowed from public.rota_candidates(test.id('A1'), (select d from f_sundays where n = 1)) a
      where a.person_id = test.id('pN2')) app_sundays;
do $$
declare r record;
begin
  for r in select f.d, f.n from f_sundays f where f.n < (select count(*) from f_sundays) order by f.n loop
    insert into public.assignments (project_id, person_id, unit_id, serve_date)
    select g.project_id, test.id('pN2'), test.id('A1'), r.d from public.service_grids g where g.is_sunday and g.service_date = r.d;
  end loop;
end $$;
select test.ok((select sundays_served from public.rota_candidates(test.id('A1'), (select d from f_sundays where n = 1)) where person_id = test.id('pN2'))
               = (select count(*) - 1 from f_sundays), 'F02: every Sunday but one is booked');
select test.throws(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) select project_id, %L, %L, service_date from public.service_grids where is_sunday and service_date = %L',
                          test.id('pN2'), test.id('A1'), (select max(d) from f_sundays)),
                   'F03: the last Sunday is refused: at least one Sunday off');
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date, override_reason) select project_id, %L, %L, service_date, %L from public.service_grids where is_sunday and service_date = %L',
                         test.id('pN2'), test.id('A1'), 'Covering an emergency', (select max(d) from f_sundays)),
                  'F04: the Operations Lead can override with a reason');
reset role;
select test.ok((select count(*) from public.audit_log where action = 'override_rest' and detail ->> 'person_id' = test.id('pN2')::text) = 1,
               'F04: the rest override is logged');
-- Leaders' load: allow one leadership role, so Team Leads with two teams are over.
select test.login('');
update public.church_settings set leader_roles_max = 1, serving_limit_per_month = 3 where church_id = test.id('churchA');
select test.login('coord'); set role authenticated;
select test.ok(exists (select 1 from public.leaders_carrying_too_much() where user_id = test.id('ul_a')),
               'F05: the Coordinator sees leaders carrying more than the church allows');
select test.ok((public.fair_share(current_date) ->> 'leaders_over')::int >= 1, 'F05: the Dashboard counts them');
select test.ok(public.fair_share(current_date) ?& array['bands', 'busiest_fifth_share', 'not_asked_3_months', 'members'],
               'F06: fair share gives bands, the busiest fifth''s share and members not asked');
select test.ok((select sum(value::int) from jsonb_each_text(public.fair_share(current_date) -> 'bands'))
               = (public.fair_share(current_date) ->> 'members')::int, 'F06: the bands add up to all members');
select test.ok((public.fair_share((current_date + interval '8 months')::date) ->> 'busiest_fifth_share')::int = 100
               or (public.fair_share((current_date + interval '8 months')::date) ->> 'busiest_fifth_share')::int > 0,
               'F06: the busiest fifth''s share is a percentage');
reset role;
select test.login('ul_b'); set role authenticated;
select test.throws('select * from public.leaders_carrying_too_much()', 'F07: a Team Lead cannot list leaders by name');
reset role;
select test.login('teci'); set role authenticated;
select test.throws('select public.fair_share(current_date)', 'F07: the TECi Coordinator does not see the fair-share panel');
reset role;
select test.login('anon'); set role anon;
select test.throws('select public.fair_share(current_date)', 'F07: nor anonymous callers');
reset role;
-- The nightly job raises a check-in flag for a leader linked to their own record.
select test.login('');
update public.app_users set person_id = test.id('pN2') where id = test.id('ul_a');
select app.raise_automatic_flags();
select test.ok(exists (select 1 from public.checkin_flags where person_id = test.id('pN2') and source = 'leader_load'),
               'F08: a leader carrying too much gets a pastoral check-in flag');
update public.church_settings set leader_roles_max = 2 where church_id = test.id('churchA');

-- =====================================================================================
-- F (review 20). Security review 20: fair share, rest and leaders' load
-- =====================================================================================
-- Months with four and five Sundays, and 0 to 3 Sundays off (February 2026 has 4, March 5).
select test.login('');
update public.church_settings set sundays_off_per_month = 0 where church_id = test.id('churchA');
select test.ok(app.sundays_allowed(test.id('churchA'), '2026-02-10') = 4 and app.sundays_allowed(test.id('churchA'), '2026-03-10') = 5,
               'F11: no Sundays off: every Sunday of a 4- or 5-Sunday month may be served');
update public.church_settings set sundays_off_per_month = 3 where church_id = test.id('churchA');
select test.ok(app.sundays_allowed(test.id('churchA'), '2026-02-10') = 1 and app.sundays_allowed(test.id('churchA'), '2026-03-10') = 2,
               'F11: three Sundays off leaves 1 of 4 and 2 of 5');
-- A fresh month for Obi (pN2), nine months ahead, every Sunday with a grid; two Sundays off.
update public.church_settings set sundays_off_per_month = 2, serving_limit_per_month = 10 where church_id = test.id('churchA');
create temporary table r20_sundays as
  select d::date as d, row_number() over (order by d) as n
  from generate_series(date_trunc('month', current_date + interval '9 months'),
                       date_trunc('month', current_date + interval '9 months') + interval '1 month - 1 day', interval '1 day') d
  where extract(isodow from d) = 7;
grant select on r20_sundays to authenticated;
select test.login('ops'); set role authenticated;
select public.create_sunday_service(d) from r20_sundays;
reset role;
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) select g.project_id, %L, %L, g.service_date from public.service_grids g join r20_sundays s on s.d = g.service_date where s.n <= (select count(*) - 2 from r20_sundays)',
                         test.id('pN2'), test.id('A1')),
                  'F11: every Sunday but two can be booked when the church asks for two off');
select test.throws(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) select g.project_id, %L, %L, g.service_date from public.service_grids g join r20_sundays s on s.d = g.service_date where s.n = (select count(*) - 1 from r20_sundays)',
                          test.id('pN2'), test.id('A1')),
                   'F11: one more Sunday is refused');
select test.ok((select detail from test.results order by n desc limit 1) like '%2 Sundays off a month%',
               'F10: the refusal says how many Sundays off the church asks for');
-- Cancelling frees a Sunday; bringing the cancelled slot back is checked again.
select test.lives(format('update public.assignments set status = ''cancelled'' where person_id = %L and serve_date = (select d from r20_sundays where n = 1)',
                         test.id('pN2')), 'F12: a Sunday slot can be cancelled');
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) select g.project_id, %L, %L, g.service_date from public.service_grids g join r20_sundays s on s.d = g.service_date where s.n = (select count(*) - 1 from r20_sundays)',
                         test.id('pN2'), test.id('A1')),
                  'F12: ... which frees a Sunday for another booking');
select test.throws(format('update public.assignments set status = ''planned'' where person_id = %L and serve_date = (select d from r20_sundays where n = 1)',
                          test.id('pN2')), 'F12: bringing the cancelled slot back is refused (no Sunday left)');
-- Moving a slot to another Sunday keeps the count; moving it is checked like a new booking.
select test.lives(format('update public.assignments a set serve_date = g.service_date, project_id = g.project_id from public.service_grids g, r20_sundays s where s.n = (select count(*) from r20_sundays) and g.service_date = s.d and a.person_id = %L and a.status = ''planned'' and a.serve_date = (select d from r20_sundays where n = (select count(*) - 1 from r20_sundays))',
                         test.id('pN2')), 'F12: a Sunday slot can be moved to a Sunday not yet served');
select test.lives(format('update public.assignments a set serve_date = g.service_date, project_id = g.project_id from public.service_grids g, r20_sundays s where s.n = (select count(*) - 1 from r20_sundays) and g.service_date = s.d and a.person_id = %L and a.status = ''planned'' and a.serve_date = (select d from r20_sundays where n = 2)',
                         test.id('pN2')), 'F12: moving a slot from one Sunday to another uses no extra Sunday, even at the limit');
select test.ok((select sundays_served = sundays_allowed from public.rota_candidates(test.id('A1'), (select d from r20_sundays where n = 1)) where person_id = test.id('pN2')),
               'F12: ... and the count is still at the limit, not over it');
reset role;
-- SECURITY REVIEW 20 (F07): the Operations Lead's reason is in the log, not only on the slot.
select test.ok((select bool_and(detail ? 'reason') from public.audit_log where action = 'override_rest'),
               'F07: the rest override''s written reason is logged');
-- SECURITY REVIEW 20 (F06): the rest guard takes the per-person monthly lock itself.
select test.ok(pg_get_functiondef('app.assignment_rest_guard'::regproc) like '%pg_advisory_xact_lock%',
               'F06: the rest guard holds the per-person monthly lock, whatever order the triggers fire in');
select test.login('');
update public.church_settings set sundays_off_per_month = 1, serving_limit_per_month = 3 where church_id = test.id('churchA');

-- SECURITY REVIEW 20 (F01): no total, and no busiest-fifth figure under 10 members.
select test.login('b_ops'); set role authenticated;
select test.ok(not (public.fair_share(current_date) ? 'total_hours'), 'F01: fair share no longer returns the church''s total hours');
select test.ok((public.fair_share(current_date) ->> 'members')::int < 10 and public.fair_share(current_date) -> 'busiest_fifth_share' = 'null'::jsonb,
               'F01: with fewer than 10 members the busiest fifth''s share is not given');
-- SECURITY REVIEW 20 (F05): one church only.
select test.ok((public.fair_share(current_date) ->> 'leaders_over')::int = 0, 'F05: another church''s leaders are not counted');
select test.ok(not exists (select 1 from public.leaders_carrying_too_much() where user_id = test.id('ul_a') and (committee_seats > 0 or committees_over)),
               'F05: nor listed');
reset role;
select test.login('rp'); set role authenticated;
select test.lives('select * from public.leaders_carrying_too_much()', 'F05: the Resident Pastor sees the named list');
reset role;
select test.login('pastoral'); set role authenticated;
select test.lives('select * from public.leaders_carrying_too_much()', 'F05: so does the Pastoral Lead');
reset role;

-- SECURITY REVIEW 20 (F04): a project flagged as a Sunday by its owner still counts; a role
-- on a closed team does not.
select test.login('');
create temporary table r20_before as select team_roles, live_projects from app.leader_loads(test.id('churchA')) where user_id = test.id('ul_a');
insert into public.projects (church_id, level, name, starts_at, ends_at, status, is_sunday_service, owner_user_id)
values (test.id('churchA'), 'church', 'Flagged as a Sunday', now() + interval '20 days', now() + interval '20 days 2 hours', 'approved', true, test.id('ul_a'));
insert into public.units (church_id, purpose_id, name, is_active) values (test.id('churchA'), test.id('P1'), 'Closed team', false);
insert into public.role_assignments (church_id, user_id, role, unit_id)
select test.id('churchA'), test.id('ul_a'), 'deputy_unit_lead', u.id from public.units u where u.name = 'Closed team';
select test.ok((select l.live_projects = b.live_projects + 1 from app.leader_loads(test.id('churchA')) l, r20_before b where l.user_id = test.id('ul_a')),
               'F04: a project its owner flagged as a Sunday service still counts as a live project');
select test.ok((select l.team_roles = b.team_roles from app.leader_loads(test.id('churchA')) l, r20_before b where l.user_id = test.id('ul_a')),
               'F04: a deputy role on a closed team does not count');
select test.ok(not has_function_privilege('authenticated', 'app.leader_loads(uuid)', 'execute'),
               'F05: leader_loads is not callable by signed-in users');

-- SECURITY REVIEW 20 (F02): a closed leaders' check-in is not raised again the next night,
-- and none is raised on someone who has left.
update public.church_settings set leader_roles_max = 1 where church_id = test.id('churchA');
update public.checkin_flags set status = 'closed', closed_at = now() where person_id = test.id('pN2') and source = 'leader_load' and status = 'open';
select app.raise_automatic_flags();
select test.ok(not exists (select 1 from public.checkin_flags where person_id = test.id('pN2') and source = 'leader_load' and status = 'open'),
               'F02: a closed leaders'' check-in is not raised again the next night');
insert into public.people (church_id, first_name, surname, status, date_joined, date_left) values (test.id('churchA'), 'Lena', 'Gone', 'left', current_date - 400, current_date - 10);
update public.app_users set person_id = (select id from public.people where first_name = 'Lena' and surname = 'Gone') where id = test.id('ul_a');
select app.raise_automatic_flags();
select test.ok(not exists (select 1 from public.checkin_flags f join public.people p on p.id = f.person_id
                           where p.first_name = 'Lena' and p.surname = 'Gone' and f.source = 'leader_load'),
               'F02: no check-in flag on a leader whose record has left');
update public.app_users set person_id = test.id('pN2') where id = test.id('ul_a');
update public.church_settings set leader_roles_max = 2 where church_id = test.id('churchA');

-- SECURITY REVIEW 20 (F09): the usual slot is in half-hours.
select test.login('coord'); set role authenticated;
select test.throws(format('update public.church_settings set hours_per_slot = 2.7 where church_id = %L', test.id('churchA')),
                   'F09: hours per slot must be in half-hours');
select test.lives(format('update public.church_settings set hours_per_slot = 2.5 where church_id = %L', test.id('churchA')),
                  'F09: half-hours are accepted');
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format('update public.church_settings set sundays_off_per_month = 0 where church_id = %L', test.id('churchA')),
                   'F03: the Resident Pastor cannot change the Sundays off (Operations Lead or Coordinator only)');
reset role;
select test.login('');
update public.church_settings set hours_per_slot = 3 where church_id = test.id('churchA');

-- =====================================================================================
-- 32. Run of show for every event; the Coordinator approves extra teams and projects
-- =====================================================================================
-- From here events do not get a run of show automatically: the rule itself is checked.
drop trigger zz_test_auto_run_of_show on public.projects;
-- The checks read a member's hours while signed in, which app.hours_in_month does not allow.
create function test.hours(p_person uuid, p_assignment uuid) returns numeric
language sql security definer set search_path = ''
as $$ select app.hours_in_month(p_person, (select a.serve_date from public.assignments a where a.id = p_assignment)) $$;
grant execute on function test.hours(uuid, uuid) to authenticated;

-- Fixtures (system): a member of A1 with room for 12 hours, and three approved team events in
-- one month whose dates overlap, each asking A1 for one person.
select test.login('');
update public.church_settings set serving_limit_per_month = 4 where church_id = test.id('churchA');
do $$
declare v uuid; d timestamptz := date_trunc('month', current_date) + interval '6 months' + interval '9 days 10 hours';
begin
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Sam', 'Spread', 'sam.spread@example.org', current_date - 200) returning id into v;
  insert into test.ids values ('pS', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
  for i in 1 .. 3 loop
    insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, owner_user_id)
    values (test.id('churchA'), 'unit', test.id('A1'), 'Overlap ' || i, d, d + interval '3 days', 'approved', test.id('ul_a'))
    returning id into v;
    insert into test.ids values ('ov' || i, v);
    insert into public.team_demand (church_id, project_id, unit_id, on_date, slots_needed, hours)
    values (test.id('churchA'), v, test.id('A1'), (d at time zone 'Europe/London')::date + i - 1, 1, 2);
  end loop;
end $$;
reset role;

-- Who marks a Sunday, and routine team activities.
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.projects (level, unit_id, name, starts_at, ends_at, is_sunday_service)
                            values ('unit', %L, 'Fake Sunday', now() + interval '80 days', now() + interval '80 days 2 hours', true)$q$, test.id('A1')),
                   'R32: only the Operations Lead sets up a Sunday service');
select test.lives(format($q$insert into public.projects (level, unit_id, name, starts_at, ends_at, is_event)
                           values ('unit', %L, 'Weekly rehearsal', now() + interval '80 days', now() + interval '80 days 2 hours', false)$q$, test.id('A1')),
                  'R32: a team project can be a routine team activity');
select test.throws($q$select public.start_run_of_show((select id from public.projects where name = 'Weekly rehearsal'))$q$,
                   'R32: a routine team activity has no run of show');
select test.lives(format($q$insert into public.projects (level, unit_id, name, starts_at, ends_at)
                           values ('unit', %L, 'Team worship night', now() + interval '80 days', now() + interval '80 days 3 hours')$q$, test.id('A1')),
                  'R32: a team event');
update public.projects set status = 'submitted' where name in ('Weekly rehearsal', 'Team worship night');
reset role;
select test.login('ops'); set role authenticated;
select test.throws($q$insert into public.projects (level, name, starts_at, ends_at, is_event)
                     values ('church', 'Church activity', now() + interval '80 days', now() + interval '80 days 2 hours', false)$q$,
                   'R32: a church project is always an event');
select test.throws($q$update public.projects set is_sunday_service = true where name = 'Team worship night'$q$,
                   'R32: a project cannot become a Sunday service afterwards');
reset role;

-- An event is approved only once its run of show is started; a team activity needs none.
select test.login('ph'); set role authenticated;
select test.throws($q$update public.projects set status = 'approved' where name = 'Team worship night'$q$,
                   'R32: an event is not approved before its run of show is started');
select test.lives($q$update public.projects set status = 'approved' where name = 'Weekly rehearsal'$q$,
                  'R32: a routine team activity is approved without one');
select test.throws($q$select public.start_run_of_show((select id from public.projects where name = 'Team worship night'))$q$,
                   'R32: the approver does not build the run of show');
reset role;
select test.login('ul_b'); set role authenticated;
select test.throws($q$select public.start_run_of_show((select id from public.projects where name = 'Team worship night'))$q$,
                   'R32: another team''s lead cannot start it');
reset role;
select test.login('ul_a'); set role authenticated;
select set_config('test.ros', public.start_run_of_show((select id from public.projects where name = 'Team worship night'))::text, false);
select test.ok((select not g.is_sunday and g.status = 'draft' and g.service_date = ((p.starts_at at time zone 'Europe/London')::date)
                from public.service_grids g join public.projects p on p.id = g.project_id where g.id = current_setting('test.ros')::uuid),
               'R32: the owner starts the run of show, for the event''s first day, as a draft');
select test.ok((select can_edit and not can_approve and not is_sunday from public.run_of_show_rights(current_setting('test.ros')::uuid)),
               'R32: rights: the owner builds it, does not approve it');
select test.throws(format($q$update public.service_grids set service_date = service_date + 30 where id = %L$q$, current_setting('test.ros')),
                   'R32: the run of show is for a day the event runs');
select test.lives(format($q$insert into public.service_segments (grid_id, position, title, starts_at, duration_minutes, led_by_unit_id)
                           values (%L, 1, 'Sound check', '18:00', 30, %L)$q$, current_setting('test.ros'), test.id('A1')),
                  'R32: the owner adds to it');
update public.service_grids set status = 'finalised' where id = current_setting('test.ros')::uuid;
select test.throws(format($q$update public.service_grids set status = 'approved' where id = %L$q$, current_setting('test.ros')),
                   'R32: the owner does not approve it');
reset role;
select test.login('rp'); set role authenticated;
update public.service_grids set status = 'approved' where id = current_setting('test.ros')::uuid;   -- finds no row it may change
select test.ok((select status from public.service_grids where id = current_setting('test.ros')::uuid) = 'finalised',
               'R32: the Resident Pastor does not approve an event''s run of show');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select can_approve and not can_edit from public.run_of_show_rights(current_setting('test.ros')::uuid)),
               'R32: rights: the Purpose Head approves it, does not build it');
select test.throws(format($q$insert into public.service_segments (grid_id, position, title, starts_at, duration_minutes, led_by_text) values (%L, 2, 'Extra', '19:00', 10, 'Guest')$q$,
                          current_setting('test.ros')), 'R32: the approver does not edit it');
select test.lives(format($q$update public.service_grids set status = 'approved' where id = %L$q$, current_setting('test.ros')),
                  'R32: the team event''s Purpose Head approves its run of show');
select test.lives($q$update public.projects set status = 'approved' where name = 'Team worship night'$q$,
                  'R32: with its run of show started, the event is approved');
reset role;
select test.login('ul_a'); set role authenticated;
insert into public.service_segments (grid_id, position, title, starts_at, duration_minutes, led_by_text) values (current_setting('test.ros')::uuid, 2, 'Worship', '18:30', 60, 'Worship team');
select test.ok((select status = 'finalised' and version = 2 and approved_by is null from public.service_grids where id = current_setting('test.ros')::uuid),
               'R32: a change after approval makes a new version for approval again (R11)');
reset role;
select test.ok(not app.is_sunday_project((select id from public.projects where name = 'Team worship night'))
               and app.is_sunday_project(test.id('rota')),
               'R32: an event''s run of show does not make it a Sunday');
select test.ok(not exists (select 1 from public.projects where name like 'The Greatness Brief%' and is_event),
               'R32: the Brief''s project is not an event');

-- A church event: the Operations Lead builds and approves its run of show.
select test.login('ops'); set role authenticated;
insert into public.projects (level, name, starts_at, ends_at) values ('church', 'Carol night', now() + interval '90 days', now() + interval '90 days 2 hours');
select set_config('test.ros2', public.start_run_of_show((select id from public.projects where name = 'Carol night'))::text, false);
update public.service_grids set status = 'finalised' where id = current_setting('test.ros2')::uuid;
select test.lives(format($q$update public.service_grids set status = 'approved' where id = %L$q$, current_setting('test.ros2')),
                  'R32: the Operations Lead approves a church event''s run of show');
reset role;

-- A third overlapping project needs the Coordinator.
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) select %L, %L, %L, on_date from public.team_demand where project_id = %L',
                         test.id('ov1'), test.id('pS'), test.id('A1'), test.id('ov1')), 'R32: first overlapping project');
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) select %L, %L, %L, on_date from public.team_demand where project_id = %L',
                         test.id('ov2'), test.id('pS'), test.id('A1'), test.id('ov2')), 'R32: second overlapping project');
select test.ok((select count(*) from public.assignments where person_id = test.id('pS') and status = 'planned') = 2, 'R32: both are booked');
insert into public.assignments (project_id, person_id, unit_id, serve_date)
  select test.id('ov3'), test.id('pS'), test.id('A1'), on_date from public.team_demand where project_id = test.id('ov3');
select set_config('test.as3', (select id from public.assignments where person_id = test.id('pS') and project_id = test.id('ov3'))::text, false);
select test.ok((select status from public.assignments where id = current_setting('test.as3')::uuid) = 'pending_approval',
               'R32: the third overlapping project waits for the Coordinator');
select test.ok(test.hours(test.id('pS'), current_setting('test.as3')::uuid) = 4,
               'R32: a waiting booking does not count towards hours');
select test.throws(format($q$update public.assignments set status = 'planned' where id = %L$q$, current_setting('test.as3')),
                   'R32: the Team Lead cannot approve it');
select test.throws(format($q$update public.assignments set status = 'served' where id = %L$q$, current_setting('test.as3')),
                   'R32: ... nor mark it served');
select test.throws(format('insert into public.assignments (project_id, person_id, unit_id, serve_date, status) select %L, %L, %L, on_date, %L from public.team_demand where project_id = %L',
                          test.id('ov3'), test.id('p1'), test.id('A1'), 'pending_approval', test.id('ov3')),
                   'R32: nobody books straight into "waiting"');
select test.throws($q$select public.serving_approvals()$q$, 'R32: a Team Lead does not see the approvals list');
select test.throws(format($q$select public.decide_serving_approval('project', %L, true)$q$, current_setting('test.as3')),
                   'R32: a Team Lead does not decide');
reset role;
select test.login('rp'); set role authenticated;
select test.ok(exists (select 1 from public.serving_approvals() where request_id = current_setting('test.as3')::uuid and state = 'waiting'
                       and person_name = 'Sam Spread' and overlapping = 2),
               'R32: the Resident Pastor sees what is waiting (kept in the loop)');
select test.throws(format($q$select public.decide_serving_approval('project', %L, true)$q$, current_setting('test.as3')),
                   'R32: the Resident Pastor does not decide');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format($q$select public.decide_serving_approval('project', %L, true)$q$, current_setting('test.as3')),
                  'R32: the Coordinator approves');
select test.ok((select status from public.assignments where id = current_setting('test.as3')::uuid) = 'planned'
               and test.hours(test.id('pS'), current_setting('test.as3')::uuid) = 6,
               'R32: ... it is booked and now counts');
select test.throws(format($q$select public.decide_serving_approval('project', %L, false)$q$, current_setting('test.as3')),
                   'R32: a decided request cannot be decided again');
select test.ok(exists (select 1 from public.serving_approvals() where request_id = current_setting('test.as3')::uuid and state = 'approved' and decided_by is not null),
               'R32: decisions are listed with who decided');
reset role;
-- Withdrawing a waiting request (Team Lead): cancelled, and a second slot on the same project
-- is not a new project.
select test.login('ul_a'); set role authenticated;
update public.assignments set status = 'cancelled' where id = current_setting('test.as3')::uuid;
update public.assignments set status = 'planned' where id = current_setting('test.as3')::uuid;
select test.ok((select status from public.assignments where id = current_setting('test.as3')::uuid) = 'pending_approval',
               'R32: brought back from cancelled, it waits for approval again');
select test.lives(format($q$update public.assignments set status = 'cancelled' where id = %L$q$, current_setting('test.as3')),
                  'R32: the Team Lead withdraws a waiting request');
reset role;

-- ---------- SECURITY REVIEW 23 ----------------------------------------------------------
-- Fixtures (system): a second member of A1, three approved team events running today whose
-- dates overlap, and a fourth event just after the three overlapping ones above.
select test.login('');
do $$
declare v uuid; d timestamptz := date_trunc('month', current_date) + interval '6 months' + interval '9 days 10 hours';
begin
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Ray', 'Restore', 'ray.restore@example.org', current_date - 200) returning id into v;
  insert into test.ids values ('pR', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
  for i in 1 .. 3 loop
    insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, owner_user_id)
    values (test.id('churchA'), 'unit', test.id('A1'), 'Today overlap ' || i, now() - interval '1 day', now() + interval '1 day', 'approved', test.id('ul_a'))
    returning id into v;
    insert into test.ids values ('td' || i, v);
    insert into public.team_demand (church_id, project_id, unit_id, on_date, slots_needed, hours)
    values (test.id('churchA'), v, test.id('A1'), (now() at time zone 'Europe/London')::date, 2, 1);
  end loop;
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Far event', d + interval '4 days', d + interval '4 days 3 hours', 'approved', test.id('ul_a'))
  returning id into v;
  insert into test.ids values ('far', v);
  insert into public.team_demand (church_id, project_id, unit_id, on_date, slots_needed, hours)
  values (test.id('churchA'), v, test.id('A1'), ((d + interval '4 days') at time zone 'Europe/London')::date, 1, 2);
end $$;

-- SECURITY REVIEW 23 (R01): a slot recorded straight as served is counted too.
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L, %L, %L, (now() at time zone %L)::date), (%L, %L, %L, (now() at time zone %L)::date)',
                         test.id('td1'), test.id('pR'), test.id('A1'), 'Europe/London', test.id('td2'), test.id('pR'), test.id('A1'), 'Europe/London'),
                  'R01 (setup): two overlapping events today');
select test.throws(format($q$insert into public.assignments (project_id, person_id, unit_id, serve_date, status) values (%L, %L, %L, (now() at time zone 'Europe/London')::date, 'served')$q$,
                          test.id('td3'), test.id('pR'), test.id('A1')),
                   'R01: a third overlapping event cannot be recorded straight as served without the Coordinator');
select test.lives(format($q$insert into public.assignments (project_id, person_id, unit_id, serve_date, status) values (%L, %L, %L, (now() at time zone 'Europe/London')::date, 'cancelled')$q$,
                         test.id('td3'), test.id('pR'), test.id('A1')),
                  'R01 (setup): a cancelled slot on the third');
select test.throws(format($q$update public.assignments set status = 'served' where project_id = %L and person_id = %L$q$, test.id('td3'), test.id('pR')),
                   'R01: ... nor brought back from cancelled as served');
reset role;
select test.ok(not exists (select 1 from public.assignments where project_id = test.id('td3') and person_id = test.id('pR') and status in ('planned', 'served')),
               'R01: the third event has no live slot for them');

-- SECURITY REVIEW 23 (R02): moving a project's dates onto a member's other events counts again.
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) select %L, %L, %L, on_date from public.team_demand where project_id = %L',
                         test.id('far'), test.id('pS'), test.id('A1'), test.id('far')),
                  'R02 (setup): an event after the overlapping ones is booked without approval');
select test.ok((select status from public.assignments where project_id = test.id('far') and person_id = test.id('pS')) = 'planned',
               'R02 (setup): ... and is planned');
select test.lives(format($q$update public.projects set starts_at = starts_at - interval '4 days' where id = %L$q$, test.id('far')),
                  'R02 (setup): its owner moves its dates onto the other two');
select test.ok((select status from public.assignments where project_id = test.id('far') and person_id = test.id('pS')) = 'pending_approval',
               'R02: moving the dates puts the booking back to wait for the Coordinator');
reset role;
select test.ok(exists (select 1 from public.audit_log l join public.assignments a on a.id = l.record_id
                       where l.action = 'serving_approval_requested' and a.project_id = test.id('far')
                         and l.detail->>'reason' = 'project_changed' and l.actor_id = test.id('ul_a')),
               'R02: ... logged as a request, with who moved the dates');
-- ... and bringing a cancelled project back does too.
select test.login('ul_a'); set role authenticated;
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) select project_id, %L, %L, on_date from public.team_demand where project_id in (%L, %L)',
                         test.id('pR'), test.id('A1'), test.id('ov1'), test.id('ov2')),
                  'R02 (setup): a second member on two overlapping events');
select test.lives(format($q$update public.projects set status = 'cancelled' where id = %L$q$, test.id('ov2')),
                  'R02 (setup): one of them is cancelled (its bookings stay planned)');
select test.lives(format('insert into public.assignments (project_id, person_id, unit_id, serve_date) select %L, %L, %L, on_date from public.team_demand where project_id = %L',
                         test.id('ov3'), test.id('pR'), test.id('A1'), test.id('ov3')),
                  'R02 (setup): a third is then booked without approval');
select test.ok((select status from public.assignments where project_id = test.id('ov3') and person_id = test.id('pR')) = 'planned',
               'R02 (setup): ... and is planned');
select test.lives(format($q$update public.projects set status = 'draft' where id = %L$q$, test.id('ov2')),
                  'R02 (setup): the cancelled event is brought back');
select test.ok((select status from public.assignments where project_id = test.id('ov2') and person_id = test.id('pR')) = 'pending_approval',
               'R02: bringing a cancelled event back puts its booking back to wait for the Coordinator');
-- Nobody else can make that move: the marker is the trigger's own.
select test.throws(format($q$update public.assignments set status = 'pending_approval' where project_id = %L and person_id = %L$q$, test.id('ov3'), test.id('pR')),
                   'R02: a booking still cannot be put into "waiting" by hand');
reset role;

-- SECURITY REVIEW 23 (R03, R04): the Resident Pastor cannot end a waiting team request; a
-- withdrawal is logged and listed.
select test.login('');
insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), test.id('pS'), test.id('A2'));
reset role;
select test.login('ops'); set role authenticated;
insert into public.unit_memberships (person_id, unit_id) values (test.id('pS'), test.id('A3'));
select test.ok((select status from public.unit_memberships where person_id = test.id('pS') and unit_id = test.id('A3')) = 'pending_approval',
               'R03 (setup): a third team waits for the Coordinator');
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format($q$update public.unit_memberships set status = 'ended' where person_id = %L and unit_id = %L$q$, test.id('pS'), test.id('A3')),
                   'R03: the Resident Pastor cannot end (decline) a waiting team request');
reset role;
select test.login('ops'); set role authenticated;
select test.lives(format($q$update public.unit_memberships set status = 'ended' where person_id = %L and unit_id = %L$q$, test.id('pS'), test.id('A3')),
                  'R03: the Operations Lead can withdraw it');
reset role;
select test.login('coord'); set role authenticated;
select test.ok(exists (select 1 from public.serving_approvals() a join public.unit_memberships m on m.id = a.request_id
                       where m.person_id = test.id('pS') and m.unit_id = test.id('A3') and a.state = 'withdrawn' and a.decided_by = 'Ops'),
               'R04: a withdrawn team request is listed as withdrawn, with who withdrew it');
select test.ok(exists (select 1 from public.serving_approvals() where request_id = current_setting('test.as3')::uuid and state = 'withdrawn'),
               'R04: so is a withdrawn booking');
reset role;
select test.login('ops'); set role authenticated;
insert into public.unit_memberships (person_id, unit_id) values (test.id('pS'), test.id('A4'));
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format($q$select public.decide_serving_approval('team', (select id from public.unit_memberships where person_id = %L and unit_id = %L), true)$q$,
                         test.id('pS'), test.id('A4')),
                  'R03: the Coordinator approves a team request');
select test.ok((select status = 'active' and approved_by = test.id('coord') from public.unit_memberships where person_id = test.id('pS') and unit_id = test.id('A4')),
               'R03: ... which is active and records who approved it');
select test.ok(exists (select 1 from public.serving_approvals() a join public.unit_memberships m on m.id = a.request_id
                       where m.person_id = test.id('pS') and m.unit_id = test.id('A4') and a.state = 'approved'),
               'R04: the Coordinator''s own decision is not logged as a withdrawal');
reset role;

-- SECURITY REVIEW 23 (R05): one serving request at a time per person.
select test.ok(pg_get_functiondef('app.assignment_spread_guard'::regproc) like '%gsquad-spread:%'
               and pg_get_functiondef('app.membership_guard'::regproc) like '%gsquad-teams:%',
               'R05: overlapping-event and extra-team checks hold a per-person lock');

-- SECURITY REVIEW 23 (R06): an approved event keeps its run of show.
select test.login('ul_a'); set role authenticated;
insert into public.projects (level, unit_id, name, starts_at, ends_at)
values ('unit', test.id('A1'), 'Quiz night', now() + interval '85 days', now() + interval '85 days 3 hours');
select set_config('test.ros3', public.start_run_of_show((select id from public.projects where name = 'Quiz night'))::text, false);
update public.projects set status = 'submitted' where name = 'Quiz night';
reset role;
select test.login('ph'); set role authenticated;
select test.lives($q$update public.projects set status = 'approved' where name = 'Quiz night'$q$, 'R06 (setup): the event is approved');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format('delete from public.service_grids where id = %L', current_setting('test.ros3')),
                   'R06: the draft run of show of an approved event cannot be deleted');
reset role;
select test.ok(exists (select 1 from public.service_grids where id = current_setting('test.ros3')::uuid), 'R06: ... and is still there');

-- SECURITY REVIEW 23 (R07): an event's run of show on a Sunday does not block that Sunday's service.
select test.login('ul_a'); set role authenticated;
-- A Sunday about 20 months ahead, clear of the Sundays other sections set up (which vary with today's date).
select set_config('test.sun', (current_date + 600 + (7 - extract(isodow from current_date + 600))::int)::text, false);
select test.lives(format($q$insert into public.projects (level, unit_id, name, starts_at, ends_at)
                           values ('unit', %L, 'Sunday picnic', (%L::date + time '14:00') at time zone 'Europe/London', (%L::date + time '17:00') at time zone 'Europe/London')$q$,
                         test.id('A1'), current_setting('test.sun'), current_setting('test.sun')),
                  'R07 (setup): a team event on a Sunday');
select test.lives($q$select public.start_run_of_show((select id from public.projects where name = 'Sunday picnic'))$q$,
                  'R07 (setup): ... with its run of show');
reset role;
select test.login('ops'); set role authenticated;
select test.lives(format('select public.create_sunday_service(%L::date)', current_setting('test.sun')),
                  'R07: the Operations Lead can still set up that Sunday''s service');
reset role;

-- Settings: the Operations Lead or Coordinator sets how many overlapping projects.
select test.login('ops'); set role authenticated;
select test.throws(format('update public.church_settings set projects_before_approval = 0 where church_id = %L', test.id('churchA')),
                   'R32: at least one overlapping project is allowed');
reset role;
select test.login('');
update public.church_settings set serving_limit_per_month = 3 where church_id = test.id('churchA');

-- =====================================================================================
-- 33. The four focus areas (migration 33, decision of 24 Nov 2026)
-- =====================================================================================
-- From here the rules themselves are checked: no automatic focus areas, guards back on.
drop trigger zz_test_auto_focus on public.projects;
alter table public.project_focus enable trigger project_focus_write_guard;
alter table public.project_focus_review enable trigger project_focus_write_guard;

-- Fixtures (system): F1 a draft team event in eight weeks (run of show started), F2 an approved
-- team event that started a minute ago, F3 a routine team activity, all A1's, owned by its lead.
select test.login('');
do $$
declare v uuid; d timestamptz := now() + interval '8 weeks';
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Focus draft', d, d + interval '3 hours', 'draft', test.id('ul_a'))
  returning id into v;
  insert into test.ids values ('F1', v);
  insert into public.service_grids (church_id, project_id, service_date)
  values (test.id('churchA'), v, (d at time zone 'Europe/London')::date);
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, owner_user_id, approved_at)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Focus started', now() - interval '1 minute', now() + interval '2 hours',
          'approved', test.id('ul_a'), now() - interval '7 days')
  returning id into v;
  insert into test.ids values ('F2', v);
  insert into public.project_focus (church_id, project_id, area, is_primary, intended_outcome, target_count)
  values (test.id('churchA'), v, 'soul_winning', true, 'Guests hear the gospel', 20),
         (test.id('churchA'), v, 'assimilation', false, 'Every guest contacted within 48 hours', null);
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, owner_user_id, is_event)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Focus rehearsal', d, d + interval '2 hours', 'draft', test.id('ul_a'), false)
  returning id into v;
  insert into test.ids values ('F3', v);
  -- A member of A1 for the one-to-one checks.
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Gina', 'Grow', 'gina.grow@example.org', current_date - 100) returning id into v;
  insert into test.ids values ('pG', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
end $$;

-- Naming the aims: the owner, while a draft or waiting.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.project_focus (church_id, project_id, area, is_primary, intended_outcome)
                            values (%L, %L, 'discipleship', true, 'Ten people sign up for the next course')$q$,
                         test.id('churchA'), test.id('F1')),
                  'R33: the owner names a primary focus area');
select test.throws(format($q$insert into public.project_focus (church_id, project_id, area, is_primary, intended_outcome)
                             values (%L, %L, 'pastoral_care', true, 'Second primary')$q$, test.id('churchA'), test.id('F1')),
                   'R33: only one focus area is primary');
select test.lives(format($q$insert into public.project_focus (church_id, project_id, area, intended_outcome)
                            values (%L, %L, 'pastoral_care', 'Prayer offered to everyone who asks')$q$, test.id('churchA'), test.id('F1')),
                  'R33: ... and supporting areas beside it');
select test.throws(format($q$insert into public.project_focus (church_id, project_id, area, intended_outcome)
                             values (%L, %L, 'assimilation', '   ')$q$, test.id('churchA'), test.id('F1')),
                   'R33: an aim needs an intended outcome');
select test.throws(format($q$insert into public.project_focus (church_id, project_id, area, is_primary, intended_outcome)
                             values (%L, %L, 'discipleship', true, 'Not an event')$q$, test.id('churchA'), test.id('F3')),
                   'R33: a routine team activity has no focus areas');
select test.ok((select updated_by from public.project_focus where project_id = test.id('F1') and area = 'discipleship') = test.id('ul_a'),
               'R33: the database records who named it');
reset role;
select test.login('ul_b'); set role authenticated;
select test.throws(format($q$insert into public.project_focus (church_id, project_id, area, intended_outcome)
                             values (%L, %L, 'soul_winning', 'Not mine')$q$, test.id('churchA'), test.id('F1')),
                   'R33: another team''s lead cannot add an aim');
select test.ok((select count(*) from public.project_focus where project_id = test.id('F1')) = 2,
               'R33: other leaders read the aims');
reset role;
select test.login('ph'); set role authenticated;
-- Row-level security skips the rows (no error); the check below shows nothing changed.
update public.project_focus set intended_outcome = 'Changed by the approver' where project_id = test.id('F1');
select test.ok((select intended_outcome from public.project_focus where project_id = test.id('F1') and area = 'discipleship')
               = 'Ten people sign up for the next course', 'R33: ... and they are unchanged');
reset role;
select test.login('b_ops'); set role authenticated;
select test.ok((select count(*) from public.project_focus) = 0, 'R33: another church sees no aims');
reset role;

-- Approval needs a primary area.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.projects set status = 'submitted' where id = %L$q$, test.id('F1')), 'R33 (setup): submitted');
select test.lives(format($q$update public.project_focus set is_primary = false where project_id = %L and area = 'discipleship'$q$, test.id('F1')),
                  'R33: the aims can still change while it waits');
reset role;
select test.login('ph'); set role authenticated;
select test.throws(format($q$update public.projects set status = 'approved' where id = %L$q$, test.id('F1')),
                   'R33: an event without a primary focus area is not approved');
reset role;
select test.login('ul_a'); set role authenticated;
update public.project_focus set is_primary = true where project_id = test.id('F1') and area = 'discipleship';
reset role;
select test.login('ph'); set role authenticated;
select test.lives(format($q$update public.projects set status = 'approved' where id = %L$q$, test.id('F1')),
                  'R33: with its primary area named, it is approved');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.project_focus set intended_outcome = 'Moved the goalposts' where project_id = %L$q$, test.id('F1')),
                   'R33: once approved, the aims are fixed');
select test.throws(format($q$delete from public.project_focus where project_id = %L$q$, test.id('F1')),
                   'R33: ... and cannot be removed');
select test.ok((public.project_readiness(test.id('F1')) -> 'focus' ->> 'ok')::boolean
               and (public.project_readiness(test.id('F1')) -> 'focus' ->> 'named')::int = 2,
               'R33: the checks show the focus areas');
-- The review waits for the event.
select test.throws(format($q$insert into public.project_focus_review (church_id, project_id, area, rating)
                             values (%L, %L, 'discipleship', 3)$q$, test.id('churchA'), test.id('F1')),
                   'R33: an event is not rated before it starts');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format($q$update public.project_focus set intended_outcome = 'Ops change' where project_id = %L$q$, test.id('F1')),
                   'R33: not even the Operations Lead changes approved aims');
reset role;

-- After the event: ratings, counts, and closing.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.project_focus_review (church_id, project_id, area, rating, story, reviewed_by)
                            values (%L, %L, 'soul_winning', 3, 'Two guests prayed with us', %L)$q$,
                         test.id('churchA'), test.id('F2'), test.id('ph')),
                  'R33: the owner rates an area once the event has started');
select test.ok((select reviewed_by from public.project_focus_review where project_id = test.id('F2') and area = 'soul_winning') = test.id('ul_a'),
               'R33: ... recorded as the person who rated it, whatever the request said');
select test.throws(format($q$insert into public.project_focus_review (church_id, project_id, area, rating)
                             values (%L, %L, 'pastoral_care', 5)$q$, test.id('churchA'), test.id('F2')),
                   'R33: ratings run from 0 to 4');
select test.throws(format($q$insert into public.project_outcomes (church_id, project_id, first_time_guests, guests_contacted_48h)
                             values (%L, %L, 5, 6)$q$, test.id('churchA'), test.id('F2')),
                   'R33: no more guests followed up than came');
select test.lives(format($q$insert into public.project_outcomes (church_id, project_id, first_time_guests, decisions_for_christ, guests_contacted_48h)
                            values (%L, %L, 12, 2, 9)$q$, test.id('churchA'), test.id('F2')),
                  'R33: the event''s counts are recorded');
select test.throws(format($q$update public.projects set status = 'done' where id = %L$q$, test.id('F2')),
                   'R33: an event is not closed while an aimed area is unrated');
select test.lives(format($q$insert into public.project_focus_review (church_id, project_id, area, rating)
                            values (%L, %L, 'assimilation', 2)$q$, test.id('churchA'), test.id('F2')),
                  'R33 (setup): the second area rated');
select test.lives(format($q$update public.projects set status = 'done' where id = %L$q$, test.id('F2')),
                  'R33: with every aimed area rated, it closes');
select test.throws(format($q$update public.project_focus_review set rating = 4 where project_id = %L$q$, test.id('F2')),
                   'R33: a closed event''s ratings are kept as they were');
select test.throws(format($q$update public.project_outcomes set decisions_for_christ = 20 where project_id = %L$q$, test.id('F2')),
                   'R33: ... and its counts');
reset role;
select test.login('ph'); set role authenticated;
select test.throws(format($q$insert into public.project_focus_review (church_id, project_id, area, rating)
                             values (%L, %L, 'pastoral_care', 1)$q$, test.id('churchA'), test.id('F2')),
                   'R33: only the owner or the Operations Lead rates an event');
reset role;

-- Teams: the quarterly conversation.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.unit_focus_reflections (church_id, unit_id, quarter_start, area, went_well, next_step)
                            values (%L, %L, date_trunc('quarter', now() at time zone 'Europe/London')::date, 'assimilation',
                                    'New members paired with a buddy', 'Lunch together after service')$q$,
                         test.id('churchA'), test.id('A1')),
                  'R33: the Team Lead records the team''s conversation');
select test.throws(format($q$insert into public.unit_focus_reflections (church_id, unit_id, quarter_start, area, went_well)
                             values (%L, %L, date_trunc('quarter', now() at time zone 'Europe/London')::date, 'assimilation', 'Not my team')$q$,
                          test.id('churchA'), test.id('A2')),
                   'R33: ... for their own team only');
select test.throws(format($q$insert into public.unit_focus_reflections (church_id, unit_id, quarter_start, area, went_well)
                             values (%L, %L, (date_trunc('quarter', now() at time zone 'Europe/London') - interval '6 months')::date,
                                     'soul_winning', 'Old news')$q$, test.id('churchA'), test.id('A1')),
                   'R33: notes are for this quarter or the last');
select test.throws(format($q$insert into public.unit_focus_reflections (church_id, unit_id, quarter_start, area, went_well, next_step)
                             values (%L, %L, date_trunc('quarter', now() at time zone 'Europe/London')::date, 'soul_winning', ' ', null)$q$,
                          test.id('churchA'), test.id('A1')),
                   'R33: an empty note is not saved');
select test.throws(format($q$update public.unit_focus_reflections set area = 'soul_winning' where unit_id = %L$q$, test.id('A1')),
                   'R33: a note''s area does not change');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select count(*) from public.unit_focus_reflections where unit_id = test.id('A1')) = 1,
               'R33: the team''s Purpose Head reads it');
reset role;
select test.login('editor'); set role authenticated;
select test.ok((select count(*) from public.unit_focus_reflections where unit_id = test.id('A1')) = 0,
               'R33: a leader who does not see the team does not');
reset role;

-- Members: a growth area and step in the one-to-one.
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.one_to_ones (church_id, person_id, unit_id, quarter_start, held_on, feeling, growth_step)
                             values (%L, %L, %L, date_trunc('quarter', now() at time zone 'Europe/London')::date,
                                     (now() at time zone 'Europe/London')::date, 'doing_well', 'A step with no area')$q$,
                          test.id('churchA'), test.id('pG'), test.id('A1')),
                   'R33: a next step belongs to a chosen area');
select test.lives(format($q$insert into public.one_to_ones (church_id, person_id, unit_id, quarter_start, held_on, feeling,
                                                            growth_area, growth_step, last_step)
                            values (%L, %L, %L, date_trunc('quarter', now() at time zone 'Europe/London')::date,
                                    (now() at time zone 'Europe/London')::date, 'doing_well', 'soul_winning',
                                    'Invite one friend to the carol service', 'done')$q$,
                         test.id('churchA'), test.id('pG'), test.id('A1')),
                  'R33: the member chooses an area and a next step');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select growth_area from public.one_to_ones where person_id = test.id('pG') and unit_id = test.id('A1')
                and quarter_start = date_trunc('quarter', now() at time zone 'Europe/London')::date) = 'soul_winning',
               'R33: those who read the one-to-one read the step');
reset role;

-- The quarter at a glance: counts only, for every leader (migrations 78 and 80).
select test.login('ul_a'); set role authenticated;
select test.lives('select public.focus_areas_summary()', 'R78: a Team Lead reads the church summary');
reset role;
select test.login('editor'); set role authenticated;
select test.lives('select public.focus_areas_summary()', 'R80: so does a newsletter editor');
reset role;
select test.login('teci'); set role authenticated;
select test.lives('select public.focus_areas_summary()', 'R80: and the TECi Coordinator');
select test.throws($q$select public.focus_areas_summary('2020-01-01')$q$, 'R80: ... but no older quarter');
reset role;
-- A Deputy and nothing else: a throwaway leader, made as the system (nobody signed in) and
-- removed straight after. Linked to a member record, as every leader must be.
select test.login('');
insert into test.ids values ('dep78', '00000000-0000-0000-0000-0000000078d1'), ('dep78p', '00000000-0000-0000-0000-0000000078d2');
insert into auth.users (id, email) values (test.id('dep78'), 'deputy78@example.org');
insert into public.people (id, church_id, first_name, surname) values (test.id('dep78p'), test.id('churchA'), 'Deputy', 'Seventyeight');
insert into public.app_users (id, church_id, display_name, person_id)
values (test.id('dep78'), test.id('churchA'), 'Deputy 78', test.id('dep78p'));
insert into public.role_assignments (church_id, user_id, role, unit_id)
values (test.id('churchA'), test.id('dep78'), 'deputy_unit_lead', test.id('A1'));
select test.login('dep78'); set role authenticated;
select test.ok(jsonb_array_length(public.focus_areas_summary() -> 'areas') = 4, 'R78: a Deputy Team Lead reads the four areas');
select test.lives($q$select public.focus_areas_summary(((now() at time zone 'Europe/London')::date - interval '3 months')::date)$q$,
                  'R78: ... and last quarter');
-- SECURITY REVIEW 99 (V02): not older or future quarters, which the card never asks for.
select test.throws($q$select public.focus_areas_summary('2020-01-01')$q$, 'R78: ... but no older quarter');
select test.throws($q$select public.focus_areas_summary(((now() at time zone 'Europe/London')::date + interval '3 months')::date)$q$,
                   'R78: ... nor a future one');
select test.throws('select public.maturity_report()', 'R78: ... nor the Maturity report');
reset role;
select test.login('coord'); set role authenticated;
select test.lives($q$select public.focus_areas_summary('2020-01-01')$q$, 'R78: the monthly report''s readers may still look back');
reset role;
select test.login('');
delete from public.role_assignments where user_id = test.id('dep78');
-- The same leader with Finance and nothing else (the finance fixture leads a team by now).
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('dep78'), 'finance');
select test.login('dep78'); set role authenticated;
select test.lives('select public.focus_areas_summary()', 'R80: Finance alone reads the summary');
reset role;
-- The role switched off, then no role at all: not a leader, so refused.
select test.login('');
update public.role_assignments set is_active = false where user_id = test.id('dep78');
select test.login('dep78'); set role authenticated;
select test.throws('select public.focus_areas_summary()', 'R80: a switched-off role does not read it');
reset role;
select test.login('');
delete from public.role_assignments where user_id = test.id('dep78');
select test.login('dep78'); set role authenticated;
select test.throws('select public.focus_areas_summary()', 'R80: nor does an account with no role');
reset role;
select test.login('');
delete from public.role_assignments where user_id = test.id('dep78');
delete from public.app_users where id = test.id('dep78');
delete from auth.users where id = test.id('dep78');
delete from public.people where id = test.id('dep78p');
delete from test.ids where name in ('dep78', 'dep78p');
select test.login('coord'); set role authenticated;
select test.ok(jsonb_array_length(public.focus_areas_summary() -> 'areas') = 4, 'R33: the summary covers the four areas');
select test.ok((public.focus_areas_summary() -> 'outcomes' ->> 'first_time_guests')::int >= 12
               and (public.focus_areas_summary() -> 'outcomes' ->> 'decisions_for_christ')::int >= 2,
               'R33: ... with the events'' counts');
select test.ok((select (a ->> 'members_growing')::int >= 1 and (a ->> 'events_rated')::int >= 1
                from jsonb_array_elements(public.focus_areas_summary() -> 'areas') a where a ->> 'area' = 'soul_winning'),
               'R33: ... members growing and events rated, per area');
select test.ok((select (a ->> 'teams_talked')::int >= 1
                from jsonb_array_elements(public.focus_areas_summary() -> 'areas') a where a ->> 'area' = 'assimilation'),
               'R33: ... and teams that talked it through');
select test.ok(not (public.focus_areas_summary()::text ~* 'gina|@example'),
               'R33: no names or addresses in the summary');
reset role;
select test.login('pastoral'); set role authenticated;
select test.lives('select public.focus_areas_summary()', 'R33: the Pastoral Lead reads the summary');
reset role;

-- SECURITY REVIEW 25 (S01): a change to the aims holds the event (FOR SHARE) until it commits,
-- so approval cannot pass on aims that are being removed at the same moment. Shown with two
-- sessions during the review; checked here as R05 was.
select test.ok(pg_get_functiondef('app.project_focus_write_guard'::regproc) ~* 'for share',
               'S01: a change to an event''s aims holds the event while it commits');

-- SECURITY REVIEW 25 (S02): a draft event with aims, and a team with an earlier quarter's note,
-- can still be deleted (their focus rows go with them); the guards still hold otherwise.
select test.login('');
do $$
declare v uuid; d timestamptz := now() + interval '9 weeks';
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Focus to delete', d, d + interval '1 hour', 'draft', test.id('ul_a'))
  returning id into v;
  insert into test.ids values ('F4', v);
  insert into public.units (church_id, purpose_id, name)
  select test.id('churchA'), u.purpose_id, 'Focus short-lived team' from public.units u where u.id = test.id('A1')
  returning id into v;
  insert into test.ids values ('U33', v);
  insert into public.unit_focus_reflections (church_id, unit_id, quarter_start, area, went_well)
  values (test.id('churchA'), v, (date_trunc('quarter', now() at time zone 'Europe/London') - interval '9 months')::date,
          'discipleship', 'An old note'),
         (test.id('churchA'), test.id('A1'), (date_trunc('quarter', now() at time zone 'Europe/London') - interval '9 months')::date,
          'discipleship', 'A1 old note');
end $$;
select test.login('ul_a'); set role authenticated;
insert into public.project_focus (project_id, area, is_primary, intended_outcome)
values (test.id('F4'), 'soul_winning', true, 'To be deleted');
select test.lives(format('delete from public.projects where id = %L', test.id('F4')),
                  'S02: the owner deletes a draft event that has aims');
select test.ok(not exists (select 1 from public.projects where id = test.id('F4'))
               and not exists (select 1 from public.project_focus where project_id = test.id('F4')),
               'S02: ... and its aims go with it');
select test.throws(format($q$delete from public.unit_focus_reflections where unit_id = %L and went_well = 'A1 old note'$q$, test.id('A1')),
                   'S02: an earlier quarter''s note is still not deleted on its own');
reset role;
select test.login('ops'); set role authenticated;
select test.lives(format('delete from public.units where id = %L', test.id('U33')),
                  'S02: a team with an earlier quarter''s note can be deleted');
select test.ok(not exists (select 1 from public.unit_focus_reflections where unit_id = test.id('U33')),
               'S02: ... and its notes go with it');
reset role;

-- SECURITY REVIEW 25 (S03): another church's leader learns nothing about an event from the
-- guard (before: "part of the approval", "once the event has started").
select test.login('b_ops'); set role authenticated;
do $$
declare m1 text; m2 text;
begin
  begin
    insert into public.project_focus (project_id, area, intended_outcome) values (test.id('F1'), 'assimilation', 'Probe');
  exception when others then m1 := sqlerrm; end;
  begin
    insert into public.project_focus_review (project_id, area, rating) values (test.id('F1'), 'assimilation', 1);
  exception when others then m2 := sqlerrm; end;
  perform test.ok(m1 = 'Focus areas are recorded for events' and m2 = 'Focus areas are recorded for events',
                  'S03: another church''s event gives the same answer as no event');
end $$;
select test.ok(not app.is_focus_event(test.id('F1')), 'S03: the helper does not look into another church');
reset role;

-- SECURITY REVIEW 25 (S04): no TRUNCATE (which skips row-level security and the guards),
-- REFERENCES or TRIGGER on the new tables, or on migration 26's one-to-one tables.
select test.ok(not exists (select 1 from unnest(array['public.project_focus','public.project_focus_review','public.project_outcomes',
                                                      'public.unit_focus_reflections','public.one_to_one_prompts',
                                                      'public.one_to_one_answers']) t(name),
                                         unnest(array['TRUNCATE','REFERENCES','TRIGGER']) p(priv)
                           where has_table_privilege('authenticated', t.name, p.priv)),
               'S04: signed-in users cannot truncate the focus or one-to-one tables');

-- =====================================================================================
-- 34. Settling in, courses and mentors (migration 34, decision of 24 Nov 2026)
-- =====================================================================================
-- Fixtures (system): pN joined A1 ten days ago, pM an active A1 member, pX in A2 only,
-- pL someone who has left, pZ a member to anonymise.
select test.login('');
do $$
declare v uuid;
begin
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Nia', 'New', 'nia.new@example.org', test.days_ago(10)) returning id into v;
  insert into test.ids values ('pN', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Mo', 'Mentor', 'mo.mentor@example.org', current_date - 400) returning id into v;
  insert into test.ids values ('pM', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Xan', 'Other', 'xan.other@example.org', current_date - 30) returning id into v;
  insert into test.ids values ('pX', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A2'));
  insert into public.people (church_id, first_name, surname, email, date_joined, date_left, status)
  values (test.id('churchA'), 'Lee', 'Left', 'lee.left@example.org', current_date - 400, current_date - 5, 'left') returning id into v;
  insert into test.ids values ('pL', v);
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Zed', 'Gone', 'zed.gone@example.org', current_date - 50) returning id into v;
  insert into test.ids values ('pZ', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
end $$;
insert into test.ids select 'cDisc', id from public.course_types where church_id = test.id('churchA') and name = 'Discipleship class';
insert into test.ids select 'cTrack', id from public.course_types where church_id = test.id('churchA') and name = 'Greatness Track Program';
insert into test.ids select 'cBapt', id from public.course_types where church_id = test.id('churchA') and name = 'Water baptism class';
select test.ok((select count(*) from public.course_types where church_id = test.id('churchA')) = 5,
               'R34: each church starts with the five courses');

-- Settling in: the member's Team Lead or the Coordinator records each step.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.assimilation_steps (person_id, step, recorded_by) values (%L, 'welcomed', %L)$q$,
                         test.id('pN'), test.id('coord')),
                  'R34: the Team Lead records a settling-in step');
select test.ok((select recorded_by from public.assimilation_steps where person_id = test.id('pN') and step = 'welcomed') = test.id('ul_a'),
               'R34: ... recorded as the person who did it');
select test.throws(format($q$insert into public.assimilation_steps (person_id, step) values (%L, 'welcomed')$q$, test.id('pN')),
                   'R34: a step is recorded once');
select test.throws(format($q$insert into public.assimilation_steps (person_id, step, done_on) values (%L, 'values_session', current_date + 3)$q$, test.id('pN')),
                   'R34: a step is recorded once it has happened');
select test.throws(format($q$insert into public.assimilation_steps (person_id, step) values (%L, 'welcomed')$q$, test.id('pX')),
                   'R34: not for a member of another team');
select test.throws(format($q$update public.assimilation_steps set step = 'day_90_conversation' where person_id = %L$q$, test.id('pN')),
                   'R34: a step is not turned into another');
reset role;
select test.login('ul_b'); set role authenticated;   -- Deputy of A1 by now (section 13)
select test.ok((select count(*) from public.assimilation_steps where person_id = test.id('pN')) = 1, 'R34: the Deputy reads the steps');
select test.throws(format($q$insert into public.assimilation_steps (person_id, step) values (%L, 'values_session')$q$, test.id('pN')),
                   'R34: ... but does not record them');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format($q$insert into public.assimilation_steps (person_id, step) values (%L, 'values_session')$q$, test.id('pN')),
                   'R34: the Operations Lead reads but does not record (member records are the Team Lead''s and Coordinator''s)');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format($q$insert into public.assimilation_steps (person_id, step) values (%L, 'values_session')$q$, test.id('pN')),
                  'R34: the Coordinator records a step');
reset role;
select test.login('editor'); set role authenticated;
select test.ok((select count(*) from public.assimilation_steps where person_id = test.id('pN')) = 0, 'R34: an editor does not see them');
reset role;

-- Courses completed.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.course_completions (person_id, course_type_id, completed_on) values (%L, %L, test.days_ago(2))$q$,
                         test.id('pN'), test.id('cDisc')),
                  'R34: the Team Lead records a completed course');
select test.throws(format($q$insert into public.course_completions (person_id, course_type_id, completed_on) values (%L, %L, current_date + 1)$q$,
                          test.id('pM'), test.id('cDisc')),
                   'R34: a course is recorded once completed');
select test.throws(format($q$insert into public.course_completions (person_id, course_type_id, completed_on) values (%L, %L, current_date)$q$,
                          test.id('pX'), test.id('cDisc')),
                   'R34: not for a member of another team');
update public.course_types set name = 'Renamed by a Team Lead' where id = test.id('cBapt');
select test.ok((select name from public.course_types where id = test.id('cBapt')) = 'Water baptism class',
               'R34: a Team Lead does not change the course list');
reset role;
select test.login('teci'); set role authenticated;
select test.lives(format($q$insert into public.course_completions (person_id, course_type_id, completed_on) values (%L, %L, current_date)$q$,
                         test.id('pN'), test.id('cTrack')),
                  'R34: the TECi Coordinator records courses too');
reset role;
select test.login('ops'); set role authenticated;
select test.lives(format($q$update public.course_types set is_active = false where id = %L$q$, test.id('cBapt')),
                  'R34: the Operations Lead switches a course off');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.course_completions (person_id, course_type_id, completed_on) values (%L, %L, current_date)$q$,
                          test.id('pN'), test.id('cBapt')),
                   'R34: a switched-off course is not recorded');
reset role;
select test.login('editor'); set role authenticated;
select test.throws(format($q$insert into public.course_completions (person_id, course_type_id, completed_on) values (%L, %L, current_date)$q$,
                          test.id('pM'), test.id('cTrack')),
                   'R34: an editor records no courses');
reset role;

-- Mentors: one live pairing of each kind, ended rather than rewritten.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.member_mentors (person_id, mentor_person_id, kind) values (%L, %L, 'buddy')$q$,
                         test.id('pN'), test.id('pM')),
                  'R34: the Team Lead names a buddy');
select test.ok((select set_by from public.member_mentors where person_id = test.id('pN')) = test.id('ul_a'), 'R34: ... recorded as who named them');
select test.throws(format($q$insert into public.member_mentors (person_id, mentor_person_id, kind) values (%L, %L, 'buddy')$q$,
                          test.id('pN'), test.id('pZ')),
                   'R34: one live buddy at a time');
select test.throws(format($q$insert into public.member_mentors (person_id, mentor_person_id, kind) values (%L, %L, 'apprentice')$q$,
                          test.id('pN'), test.id('pN')),
                   'R34: no one mentors themselves');
select test.throws(format($q$insert into public.member_mentors (person_id, mentor_person_id, kind) values (%L, %L, 'discipleship')$q$,
                          test.id('pN'), test.id('pL')),
                   'R34: the person beside them is an active member');
select test.throws(format($q$update public.member_mentors set mentor_person_id = %L where person_id = %L$q$, test.id('pZ'), test.id('pN')),
                   'R34: a pairing is not rewritten');
select test.lives(format($q$update public.member_mentors set ended_on = current_date where person_id = %L and kind = 'buddy'$q$, test.id('pN')),
                  'R34: a pairing is ended');
select test.throws(format($q$update public.member_mentors set ended_on = current_date - 1 where person_id = %L and kind = 'buddy'$q$, test.id('pN')),
                   'R34: ... once');
select test.lives(format($q$insert into public.member_mentors (person_id, mentor_person_id, kind) values (%L, %L, 'buddy')$q$,
                         test.id('pN'), test.id('pZ')),
                  'R34: ... and a new buddy named after it');
select test.throws(format($q$insert into public.member_mentors (person_id, mentor_person_id, kind) values (%L, %L, 'buddy')$q$,
                          test.id('pX'), test.id('pM')),
                   'R34: not for a member of another team');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select count(*) from public.member_mentors where person_id = test.id('pN')) = 2, 'R34: the team''s Purpose Head reads the pairings');
reset role;

-- Rights requests and anonymising (R8).
select test.login('ops'); set role authenticated;
select test.ok((select public.export_person(test.id('pN')) ?& array['settling_in','courses','pairings']),
               'R34: a member''s export includes settling in, courses and pairings');
reset role;
select test.login('');
insert into public.assimilation_steps (church_id, person_id, step) values (test.id('churchA'), test.id('pZ'), 'welcomed');
insert into public.course_completions (church_id, person_id, course_type_id, completed_on) values (test.id('churchA'), test.id('pZ'), test.id('cDisc'), current_date);
insert into public.member_mentors (church_id, person_id, mentor_person_id, kind) values (test.id('churchA'), test.id('pZ'), test.id('pM'), 'apprentice');
select app.anonymise(test.id('pZ'));
select test.ok((select count(*) from public.assimilation_steps where person_id = test.id('pZ')) = 0
               and (select count(*) from public.course_completions where person_id = test.id('pZ')) = 0
               and (select count(*) from public.member_mentors where person_id = test.id('pZ') or mentor_person_id = test.id('pZ')) = 0,
               'R34: anonymising removes their steps, courses and pairings on both sides');

-- The quarter at a glance gains the new counts.
select test.login('coord'); set role authenticated;
select test.ok((public.focus_areas_summary() -> 'gsquad' ->> 'new_members')::int >= 1
               and (public.focus_areas_summary() -> 'gsquad' ->> 'new_with_buddy')::int >= 1
               and (public.focus_areas_summary() -> 'gsquad' ->> 'discipleship_courses')::int >= 2,
               'R34: the summary counts new members with a buddy and courses completed');
reset role;

-- ---------- Security review 26 ----------
-- T01: discipleship courses are read only by those who may see the member's faith.
select test.login('');
insert into test.ids select 'cLead', id from public.course_types where church_id = test.id('churchA') and name = 'Leadership training';
insert into public.course_completions (church_id, person_id, course_type_id, completed_on)
values (test.id('churchA'), test.id('pN'), test.id('cLead'), current_date - 1);
select test.login('ph'); set role authenticated;
select test.ok((select count(*) from public.course_completions where person_id = test.id('pN')) = 0,
               'T01 (all courses the same): the Purpose Head (no faith sight) reads no course, leadership included');
reset role;
select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.course_completions where person_id = test.id('pN')) = 0,
               'T01: ... nor does the Operations Lead');
select test.ok((select jsonb_array_length(public.export_person(test.id('pN')) -> 'courses')) = 0,
               'T01: the Operations Lead''s export leaves out courses (as it leaves out faith)');
reset role;
select test.login('pastoral'); set role authenticated;
select test.ok((select count(*) from public.course_completions where person_id = test.id('pN')) = 0,
               'T01: ... nor the Pastoral Lead');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) from public.course_completions where person_id = test.id('pN')) = 3,
               'T01: the Team Lead (who sees faith) reads all three');
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select jsonb_array_length(public.export_person(test.id('pN')) -> 'courses')) = 3,
               'T01: the Resident Pastor''s export includes every course');
reset role;

-- T02: the person named must be someone the namer may read.
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.member_mentors (person_id, mentor_person_id, kind) values (%L, %L, 'discipleship')$q$,
                          test.id('pN'), test.id('pX')),
                   'T02: a Team Lead cannot name a member of a team they do not see');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format($q$insert into public.member_mentors (person_id, mentor_person_id, kind) values (%L, %L, 'discipleship')$q$,
                         test.id('pN'), test.id('pX')),
                  'T02: the Coordinator (who reads every member) can');
reset role;

-- T03: the anonymising setting no longer opens the guard; the record decides.
select test.login('');
do $$
begin
  perform set_config('gsquad.anonymising', 'on', true);
  perform test.ok(not app.person_gone(test.id('pN')), 'T03: setting gsquad.anonymising does not make a member "gone"');
  perform set_config('gsquad.anonymising', 'off', true);
end $$;
select test.ok(app.person_gone(test.id('pZ')) and app.person_gone(gen_random_uuid()),
               'T03: an anonymised or deleted member is gone');
-- Anonymising on request (a signed-in Operations Lead, not a system job) still removes all three.
do $$
declare v uuid;
begin
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Yan', 'Request', 'yan.request@example.org', current_date - 60) returning id into v;
  insert into test.ids values ('pY', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
  insert into public.assimilation_steps (church_id, person_id, step) values (test.id('churchA'), v, 'welcomed');
  insert into public.course_completions (church_id, person_id, course_type_id, completed_on) values (test.id('churchA'), v, test.id('cDisc'), current_date);
  insert into public.member_mentors (church_id, person_id, mentor_person_id, kind) values (test.id('churchA'), test.id('pM'), v, 'discipleship');
  insert into public.member_mentors (church_id, person_id, mentor_person_id, kind) values (test.id('churchA'), v, test.id('pM'), 'buddy');
end $$;
select test.login('ops'); set role authenticated;
select test.lives(format('select public.anonymise_person(%L)', test.id('pY')), 'T03: the Operations Lead anonymises a member on request');
reset role;
select test.login('');
select test.ok((select count(*) from public.assimilation_steps where person_id = test.id('pY')) = 0
               and (select count(*) from public.course_completions where person_id = test.id('pY')) = 0
               and (select count(*) from public.member_mentors where person_id = test.id('pY') or mentor_person_id = test.id('pY')) = 0,
               'T03: ... and their steps, courses and pairings on both sides go');

-- T04: a pairing is ended, not deleted (a slip may be taken back the same day).
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$delete from public.member_mentors where person_id = %L and kind = 'buddy' and ended_on is not null$q$, test.id('pN')),
                   'T04: an ended pairing is not deleted');
select test.ok((select count(*) from public.member_mentors where person_id = test.id('pN') and kind = 'buddy' and ended_on is not null) = 1,
               'T04: ... and is still there');
select test.lives(format($q$insert into public.member_mentors (person_id, mentor_person_id, kind) values (%L, %L, 'apprentice')$q$,
                         test.id('pN'), test.id('pM')),
                  'T04: the Team Lead names a leader');
select test.throws(format($q$update public.member_mentors set id = gen_random_uuid() where person_id = %L and kind = 'apprentice'$q$, test.id('pN')),
                   'T04: a pairing''s id does not change');
reset role;
select test.login('');
update public.member_mentors set created_at = now() - interval '2 days' where person_id = test.id('pN') and kind = 'discipleship';
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$delete from public.member_mentors where person_id = %L and kind = 'discipleship'$q$, test.id('pN')),
                   'T04: an open pairing named on an earlier day is ended, not deleted');
select test.lives(format($q$delete from public.member_mentors where person_id = %L and kind = 'apprentice'$q$, test.id('pN')),
                  'T04: one named today can be taken back');
select test.ok((select count(*) from public.member_mentors where person_id = test.id('pN') and kind = 'apprentice') = 0,
               'T04: ... and is gone');
reset role;

-- ---------- Decisions of 25 Nov 2026 ----------
-- Courses are written only by those who may see the member's faith, and a writer does not
-- read them through the write policy.
select test.login('ul_b'); set role authenticated;   -- Deputy of A1: reads the member, no faith sight
select test.throws(format($q$insert into public.course_completions (person_id, course_type_id, completed_on) values (%L, %L, current_date)$q$,
                          test.id('pM'), test.id('cLead')),
                   'D25: a reader without faith sight records no course');
reset role;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.course_completions (person_id, course_type_id, completed_on) values (%L, %L, current_date)$q$,
                         test.id('pM'), test.id('cLead')),
                  'D25: the Team Lead (who sees faith) records leadership training');
reset role;
select test.ok((select count(*) from pg_policies where tablename = 'course_completions' and cmd = 'ALL') = 0,
               'D25: no FOR ALL policy on courses (reading stays with the read policy)');

-- The G-Squad Coordinator may remove a pairing at any time; a Team Lead may not.
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$delete from public.member_mentors where person_id = %L and kind = 'discipleship'$q$, test.id('pN')),
                   'D25: a Team Lead still ends an older pairing rather than removing it');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format($q$delete from public.member_mentors where person_id = %L and kind = 'discipleship'$q$, test.id('pN')),
                  'D25: the Coordinator removes an older open pairing');
select test.lives(format($q$delete from public.member_mentors where person_id = %L and kind = 'buddy' and ended_on is not null$q$, test.id('pN')),
                  'D25: ... and an ended one');
select test.ok((select count(*) from public.member_mentors where person_id = test.id('pN') and (kind = 'discipleship' or ended_on is not null)) = 0,
               'D25: ... and they are gone');
reset role;

-- A member's open pairings end when they leave, on both sides.
select test.login('');
do $$
declare v uuid; w uuid;
begin
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Kai', 'Leaving', 'kai.leaving@example.org', current_date - 90) returning id into v;
  insert into test.ids values ('pK', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
  insert into public.member_mentors (church_id, person_id, mentor_person_id, kind, started_on) values (test.id('churchA'), v, test.id('pM'), 'apprentice', current_date - 20);
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Jo', 'Staying', 'jo.staying@example.org', current_date - 90) returning id into w;
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), w, test.id('A1'));
  insert into public.member_mentors (church_id, person_id, mentor_person_id, kind, started_on) values (test.id('churchA'), w, v, 'discipleship', current_date - 20);
end $$;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.people set status = 'left', date_left = current_date - 1 where id = %L$q$, test.id('pK')),
                  'D25: the Team Lead marks a member as left');
reset role;
select test.login('');
select test.ok((select count(*) from public.member_mentors where (person_id = test.id('pK') or mentor_person_id = test.id('pK')) and ended_on is null) = 0
               and (select count(*) from public.member_mentors where (person_id = test.id('pK') or mentor_person_id = test.id('pK')) and ended_on = current_date - 1) = 2,
               'D25: ... and both their pairings end on the day they left');
-- The allowance is only for setting the end date: nothing else about a leaver's pairing changes.
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.member_mentors set kind = 'buddy' where person_id = %L$q$, test.id('pK')),
                   'D25: a leaver''s pairing is not otherwise rewritten');
reset role;

-- ---------- 35. Leadership stage history, pathway stage, Maturity report ----------
select test.login('');
insert into test.ids select 'lsSpot', id from public.leadership_stages where church_id = test.id('churchA') and name = 'Spotted';
insert into test.ids select 'lsDev', id from public.leadership_stages where church_id = test.id('churchA') and name = 'Developing';
insert into test.ids select 'psEnc', id from public.pathway_stages where church_id = test.id('churchA') and name = 'Encounter';
insert into test.ids select 'psFound', id from public.pathway_stages where church_id = test.id('churchA') and name = 'Foundation';
insert into test.ids select 'psDepth', id from public.pathway_stages where church_id = test.id('churchA') and name = 'Depth';
select test.ok((select count(*) from public.pathway_stages where church_id = test.id('churchA')) = 5,
               'R35: each church starts with the five pathway stages');

-- Leadership stage history: written by the database when a stage is set or changed.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.unit_memberships set leadership_stage_id = %L where person_id = %L and unit_id = %L$q$,
                         test.id('lsSpot'), test.id('pN'), test.id('A1')),
                  'R35: the Team Lead sets a member''s leadership stage');
select test.lives(format($q$update public.unit_memberships set leadership_stage_id = %L where person_id = %L and unit_id = %L$q$,
                         test.id('lsDev'), test.id('pN'), test.id('A1')),
                  'R35: ... and moves them on');
select test.ok((select count(*) from public.leadership_stage_changes where person_id = test.id('pN')) = 2
               and exists (select 1 from public.leadership_stage_changes where person_id = test.id('pN')
                           and from_stage_id = test.id('lsSpot') and to_stage_id = test.id('lsDev') and changed_by = test.id('ul_a')),
               'R35: ... and both are written down, with who made the change');
select test.throws(format($q$insert into public.leadership_stage_changes (person_id, membership_id, unit_id, to_stage_id) select person_id, id, unit_id, %L from public.unit_memberships where person_id = %L limit 1$q$,
                          test.id('lsSpot'), test.id('pN')),
                   'R35: the history is not written directly');
select test.throws(format($q$delete from public.leadership_stage_changes where person_id = %L$q$, test.id('pN')),
                   'R35: ... nor deleted');
reset role;
select test.login('coord'); set role authenticated;
select test.throws(format($q$update public.leadership_stage_changes set changed_on = current_date - 400 where person_id = %L$q$, test.id('pN')),
                   'R35: ... nor rewritten, even by the Coordinator');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select count(*) from public.leadership_stage_changes where person_id = test.id('pN')) = 2,
               'R35: the team''s Purpose Head reads the history');
reset role;
select test.login('editor'); set role authenticated;
select test.ok((select count(*) from public.leadership_stage_changes where person_id = test.id('pN')) = 0,
               'R35: an editor does not');
reset role;

-- Pathway stage: like the faith fields.
select test.login('ul_a'); set role authenticated;
select test.lives(format('select public.set_person_pathway(%L, %L, current_date - 40)', test.id('pN'), test.id('psEnc')),
                  'R35: the Team Lead records a pathway stage');
select test.lives(format('select public.set_person_pathway(%L, %L, current_date)', test.id('pN'), test.id('psFound')),
                  'R35: ... and the next');
select test.throws(format('select public.set_person_pathway(%L, %L, current_date + 1)', test.id('pN'), test.id('psDepth')),
                   'R35: a stage is recorded once it is reached');
select test.throws(format('select public.set_person_pathway(%L, %L)', test.id('pX'), test.id('psEnc')),
                   'R35: not for a member of another team');
select test.ok((select count(*) from public.get_person_pathway(test.id('pN'))) = 2, 'R35: the Team Lead reads the pathway');
select test.throws('select count(*) from public.person_pathway', 'R35: the table itself is not reachable');
reset role;
select test.ok(exists (select 1 from public.audit_log where action = 'view_pathway' and record_id = test.id('pN'))
               and exists (select 1 from public.audit_log where action = 'set_pathway' and record_id = test.id('pN')),
               'R35: every view and change of the pathway is logged');
select test.login('ul_b'); set role authenticated;   -- Deputy of A1
select test.throws(format('select public.set_person_pathway(%L, %L)', test.id('pN'), test.id('psDepth')),
                   'R35: the Deputy does not record the pathway');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format('select * from public.get_person_pathway(%L)', test.id('pN')), 'R35: the Operations Lead does not read it (as for faith)');
select test.throws(format('select public.set_person_pathway(%L, %L)', test.id('pN'), test.id('psDepth')), 'R35: ... nor record it');
select test.ok((public.export_person(test.id('pN')) -> 'pathway') = 'null'::jsonb
               and jsonb_array_length(public.export_person(test.id('pN')) -> 'leadership_stages') = 2,
               'R35: the Operations Lead''s export has the stage history but not the pathway');
reset role;
select test.login('pastoral'); set role authenticated;
select test.throws(format('select * from public.get_person_pathway(%L)', test.id('pN')), 'R35: nor the Pastoral Lead');
reset role;
select test.login('ph'); set role authenticated;
select test.throws(format('select * from public.get_person_pathway(%L)', test.id('pN')), 'R35: nor the Purpose Head');
reset role;
select test.login('teci'); set role authenticated;
select test.ok((select count(*) from public.get_person_pathway(test.id('pN'))) = 2, 'R35: the TECi Coordinator reads it (a faith reader)');
select test.throws(format('select public.set_person_pathway(%L, %L)', test.id('pN'), test.id('psDepth')), 'R35: ... but does not record it');
reset role;
select test.login('rp'); set role authenticated;
select test.ok(jsonb_array_length(public.export_person(test.id('pN')) -> 'pathway') = 2, 'R35: the Resident Pastor''s export includes the pathway');
reset role;
select test.login('ops'); set role authenticated;
select test.lives(format($q$update public.pathway_stages set is_active = false where id = %L$q$, test.id('psDepth')),
                  'R35: the Operations Lead switches a pathway stage off');
reset role;
select test.login('ul_a'); set role authenticated;
update public.pathway_stages set name = 'Renamed' where id = test.id('psEnc');
select test.ok((select name from public.pathway_stages where id = test.id('psEnc')) = 'Encounter', 'R35: a Team Lead does not change the pathway list');
select test.throws(format('select public.set_person_pathway(%L, %L)', test.id('pN'), test.id('psDepth')),
                   'R35: a switched-off stage is not recorded');
select test.throws(format('select public.remove_person_pathway(%L)', gen_random_uuid()), 'R35: an unknown entry is refused like any other');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format($q$select public.remove_person_pathway((select id from public.get_person_pathway(%L) where stage_no = 2))$q$, test.id('pN')),
                  'R35: the Coordinator takes back an entry made in error');
select test.ok((select count(*) from public.get_person_pathway(test.id('pN'))) = 1, 'R35: ... and it is gone');
select test.lives(format('select public.set_person_pathway(%L, %L, current_date)', test.id('pN'), test.id('psFound')),
                  'R35: ... and records it again');
reset role;

-- The quarterly Maturity report: counts only, for the monthly-report roles.
select test.login('coord'); set role authenticated;
select test.ok((public.maturity_report() -> 'leadership' ->> 'moves_up')::int >= 1
               and (public.maturity_report() -> 'pathway' ->> 'moved_on')::int >= 1
               and (public.maturity_report() -> 'pathway' ->> 'first_recorded')::int >= 0
               and jsonb_array_length(public.maturity_report() -> 'pathway' -> 'stages') = 5,
               'R35: the report counts leadership moves and pathway moves');
select test.ok(position(test.id('pN')::text in public.maturity_report()::text) = 0
               and position('Nia' in public.maturity_report()::text) = 0,
               'R35: ... and names no one');
reset role;
select test.login('pastoral'); set role authenticated;
select test.lives('select public.maturity_report()', 'R35: the Pastoral Lead reads the report');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws('select public.maturity_report()', 'R35: a Team Lead does not');
reset role;
select test.login('editor'); set role authenticated;
select test.throws('select public.maturity_report()', 'R35: nor an editor');
reset role;

-- Anonymising removes the pathway and stage history.
select test.login('');
do $$
declare v uuid;
begin
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Quin', 'Anon', 'quin.anon@example.org', current_date - 60) returning id into v;
  insert into test.ids values ('pQ', v);
  insert into public.unit_memberships (church_id, person_id, unit_id, leadership_stage_id) values (test.id('churchA'), v, test.id('A1'), test.id('lsSpot'));
  insert into public.person_pathway (church_id, person_id, stage_id, reached_on) values (test.id('churchA'), v, test.id('psEnc'), current_date);
end $$;
select app.anonymise(test.id('pQ'));
select test.ok((select count(*) from public.person_pathway where person_id = test.id('pQ')) = 0
               and (select count(*) from public.leadership_stage_changes where person_id = test.id('pQ')) = 0,
               'R35: anonymising removes their pathway and stage history');

-- ---------- Security review 27 ----------
-- P01: the audit log's pathway entries (stage and date, who looked) are for the Resident
-- Pastor alone, as faith entries are; the Operations Lead reads the rest of the log.
select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.audit_log where table_name = 'person_pathway'
                  or action in ('view_pathway', 'set_pathway', 'remove_pathway')) = 0,
               'P01: the Operations Lead does not read pathway entries in the audit log');
select test.ok((select count(*) from public.audit_log where action = 'export_person') > 0,
               'P01: ... but still reads the rest of it');
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select count(*) from public.audit_log where action = 'set_pathway') > 0,
               'P01: the Resident Pastor reads them');
reset role;

-- P02: the Coordinator's removal of a pairing (allowed at any time) is logged.
select test.login('');
select test.ok((select count(*) from public.audit_log where action = 'remove_pairing' and record_id = test.id('pN')
                  and actor_id = test.id('coord') and detail ? 'started_on') >= 2,
               'P02: removing a pairing is logged, with who removed it and the pairing');
select test.ok(not exists (select 1 from public.audit_log where action = 'remove_pairing'
                          and (record_id = test.id('pY') or detail ->> 'mentor' = test.id('pY')::text)),
               'P02: ... but not the pairings anonymising on request removes (T03)');

-- P03: a leadership stage in use can still be taken off the reference list.
select test.login('');
insert into public.leadership_stages (church_id, sort_order, name) select test.id('churchA'), max(sort_order) + 1, 'Review 27 stage' from public.leadership_stages where church_id = test.id('churchA');
insert into test.ids select 'ls27', id from public.leadership_stages where church_id = test.id('churchA') and name = 'Review 27 stage';
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.unit_memberships set leadership_stage_id = %L where person_id = %L and unit_id = %L$q$,
                         test.id('ls27'), test.id('pN'), test.id('A1')),
                  'P03: the Team Lead moves a member to a new stage');
reset role;
select test.login('');
create temp table t_p03 as select count(*) as n from public.leadership_stage_changes where person_id = test.id('pN');
select test.login('ops'); set role authenticated;
select test.lives(format('delete from public.leadership_stages where id = %L', test.id('ls27')),
                  'P03: the Operations Lead deletes a stage that is in use');
reset role;
select test.login('');
select test.ok((select leadership_stage_id from public.unit_memberships where person_id = test.id('pN') and unit_id = test.id('A1')) is null
               and (select count(*) from public.leadership_stage_changes where person_id = test.id('pN')) = (select n from t_p03)
               and exists (select 1 from public.leadership_stage_changes where person_id = test.id('pN')
                           and from_stage_id = test.id('lsDev') and to_stage_id is null),
               'P03: ... the membership loses it, and the history keeps its entries (that stage now blank) without a new one');
drop table t_p03;

-- P04: a pairing dated to start later does not stop its member being marked as left.
select test.login('');
do $$
declare v uuid;
begin
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Fen', 'Future', 'fen.future@example.org', current_date - 90) returning id into v;
  insert into test.ids values ('pF', v);
  insert into public.unit_memberships (church_id, person_id, unit_id) values (test.id('churchA'), v, test.id('A1'));
  insert into public.member_mentors (church_id, person_id, mentor_person_id, kind, started_on)
  values (test.id('churchA'), v, test.id('pM'), 'buddy', current_date + 5);
end $$;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.member_mentors set ended_on = current_date + 5 where person_id = %L$q$, test.id('pF')),
                   'P04: a Team Lead still cannot end a pairing in the future while both are members');
select test.lives(format($q$update public.people set status = 'left', date_left = current_date where id = %L$q$, test.id('pF')),
                  'P04: the Team Lead marks the member with a future pairing as left');
reset role;
select test.login('');
select test.ok((select ended_on from public.member_mentors where person_id = test.id('pF')) = current_date + 5,
               'P04: ... and that pairing ends the day it would have started');

-- ---------- 36. Event attendance, maturity habits, team engagement, committees ----------
select test.login('');
insert into test.ids select 'tBible', id from public.project_types where church_id = test.id('churchA') and name = 'Bible study';
select test.ok((select maturity_habit from public.project_types where id = test.id('tBible'))
               and (select maturity_habit from public.project_types where church_id = test.id('churchA') and name = 'Prayer'),
               'R36: Bible study and Prayer count as maturity habits');
do $$
declare v uuid;
begin
  -- A Bible study that ran two days ago (or as far back as this quarter goes), owned by ul_a.
  insert into public.projects (church_id, level, unit_id, name, type_id, starts_at, ends_at, status, is_event, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Tuesday Bible study', test.id('tBible'),
          test.days_ago(2) + (now() - current_date), test.days_ago(2) + (now() - current_date) + interval '2 hours', 'approved', true, test.id('ul_a')) returning id into v;
  insert into test.ids values ('evBible', v);
  -- A draft event, and a live event (for committees) owned by ul_a.
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, is_event, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Draft picnic', now() - interval '1 day', now() - interval '1 day' + interval '2 hours', 'draft', true, test.id('ul_a')) returning id into v;
  insert into test.ids values ('evDraft', v);
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, is_event, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Spring outreach', now() + interval '60 days', now() + interval '60 days 3 hours', 'submitted', true, test.id('ul_a')) returning id into v;
  insert into test.ids values ('evLive1', v);
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, is_event, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Summer fete', now() + interval '90 days', now() + interval '90 days 3 hours', 'submitted', true, test.id('ul_a')) returning id into v;
  insert into test.ids values ('evLive2', v);
end $$;

select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, test.days_ago(2))$q$,
                         test.id('evBible'), test.id('pN')),
                  'R36: the Team Lead (and owner) records a member at the Bible study');
select test.ok((select recorded_by from public.event_attendance where project_id = test.id('evBible') and person_id = test.id('pN')) = test.id('ul_a'),
               'R36: ... and the database stamps who recorded it');
select test.throws(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, current_date + 1)$q$,
                          test.id('evBible'), test.id('pM')),
                   'R36: not on a day that has not come');
select test.throws(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, current_date - 20)$q$,
                          test.id('evBible'), test.id('pM')),
                   'R36: not on a day outside the event');
select test.throws(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, (now() - interval '1 day')::date)$q$,
                          test.id('evDraft'), test.id('pM')),
                   'R36: not at an event that is not approved');
select test.throws(format($q$update public.event_attendance set attended_on = attended_on where project_id = %L$q$, test.id('evBible')),
                   'R36: an entry is not rewritten (remove and record again)');
select test.ok((select attended from public.event_attendance_candidates(test.id('evBible'), test.days_ago(2)) where person_id = test.id('pN')),
               'R36: the check-in list shows the member as marked');
select test.ok((public.person_engagement(test.id('pN')) ->> 'maturity_attended')::int = 1,
               'R36: the member''s facts count one maturity event this quarter');
select test.ok((public.team_engagement(test.id('A1')) ->> 'attended_maturity')::int >= 1, 'R36: ... and the team''s engagement counts them');
reset role;
select test.login('editor'); set role authenticated;
select test.throws(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, test.days_ago(2))$q$,
                          test.id('evBible'), test.id('pM')),
                   'R36: an editor records no attendance');
select test.ok((select count(*) from public.event_attendance where person_id = test.id('pN')) = 0, 'R36: ... nor reads it');
select test.throws(format('select public.person_engagement(%L)', test.id('pN')), 'R36: ... nor a member''s facts');
select test.throws(format('select public.team_engagement(%L)', test.id('A1')), 'R36: ... nor a team''s engagement');
select test.ok((select count(*) from public.event_attendance_candidates(test.id('evBible'), test.days_ago(2))) = 0,
               'R36: ... and gets an empty check-in list');
reset role;
select test.login('ul_b'); set role authenticated;   -- Deputy of A1
select test.throws(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, test.days_ago(2))$q$,
                          test.id('evBible'), test.id('pM')),
                   'R36: the Deputy does not record attendance');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, test.days_ago(2))$q$,
                         test.id('evBible'), test.id('pM')),
                  'R36: the Coordinator records a member');
select test.ok((public.maturity_report() -> 'habits' ->> 'members_attending')::int >= 2
               and jsonb_array_length(public.maturity_report() -> 'teams') >= 1,
               'R36: the Maturity report counts maturity habits and team engagement');
select test.ok(position(test.id('pN')::text in public.maturity_report()::text) = 0, 'R36: ... and names no one');
reset role;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$delete from public.event_attendance where project_id = %L and person_id = %L$q$, test.id('evBible'), test.id('pM')),
                  'R36: the owner removes an entry made in error');
reset role;

-- Committees and leaders' load.
select test.login('');
update public.app_users set person_id = test.id('pN') where id = test.id('ul_a');
update public.church_settings set committees_max = 1 where church_id = test.id('churchA');
select test.login('ph'); set role authenticated;
select test.throws(format($q$insert into public.project_committee_members (project_id, person_id) values (%L, %L)$q$, test.id('evLive1'), test.id('pN')),
                   'R36: only the event''s manager names its committee');
reset role;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.project_committee_members (project_id, person_id, role) values (%L, %L, 'Chair')$q$, test.id('evLive1'), test.id('pN')),
                  'R36: the owner names a committee member');
select test.lives(format($q$insert into public.project_committee_members (project_id, person_id) values (%L, %L)$q$, test.id('evLive2'), test.id('pN')),
                  'R36: ... on a second live event');
reset role;
select test.login('coord'); set role authenticated;
select test.ok(not exists (select 1 from public.leaders_carrying_too_much() where user_id = test.id('ul_a') and (committee_seats > 0 or committees_over)),
               'SECURITY REVIEW 28 (Ann A03): seats on events only put forward (submitted) do not count in leaders'' load');
reset role;
select test.login('');
update public.projects set status = 'approved' where id in (test.id('evLive1'), test.id('evLive2'));
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.project_committee_members set person_id = %L where project_id = %L$q$, test.id('pM'), test.id('evLive1')),
                   'R36: only the role on the committee changes');
reset role;
select test.login('coord'); set role authenticated;
select test.ok(exists (select 1 from public.leaders_carrying_too_much() where user_id = test.id('ul_a') and committee_seats = 2 and committees_over),
               'R36: two committee seats over a limit of one shows the leader for care');
reset role;
select test.login('');
update public.church_settings set committees_max = 2 where church_id = test.id('churchA');
update public.app_users set person_id = (select id from public.people where first_name = 'Leader' and surname = 'Ul_A') where id = test.id('ul_a');  -- migration 53: leaders stay linked

-- Anonymising removes attendance and committee seats.
do $$
declare v uuid;
begin
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (test.id('churchA'), 'Rae', 'Gone', 'rae.gone@example.org', current_date - 60) returning id into v;
  insert into test.ids values ('pR36', v);
  insert into public.event_attendance (church_id, project_id, person_id, attended_on) values (test.id('churchA'), test.id('evBible'), v, test.days_ago(2));
  insert into public.project_committee_members (church_id, project_id, person_id) values (test.id('churchA'), test.id('evLive1'), v);
end $$;
select app.anonymise(test.id('pR36'));
select test.ok((select count(*) from public.event_attendance where person_id = test.id('pR36')) = 0
               and (select count(*) from public.project_committee_members where person_id = test.id('pR36')) = 0,
               'R36: anonymising removes attendance and committee seats');

-- ---------- Security review 28 (Ann): attendance at maturity events, check-in list, committees ----------
select test.login('');
do $$
declare v uuid;
begin
  -- A picnic yesterday (not a maturity event), and an outreach evening whose primary aim is
  -- Discipleship & Maturity, both approved and owned by ul_a.
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, is_event, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Team picnic', now() - interval '1 day', now() - interval '1 day' + interval '2 hours', 'approved', true, test.id('ul_a')) returning id into v;
  insert into test.ids values ('evPicnic', v);
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, is_event, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Discipleship evening', now() - interval '1 day', now() - interval '1 day' + interval '2 hours', 'approved', true, test.id('ul_a')) returning id into v;
  insert into test.ids values ('evDisc', v);
  insert into public.project_focus (church_id, project_id, area, is_primary, intended_outcome)
  values (test.id('churchA'), v, 'discipleship', true, 'Members grow in the Word');
end $$;
select test.ok(app.is_maturity_event(test.id('evDisc')) and app.is_maturity_event(test.id('evBible')) and not app.is_maturity_event(test.id('evPicnic')),
               'SECURITY REVIEW 28 (Ann A01): a maturity event is one of a marked type or with Discipleship as its primary aim');

-- A01, widened by Paul's decision of 27 Nov 2026: the Operations Lead records and reads
-- attendance at every event, maturity events included.
select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.event_attendance where project_id = test.id('evBible')) >= 1,
               'D27: the Operations Lead reads who came to a Bible study');
select test.lives(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, (now() - interval '1 day')::date)$q$,
                         test.id('evDisc'), test.id('pM')),
                  'D27: ... and records a member at a maturity event they do not own');
select test.ok((public.person_engagement(test.id('pN')) ->> 'maturity_attended')::int >= 1,
               'D27: ... a member''s facts include maturity events for them');
select test.ok((public.team_engagement(test.id('A1')) -> 'attended_maturity') <> 'null'::jsonb,
               'D27: ... and so does a team''s engagement');
select test.ok(exists (select 1 from jsonb_array_elements(public.maturity_report() -> 'teams') t where t -> 'attended_maturity' <> 'null'::jsonb),
               'D27: ... and the Maturity report gives them maturity counts per team');
select test.lives(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, (now() - interval '1 day')::date)$q$,
                         test.id('evPicnic'), test.id('pM')),
                  'SECURITY REVIEW 28 (Ann A01): the Operations Lead records anyone at an event that is not a maturity event');
select test.ok((select count(*) from public.event_attendance where project_id = test.id('evPicnic')) = 1,
               'SECURITY REVIEW 28 (Ann A01): ... and reads it');
select test.ok(public.export_person(test.id('pN'))::text like '%Tuesday Bible study%',
               'D27: the Operations Lead''s export includes maturity events');
reset role;
select test.login('pastoral'); set role authenticated;
select test.ok((select count(*) from public.event_attendance where project_id = test.id('evBible')) = 0
               and (select count(*) from public.event_attendance where project_id = test.id('evPicnic')) = 1,
               'SECURITY REVIEW 28 (Ann A01): the Pastoral Lead reads attendance at the picnic but not at the Bible study');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select count(*) from public.event_attendance where project_id = test.id('evBible')) = 0
               and (public.person_engagement(test.id('pN')) -> 'maturity_attended') = 'null'::jsonb,
               'SECURITY REVIEW 28 (Ann A01): nor does the Purpose Head, in the table or in a member''s facts');
reset role;
select test.login('ul_b'); set role authenticated;   -- Team Lead of A2 (pX), Deputy of A1
select test.lives(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, (now() - interval '1 day')::date)$q$,
                         test.id('evDisc'), test.id('pX')),
                  'SECURITY REVIEW 28 (Ann A01): a Team Lead records their own member at another team''s maturity event');
select test.ok((select count(*) from public.event_attendance where project_id = test.id('evBible') and person_id = test.id('pN')) = 1
               and (public.team_engagement(test.id('A1')) ->> 'attended_maturity')::int >= 1,
               'SECURITY REVIEW 28 (Ann A01): the Deputy, who may see the team''s faith, reads and counts maturity attendance');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) from public.event_attendance where project_id = test.id('evDisc') and person_id = test.id('pX')) = 1,
               'SECURITY REVIEW 28 (Ann A01): the event''s owner reads every entry at their own event');
reset role;
select test.login('coord'); set role authenticated;
select test.ok(exists (select 1 from jsonb_array_elements(public.maturity_report() -> 'teams') t where (t ->> 'attended_maturity')::int >= 1),
               'SECURITY REVIEW 28 (Ann A01): the Coordinator gets maturity counts per team');
reset role;
select test.login('rp'); set role authenticated;
select test.ok(public.export_person(test.id('pN'))::text like '%Tuesday Bible study%',
               'SECURITY REVIEW 28 (Ann A01): the Resident Pastor''s export includes maturity events');
reset role;

-- A02: the check-in list (with RSVPs) only for a day of an approved event that has come.
select test.login('ul_a'); set role authenticated;
select test.throws(format('select * from public.event_attendance_candidates(%L, %L)', test.id('evDraft'), (now() - interval '1 day')::date),
                   'SECURITY REVIEW 28 (Ann A02): no check-in list (or RSVPs) for an event not approved');
select test.throws(format('select * from public.event_attendance_candidates(%L, %L)', test.id('evLive1'), current_date),
                   'SECURITY REVIEW 28 (Ann A02): ... nor for a day outside the event or still to come');
select test.ok((select count(*) from public.event_attendance_candidates(test.id('evPicnic'), (now() - interval '1 day')::date)) >= 1,
               'SECURITY REVIEW 28 (Ann A02): ... and still for a day of the event that has come');
reset role;
select test.login('');

-- ---------- Decisions of 27 Nov 2026: attendance only while an event is live ----------
select test.login('');
do $$
declare v uuid;
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, is_event, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Autumn walk', now() - interval '3 days', now() - interval '1 day', 'in_progress', true, test.id('ul_a')) returning id into v;
  insert into test.ids values ('evWalk', v);
end $$;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, (now() - interval '3 days')::date), (%L, %L, (now() - interval '1 day')::date)$q$,
                         test.id('evWalk'), test.id('pN'), test.id('evWalk'), test.id('pN')),
                  'D27: attendance is taken while an event is under way');
update public.projects set starts_at = now() - interval '2 days' where id = test.id('evWalk');
select test.ok((select count(*) from public.event_attendance where project_id = test.id('evWalk')) = 1,
               'D27: moving an event removes entries for days no longer in it');
reset role;
select test.login('');
update public.projects set status = 'done' where id = test.id('evWalk');
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, (now() - interval '2 days')::date)$q$,
                          test.id('evWalk'), test.id('pM')),
                   'D27: no attendance once an event is done');
select test.throws(format('select * from public.event_attendance_candidates(%L, (now() - interval ''2 days'')::date)', test.id('evWalk')),
                   'D27: ... nor a check-in list');
-- SECURITY REVIEW 29 (R04): once done, a tick can't be taken off (it couldn't be put back).
select test.throws(format('delete from public.event_attendance where project_id = %L', test.id('evWalk')),
                   'R29: attendance at a finished event is not removed by hand');
reset role;
-- SECURITY REVIEW 29 (R01): changing a finished event's dates keeps its record.
select test.login('');
update public.projects set starts_at = now() - interval '6 days', ends_at = now() - interval '5 days' where id = test.id('evWalk');
select test.ok((select count(*) from public.event_attendance where project_id = test.id('evWalk')) = 1,
               'R29: moving a finished event keeps its attendance');
update public.projects set status = 'cancelled' where id = test.id('evWalk');
select test.ok((select count(*) from public.event_attendance where project_id = test.id('evWalk')) = 1,
               'R29: ... and so does cancelling it afterwards');
-- Cancelling a live event, as its owner through the guards, removes its attendance and logs it (R02).
do $$
declare v uuid;
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, is_event, owner_user_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Winter walk', now() - interval '1 day', now() + interval '1 day', 'in_progress', true, test.id('ul_a')) returning id into v;
  insert into test.ids values ('evWalk2', v);
end $$;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.event_attendance (project_id, person_id, attended_on) values (%L, %L, (now() - interval '1 day')::date)$q$,
                         test.id('evWalk2'), test.id('pN')),
                  'R29: attendance taken at a live event');
select test.lives(format($q$update public.projects set status = 'cancelled' where id = %L$q$, test.id('evWalk2')),
                  'R29: the owner cancels the live event');
reset role;
select test.login('');
select test.ok((select count(*) from public.event_attendance where project_id = test.id('evWalk2')) = 0,
               'D27: cancelling a live event removes its attendance');
select test.ok(exists (select 1 from public.audit_log where action = 'attendance_removed_by_event_change'
                         and record_id = test.id('evWalk2') and (detail ->> 'removed')::int = 1
                         and detail ->> 'reason' = 'cancelled' and actor_id = test.id('ul_a')),
               'R29: the removal is logged with who, how many and why');
-- SECURITY REVIEW 29 (R03): a member's engagement read with maturity counts is logged.
select test.login('ops'); set role authenticated;
select public.person_engagement(test.id('pN'));
reset role;
select test.login('');
select test.ok(exists (select 1 from public.audit_log where action = 'view_engagement' and record_id = test.id('pN')
                         and actor_id = test.id('ops')),
               'R29: reading a member''s maturity attendance is logged');

-- ---------- 37: goal-based projects, special Sundays, programmes, programme reports ----------
-- Goal-based project at team level, by the Team Lead.
select test.login('ul_a'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, is_goal)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Studio rebuild', now() + interval '1 month', now() + interval '8 months', true)
  returning id into v;
  perform set_config('test.goal', v::text, false);
end $$;
reset role; select test.login('');
insert into test.ids values ('goal', current_setting('test.goal')::uuid);
select test.ok((select not is_event and is_goal and status = 'draft' from public.projects where id = test.id('goal')),
               'M37: a goal-based project is not an event and starts as a draft');
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.projects set status = 'submitted' where id = %L$q$, test.id('goal')),
                   'M37: a goal-based project goes for approval only with a milestone');
select test.lives(format($q$insert into public.project_milestones (project_id, title, output, due_on) values (%L, 'Design agreed', 'Signed-off design', current_date + 60)$q$, test.id('goal')),
                  'M37: the owner names a milestone and its output');
select test.throws(format($q$insert into public.project_milestones (project_id, title, due_on, done_on) values (%L, 'Too soon', current_date, current_date + 1)$q$, test.id('goal')),
                   'M37: a milestone is met on a day that has come');
select test.lives(format($q$update public.projects set status = 'submitted' where id = %L$q$, test.id('goal')),
                  'M37: ... then it is submitted');
select test.throws(format($q$update public.projects set is_goal = false where id = %L$q$, test.id('goal')),
                   'M37: the kind is fixed once submitted');
reset role;
select test.login('ul_b'); set role authenticated;
select test.ok((select count(*) from public.project_milestones where project_id = test.id('goal')) = 1,
               'M37: milestones are read across the church');
select test.throws(format($q$insert into public.project_milestones (project_id, title, due_on) values (%L, 'Not mine', current_date)$q$, test.id('goal')),
                   'M37: only the project''s managers change its milestones');
reset role;
select test.login('ph'); set role authenticated;
select test.throws(format($q$update public.projects set status = 'approved' where id = %L$q$, test.id('goal')),
                   'M37: the Purpose Head does not approve a goal-based project');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format($q$update public.projects set status = 'approved' where id = %L$q$, test.id('goal')),
                   'M37: ... nor the Operations Lead');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format($q$update public.projects set status = 'approved' where id = %L$q$, test.id('goal')),
                  'M37: the Resident Pastor approves it');
reset role;
-- Committee on a goal-based project.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.project_committee_members (project_id, person_id, role) values (%L, %L, 'Chair')$q$, test.id('goal'), test.id('pN')),
                  'M37: a goal-based project has a planning committee');
select test.lives(format($q$update public.projects set status = 'in_progress' where id = %L$q$, test.id('goal')), 'M37: under way');
-- SECURITY REVIEW 30 (G01): the approved plan's milestones are fixed; only met or not met.
select test.throws(format($q$delete from public.project_milestones where project_id = %L$q$, test.id('goal')),
                   'R30: an approved plan''s milestones are not removed');
select test.throws(format($q$insert into public.project_milestones (project_id, title, due_on) values (%L, 'Extra', current_date + 9)$q$, test.id('goal')),
                   'R30: ... nor added to');
select test.throws(format($q$update public.project_milestones set title = 'Easier' where project_id = %L$q$, test.id('goal')),
                   'R30: ... nor reworded');
select test.throws(format($q$update public.projects set status = 'done' where id = %L$q$, test.id('goal')),
                   'M37: it closes only when every milestone is met');
select test.lives(format($q$update public.project_milestones set done_on = current_date where project_id = %L$q$, test.id('goal')),
                  'M37: the milestone is met');
select test.lives(format($q$update public.projects set status = 'done' where id = %L$q$, test.id('goal')),
                  'M37: ... and the project closes');
select test.throws(format($q$insert into public.project_milestones (project_id, title, due_on) values (%L, 'Late', current_date)$q$, test.id('goal')),
                   'M37: a closed project''s milestones are kept as they are');
-- A church project that is not an event must be goal-based; the purpose level is for goal-based.
reset role;
select test.login('ph'); set role authenticated;
select test.throws($q$insert into public.projects (church_id, level, name, starts_at, ends_at, is_event) values (app.current_church_id(), 'church', 'Not an event', now(), now() + interval '1 day', false)$q$,
                   'M37: a church project is an event or goal-based');
select test.lives(format($q$insert into public.projects (church_id, level, name, starts_at, ends_at, is_goal, purpose_id) values (app.current_church_id(), 'church', 'Purpose plan', now(), now() + interval '6 months', true, %L)$q$, test.id('P1')),
                  'M37: a Purpose Head starts a goal-based project at their purpose''s level');
select test.throws(format($q$insert into public.projects (church_id, level, name, starts_at, ends_at, is_goal, purpose_id) values (app.current_church_id(), 'church', 'Other purpose', now(), now() + interval '6 months', true, %L)$q$, test.id('P2')),
                   'M37: ... but not at another purpose''s');
select test.throws(format($q$insert into public.projects (church_id, level, name, starts_at, ends_at, purpose_id) values (app.current_church_id(), 'church', 'Event with purpose', now(), now() + interval '1 day', %L)$q$, test.id('P1')),
                   'M37: the purpose level is for goal-based projects');
reset role;
-- Special Sundays: the Resident Pastor's or Operations Lead's call; only they have committees.
select test.login('ops'); set role authenticated;
select test.throws(format($q$insert into public.project_committee_members (project_id, person_id) values (%L, %L)$q$, test.id('rota'), test.id('pN')),
                   'M37: an ordinary Sunday has no planning committee');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) from public.projects where id = test.id('rota') and is_special_sunday) = 0, 'M37: not special yet');
update public.projects set is_special_sunday = true where id = test.id('rota');
select test.ok((select not is_special_sunday from public.projects where id = test.id('rota')),
               'M37: a Team Lead cannot make a Sunday special');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format($q$update public.projects set is_special_sunday = true where id = %L$q$, test.id('rota')),
                  'M37: the Resident Pastor makes a Sunday special');
select test.throws(format($q$update public.projects set name = 'Renamed' where id = %L$q$, test.id('rota')),
                   'M37: ... and changes nothing else on it');
reset role;
select test.login('ops'); set role authenticated;
select test.lives(format($q$insert into public.project_committee_members (project_id, person_id) values (%L, %L)$q$, test.id('rota'), test.id('pN')),
                  'M37: a special Sunday has a planning committee');
select test.throws(format($q$update public.projects set is_special_sunday = false where id = %L$q$, test.id('rota')),
                   'M37: its committee goes before it stops being special');
reset role;
select test.login('coord'); set role authenticated;
update public.projects set is_special_sunday = false where id = test.id('rota');
select test.ok((select is_special_sunday from public.projects where id = test.id('rota')),
               'M37: the Coordinator does not decide special Sundays');
reset role;
-- Programmes.
select test.login('ul_b'); set role authenticated;
select test.throws(format($q$insert into public.unit_programmes (unit_id, name, report_area) values (%L, 'Not my team', 'maturity')$q$, test.id('A1')),
                   'M37: a Team Lead keeps only their own team''s programmes');
reset role;
select test.login('ul_a'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.unit_programmes (unit_id, name, report_area) values (test.id('A1'), 'Discipleship classes', 'maturity') returning id into v;
  perform set_config('test.prog', v::text, false);
  insert into public.unit_programmes (unit_id, name) values (test.id('A1'), 'Rehearsals');
end $$;
reset role; select test.login('');
insert into test.ids values ('prog', current_setting('test.prog')::uuid);
-- A linked event this month with counts (system: approved and rated).
do $$
declare v uuid;
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, owner_user_id, programme_id)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Class night', date_trunc('month', now()), date_trunc('month', now()) + interval '2 hours',
          'in_progress', test.id('ul_a'), test.id('prog')) returning id into v;
  insert into test.ids values ('classEv', v);
  insert into public.project_outcomes (church_id, project_id, decisions_for_christ, first_time_guests) values (test.id('churchA'), v, 2, 5);
  insert into public.assignments (church_id, project_id, person_id, unit_id, serve_date, status)
  values (test.id('churchA'), v, test.id('pN'), test.id('A1'), (date_trunc('month', now()))::date, 'served');
end $$;
select test.login('ul_b'); set role authenticated;
select test.throws(format($q$insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, programme_id) values (app.current_church_id(), 'unit', %L, 'Wrong team', now(), now(), %L)$q$, test.id('A2'), test.id('prog')),
                   'M37: a team project links only to its own team''s programme');
reset role;
-- Programme reports.
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.programme_reports (unit_id, area, report_month, figures) values (%L, 'evangelism', date_trunc('month', current_date)::date, '{}')$q$, test.id('A1')),
                   'M37: a team reports only on an area it has a reporting programme for');
select test.throws(format($q$insert into public.programme_reports (unit_id, area, report_month, figures) values (%L, 'maturity', (date_trunc('month', current_date) + interval '1 month')::date, '{}')$q$, test.id('A1')),
                   'M37: ... for a month that has come');
select test.throws(format($q$insert into public.programme_reports (unit_id, area, report_month, figures) values (%L, 'maturity', date_trunc('month', current_date)::date, '{"people_reached": 3}')$q$, test.id('A1')),
                   'M37: only the area''s own figures');
select test.throws(format($q$insert into public.programme_reports (unit_id, area, report_month, figures) values (%L, 'maturity', date_trunc('month', current_date)::date, '{"classes_held": -1}')$q$, test.id('A1')),
                   'M37: whole numbers from 0');
select test.throws(format($q$insert into public.programme_reports (unit_id, area, report_month, figures) values (%L, 'maturity', date_trunc('month', current_date)::date, '{"classes_held": 1.5}')$q$, test.id('A1')),
                   'M37: ... whole numbers only');
select test.lives(format($q$insert into public.programme_reports (unit_id, area, report_month, figures, status) values (%L, 'maturity', date_trunc('month', current_date)::date, '{"classes_held": 4, "people_completing": 9}', 'submitted')$q$, test.id('A1')),
                  'M37: the Team Lead submits the month''s report');
select test.ok((select submitted_by = test.id('ul_a') and submitted_at is not null from public.programme_reports where unit_id = test.id('A1')),
               'M37: who submitted and when are recorded');
select test.ok((select (computed_figures ->> 'decisions_for_christ')::int = 2 and ever_submitted from public.programme_reports where unit_id = test.id('A1')),
               'R30: the app''s counts are kept as submitted');
select test.throws(format($q$update public.programme_reports set figures = '{"classes_held": 5}' where unit_id = %L$q$, test.id('A1')),
                   'M37: a submitted report is not changed by the team');
select test.ok((public.programme_report_figures(test.id('A1'), 'maturity', current_date) ->> 'decisions_for_christ')::int = 2
               and (public.programme_report_figures(test.id('A1'), 'maturity', current_date) ->> 'gsquad_participation')::int = 1,
               'M37: the app counts decisions and G-Squad participation from linked projects');
reset role;
-- (ul_b is A1's Deputy by now, so reads it as the team's own leader; the TECi Coordinator does not.)
select test.login('ul_b'); set role authenticated;
select test.ok((select count(*) from public.programme_reports where unit_id = test.id('A1')) = 1, 'M37: the team''s Deputy reads the report');
reset role;
select test.login('teci'); set role authenticated;
select test.ok((select count(*) from public.programme_reports) = 0, 'M37: a leader outside the report roles and the team does not read it');
select test.throws(format('select public.programme_report_figures(%L, ''maturity'', current_date)', test.id('A1')),
                   'M37: ... nor its counts');
reset role;
select test.login('ph'); set role authenticated;
select test.ok((select count(*) from public.programme_reports where unit_id = test.id('A1')) = 1, 'M37: the monthly-report roles read it');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format($q$update public.programme_reports set status = 'draft' where unit_id = %L$q$, test.id('A1')),
                  'M37: the Coordinator returns it for changes');
select test.ok((select submitted_at is null from public.programme_reports where unit_id = test.id('A1')), 'M37: ... as a draft again');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$delete from public.programme_reports where unit_id = %L$q$, test.id('A1')),
                   'R30: a report that was submitted is never deleted');
reset role; select test.login('');
select test.ok(exists (select 1 from public.audit_log where action = 'programme_report_returned' and actor_id = test.id('coord')),
               'R30: returning a report is logged');
select test.ok(app.is_maturity_event(test.id('classEv')), 'R30: a project linked to a maturity programme is a maturity event');
-- SECURITY REVIEW 30 (G03): a church project links to a team's programme only through those responsible for the team.
select test.login('ul_b'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.unit_programmes (unit_id, name, report_area) values (test.id('A2'), 'Street outreach', 'evangelism') returning id into v;
  perform set_config('test.prog2', v::text, false);
end $$;
reset role;
select test.login('ph'); set role authenticated;
select test.throws(format($q$insert into public.projects (church_id, level, name, starts_at, ends_at, programme_id) values (app.current_church_id(), 'church', 'Not my team', now() + interval '1 day', now() + interval '2 days', %L)$q$, current_setting('test.prog2')),
                   'R30: a Purpose Head does not link a church event to another purpose''s team programme');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$delete from public.unit_programmes where id = %L$q$, test.id('prog')),
                   'M37: a programme with linked projects is stopped, not deleted');
reset role;
select test.login('');

-- ---------- 38: the goals framework ------------------------------------------------------
-- The fixture's automatic goal links stop here; the rules are checked as they stand.
drop trigger zz_test_auto_goal on public.projects;
alter table public.project_goals enable trigger project_goals_guard;
-- Goals of this year (London); test projects start a couple of hours from now.
create function test.y() returns int language sql as $$ select extract(year from now() at time zone 'Europe/London')::int $$;
grant execute on function test.y() to authenticated;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.goals (goal_year, statement, focus_area) values (%s, 'Church goal by a Team Lead', 'discipleship')$q$, test.y()),
                   'M38: a Team Lead does not set church goals');
reset role;
select test.login('rp'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.goals (goal_year, statement, focus_area, measure, baseline, target)
  values (test.y(), 'Grow Greatness Communities', 'discipleship', 'groups', 6, 10) returning id into v;
  perform set_config('test.cg', v::text, false);
  insert into public.goals (goal_year, statement, focus_area) values (test.y(), 'Still a draft', 'assimilation') returning id into v;
  perform set_config('test.cgdraft', v::text, false);
  insert into public.goals (goal_year, statement, focus_area) values (test.y() + 1, 'Next year', 'soul_winning') returning id into v;
  perform set_config('test.cgnext', v::text, false);
end $$;
select test.throws($q$insert into public.goals (goal_year, statement, focus_area, target) values (2030, 'Target without a measure', 'discipleship', 5)$q$,
                   'M38: a target is for something counted');
select test.lives(format($q$update public.goals set status = 'approved' where id in (%L, %L)$q$, current_setting('test.cg'), current_setting('test.cgnext')),
                  'M38: the Resident Pastor approves church goals agreed with the leadership');
reset role; select test.login('');
insert into test.ids values ('cg', current_setting('test.cg')::uuid), ('cgdraft', current_setting('test.cgdraft')::uuid),
                           ('cgnext', current_setting('test.cgnext')::uuid);
select test.ok((select approved_by = test.id('rp') and approved_at is not null from public.goals where id = test.id('cg')),
               'M38: who approved and when are recorded');
-- Team goals.
select test.login('ul_b'); set role authenticated;
select test.throws(format($q$insert into public.goals (unit_id, goal_year, statement, focus_area) values (%L, %s, 'Not my team', 'discipleship')$q$, test.id('A1'), test.y()),
                   'M38: a Deputy does not draft the team''s goals');
reset role;
select test.login('ul_a'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.goals (unit_id, goal_year, statement, focus_area, measure, target)
  values (test.id('A1'), test.y(), 'Start two new groups', 'discipleship', 'groups', 2) returning id into v;
  perform set_config('test.tg', v::text, false);
end $$;
reset role; select test.login('');
insert into test.ids values ('tg', current_setting('test.tg')::uuid);
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.goals set status = 'submitted' where id = %L$q$, test.id('tg')),
                   'M38: a team goal serves a church goal before it is submitted');
select test.throws(format($q$insert into public.goal_supports (team_goal_id, church_goal_id) values (%L, %L)$q$, test.id('tg'), test.id('cgdraft')),
                   'M38: ... an approved church goal');
select test.throws(format($q$insert into public.goal_supports (team_goal_id, church_goal_id) values (%L, %L)$q$, test.id('tg'), test.id('cgnext')),
                   'M38: ... of the same year');
select test.lives(format($q$insert into public.goal_supports (team_goal_id, church_goal_id) values (%L, %L)$q$, test.id('tg'), test.id('cg')),
                  'M38: the Team Lead links the team goal to a church goal');
select test.lives(format($q$update public.goals set status = 'submitted' where id = %L$q$, test.id('tg')),
                  'M38: ... and submits it');
select test.throws(format($q$update public.goals set status = 'approved' where id = %L$q$, test.id('tg')),
                   'M38: the Team Lead does not approve their own team''s goal');
select test.throws(format($q$delete from public.goal_supports where team_goal_id = %L$q$, test.id('tg')),
                   'M38: its links are fixed once submitted');
reset role;
select test.login('ops'); set role authenticated;
update public.goals set status = 'approved' where id = test.id('tg');
select test.ok((select status = 'submitted' from public.goals where id = test.id('tg')), 'M38: the Operations Lead does not approve team goals');
reset role;
select test.login('ph'); set role authenticated;
select test.lives(format($q$update public.goals set status = 'draft', decision_note = 'Say which groups' where id = %L$q$, test.id('tg')),
                  'M38: the Purpose Head sends it back with a note');
reset role;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.goals set statement = 'Start two new groups in Salford' where id = %L$q$, test.id('tg')),
                  'M38: the Team Lead changes the draft');
select test.lives(format($q$update public.goals set status = 'submitted' where id = %L$q$, test.id('tg')), 'M38: ... and resubmits it');
reset role;
select test.login('ph'); set role authenticated;
select test.lives(format($q$update public.goals set status = 'approved' where id = %L$q$, test.id('tg')),
                  'M38: the team''s Purpose Head approves it');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.goals set target = 5 where id = %L$q$, test.id('tg')),
                   'M38: an approved goal is not changed');
select test.throws(format($q$delete from public.goals where id = %L$q$, test.id('tg')),
                   'M38: ... nor deleted (it is retired instead)');
-- Projects serve goals.
do $$
declare v uuid;
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Groups launch night', now() + interval '2 hours', now() + interval '3 hours') returning id into v;
  perform set_config('test.gp', v::text, false);
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, is_event)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Weekly huddle', now() + interval '2 hours', now() + interval '3 hours', false) returning id into v;
  perform set_config('test.rt', v::text, false);
end $$;
reset role; select test.login('');
insert into test.ids values ('gp', current_setting('test.gp')::uuid), ('rt', current_setting('test.rt')::uuid);
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.projects set status = 'submitted' where id = %L$q$, test.id('gp')),
                   'M38: an event serves a goal before it is submitted');
select test.lives(format($q$update public.projects set status = 'submitted' where id = %L$q$, test.id('rt')),
                  'M38: a routine team activity needs no goal');
select test.throws(format($q$insert into public.project_goals (project_id, goal_id) values (%L, %L)$q$, test.id('gp'), test.id('cgnext')),
                   'M38: a goal of the project''s own year');
select test.throws(format($q$insert into public.project_goals (project_id, goal_id) values (%L, %L)$q$, test.id('gp'), test.id('cgdraft')),
                   'M38: an approved goal');
select test.lives(format($q$insert into public.project_goals (project_id, goal_id) values (%L, %L)$q$, test.id('gp'), test.id('tg')),
                  'M38: a team project serves its own team''s goal');
-- SECURITY REVIEW 31 (H01): the link must still fit when the project is submitted.
select test.lives(format($q$update public.projects set starts_at = now() + interval '400 days', ends_at = now() + interval '400 days 1 hour' where id = %L$q$, test.id('gp')),
                  'R31: the owner moves the draft to next year');
select test.throws(format($q$update public.projects set status = 'submitted' where id = %L$q$, test.id('gp')),
                   'R31: ... and a goal of the old year no longer counts');
select test.lives(format($q$update public.projects set starts_at = now() + interval '2 hours', ends_at = now() + interval '3 hours' where id = %L$q$, test.id('gp')),
                  'R31: moved back');
select test.lives(format($q$update public.projects set status = 'submitted' where id = %L$q$, test.id('gp')),
                  'M38: ... and is submitted');
reset role;
select test.login('ul_b'); set role authenticated;
select test.throws(format($q$insert into public.project_goals (project_id, goal_id) values (%L, %L)$q$, test.id('gp'), test.id('cg')),
                   'M38: only the project''s managers link it to goals');
reset role;
-- (Approved here as a system change: its focus areas and run of show are checked in sections 32-33.)
select test.login('');
update public.projects set status = 'approved', approved_at = now() where id = test.id('gp');
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$delete from public.project_goals where project_id = %L$q$, test.id('gp')),
                   'M38: a project''s goals are fixed once it is approved');
reset role;
-- A church project serves church goals, not a team's.
select test.login('ops'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.projects (church_id, level, name, starts_at, ends_at)
  values (test.id('churchA'), 'church', 'Church groups Sunday lunch', now() + interval '2 hours', now() + interval '3 hours') returning id into v;
  perform set_config('test.cp', v::text, false);
end $$;
select test.throws(format($q$insert into public.project_goals (project_id, goal_id) values (%L, %L)$q$, current_setting('test.cp'), test.id('tg')),
                   'M38: a church project does not serve a team''s goal');
select test.lives(format($q$insert into public.project_goals (project_id, goal_id) values (%L, %L)$q$, current_setting('test.cp'), test.id('cg')),
                  'M38: ... it serves church goals');
reset role;
-- Progress, by whoever keeps the goal.
select test.login('ul_b'); set role authenticated;
select test.throws(format($q$insert into public.goal_progress (goal_id, quarter, value) values (%L, date_trunc('quarter', current_date)::date, 1)$q$, test.id('tg')),
                   'M38: only the goal''s keeper records progress');
reset role;
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.goal_progress (goal_id, quarter, value) values (%L, date_trunc('quarter', current_date)::date, 1)$q$, test.id('tg')),
                  'M38: the Team Lead records this quarter''s progress');
select test.throws(format($q$insert into public.goal_progress (goal_id, quarter, value) values (%L, (date_trunc('quarter', current_date) + interval '3 months')::date, 2)$q$, test.id('tg')),
                   'M38: ... for a quarter that has begun');
select test.ok((select projects = 2 and team_goals = 1 from public.goals_overview(test.y()) where goal_id = test.id('cg')),
               'M38: a church goal counts the projects serving it directly and through team goals');
select test.lives(format($q$update public.goals set status = 'retired' where id = %L$q$, test.id('tg')), 'M38: the Team Lead retires a goal');
-- SECURITY REVIEW 31 (H01): a project whose only goal was retired is not submitted.
do $$
declare v uuid;
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at)
  values (test.id('churchA'), 'unit', test.id('A1'), 'After the goal retired', now() + interval '2 hours', now() + interval '3 hours') returning id into v;
  perform set_config('test.gp2', v::text, false);
end $$;
reset role; select test.login('');
insert into public.project_goals (church_id, project_id, goal_id) values (test.id('churchA'), current_setting('test.gp2')::uuid, test.id('tg'));
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$update public.projects set status = 'submitted' where id = %L$q$, current_setting('test.gp2')),
                   'R31: a retired goal no longer counts');
-- SECURITY REVIEW 31 (H03): a Team Lead cannot write a "sent back" note.
do $$
declare v uuid;
begin
  insert into public.goals (unit_id, goal_year, statement, focus_area, decision_note)
  values (test.id('A1'), test.y(), 'With a forged note', 'pastoral_care', 'Approved in principle') returning id into v;
  perform set_config('test.tg3', v::text, false);
end $$;
select test.ok((select decision_note is null from public.goals where id = current_setting('test.tg3')::uuid),
               'R31: a note on a new goal is dropped');
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format($q$update public.goals set status = 'draft' where id = %L$q$, test.id('cg')),
                   'M38: a goal that projects or team goals serve is not reopened (retire it instead)');
-- SECURITY REVIEW 31 (H04): nor one with recorded progress.
do $$
declare v uuid;
begin
  insert into public.goals (goal_year, statement, focus_area, measure, target) values (test.y(), 'Progress kept', 'soul_winning', 'sessions', 4) returning id into v;
  update public.goals set status = 'approved' where id = v;
  insert into public.goal_progress (goal_id, quarter, value) values (v, date_trunc('quarter', current_date)::date, 2);
  perform set_config('test.cgp', v::text, false);
end $$;
select test.throws(format($q$update public.goals set status = 'draft' where id = %L$q$, current_setting('test.cgp')),
                   'R31: a goal with recorded progress is not reopened');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.goal_progress (goal_id, quarter, value) values (%L, date_trunc('quarter', current_date)::date, 3)
                            on conflict (goal_id, quarter) do update set value = 3$q$, test.id('tg')),
                   'M38: ... and no progress is recorded on it after');
reset role;
select test.login('');

-- Decisions of 29 Nov 2026: the Operations Lead enters church goals too (the Resident Pastor
-- approves them); where a Team Lead is also the purpose's Head, the Operations Lead approves.
select test.login('ops'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.goals (goal_year, statement, focus_area) values (test.y(), 'Entered by the Operations Lead', 'pastoral_care') returning id into v;
  perform set_config('test.cgops', v::text, false);
end $$;
select test.throws(format($q$update public.goals set status = 'approved' where id = %L$q$, current_setting('test.cgops')),
                   'D29: the Operations Lead enters a church goal but does not approve it');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format($q$update public.goals set status = 'approved' where id = %L$q$, current_setting('test.cgops')),
                  'D29: the Resident Pastor approves it');
reset role;
-- ph heads P1 and now also leads a P1 team.
select test.login('');
do $$
declare v uuid;
begin
  insert into public.units (church_id, purpose_id, name) values (test.id('churchA'), test.id('P1'), 'Self-led team') returning id into v;
  insert into test.ids values ('A9', v);
  insert into public.role_assignments (church_id, user_id, role, unit_id) values (test.id('churchA'), test.id('ph'), 'unit_lead', v);
end $$;
select test.login('ph'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.goals (unit_id, goal_year, statement, focus_area) values (test.id('A9'), test.y(), 'Our own goal', 'discipleship') returning id into v;
  insert into public.goal_supports (team_goal_id, church_goal_id) values (v, test.id('cg'));
  update public.goals set status = 'submitted' where id = v;
  perform set_config('test.selfg', v::text, false);
end $$;
select test.throws(format($q$update public.goals set status = 'approved' where id = %L$q$, current_setting('test.selfg')),
                   'D29: a Purpose Head who leads the team does not approve its goal');
reset role;
select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.goals_i_decide(test.y()) x where x = current_setting('test.selfg')::uuid) = 1,
               'D29: it is in the Operations Lead''s queue');
select test.lives(format($q$update public.goals set status = 'approved' where id = %L$q$, current_setting('test.selfg')),
                  'D29: the Operations Lead approves it');
reset role;
select test.login('');
update public.role_assignments set is_active = false where user_id = test.id('ph') and unit_id = test.id('A9');
-- SECURITY REVIEW 32 (J02): as the team's Deputy, ph still does not decide its goals.
insert into public.role_assignments (church_id, user_id, role, unit_id) values (test.id('churchA'), test.id('ph'), 'deputy_unit_lead', test.id('A9'));
select test.login('ph'); set role authenticated;
select test.ok(not app.can_decide_goal(test.id('A9')), 'R32: a Purpose Head who deputises the team does not decide its goals');
reset role;
select test.login('ops'); set role authenticated;
select test.ok(app.can_decide_goal(test.id('A9')), 'R32: ... the Operations Lead does');
reset role;
select test.login('');
update public.role_assignments set is_active = false where user_id = test.id('ph') and unit_id = test.id('A9');

-- ---------- 39: the Resident Pastor is told of leadership appointments -------------------
select test.login('coord'); set role authenticated;
select test.lives(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)', test.id('pastoral'), 'deputy_unit_lead', test.id('A5')),
                  'M39: the Coordinator appoints a Deputy');
select test.ok((select count(*) from public.leadership_notices) = 0, 'M39: the Coordinator does not read the notices');
reset role;
select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.leadership_notices) = 0, 'M39: nor does the Operations Lead');
update public.leadership_notices set seen_at = now();
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select count(*) from public.leadership_notices n
                where n.user_id = test.id('pastoral') and n.unit_id = test.id('A5') and n.role = 'deputy_unit_lead'
                  and n.change = 'appointed' and n.changed_by = test.id('coord') and n.seen_at is null) = 1,
               'M39: the Resident Pastor is told, unseen, who appointed whom');
select test.throws($q$insert into public.leadership_notices (church_id, change, role, user_id) values (app.current_church_id(), 'appointed', 'unit_lead', (select id from public.app_users limit 1))$q$,
                   'M39: nobody writes a notice by hand');
select test.throws(format($q$update public.leadership_notices set role = 'unit_lead' where user_id = %L$q$, test.id('pastoral')),
                   'M39: a notice is only marked seen');
select test.lives(format($q$update public.leadership_notices set seen_at = now() where user_id = %L and unit_id = %L$q$, test.id('pastoral'), test.id('A5')),
                  'M39: the Resident Pastor marks it seen');
select test.ok((select seen_by = test.id('rp') from public.leadership_notices where user_id = test.id('pastoral') and unit_id = test.id('A5')),
               'M39: who saw it is recorded');
reset role;
select test.login('coord'); set role authenticated;
update public.role_assignments set is_active = false where user_id = test.id('pastoral') and unit_id = test.id('A5') and role = 'deputy_unit_lead';
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select count(*) from public.leadership_notices where user_id = test.id('pastoral') and unit_id = test.id('A5') and change = 'ended' and seen_at is null) = 1,
               'M39: ... and when the role ends');
select test.lives(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)', test.id('pastoral'), 'deputy_unit_lead', test.id('A5')),
                  'M39: the Resident Pastor appoints someone');
select test.ok((select count(*) from public.leadership_notices where user_id = test.id('pastoral') and unit_id = test.id('A5') and change = 'appointed'
                  and changed_by = test.id('rp') and seen_by = test.id('rp')) = 1,
               'M39: ... which is marked seen at once');
select test.ok((select count(*) from public.leadership_notices where role not in ('purpose_head', 'unit_lead', 'deputy_unit_lead')) = 0,
               'M39: other roles are not told');
reset role;
-- SECURITY REVIEW 33 (K01): switching a leader's account off, and on again, is told.
-- (pastoral also holds a senior role, so the Coordinator switches the account.)
select test.login('coord'); set role authenticated;
select test.lives(format('update public.app_users set is_active = false where id = %L', test.id('pastoral')), 'R33: the Coordinator switches a Deputy''s account off');
select test.lives(format('update public.app_users set is_active = true where id = %L', test.id('pastoral')), 'R33: ... and on again');
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select count(*) from public.leadership_notices where user_id = test.id('pastoral') and account_change and changed_by = test.id('coord')) = 2,
               'R33: both are told to the Resident Pastor');
reset role;
-- SECURITY REVIEW 33 (K02, K03): deleting a team with a leader works, and its notices stay, named.
select test.login('');
do $$
declare v uuid;
begin
  insert into public.units (church_id, purpose_id, name) values (test.id('churchA'), test.id('P2'), 'Short-lived team') returning id into v;
  insert into test.ids values ('A10', v);
  insert into public.role_assignments (church_id, user_id, role, unit_id) values (test.id('churchA'), test.id('editor'), 'deputy_unit_lead', v);
end $$;
select test.login('ops'); set role authenticated;
select test.lives(format('delete from public.units where id = %L', test.id('A10')), 'R33: a team with a Deputy can still be deleted');
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select count(*) from public.leadership_notices where unit_id = test.id('A10')) >= 1
               and (select bool_and(place_name in ('Short-lived team', 'a removed team')) from public.leadership_notices where unit_id = test.id('A10')),
               'R33: ... and its notices stay, with the team''s name');
reset role;
select test.login('');

-- ---------- 40. invitations not yet accepted (migration 40) -----------------------------
-- Everyone has accepted except editor (church A) and b_ops (church B).
update auth.users set email_confirmed_at = now(), last_sign_in_at = now()
where id not in (test.id('editor'), test.id('b_ops'));
update auth.users set invited_at = now() - interval '2 hours' where id in (test.id('editor'), test.id('b_ops'));
select test.login('ops'); set role authenticated;
select test.ok((select array_agg(user_id) from public.pending_invitations()) = array[test.id('editor')],
               'R40: the Operations Lead sees only their own church''s unaccepted invitation');
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select count(*) from public.pending_invitations()) = 1, 'R40: ... and so does the Resident Pastor');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) from public.pending_invitations()) = 0, 'R40: a Team Lead (not an inviter) gets no rows');
reset role;
select test.login('teci'); set role authenticated;
select test.ok((select count(*) from public.pending_invitations()) = 0, 'R40: nor does the TECi Coordinator');
reset role;
select test.login(''); set role anon;
select test.throws('select * from public.pending_invitations()', 'R40: the public key cannot call it');
reset role;
-- Once the leader signs in, they are no longer listed.
update auth.users set email_confirmed_at = now(), last_sign_in_at = now() where id = test.id('editor');
select test.login('ops'); set role authenticated;
select test.ok((select count(*) from public.pending_invitations()) = 0, 'R40: an accepted invitation drops off the list');
reset role;
select test.login('');

-- SECURITY REVIEW 37 X01/X02: every invitation email is claimed from one hourly budget per
-- church; a resend only for a switched-on, unaccepted leader of the caller's own church, at
-- most once a minute. editor is pending again for these checks.
update auth.users set email_confirmed_at = null, last_sign_in_at = null where id = test.id('editor');
select test.login('ops'); set role authenticated;
select test.ok(public.claim_invitation_email(test.id('editor'), 20) = 'ok', 'X01: a resend to a pending leader of the own church is claimed');
select test.ok(public.claim_invitation_email(test.id('editor'), 20) = 'too_soon', 'X02: a second resend within the minute is refused');
select test.ok(public.claim_invitation_email(test.id('b_ops'), 20) = 'not_pending', 'X01: a pending leader of another church is refused');
select test.ok(public.claim_invitation_email(test.id('rp'), 20) = 'not_pending', 'X01: a leader who has accepted is refused');
select test.ok(public.claim_invitation_email(null, 2) = 'ok', 'X01: a new invitation counts against the same budget');
select test.ok(public.claim_invitation_email(null, 2) = 'church_limit', 'X01: ... and the hourly limit counts resends and new invitations together');
select test.ok((select count(*) from public.audit_log where action = 'invitation_email') = 2
               and (select bool_and(detail - 'kind' = '{}'::jsonb) from public.audit_log where action = 'invitation_email'),
               'X01: each claim is an audit row holding nothing but its kind');
select test.throws($$insert into public.audit_log (action) values ('invitation_email')$$, 'X01: claims cannot be written straight into the audit log');
reset role;
select test.login('b_ops'); set role authenticated;
select test.ok(public.claim_invitation_email(null, 1) = 'ok', 'X01: another church has its own budget');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok(public.claim_invitation_email(null, 20) = 'not_allowed', 'X01: a Team Lead cannot claim invitation emails');
reset role;
select test.login(''); set role anon;
select test.throws($$select public.claim_invitation_email(null, 20)$$, 'X01: the public key cannot call it');
reset role;
select test.login('');
update public.app_users set is_active = false where id = test.id('editor');
select test.login('coord'); set role authenticated;
select test.ok(public.claim_invitation_email(test.id('editor'), 200) = 'not_pending', 'X01: a switched-off leader is not invited again');
reset role;
select test.login('');
update public.app_users set is_active = true where id = test.id('editor');

-- ---------- 41/42. late approvals held; senior roles never combined (2 Dec 2026) ---------
-- The error a statement raises ('' if it runs).
create or replace function test.err(stmt text) returns text language plpgsql as $$
begin
  execute stmt; return '';
exception when others then return sqlerrm;
end $$;
grant execute on function test.err(text) to authenticated;

-- B05: an issue the Resident Pastor approved after its send time waits for "Send now".
select test.login('editor'); set role authenticated;
select public.start_newsletter_issue((date_trunc('month', now()) + interval '11 months')::date);
reset role;
insert into test.ids select 'issL', id from public.newsletter_issues
  where issue_month = (date_trunc('month', now()) + interval '11 months')::date;
select test.login('');
update public.church_settings set newsletter_live = false where church_id = test.id('churchA');
-- Approved the day before its send date: goes out by itself, as before.
update public.newsletter_issues set status = 'approved', send_on = current_date - 1, send_now_at = null,
       pastor_approved_at = now() - interval '3 days', send_started_at = null, send_attempts = 0, send_live = null
 where id = test.id('issL');
set role service_role;
select test.ok((select count(*) from public.newsletter_claim_due() where issue_id = test.id('issL')) = 1,
               'M41: an issue approved before its send date goes out on that date');
reset role;
-- Approved after its send time: held.
update public.newsletter_issues set pastor_approved_at = now(), send_started_at = null, send_attempts = 0, send_live = null
 where id = test.id('issL');
set role service_role;
select test.ok((select count(*) from public.newsletter_claim_due() where issue_id = test.id('issL')) = 0,
               'M41: an issue approved after its send date is held');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format('update public.newsletter_issues set send_now_at = now() where id = %L', test.id('issL')),
                  'M41: ... until the Coordinator presses Send now');
reset role;
select test.login(''); set role service_role;
select test.ok((select count(*) from public.newsletter_claim_due() where issue_id = test.id('issL')) = 1,
               'M41: ... and then it goes');
reset role;

-- M42: nobody holds two of Resident Pastor, G-Squad Coordinator and Operations Lead.
select test.login('coord'); set role authenticated;
select test.ok(test.err(format($q$insert into public.role_assignments (church_id, user_id, role) values (%L, %L, 'operations_lead')$q$,
                               test.id('churchA'), test.id('coord'))) <> '',
               'M42: nobody gives themselves a second senior role');
select test.ok(test.err(format($q$insert into public.role_assignments (church_id, user_id, role) values (%L, %L, 'operations_lead')$q$,
                               test.id('churchA'), test.id('rp'))) like 'Nobody holds two of%',
               'M42: the Coordinator cannot make the Resident Pastor an Operations Lead too');
reset role;
select test.login('rp'); set role authenticated;
select test.ok(test.err(format($q$insert into public.role_assignments (church_id, user_id, role) values (%L, %L, 'resident_pastor')$q$,
                               test.id('churchA'), test.id('coord'))) like 'Nobody holds two of%',
               'M42: the Resident Pastor cannot make the Coordinator a Resident Pastor too');
reset role;
-- A system change (a workflow, a one-off SQL grant) is refused as well.
select test.login('');
select test.ok(test.err(format($q$insert into public.role_assignments (church_id, user_id, role) values (%L, %L, 'gsquad_coordinator')$q$,
                               test.id('churchA'), test.id('ops'))) like 'Nobody holds two of%',
               'M42: ... nor can a system change combine them');
-- An account that held two before migration 42 keeps them (made here by switching the check off).
-- (Migration 56: one Coordinator at a time, so the current one's role is paused around this.)
update public.role_assignments set is_active = false where user_id = test.id('coord') and role = 'gsquad_coordinator';
alter table public.role_assignments disable trigger b_senior_roles_not_combined;
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('ops'), 'gsquad_coordinator');
alter table public.role_assignments enable trigger b_senior_roles_not_combined;
select test.login('ops'); set role authenticated;
select test.ok((select array_agg(user_id) from public.combined_senior_roles()) = array[test.id('ops')],
               'M42: the Leaders page lists who still holds two');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) from public.combined_senior_roles()) = 0, 'M42: ... to inviters only');
reset role;
-- Go-live waits until nobody holds two (sample people are not loaded in this test database).
-- (Asked as the Coordinator holding two, as the Coordinator's role is paused above.)
select test.login('ops'); set role authenticated;
select test.ok(test.err($q$update public.church_settings set newsletter_live = true$q$) like 'Someone still holds two%',
               'M41: sending to members cannot be switched on while someone holds two senior roles');
reset role;
-- Ending one of them is never blocked, and switching it back on is refused.
select test.login('');
select test.lives(format($q$update public.role_assignments set is_active = false where user_id = %L and role = 'gsquad_coordinator'$q$, test.id('ops')),
                  'M42: one of the two can be ended');
select test.ok(test.err(format($q$update public.role_assignments set is_active = true where user_id = %L and role = 'gsquad_coordinator'$q$, test.id('ops')))
               like 'Nobody holds two of%', 'M42: ... and cannot be switched back on');
update public.role_assignments set is_active = true where user_id = test.id('coord') and role = 'gsquad_coordinator';
select test.login('coord'); set role authenticated;
select test.lives($q$update public.church_settings set newsletter_live = true$q$,
                  'M41: once nobody holds two, the Coordinator can switch on sending to members');
update public.church_settings set newsletter_live = false;
reset role;
select test.login('');

-- SECURITY REVIEW 41 C01: moving an active senior role row onto someone who holds another.
select test.login('rp'); set role authenticated;
select test.ok(test.err(format($q$update public.role_assignments set user_id = %L where user_id = %L and role = 'gsquad_coordinator' and is_active$q$,
                               test.id('ops'), test.id('coord'))) like 'Nobody holds two of%',
               'C01: a Coordinator row cannot be moved onto the Operations Lead');
reset role;
select test.login('');
select test.ok(test.err(format($q$update public.role_assignments set user_id = %L where user_id = %L and role = 'gsquad_coordinator' and is_active$q$,
                               test.id('ops'), test.id('coord'))) like 'Nobody holds two of%',
               'C01: ... nor by a system change');
select test.ok((select count(*) from public.role_assignments where user_id = test.id('coord') and role = 'gsquad_coordinator' and is_active) = 1,
               'C01: ... and the Coordinator keeps the role');
-- SECURITY REVIEW 41 C02: a switched-off account still holding two stops go-live too.
-- (Migration 56: one Coordinator at a time, so the pair here is Resident Pastor + Operations Lead.)
alter table public.role_assignments disable trigger b_senior_roles_not_combined;
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('ops'), 'resident_pastor');
alter table public.role_assignments enable trigger b_senior_roles_not_combined;
update public.app_users set is_active = false where id = test.id('ops');
select test.login('coord'); set role authenticated;
select test.ok(test.err($q$update public.church_settings set newsletter_live = true$q$) like 'Someone still holds two%',
               'C02: go-live waits for a switched-off account holding two senior roles');
reset role;
select test.login('');
delete from public.role_assignments where user_id = test.id('ops') and role = 'resident_pastor';
update public.app_users set is_active = true where id = test.id('ops');
-- SECURITY REVIEW 41 C03: a held issue is not released by moving the send hour later.
update public.newsletter_issues set status = 'approved', send_on = current_date - 1, send_now_at = null,
       pastor_approved_at = now(), send_started_at = null, send_attempts = 0, send_live = null
 where id = test.id('issL');
select test.login('ops'); set role authenticated;
select test.ok(test.err($q$update public.church_settings set newsletter_send_hour = 20$q$) like 'An issue is waiting for%',
               'C03: the Operations Lead cannot move the send hour while an issue waits for Send now');
reset role;
select test.login('coord'); set role authenticated;
select test.lives($q$update public.church_settings set newsletter_send_hour = 20$q$, 'C03: ... the Coordinator can');
update public.church_settings set newsletter_send_hour = 9;
reset role;
select test.login('');
update public.newsletter_issues set status = 'draft' where id = test.id('issL');
select test.login('ops'); set role authenticated;
select test.lives($q$update public.church_settings set newsletter_send_hour = 10$q$, 'C03: ... and the Operations Lead can once none waits');
update public.church_settings set newsletter_send_hour = 9;
reset role;
select test.login('');

-- ---------- 43. tasks for committee members (2 Dec 2026) -------------------------------
-- A draft event and a draft goal-based project of team A1, owned by its Team Lead (ul_a).
-- pX (team A2, led by ul_b) and pN sit on both committees; pM sits on neither.
select test.login('ul_a'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Committee test event', now() + interval '2 months', now() + interval '2 months 3 hours')
  returning id into v;
  perform set_config('test.ev43', v::text, false);
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, is_goal)
  values (test.id('churchA'), 'unit', test.id('A1'), 'Committee test plan', now() + interval '1 month', now() + interval '6 months', true)
  returning id into v;
  perform set_config('test.gp43', v::text, false);
end $$;
reset role; select test.login('');
insert into test.ids values ('ev43', current_setting('test.ev43')::uuid), ('gp43', current_setting('test.gp43')::uuid);
-- Seated by a system change: ul_a may only seat people they can read, and pX is in A2.
insert into public.project_committee_members (church_id, project_id, person_id) values
  (test.id('churchA'), test.id('ev43'), test.id('pX')), (test.id('churchA'), test.id('gp43'), test.id('pX')),
  (test.id('churchA'), test.id('ev43'), test.id('pN'));
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.event_plan_actions (project_id, section_no, description, person_id) values (%L, 2, 'Book the hall', %L)$q$,
                         test.id('ev43'), test.id('pX')),
                  'M43: an action point is given to a committee member');
select test.throws(format($q$insert into public.event_plan_actions (project_id, section_no, description, person_id) values (%L, 2, 'Not on it', %L)$q$,
                          test.id('ev43'), test.id('pM')),
                   'M43: ... but only to a member of that project''s committee');
select test.throws(format($q$insert into public.event_plan_actions (project_id, section_no, description, owner_user_id, person_id) values (%L, 2, 'Both', %L, %L)$q$,
                          test.id('ev43'), test.id('ul_a'), test.id('pX')),
                   'M43: ... never to a leader and a member at once');
select test.lives(format($q$insert into public.project_milestones (project_id, title, due_on, person_id) values (%L, 'Quotes in', current_date + 30, %L)$q$,
                         test.id('gp43'), test.id('pX')),
                  'M43: a milestone is given to a committee member');
select test.throws(format($q$insert into public.project_milestones (project_id, title, due_on, person_id) values (%L, 'Not on it', current_date + 30, %L)$q$,
                          test.id('gp43'), test.id('pM')),
                   'M43: ... but only to a member of that project''s committee');
reset role;
-- The member's Team Lead (ul_b leads A2) ticks for them, and changes nothing else.
select test.login('ul_b'); set role authenticated;
select test.lives(format($q$update public.event_plan_actions set status = 'done' where project_id = %L and person_id = %L$q$, test.id('ev43'), test.id('pX')),
                  'M43: the member''s Team Lead marks their action point done');
select test.ok((select status = 'done' from public.event_plan_actions where project_id = test.id('ev43') and person_id = test.id('pX')),
               'M43: ... and it is done');
select test.throws(format($q$update public.event_plan_actions set description = 'Changed' where project_id = %L and person_id = %L$q$, test.id('ev43'), test.id('pX')),
                   'M43: ... but cannot reword it');
select test.lives(format($q$update public.project_milestones set done_on = current_date where project_id = %L and person_id = %L$q$, test.id('gp43'), test.id('pX')),
                  'M43: the member''s Team Lead marks their milestone met');
select test.throws(format($q$update public.project_milestones set title = 'Easier' where project_id = %L and person_id = %L$q$, test.id('gp43'), test.id('pX')),
                   'M43: ... but cannot reword it');
reset role;
-- Someone with no link to the member changes nothing (row-level security hides the row).
select test.login('teci'); set role authenticated;
update public.event_plan_actions set status = 'open' where project_id = test.id('ev43') and person_id = test.id('pX');
update public.project_milestones set done_on = null where project_id = test.id('gp43') and person_id = test.id('pX');
reset role; select test.login('');
select test.ok((select status = 'done' from public.event_plan_actions where project_id = test.id('ev43') and person_id = test.id('pX'))
               and (select done_on is not null from public.project_milestones where project_id = test.id('gp43') and person_id = test.id('pX')),
               'M43: a leader with no link to the member cannot tick their tasks');
-- Who does the work may change after approval; the plan may not.
update public.projects set status = 'approved' where id = test.id('gp43');
insert into public.project_committee_members (project_id, person_id, church_id) values (test.id('gp43'), test.id('pN'), test.id('churchA'));
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.project_milestones set person_id = %L where project_id = %L$q$, test.id('pN'), test.id('gp43')),
                  'M43: an approved plan''s milestone can go to another committee member');
select test.throws(format($q$update public.project_milestones set title = 'Changed' where project_id = %L$q$, test.id('gp43')),
                   'M43: ... while the plan itself stays fixed');
-- Leaving the committee clears the member's tasks on that project.
select test.lives(format($q$delete from public.project_committee_members where project_id = %L and person_id = %L$q$, test.id('gp43'), test.id('pN')),
                  'M43: a member leaves the committee of an approved plan');
select test.lives(format($q$delete from public.project_committee_members where project_id = %L and person_id = %L$q$, test.id('ev43'), test.id('pX')),
                  'M43: ... and of the event');
reset role; select test.login('');
select test.ok((select person_id is null from public.project_milestones where project_id = test.id('gp43'))
               and (select person_id is null from public.event_plan_actions where project_id = test.id('ev43') and description = 'Book the hall'),
               'M43: their tasks on those projects are no longer assigned');
-- A closed plan: its member is anonymised, and the assignment still clears (anonymising works).
-- (pX is still on the plan's committee.)
update public.project_milestones set person_id = test.id('pX') where project_id = test.id('gp43');
update public.projects set status = 'done' where id = test.id('gp43');
select test.login('ops'); set role authenticated;
select test.lives(format($q$delete from public.project_committee_members where project_id = %L and person_id = %L$q$, test.id('gp43'), test.id('pX')),
                  'M43: a seat on a closed plan can still be cleared (e.g. when anonymising)');
reset role; select test.login('');
select test.ok((select person_id is null from public.project_milestones where project_id = test.id('gp43')),
               'M43: ... and the closed plan''s milestone is no longer assigned');
-- SECURITY REVIEW 43 E02: a member's subject-access export lists the tasks given to them.
insert into public.event_plan_actions (church_id, project_id, section_no, description, person_id)
values (test.id('churchA'), test.id('ev43'), 3, 'Print the programmes', test.id('pN'));
select test.login('ops'); set role authenticated;
select test.ok((select public.export_person(test.id('pN')) -> 'committee_tasks' @> '[{"task": "Print the programmes", "status": "open"}]'::jsonb),
               'SR43 E02: export_person includes the tasks given to the member');
reset role; select test.login('');
-- SECURITY REVIEW 43 E03: the clearing test is for the guards only, not for signed-in callers.
select test.ok(not has_function_privilege('authenticated', 'app.committee_assignment_cleared(uuid, uuid, uuid, jsonb, jsonb)', 'execute'),
               'SR43 E03: a signed-in caller cannot call app.committee_assignment_cleared');

-- ---------- 44. weekly service attendance report (2 Dec 2026) --------------------------
-- Service Experience is filled by team A1 (ul_a leads it), Junior Church by A2 (ul_b leads it).
select test.login('ops'); set role authenticated;
select test.lives(format($q$update public.service_report_sections set unit_id = %L where section = 'service_experience'$q$, test.id('A1')),
                  'M44: the Operations Lead links a team to a report section');
select test.lives(format($q$update public.service_report_sections set unit_id = %L where section = 'junior_church'$q$, test.id('A2')),
                  'M44: ... and another');
select test.throws($q$update public.service_report_sections set name = 'Kids' where section = 'junior_church'$q$,
                   'M44: a section''s name is fixed');
select test.throws($q$delete from public.service_report_sections where section = 'new_believers'$q$,
                   'M44: the six sections cannot be removed');
select test.throws(format($q$insert into public.service_report_sections (church_id, section, name, sort_order) values (%L, 'new_believers', 'Again', 7)$q$, test.id('churchA')),
                   'M44: ... nor added to');
reset role;
select test.login('ul_a'); set role authenticated;
update public.service_report_sections set unit_id = null where section = 'junior_church';
reset role; select test.login('');
select test.ok((select unit_id = test.id('A2') from public.service_report_sections where church_id = test.id('churchA') and section = 'junior_church'),
               'M44: a Team Lead cannot relink sections');

select test.login('ul_a'); set role authenticated;
select test.lives($q$insert into public.service_attendance (service_date, section, males, females, infants, cars) values (current_date - 1, 'service_experience', 80, 95, 6, 40)$q$,
                  'M44: a team fills its own section');
select test.throws($q$insert into public.service_attendance (service_date, section, males, females, male_teachers, female_teachers) values (current_date - 1, 'junior_church', 10, 12, 1, 2)$q$,
                   'M44: ... but not another team''s');
select test.throws($q$insert into public.service_attendance (service_date, section, males, females, infants) values (current_date - 2, 'service_experience', 80, 95, 6)$q$,
                   'M44: every figure in a section is required');
select test.throws($q$insert into public.service_attendance (service_date, section, males, females, infants, cars) values (current_date + 1, 'service_experience', 1, 1, 1, 1)$q$,
                   'M44: a service date cannot be in the future');
select test.throws($q$insert into public.service_attendance (service_date, section, males, females, infants, cars) values (current_date - 10, 'service_experience', 1, 1, 1, 1)$q$,
                   'M44: a team has a week to enter its figures');
select test.throws($q$insert into public.service_attendance (service_date, section, males, females, infants, cars) values (current_date - 3, 'service_experience', -1, 1, 1, 1)$q$,
                   'M44: figures are not negative');
select test.lives($q$update public.service_attendance set cars = 42 where service_date = current_date - 1 and section = 'service_experience'$q$,
                  'M44: ... and may correct it within the week');
select test.throws($q$update public.service_attendance set service_date = current_date - 2 where service_date = current_date - 1 and section = 'service_experience'$q$,
                   'M44: a row cannot move to another date');
delete from public.service_attendance where section = 'service_experience';
reset role; select test.login('');
select test.ok((select count(*) from public.service_attendance where church_id = test.id('churchA') and section = 'service_experience') = 1,
               'M44: a Team Lead cannot delete figures');
select test.ok((select count(*) from public.audit_log where action = 'service_attendance_corrected' and detail->'before'->>'cars' = '40') = 1,
               'M44: a correction is logged with the figures before it');

select test.login('ul_b'); set role authenticated;
select test.lives($q$insert into public.service_attendance (service_date, section, males, females, male_teachers, female_teachers) values (current_date - 1, 'junior_church', 10, 12, 1, 2)$q$,
                  'M44: the Junior Church team fills its section');
reset role;
select test.login('coord'); set role authenticated;
select test.lives($q$insert into public.service_attendance (service_date, section, youtube_viewers, other_channel, other_viewers) values (current_date - 1, 'communications', 54, 'Facebook Live', 9)$q$,
                  'M44: the Coordinator fills any section; channels left blank were not live');
select test.throws($q$insert into public.service_attendance (service_date, section, instagram_viewers, other_channel) values (current_date - 2, 'communications', 5, 'TikTok')$q$,
                   'M44: an other channel needs its viewers');
select test.lives($q$insert into public.service_attendance (service_date, section, males, females) values (current_date - 20, 'new_believers', 1, 2)$q$,
                  'M44: the Coordinator enters an older week');
reset role;
-- Every leader reads every figure; the public key reads nothing.
select test.login('teci'); set role authenticated;
select test.ok((select count(*) from public.service_attendance) = 4, 'M44: every leader reads every figure');
select test.throws($q$insert into public.service_attendance (service_date, section, males, females) values (current_date - 1, 'assimilation', 3, 4)$q$,
                   'M44: a leader with no section enters nothing');
reset role;
select test.login(''); set role anon;
select test.throws('select count(*) from public.service_attendance', 'M44: the public key reads nothing');
reset role;
select test.login('ops'); set role authenticated;
select test.lives($q$delete from public.service_attendance where section = 'new_believers'$q$, 'M44: the Operations Lead can remove a wrong entry');
reset role; select test.login('');
-- SECURITY REVIEW 44: more ways round the rules (O01, O02 and checks of the sound parts).
select test.ok((select count(*) from public.audit_log where action = 'service_attendance_deleted' and detail->'before'->>'females' = '2') = 1,
               'O02: a delete is logged with the figures removed');
select test.login('ul_a'); set role authenticated;
select test.throws('truncate public.service_attendance', 'O01: a Team Lead cannot empty the figures with TRUNCATE');
select test.throws('truncate public.service_report_sections cascade', 'O01: ... nor the sections');
select test.throws(format($q$update public.service_attendance set church_id = %L where section = 'service_experience'$q$, test.id('churchB')),
                   'O: a row cannot move to another church');
select test.throws($q$update public.service_attendance set section = 'assimilation' where section = 'service_experience'$q$,
                   'O: a row cannot move to another section');
update public.service_attendance set males = 999 where section = 'junior_church';
reset role;
select test.login('ops'); set role authenticated;
select test.throws('truncate public.service_attendance', 'O01: nor can the Operations Lead');
select test.throws($q$update public.service_report_sections set section = 'assimilation' where section = 'new_believers'$q$,
                   'O: a section''s kind is fixed, even for the Operations Lead');
reset role; select test.login('');
select test.ok((select males from public.service_attendance where church_id = test.id('churchA') and section = 'junior_church') = 10,
               'O: a Team Lead cannot change another team''s figures');
select test.ok((select count(*) from public.service_attendance where church_id = test.id('churchA')) = 3, 'O01: the figures are all still there');
select test.ok((select count(*) from public.service_report_sections where church_id = test.id('churchB')) = 6,
               'O: a new church gets the six sections');
-- The Deputy of the linked team fills too; who entered a row cannot be rewritten.
select test.login('ul_b'); set role authenticated;
select test.lives(format($q$update public.service_attendance set cars = 43, entered_by = %L, updated_by = %L where section = 'service_experience'$q$, test.id('ul_b'), test.id('ops')),
                  'O: the Deputy of the linked team corrects its section');
reset role; select test.login('');
select test.ok((select entered_by = test.id('ul_a') and updated_by = test.id('ul_b') and cars = 43
                from public.service_attendance where church_id = test.id('churchA') and section = 'service_experience'),
               'O: entered_by and updated_by are the database''s, not the caller''s');
-- After a week, only the Operations Lead or Coordinator corrects.
insert into public.service_attendance (church_id, service_date, section, males, females, infants, cars)
  values (test.id('churchA'), current_date - 10, 'service_experience', 1, 1, 1, 1);
select test.login('ul_a'); set role authenticated;
select test.throws($q$update public.service_attendance set cars = 2 where service_date = current_date - 10 and section = 'service_experience'$q$,
                   'O: a team cannot correct its figures after a week');
reset role;
select test.login('ops'); set role authenticated;
select test.lives($q$update public.service_attendance set cars = 2 where service_date = current_date - 10 and section = 'service_experience'$q$,
                  'O: the Operations Lead can');
-- A switched-off or unlinked section is filled by no team.
select test.lives($q$update public.service_report_sections set is_active = false where section = 'service_experience'$q$,
                  'O: the Operations Lead switches a section off');
select test.lives($q$update public.service_report_sections set unit_id = null where section = 'junior_church'$q$,
                  'O: ... and unlinks one');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws($q$insert into public.service_attendance (service_date, section, males, females, infants, cars) values (current_date - 2, 'service_experience', 1, 1, 1, 1)$q$,
                   'O: a team cannot fill a switched-off section');
reset role;
select test.login('ul_b'); set role authenticated;
select test.throws($q$insert into public.service_attendance (service_date, section, males, females, male_teachers, female_teachers) values (current_date - 2, 'junior_church', 1, 1, 1, 1)$q$,
                   'O: ... nor one with no team linked');
reset role;
-- Another church's Operations Lead sees and changes nothing here.
select test.login('b_ops'); set role authenticated;
select test.ok((select count(*) from public.service_attendance) = 0, 'O: another church reads none of these figures');
update public.service_report_sections set is_active = true where church_id = test.id('churchA');
reset role; select test.login('');
select test.ok((select not is_active from public.service_report_sections where church_id = test.id('churchA') and section = 'service_experience'),
               'O: ... nor switches this church''s sections');
update public.service_report_sections set is_active = true where church_id = test.id('churchA') and section = 'service_experience';
update public.service_report_sections set unit_id = test.id('A2') where church_id = test.id('churchA') and section = 'junior_church';

-- ---------- KYC invitations and in-app feedback (migrations 46-48, review 51) -----------
-- K: who may add and read invitations and feedback, that nobody may change, delete or wipe
-- them, that church and author come from the server, and that the duplicate check matches
-- on email and phone within the caller's church only.
reset role; select test.login('');
-- p1 to p3 are anonymised by now (and so never matched); p4 (Dee) is current.
update public.people set phones = array['07700900111'] where id = test.id('p4');

select test.login('teci'); set role authenticated;
select test.lives(format($q$insert into public.kyc_invitations (project_id, person_id, invitee_name, invitee_email, channels)
                           values (%L, %L, 'Dee Fixture', 'dee@example.org', array['email'])$q$, test.id('evBible'), test.id('p4')),
                  'K: the TECi Coordinator adds an invitation (church and author filled in by the server)');
select test.ok((select count(*) = 1 from public.kyc_invitations where created_by = test.id('teci') and church_id = test.id('churchA')),
               'K: ... for their church, as themselves');
select test.throws(format($q$insert into public.kyc_invitations (project_id, invitee_name, invitee_email, channels, status)
                            values (%L, 'New Person', 'new@example.org', array['email'], 'sent')$q$, test.id('evBible')),
                   'K07: a new invitation cannot start as sent');
select test.throws(format($q$insert into public.kyc_invitations (project_id, invitee_name, invitee_email, channels, created_by)
                            values (%L, 'New Person', 'new@example.org', array['email'], %L)$q$, test.id('evBible'), test.id('ops')),
                   'K: nor be added in someone else''s name');
select test.throws(format($q$insert into public.kyc_invitations (project_id, person_id, invitee_name, invitee_email, channels)
                            values (%L, %L, 'Bea Elsewhere', 'bea@example.org', array['email'])$q$, test.id('evBible'), test.id('pB')),
                   'K08: nor point at a person in another church');
select test.throws($q$update public.kyc_invitations set status = 'sent'$q$, 'K01: invitations cannot be changed from the browser');
select test.throws($q$delete from public.kyc_invitations$q$, 'K01: ... nor deleted');
select test.throws($q$truncate public.kyc_invitations$q$, 'K01: ... nor wiped');
select test.ok((select jsonb_array_length(public.kyc_duplicate_check('[{"email":"DEE@example.org"},{"phone":"07700900111"},{"email":"nobody@example.org"},{"email":"ada@example.org"}]'::jsonb)) = 2),
               'K02: the duplicate check matches by email (any case) and by phone, never an anonymised person');
select test.ok((select public.kyc_duplicate_check('[{"phone":"07700900111"}]'::jsonb)->0->>'person_id' = test.id('p4')::text),
               'K02: ... naming the right person');
select test.throws($q$select public.kyc_duplicate_check('"[]"'::jsonb)$q$, 'K13: the contacts must be a list');
select test.throws($q$select public.kyc_duplicate_check((select jsonb_agg(jsonb_build_object('email', 'x' || g || '@example.org')) from generate_series(1, 51) g))$q$,
                   'K13: ... of at most 50');
reset role;

select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 0 from public.kyc_invitations), 'K: a Team Lead reads no invitations');
select test.throws(format($q$insert into public.kyc_invitations (project_id, invitee_name, invitee_email, channels)
                            values (%L, 'New Person', 'new@example.org', array['email'])$q$, test.id('evBible')),
                   'K: ... and cannot add one');
select test.throws($q$select public.kyc_duplicate_check('[{"email":"ada@example.org"}]'::jsonb)$q$, 'K: ... nor look contacts up');
select test.lives($q$insert into public.app_feedback (category, body, page_path) values ('bug', 'The rota page is slow to load', '/rota')$q$,
                  'K: any leader can send feedback');
select test.throws(format($q$insert into public.app_feedback (category, body, submitted_by) values ('bug', 'Sent as someone else', %L)$q$, test.id('ops')),
                   'K: ... but not in someone else''s name');
select test.throws($q$update public.app_feedback set body = 'Changed afterwards, not allowed'$q$, 'K01: feedback cannot be changed');
select test.throws($q$delete from public.app_feedback$q$, 'K01: ... nor deleted');
select test.throws($q$truncate public.app_feedback$q$, 'K01: ... nor wiped');
select test.ok((select count(*) = 1 from public.app_feedback), 'K: the leader sees their own feedback');
reset role;

select test.login('ul_b'); set role authenticated;
select test.ok((select count(*) = 0 from public.app_feedback), 'K: another leader does not see it');
reset role;
select test.login('ops'); set role authenticated;
select test.ok((select count(*) = 1 from public.app_feedback), 'K: the Operations Lead reads all feedback');
select test.ok((select count(*) = 1 from public.kyc_invitations), 'K: ... and the invitations');
reset role;
select test.login('b_ops'); set role authenticated;
select test.ok((select count(*) = 0 from public.kyc_invitations) and (select count(*) = 0 from public.app_feedback),
               'K: another church reads neither');
select test.ok((select jsonb_array_length(public.kyc_duplicate_check('[{"email":"dee@example.org"}]'::jsonb)) = 0),
               'K: ... and its duplicate check finds nobody here');
reset role;
select test.login('anon'); set role anon;
select test.throws($q$select count(*) from public.kyc_invitations$q$, 'K01: signed-out visitors have no access to invitations');
select test.throws($q$select public.kyc_duplicate_check('[]'::jsonb)$q$, 'K13: ... nor to the duplicate check');
reset role; select test.login('');

-- ---------- KYC sending rules, go-live switch, TECi Stage 1, feedback limits (migration 49)
-- R: one resend only and only for failed channels; nothing to non-leaders until the Resident
-- Pastor switches KYC sending on; attendance gives Stage 1 without lowering or duplicating.
-- (Security review 52 changes: M01-M08.)
reset role; select test.login('');
-- A KYC session type, one session that has started and one next month.
insert into public.project_types (church_id, name, is_teci_kyc) values (test.id('churchA'), 'Know Your Church', true);
insert into test.ids select 'tKyc', id from public.project_types where church_id = test.id('churchA') and name = 'Know Your Church';
insert into public.projects (church_id, level, name, type_id, starts_at, ends_at, status, is_event, owner_user_id) values
  (test.id('churchA'), 'church', 'KYC session last week', test.id('tKyc'), now() - interval '7 days', now() - interval '7 days' + interval '2 hours', 'approved', true, test.id('ops')),
  (test.id('churchA'), 'church', 'KYC session next month', test.id('tKyc'), now() + interval '30 days', now() + interval '30 days 2 hours', 'approved', true, test.id('ops'));
insert into test.ids select 'kycPast', id from public.projects where name = 'KYC session last week';
insert into test.ids select 'kycFuture', id from public.projects where name = 'KYC session next month';
insert into public.kyc_invitations (church_id, project_id, invitee_name, invitee_email, channels, created_by) values
  (test.id('churchA'), test.id('kycPast'), 'Leader Ops', 'ops@example.org', array['email'], test.id('teci')),
  (test.id('churchA'), test.id('kycPast'), 'Outside Person', 'outside@example.org', array['email'], test.id('teci')),
  (test.id('churchA'), test.id('kycPast'), 'Brand New', 'brandnew@example.org', array['email'], test.id('teci')),
  (test.id('churchA'), test.id('kycFuture'), 'Too Early', 'early@example.org', array['email'], test.id('teci')),
  (test.id('churchA'), test.id('evBible'), 'Wrong Event', 'wrong@example.org', array['email'], test.id('teci'));
insert into test.ids select 'inv_' || split_part(invitee_email, '@', 1), id from public.kyc_invitations
 where invitee_email in ('ops@example.org','outside@example.org','brandnew@example.org','early@example.org','wrong@example.org');
select test.throws($q$insert into public.kyc_invitations (project_id, invitee_name, invitee_email, channels) values ((select id from public.projects limit 1), 'X', 'not-an-email', array['email'])$q$,
                   'M07: an invitee email must look like one');

-- Test mode (switch off): a leader's own address goes, anyone else's is held back unused.
select test.ok((select (public.kyc_claim_send(test.id('inv_ops'))->>'ok')::boolean), 'R: in test mode a leader''s own address may be sent');
select test.ok((select public.kyc_claim_send(test.id('inv_outside'))->>'reason' = 'test_mode'), 'R: ... another address is held back');
select test.ok((select attempts = 0 and status = 'pending' from public.kyc_invitations where id = test.id('inv_outside')),
               'R: ... and uses no attempt');
select test.ok((select public.kyc_claim_send(test.id('inv_ops'))->>'reason' = 'in_progress'), 'R: a second call while sending is refused');
-- M04: only the claim that made a send can record its result.
select test.ok((select public.kyc_finish_send(test.id('inv_ops'), now() - interval '1 hour', array['email'], null) = 'stale'),
               'M04: a result with the wrong claim token is ignored');
select test.ok((select public.kyc_finish_send(test.id('inv_ops'), (select claimed_at from public.kyc_invitations where id = test.id('inv_ops')), '{}', 'email: failed') = 'failed'),
               'M04: ... the right token records it');
select test.ok((select (public.kyc_claim_send(test.id('inv_ops'))->>'attempt')::int = 2), 'R: one resend is allowed');
update public.kyc_invitations set status = 'failed', claimed_at = null where id = test.id('inv_ops');
select test.ok((select public.kyc_claim_send(test.id('inv_ops'))->>'reason' = 'no_resends_left'), 'R: ... and no second resend');
-- M04: a last attempt left 'sending' (crash) is closed off, not stuck.
update public.kyc_invitations set status = 'sending', claimed_at = now() - interval '20 minutes' where id = test.id('inv_ops');
select test.ok((select public.kyc_claim_send(test.id('inv_ops'))->>'reason' = 'no_resends_left'), 'M04: an interrupted last attempt is refused');
select test.ok((select status = 'failed' from public.kyc_invitations where id = test.id('inv_ops')), 'M04: ... and marked failed');
-- M03: WhatsApp in test mode only to the Resident Pastor's test list (digits compared).
update public.kyc_invitations set channels = array['whatsapp'], invitee_phone = '+44 7700 900444' where id = test.id('inv_outside');
select test.ok((select public.kyc_claim_send(test.id('inv_outside'))->>'reason' = 'test_mode'), 'M03: a number not on the test list is held back');
update public.kyc_settings set test_phones = array['07700900444', '447700900444'] where church_id = test.id('churchA');
select test.ok((select (public.kyc_claim_send(test.id('inv_outside'))->>'ok')::boolean), 'M03: ... one on the list may be sent');
-- A partly sent invitation resends only what failed.
update public.kyc_invitations set channels = array['email','whatsapp'], channels_sent = array['whatsapp'],
       status = 'partial', attempts = 1, claimed_at = null where id = test.id('inv_outside');
update public.kyc_settings set live = true where church_id = test.id('churchA');
select test.ok((select public.kyc_claim_send(test.id('inv_outside'))->'channels' = '["email"]'::jsonb),
               'R: a resend sends only the channel that failed (switch on)');
select test.ok((select public.kyc_finish_send(test.id('inv_outside'), (select claimed_at from public.kyc_invitations where id = test.id('inv_outside')), array['email'], null) = 'sent'),
               'M04: ... and the channels add up to sent');
reset role;

-- Only the Resident Pastor switches sending on, and it is logged.
select test.login('ops'); set role authenticated;
with u as (update public.kyc_settings set live = false returning 1)
select test.ok((select count(*) = 0 from u), 'R: the Operations Lead cannot switch KYC sending');
reset role;
select test.login('rp'); set role authenticated;
select test.lives($q$update public.kyc_settings set live = false$q$, 'R: the Resident Pastor can');
select test.ok((select switched_by = test.id('rp') from public.kyc_settings), 'R: ... and who did it is stamped');
reset role; select test.login('');
select test.ok(exists (select 1 from public.audit_log where action = 'kyc_sending_switched' and actor_id = test.id('rp')),
               'M08: ... and written to the audit log');
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 0 from public.kyc_settings), 'R: a Team Lead does not see the switch');
select test.throws(format('select public.kyc_record_attended(%L)', test.id('inv_brandnew')), 'R: ... nor records attendance');
select test.throws(format('select public.kyc_claim_send(%L)', test.id('inv_brandnew')), 'R: the claim is for the sending function only');
reset role;

-- Attendance and TECi Stage 1 (TECi Coordinator only, sent invitations, KYC sessions).
reset role; select test.login('');
update public.kyc_invitations set status = 'sent', channels_sent = channels where id in (test.id('inv_brandnew'), test.id('inv_early'), test.id('inv_wrong'));
select test.login('ops'); set role authenticated;
select test.throws(format('select public.kyc_record_attended(%L, %L, %L)', test.id('inv_brandnew'), 'Brand', 'New'),
                   'M05: the Operations Lead does not record attendance (TECi stages are the TECi Coordinator''s)');
reset role;
select test.login('teci'); set role authenticated;
select test.throws(format('select public.kyc_record_attended(%L, %L, %L)', test.id('inv_early'), 'Too', 'Early'),
                   'R: attendance waits until the session has started');
select test.throws(format('select public.kyc_record_attended(%L, %L, %L)', test.id('inv_wrong'), 'Wrong', 'Event'),
                   'M06: attendance only for KYC sessions');
select test.throws(format('select public.kyc_record_attended(%L, %L, %L)', test.id('inv_ops'), 'Leader', 'Ops'),
                   'M06: ... and only for invitations that were sent');
select test.throws(format('select public.kyc_record_attended(%L)', test.id('inv_brandnew')),
                   'R: a new contact needs a first name and surname');
select test.ok((select public.kyc_record_attended(test.id('inv_brandnew'), 'Brand', 'New')->>'outcome' = 'added'),
               'R: a new contact is added');
select test.ok((select s.stage_no = 1 and p.teci_verified_at is not null from public.people p join public.teci_stages s on s.id = p.teci_stage_id
                where lower(p.email) = 'brandnew@example.org'), 'R: ... at TECi Stage 1, verified by the TECi Coordinator');
select test.throws(format('select public.kyc_record_attended(%L, %L, %L)', test.id('inv_brandnew'), 'Brand', 'New'),
                   'R: attendance is recorded once');
reset role; select test.login('');
-- M01: the same person invited again by phone only: shown for confirmation, then linked.
update public.people set phones = array['07700900333'] where lower(email) = 'brandnew@example.org';
insert into public.kyc_invitations (church_id, project_id, invitee_name, invitee_phone, channels, created_by, status, channels_sent)
values (test.id('churchA'), test.id('kycPast'), 'B New', '07700 900333', array['whatsapp'], test.id('teci'), 'pending', '{}');
update public.kyc_invitations set status = 'sent', channels_sent = channels where invitee_name = 'B New';
insert into test.ids select 'inv_again', id from public.kyc_invitations where invitee_name = 'B New';
select test.login('teci'); set role authenticated;
select test.ok((select public.kyc_record_attended(test.id('inv_again'), 'B', 'New')->>'outcome' = 'confirm'),
               'M01: a match is shown for confirmation, not linked silently');
select test.ok((select attended_at is null from public.kyc_invitations where id = test.id('inv_again')), 'M01: ... nothing is recorded yet');
select test.ok((select public.kyc_record_attended(test.id('inv_again'), 'B', 'New',
                  (select id from public.people where lower(email) = 'brandnew@example.org'))->>'outcome' = 'linked_existing'),
               'M01: once confirmed, they are linked, not added twice');
select test.ok((select count(*) = 1 from public.people where lower(email) = 'brandnew@example.org'), 'M01: ... still one person');
reset role; select test.login('');
-- M01: a phone shared by two people is not a match; the coordinator may add them as new.
update public.people set phones = array['07700900555'] where id = test.id('p4');
update public.people set phones = array['07700900555'] where lower(email) = 'brandnew@example.org';
insert into public.kyc_invitations (church_id, project_id, invitee_name, invitee_phone, channels, created_by)
values (test.id('churchA'), test.id('kycPast'), 'Teen Child', '07700900555', array['whatsapp'], test.id('teci'));
update public.kyc_invitations set status = 'sent', channels_sent = channels where invitee_name = 'Teen Child';
insert into test.ids select 'inv_teen', id from public.kyc_invitations where invitee_name = 'Teen Child';
select test.login('teci'); set role authenticated;
select test.ok((select public.kyc_record_attended(test.id('inv_teen'), 'Teen', 'Child')->>'outcome' = 'added'),
               'M01: a phone shared by two people matches no one; the invitee is added as themselves');
reset role; select test.login('');
-- Someone already further on keeps their stage.
update public.people set teci_stage_id = (select id from public.teci_stages where church_id = test.id('churchA') and stage_no = 2)
 where id = test.id('p4');
insert into public.kyc_invitations (church_id, project_id, person_id, invitee_name, invitee_email, channels, created_by)
values (test.id('churchA'), test.id('kycPast'), test.id('p4'), 'Dee again', 'dee@example.org', array['email'], test.id('teci'));
update public.kyc_invitations set status = 'sent', channels_sent = channels where invitee_name = 'Dee again';
insert into test.ids select 'inv_dee', id from public.kyc_invitations where invitee_name = 'Dee again';
select test.login('teci'); set role authenticated;
select test.ok((select public.kyc_record_attended(test.id('inv_dee'))->>'outcome' = 'already_in_teci'),
               'R: someone already in TECi is recognised');
select test.ok((select s.stage_no = 2 from public.people p join public.teci_stages s on s.id = p.teci_stage_id where p.id = test.id('p4')),
               'R: ... and their stage is never lowered');
select test.ok((select jsonb_array_length(public.kyc_duplicate_check('[{"email":"dee@example.org"}]'::jsonb)) = 1
                    and (public.kyc_duplicate_check('[{"email":"dee@example.org"}]'::jsonb)->0->>'in_unit')::boolean),
               'R: the duplicate check says the person is in a team');
reset role;
select test.login('b_ops'); set role authenticated;
select test.throws(format('select public.kyc_record_attended(%L)', test.id('inv_dee')), 'R: another church cannot record it');
reset role;

-- Feedback: ten a day, the database's own time, kept a year.
select test.login('ul_b'); set role authenticated;
select test.lives($q$insert into public.app_feedback (category, body, created_at) select 'suggestion', 'Suggestion number ' || g, now() - interval '2 days' from generate_series(1, 10) g$q$,
                  'R: ten pieces of feedback in a day are fine');
select test.throws($q$insert into public.app_feedback (category, body) values ('other', 'The eleventh one today')$q$,
                   'R: ... the eleventh is refused (M02: even when the first ten were back-dated)');
reset role; select test.login('');
select test.ok((select count(*) = 10 from public.app_feedback where body like 'Suggestion number %' and created_at > now() - interval '1 hour'),
               'M02: the database sets the time feedback was sent');
update public.app_feedback set created_at = now() - interval '13 months' where body = 'Suggestion number 1';
select test.ok((select app.app_feedback_retention() = 1), 'R: feedback older than 12 months is deleted');
select test.ok(not exists (select 1 from public.app_feedback where body = 'Suggestion number 1'), 'R: ... and is gone');

-- ---------- Absence (time off) and proxies (migration 50) -------------------------------
-- T: leaders book time off for their own lead to decide; a proxy is named; while an approved
-- absence runs the proxy makes the absent leader's decisions, and only decisions.
reset role; select test.login('');
do $$
declare a uuid := test.id('churchA'); v uuid; u text;
begin
  -- A second team in Purpose One, and fresh leaders for these checks.
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P1'), 'Absence test team') returning id into v;
  insert into test.ids values ('AbsT', v);
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P1'), 'Absence test team two') returning id into v;
  insert into test.ids values ('AbsT2', v);
  foreach u in array array['abs_tl','abs_dep','abs_ph','abs_proxy','abs_tl2','abs_dep2'] loop
    v := gen_random_uuid();
    insert into auth.users (id, email) values (v, u || '@example.org');
    insert into public.app_users (id, church_id, display_name) values (v, a, initcap(u));
    insert into test.ids values (u, v);
  end loop;
  insert into public.role_assignments (church_id, user_id, role, purpose_id, unit_id) values
    (a, test.id('abs_tl'), 'unit_lead', null, test.id('AbsT')),
    (a, test.id('abs_dep'), 'deputy_unit_lead', null, test.id('AbsT')),
    (a, test.id('abs_ph'), 'purpose_head', test.id('P1'), null),
    (a, test.id('abs_proxy'), 'newsletter_editor', null, null),
    (a, test.id('abs_tl2'), 'unit_lead', null, test.id('AbsT2')),
    -- Migration 60: a proxy comes from the leader's own team, so AbsT2 has a Deputy too.
    (a, test.id('abs_dep2'), 'deputy_unit_lead', null, test.id('AbsT2'));
  -- abs_tl has a member record, so approved time off becomes a holiday.
  insert into public.people (church_id, first_name, surname, date_joined) values (a, 'Abs', 'Teamlead', current_date - 100) returning id into v;
  insert into test.ids values ('p_abs_tl', v);
  update public.app_users set person_id = v where id = test.id('abs_tl');
end $$;

-- Routes: deputy -> Team Lead; Team Lead -> Purpose Head; Purpose Head -> Resident Pastor;
-- a role with no team -> G-Squad Coordinator.
select test.login('abs_dep'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 10, app.london_today() + 12, %L)', test.id('abs_tl')),
                  'T: a Deputy Team Lead books time off');
select test.ok((select approver_role = 'unit_lead' and status = 'pending' from public.absences where user_id = test.id('abs_dep')),
               'T: ... for their Team Lead to decide');
select test.throws(format('select public.request_absence(app.london_today() + 11, app.london_today() + 14, %L)', test.id('abs_tl')),
                   'T: the same days cannot be booked twice');
select test.throws(format('select public.request_absence(app.london_today() - 1, app.london_today() + 1, %L)', test.id('abs_tl')),
                   'T: time off cannot start in the past');
select test.throws(format('select public.request_absence(app.london_today() + 30, app.london_today() + 31, %L)', test.id('abs_dep')),
                   'T: a leader cannot be their own proxy');
select test.throws(format('select public.decide_absence((select id from public.absences where user_id = %L), true)', test.id('abs_dep')),
                   'T: nobody decides their own time off');
select test.throws($q$insert into public.absences (user_id, starts_on, ends_on, proxy_user_id, approver_role) values (auth.uid(), current_date + 50, current_date + 51, auth.uid(), 'none')$q$,
                   'T: time off is booked only through the booking function');
reset role;
select test.login('abs_ph'); set role authenticated;
select test.ok((select not app.can_decide_absence((select id from public.absences where user_id = test.id('abs_dep')))),
               'T: the Purpose Head does not decide a deputy''s time off');
reset role;
select test.login('abs_tl'); set role authenticated;
select test.lives(format('select public.decide_absence((select id from public.absences where user_id = %L), true)', test.id('abs_dep')),
                  'T: the Team Lead approves their deputy''s time off (M60: even as the deputy''s proxy)');
select test.lives(format('select public.request_absence(app.london_today() + 20, app.london_today() + 22, %L)', test.id('abs_dep')),
                  'T: a Team Lead books time off (deputy as proxy)');
select test.ok((select approver_role = 'purpose_head' and approver_purpose_ids = array[test.id('P1')] from public.absences where user_id = test.id('abs_tl')),
               'T: ... for the Purpose Head of their team''s purpose');
reset role;
select test.login('abs_dep'); set role authenticated;
select test.ok((select not app.can_decide_absence((select id from public.absences where user_id = test.id('abs_tl')))),
               'T: a deputy does not decide their Team Lead''s time off');
reset role;
select test.login('abs_ph'); set role authenticated;
select test.lives(format('select public.decide_absence((select id from public.absences where user_id = %L), true)', test.id('abs_tl')),
                  'T: the Purpose Head approves it');
reset role; select test.login('');
select test.ok((select h.starts_on = app.london_today() + 20 from public.absences a join public.holidays h on h.id = a.holiday_id
                where a.user_id = test.id('abs_tl')), 'T: approved time off becomes a holiday, keeping them off the rota');
select test.login('abs_tl'); set role authenticated;
select test.lives(format('select public.cancel_absence((select id from public.absences where user_id = %L))', test.id('abs_tl')),
                  'T: a leader cancels their own time off');
reset role; select test.login('');
select test.ok(not exists (select 1 from public.holidays where person_id = test.id('p_abs_tl')), 'T: ... and its holiday goes');
select test.login('abs_proxy'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 40, app.london_today() + 41, %L)', test.id('abs_ph')),
                  'T: a newsletter editor books time off');
select test.ok((select approver_role = 'gsquad_coordinator' from public.absences where user_id = test.id('abs_proxy')),
               'T: ... for the G-Squad Coordinator to decide');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 60, app.london_today() + 62, %L)', test.id('ops')),
                  'T: the Resident Pastor books time off');
select test.ok((select status = 'approved' and approver_role = 'none' from public.absences where user_id = test.id('rp')),
               'T: ... recorded at once, with no one to approve');
reset role;

-- Acting: the Purpose Head is away today with abs_proxy as proxy.
select test.login('abs_ph'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today(), app.london_today() + 3, %L)', test.id('abs_proxy')),
                  'T: a Purpose Head books time off from today');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('select public.decide_absence((select id from public.absences where user_id = %L and status = %L), true)', test.id('abs_ph'), 'pending'),
                  'T: the Resident Pastor approves it');
reset role;
select test.login('abs_tl2'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 5, app.london_today() + 6, %L)', test.id('abs_dep2')),
                  'T: another Team Lead in that purpose books time off');
reset role;
select test.login('abs_proxy'); set role authenticated;
select test.ok((select count(*) = 1 from public.my_acting_for()), 'T: the proxy sees whom they are covering');
select test.ok((select app.is_project_approver_acting('unit', test.id('AbsT')) and not app.is_project_approver('unit', test.id('AbsT'))),
               'T: the proxy decides the purpose''s unit projects while covering');
select test.ok((select not app.is_purpose_head_of_unit(test.id('AbsT'))),
               'T: ... but gains no reading rights (one-to-ones, faith and safeguarding checks are unchanged)');
select test.throws(format('select public.decide_absence((select id from public.absences where user_id = %L), true)', test.id('abs_tl2')),
                   'P02: a proxy does not decide time off (that waits for the lead or the Resident Pastor)');
-- P01: never the proxy's own work. abs_proxy owns a unit project in the purpose they cover.
reset role; select test.login('');
insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, status, owner_user_id)
values (test.id('churchA'), 'unit', test.id('AbsT2'), 'Proxy''s own project', now() + interval '60 days', now() + interval '60 days 2 hours', 'submitted', test.id('abs_proxy')),
       (test.id('churchA'), 'unit', test.id('AbsT2'), 'Someone else''s project', now() + interval '61 days', now() + interval '61 days 2 hours', 'submitted', test.id('abs_tl2'));
insert into test.ids select 'prj_proxy_own', id from public.projects where name = 'Proxy''s own project';
insert into test.ids select 'prj_other', id from public.projects where name = 'Someone else''s project';
select test.login('abs_proxy'); set role authenticated;
select test.ok((select not app.can_approve_project_acting(test.id('prj_proxy_own'))), 'P01: a proxy cannot approve their own project');
select test.ok((select app.can_approve_project_acting(test.id('prj_other'))), 'P01: ... but can approve another leader''s in the purpose they cover');
select test.ok((select (public.project_readiness(test.id('prj_other'))->>'approving_as_proxy')::boolean
                       and not (public.project_readiness(test.id('prj_other'))->>'sees_safeguarding')::boolean),
               'P09: the screen knows it is a proxy decision, without the safeguarding notes');
reset role; select test.login('');
insert into public.event_safeguarding (project_id, church_id, notes) values (test.id('prj_other'), test.id('churchA'), 'Children present; two adults per room');
select test.login('abs_proxy'); set role authenticated;
select test.ok((select not app.can_approve_project_acting(test.id('prj_other'))),
               'P09: an event with safeguarding notes waits for its real approver');
reset role;
reset role;
select test.login('abs_ph'); set role authenticated;
select test.lives(format('select public.cancel_absence((select id from public.absences where user_id = %L and status = %L))', test.id('abs_ph'), 'approved'),
                  'T: the Purpose Head comes back early (cancels)');
reset role;
select test.login('abs_proxy'); set role authenticated;
select test.ok((select not app.is_project_approver_acting('unit', test.id('AbsT'))), 'T: the proxy''s acting rights end with the absence');
reset role;

-- P04 and P05: a hand-over ends when the absent leader's account is switched off, and the
-- Resident Pastor can end approved time off early.
select test.login('abs_ph'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 1, app.london_today() + 3, %L)', test.id('abs_proxy')),
                  'T: the Purpose Head books more time off');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('select public.decide_absence((select id from public.absences where user_id = %L and status = %L), true)', test.id('abs_ph'), 'pending'),
                  'T: ... approved');
reset role; select test.login('');
update public.absences set starts_on = app.london_today() where user_id = test.id('abs_ph') and status = 'approved';
select test.login('abs_proxy'); set role authenticated;
select test.ok((select count(*) = 1 from public.my_acting_for()), 'P04: the proxy covers while the account is on');
reset role; select test.login('');
update public.app_users set is_active = false where id = test.id('abs_ph');
select test.login('abs_proxy'); set role authenticated;
select test.ok((select count(*) = 0 from public.my_acting_for() ) and not app.acting_has_role('purpose_head'),
               'P04: switching off the absent leader''s account ends the hand-over');
reset role; select test.login('');
update public.app_users set is_active = true where id = test.id('abs_ph');
select test.login('ul_b'); set role authenticated;
select test.throws(format('select public.revoke_absence((select id from public.absences where user_id = %L and status = %L))', test.id('abs_ph'), 'approved'),
                   'P05: another leader cannot end someone''s time off');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('select public.revoke_absence((select id from public.absences where user_id = %L and status = %L))', test.id('abs_ph'), 'approved'),
                  'P05: the Resident Pastor can end approved time off early');
reset role;
select test.login('abs_proxy'); set role authenticated;
select test.ok((select not app.acting_has_role('purpose_head')), 'P05: ... and the hand-over ends');
reset role;

-- P03: only the roles held when approved pass over; a changed route is refused.
select test.login('abs_tl2'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 70, app.london_today() + 71, %L)', test.id('abs_dep2')),
                  'T: a Team Lead books time off');
reset role; select test.login('');
insert into public.role_assignments (church_id, user_id, role, purpose_id) values (test.id('churchA'), test.id('abs_tl2'), 'purpose_head', test.id('P2'));
select test.login('abs_ph'); set role authenticated;
select test.throws(format('select public.decide_absence((select id from public.absences where user_id = %L and status = %L), true)', test.id('abs_tl2'), 'pending'),
                   'P03: a booking whose route changed (now a Purpose Head) is not approved');
reset role; select test.login('');
update public.role_assignments set is_active = false where user_id = test.id('abs_tl2') and role = 'purpose_head';

-- P08: the proxy must hold a role; the Resident Pastor's proxy a senior one.
select test.login('abs_tl'); set role authenticated;
select test.throws(format('select public.request_absence(app.london_today() + 80, app.london_today() + 81, %L)', test.id('nobody')),
                   'P08: a leader without a role cannot be a proxy');
select test.throws(format('select public.request_absence(app.london_today() + 80, app.london_today() + 180, %L)', test.id('abs_dep')),
                   'P08: at most 91 days at a time');
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format('select public.request_absence(app.london_today() + 90, app.london_today() + 91, %L)', test.id('abs_proxy')),
                   'P08: the Resident Pastor''s proxy must hold a senior role');
reset role;

-- P06: a proxy for the G-Squad Coordinator approves a serving request (not only declines).
select test.login('coord'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today(), app.london_today() + 2, %L)', test.id('abs_proxy')),
                  'P06: the G-Squad Coordinator books time off from today');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('select public.decide_absence((select id from public.absences where user_id = %L and status = %L), true)', test.id('coord'), 'pending'),
                  'P06: ... approved');
reset role; select test.login('');
insert into public.people (church_id, first_name, surname, date_joined) values (test.id('churchA'), 'Serve', 'Request', current_date - 10);
insert into public.unit_memberships (church_id, person_id, unit_id, status)
select test.id('churchA'), id, test.id('AbsT'), 'pending_approval' from public.people where first_name = 'Serve' and surname = 'Request';
-- Test set-up only: make it a waiting request (the guard would approve a first team at once).
set session_replication_role = replica;
update public.unit_memberships m set status = 'pending_approval' from public.people p where p.id = m.person_id and p.first_name = 'Serve';
set session_replication_role = origin;
insert into test.ids select 'serve_req', m.id from public.unit_memberships m join public.people p on p.id = m.person_id where p.first_name = 'Serve';
select test.login('abs_proxy'); set role authenticated;
select test.lives(format('select public.decide_serving_approval(%L, %L, true)', 'team', test.id('serve_req')),
                  'P06: the proxy approves the request');
reset role; select test.login('');
select test.ok((select m.status = 'active' from public.unit_memberships m join public.people p on p.id = m.person_id where p.first_name = 'Serve'),
               'P06: ... and it is approved');
select test.ok(exists (select 1 from public.audit_log where action = 'acting_decision' and table_name = 'unit_memberships'),
               'P07: a decision made as a proxy is logged as such');
update public.absences set status = 'cancelled' where user_id = test.id('coord');

-- Everyone sees all; another church sees none; signed-out visitors nothing.
select test.login('ul_b'); set role authenticated;
select test.ok((select count(*) >= 4 from public.absence_list(app.london_today() - 1)), 'T: any leader sees everyone''s time off');
select test.ok((select bool_and(not can_decide) from public.absence_list(app.london_today() - 1)), 'T: ... but decides none of it');
reset role;
select test.login('b_ops'); set role authenticated;
select test.ok((select count(*) = 0 from public.absence_list(app.london_today() - 1)), 'T: another church sees none of it');
reset role;
select test.login('anon'); set role anon;
select test.throws($q$select count(*) from public.absences$q$, 'T: signed-out visitors see nothing');
select test.throws($q$select * from public.absence_counts()$q$, 'T: ... nor the counts');
reset role; select test.login('');

-- ---------- Role rules and the newsletter team (migration 51) -------------------------
-- (Earlier F01/M18 checks now give the Pastoral Lead role: TECi Coordinator is a Maturity role.)
reset role; select test.login('');
insert into public.purposes (church_id, name) values (test.id('churchA'), 'Maturity');
insert into test.ids select 'PM', id from public.purposes where name = 'Maturity';
insert into public.units (church_id, purpose_id, name, regular_monthly_need) values (test.id('churchA'), test.id('PM'), 'Media and newsletter', 0);
insert into test.ids select 'AM', id from public.units where name = 'Media and newsletter';
insert into public.role_assignments (church_id, user_id, role, purpose_id) values (test.id('churchA'), test.id('coord'), 'purpose_head', test.id('PM'));
insert into public.people (church_id, first_name, surname, date_joined) values (test.id('churchA'), 'Matty', 'Writer', current_date - 30);
insert into test.ids select 'p_mat', id from public.people where first_name = 'Matty';
insert into public.unit_memberships (church_id, person_id, unit_id, status) values (test.id('churchA'), test.id('p_mat'), test.id('AM'), 'active');
set session_replication_role = replica;
update public.unit_memberships set status = 'active' where person_id = test.id('p_mat');
update public.app_users set person_id = test.id('p_mat') where id = test.id('finance');
set session_replication_role = origin;
select test.ok((select app.maturity_purpose_ids(test.id('churchA')) = array[test.id('PM')]), 'R51: the Maturity Purpose is the one the G-Squad Coordinator heads');

-- Finance: the Resident Pastor's alone, and only to a Purpose Head.
select test.login('coord'); set role authenticated;
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('ph'), 'finance'),
                   'R51: the Coordinator cannot give the finance function');
reset role;
select test.login('rp'); set role authenticated;
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('editor'), 'finance'),
                   'R51: finance cannot go to someone who is not a Purpose Head');
select test.lives(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('ph'), 'finance'),
                  'R51: the Resident Pastor gives finance to a Purpose Head');
reset role;
select test.login('coord'); set role authenticated;
select test.throws(format('update public.role_assignments set is_active = false where user_id = %L and role = %L', test.id('ph'), 'purpose_head'),
                   'R51: their last Purpose Head role cannot go while they hold finance');
select test.throws(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('ph'), 'finance'),
                   'R51: nor can the Coordinator remove finance');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('ph'), 'finance'),
                  'R51: the Resident Pastor removes it');

-- TECi Coordinator and Newsletter Editor: Maturity members or the Maturity Purpose Head.
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('ul_a'), 'newsletter_editor'),
                   'R51: the Newsletter Editor role does not go to someone outside Maturity');
select test.lives(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('finance'), 'newsletter_editor'),
                  'R51: it goes to a member serving in a Maturity team');
reset role;

-- Their time off goes to the Maturity Purpose Head.
select test.login('teci'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 100, app.london_today() + 101, %L)', test.id('ph')),
                  'R51: the TECi Coordinator books time off');
reset role; select test.login('');
select test.ok((select approver_role = 'purpose_head' and approver_purpose_ids = array[test.id('PM')] from public.absences where user_id = test.id('teci')),
               'R51: ... routed to the Maturity Purpose Head');
select test.login('coord'); set role authenticated;
select test.lives(format('select public.decide_absence((select id from public.absences where user_id = %L), true)', test.id('teci')),
                  'R51: ... who approves it');
reset role;

-- The Operations Lead is the Deputy Resident Pastor.
select test.login('rp'); set role authenticated;
select test.ok((select is_my_deputy from public.absence_proxy_options() where user_id = test.id('ops')),
               'R51: the Operations Lead is suggested first as the Resident Pastor''s proxy');
reset role;
select test.login('pastoral'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 5, app.london_today() + 6, %L)', test.id('ph')),
                  'R51: the Pastoral Lead books time off (decided by the Resident Pastor)');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format('select public.decide_absence((select id from public.absences where user_id = %L), true)', test.id('pastoral')),
                   'R51: the Operations Lead cannot decide it while the Resident Pastor is here');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today(), app.london_today() + 7, %L)', test.id('ops')),
                  'R51: the Resident Pastor goes away');
reset role;
select test.login('ops'); set role authenticated;
select test.lives(format('select public.decide_absence((select id from public.absences where user_id = %L), true)', test.id('pastoral')),
                  'R51: ... and the Deputy Resident Pastor decides it');
reset role; select test.login('');
select test.ok(exists (select 1 from public.audit_log where action = 'absence_decided'
                       and (detail->>'as_deputy_resident_pastor')::boolean),
               'R51: ... recorded as the Deputy Resident Pastor''s decision');
select test.login('ops'); set role authenticated;
select test.throws(format('select public.decide_absence((select id from public.absences where user_id = %L and status = %L), true)', test.id('teci'), 'approved'),
                   'R51: the Deputy decides only what would go to the Resident Pastor');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('select public.cancel_absence((select id from public.absences where user_id = %L and status = %L and starts_on = app.london_today()))', test.id('rp'), 'approved'),
                  'R51: the Resident Pastor comes back');
reset role;

-- The newsletter team: named members, no access; kept by editors and the Coordinator.
select test.login('finance'); set role authenticated;
select test.ok((select count(*) = 1 from public.newsletter_member_search('Matt')), 'R51: an editor finds a serving member as they type');
select test.ok((select count(*) = 0 from public.newsletter_member_search('M')), 'R51: ... only from two letters');
select test.ok((select count(*) = 0 from public.newsletter_member_search('%%'))
               and (select count(*) = 0 from public.newsletter_member_search('__')), 'Q02: % and _ are letters, not wildcards');
select test.lives(format('select public.add_newsletter_team_member(%L, %L)', test.id('p_mat'), 'Photos'), 'R51: ... and adds them');
select test.throws(format('select public.add_newsletter_team_member(%L, %L)', test.id('p_mat'), 'Photos'), 'R51: not twice');
select test.throws('select app.maturity_purpose_ids()', 'Q04: the Maturity helper is internal');
select test.throws('select app.resident_pastor_away()', 'Q04: so is the Resident-Pastor-away helper');
select test.throws(format('select public.add_newsletter_team_member(%L, null)', test.id('p_abs_tl')), 'R51: only members serving in a team');
select test.throws('insert into public.newsletter_team (person_id) values (gen_random_uuid())', 'R51: no direct writes');
reset role;
select test.login('ops'); set role authenticated;
select test.ok((select count(*) = 1 and bool_and(still_serving) from public.newsletter_team_list()), 'R51: the Operations Lead sees the team');
select test.ok((select public.export_person(test.id('p_mat'))->'newsletter_team'->>'helps_with' = 'Photos'),
               'Q07: the team is in the subject-access export');

select test.throws(format('select public.add_newsletter_team_member(%L, null)', test.id('p1')), 'R51: ... but does not keep it');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 0 from public.newsletter_team_list()) and (select count(*) = 0 from public.newsletter_team)
               and (select count(*) = 0 from public.newsletter_member_search('Matt')), 'R51: a Team Lead sees none of it');
reset role;
select test.login('b_ops'); set role authenticated;
select test.ok((select count(*) = 0 from public.newsletter_team_list()), 'R51: another church sees none');
reset role; select test.login('');
update public.people set status = 'left', date_left = current_date where id = test.id('p_mat');
select test.ok(exists (select 1 from public.audit_log where action = 'newsletter_team_added' and record_id = test.id('p_mat')),
               'Q08: adding someone is logged with who');
select test.ok(not exists (select 1 from public.newsletter_team where person_id = test.id('p_mat')), 'R51: a member who leaves comes off the team');

-- The error a statement raises, or null (for checking which rule answered).
create or replace function test.error_of(stmt text) returns text language plpgsql as $$
begin execute stmt; return null; exception when others then return sqlerrm; end $$;
grant execute on function test.error_of(text) to authenticated;
-- Q03: someone who may not give roles gets the guard's refusal, not the Maturity rule's.
select test.login('ul_a'); set role authenticated;
select test.ok((select test.error_of(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('ul_b'), 'teci_coordinator'))
                 like 'Only the Resident Pastor or G-Squad Coordinator%'), 'Q03: the role guard answers first');
reset role; select test.login('');
-- Q06: the nightly tidy ends the Newsletter Editor role of someone no longer in Maturity.
update public.unit_memberships set status = 'ended', ended_on = current_date where person_id = test.id('p_mat');
select app.limited_roles_tidy();
select test.ok(not exists (select 1 from public.role_assignments where user_id = test.id('finance') and role = 'newsletter_editor' and is_active),
               'Q06: a Newsletter Editor who left Maturity loses the role overnight');

-- Q05 and Q09: the Deputy acts only while every Resident Pastor is away, never for another Operations Lead.
-- ul_b stands in for a second account holding the Resident Pastor role.
insert into test.ids values ('old_rp', test.id('ul_b'));
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('old_rp'), 'resident_pastor');
insert into public.absences (church_id, user_id, starts_on, ends_on, proxy_user_id, status, approver_role)
values (test.id('churchA'), test.id('old_rp'), app.london_today(), app.london_today() + 3, test.id('ops'), 'approved', 'none');
select test.login('pastoral'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 20, app.london_today() + 21, %L)', test.id('ph')),
                  'Q05: the Pastoral Lead books more time off');
reset role; select test.login('ops'); set role authenticated;
select test.throws(format('select public.decide_absence((select id from public.absences where user_id = %L and status = %L), true)', test.id('pastoral'), 'pending'),
                   'Q05: one Resident Pastor away while another is here: the Deputy does not decide');
reset role; select test.login('');
delete from public.absences where user_id = test.id('old_rp');
delete from public.role_assignments where user_id = test.id('old_rp') and role = 'resident_pastor';
update public.absences set status = 'cancelled' where user_id = test.id('pastoral') and status = 'pending';
insert into public.absences (church_id, user_id, starts_on, ends_on, proxy_user_id, status, approver_role)
values (test.id('churchA'), test.id('rp'), app.london_today(), app.london_today() + 1, test.id('pastoral'), 'approved', 'none');
-- (Q09, "a second Operations Lead", is retired: migration 56 allows only one at a time.)
select test.ok(test.err($q$insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('ph'), 'operations_lead')$q$)
               like 'There is already an Operations Lead%', 'M56: a second Operations Lead cannot be added, even by a system change');
-- Review 59: the database index holds even if the trigger is switched off (two grants at once).
alter table public.role_assignments disable trigger z1_one_holder_roles;
select test.ok(test.error_of($q$insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('ph'), 'operations_lead')$q$)
               like '%role_assignments_one_ops_lead%', 'M56: the unique index refuses a second Operations Lead on its own');
alter table public.role_assignments enable trigger z1_one_holder_roles;
update public.absences set status = 'cancelled' where user_id = test.id('rp') and status = 'approved' and starts_on >= app.london_today();

-- Tidy up for the checks below.
delete from public.role_assignments where user_id = test.id('coord') and role = 'purpose_head' and purpose_id = test.id('PM');

-- ---------- Linking a login to a member record (migration 52) ---------------------------
reset role; select test.login('');
insert into public.people (church_id, first_name, surname, date_joined) values
  (test.id('churchA'), 'Linky', 'Leader', current_date - 40), (test.id('churchA'), 'Gone', 'Member', current_date - 40);
insert into test.ids select 'p_link', id from public.people where first_name = 'Linky';
insert into test.ids select 'p_gone', id from public.people where first_name = 'Gone';
update public.people set status = 'left', date_left = current_date where id = test.id('p_gone');
update public.app_users set person_id = null where id in (test.id('ul_b'), test.id('editor'), test.id('rp'), test.id('ops'));

select test.login('ops'); set role authenticated;
select test.throws(format('update public.app_users set person_id = %L where id = %L', test.id('p_link'), test.id('ul_b')),
                   'L52: the Operations Lead no longer changes a login''s member link');
select test.lives(format('update public.app_users set display_name = %L where id = %L', 'Ul B', test.id('ul_b')),
                  'L52: ... but still renames accounts');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format('update public.app_users set person_id = %L where id = %L', test.id('p_link'), test.id('ul_b')),
                  'L52: the G-Squad Coordinator links a login to a member');
select test.throws(format('update public.app_users set person_id = %L where id = %L', test.id('p_link'), test.id('editor')),
                   'L52: one login per member');
select test.throws(format('update public.app_users set person_id = %L where id = %L', test.id('p_gone'), test.id('editor')),
                   'L52: not a member who has left');
select test.throws(format('update public.app_users set person_id = %L where id = %L', test.id('p_link'), test.id('rp')),
                   'L52: the Coordinator does not link the Resident Pastor''s login');
select test.throws(format('update public.app_users set person_id = %L where id = %L', test.id('p_gone'), test.id('coord')),
                   'L52: nobody changes their own link (K04)');
select test.throws(format('update public.app_users set person_id = null where id = %L', test.id('ul_b')),
                   'M53: a leader with roles cannot be left unlinked');
select test.lives(format('update public.app_users set person_id = (select id from public.people where first_name = %L and surname = %L) where id = %L',
                         'Leader', 'Ul_B', test.id('ul_b')),
                  'L52: the Coordinator changes a link');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('update public.app_users set person_id = %L where id = %L', test.id('p_link'), test.id('ops')),
                  'L52: the Resident Pastor links a login');
reset role;
-- R04: church isolation, proven with a role that could otherwise link (a Coordinator in church B).
reset role; select test.login('');
update public.role_assignments set is_active = false where user_id = test.id('b_ops') and role = 'operations_lead';
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchB'), test.id('b_ops'), 'gsquad_coordinator');
insert into public.people (church_id, first_name, surname, date_joined) values (test.id('churchB'), 'Other', 'Church', current_date - 5);
insert into test.ids select 'p_other_church', id from public.people where first_name = 'Other' and surname = 'Church';
select test.login('b_ops'); set role authenticated;
select test.lives(format('update public.app_users set person_id = null where id = %L', test.id('ops')),
                  'R04: another church''s Coordinator changes no rows (row-level security)');
reset role; select test.login('');
select test.ok((select person_id = test.id('p_link') from public.app_users where id = test.id('ops')), 'L52: ... the link is unchanged');
delete from public.role_assignments where user_id = test.id('b_ops') and role = 'gsquad_coordinator';
update public.role_assignments set is_active = true where user_id = test.id('b_ops') and role = 'operations_lead';
select test.login('rp'); set role authenticated;
select test.throws(format('update public.app_users set person_id = %L where id = %L', test.id('p_other_church'), test.id('ul_b')),
                   'R04: a member of another church cannot be linked');
reset role; select test.login('');
select test.throws(format('update public.app_users set person_id = %L where id = %L', test.id('p_link'), test.id('ul_b')),
                   'R04: one login per member holds even for the system (unique index)');
-- R01: anonymising a member linked to a login works for the Operations Lead, and clears the link.
update public.app_users set person_id = null where id = test.id('ops');
update public.app_users set person_id = test.id('p_link') where id = test.id('ul_b');
select test.login('ops'); set role authenticated;
select test.lives(format('select public.anonymise_person(%L)', test.id('p_link')), 'R01: the Operations Lead anonymises a member linked to a login');
reset role; select test.login('');
select test.ok((select person_id is null from public.app_users where id = test.id('ul_b')), 'R01: ... and the link is cleared');
-- R02: unlinking a TECi Coordinator who is in Maturity only through their member record is refused.
insert into public.purposes (church_id, name) values (test.id('churchA'), 'Maturity two');
insert into test.ids select 'PM2', id from public.purposes where name = 'Maturity two';
insert into public.units (church_id, purpose_id, name, regular_monthly_need) values (test.id('churchA'), test.id('PM2'), 'Teaching', 0);
insert into test.ids select 'AM2', id from public.units where name = 'Teaching';
insert into public.role_assignments (church_id, user_id, role, purpose_id) values (test.id('churchA'), test.id('coord'), 'purpose_head', test.id('PM2'));
insert into public.people (church_id, first_name, surname, date_joined) values (test.id('churchA'), 'Tess', 'Teacher', current_date - 50);
insert into test.ids select 'p_tess', id from public.people where first_name = 'Tess';
insert into public.unit_memberships (church_id, person_id, unit_id, status) values (test.id('churchA'), test.id('p_tess'), test.id('AM2'), 'active');
set session_replication_role = replica;
update public.unit_memberships set status = 'active' where person_id = test.id('p_tess');
set session_replication_role = origin;
update public.app_users set person_id = test.id('p_tess') where id = test.id('ul_b');
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('ul_b'), 'teci_coordinator');
select test.login('coord'); set role authenticated;
select test.throws(format('update public.app_users set person_id = null where id = %L', test.id('ul_b')),
                   'R02: a TECi Coordinator cannot be unlinked out of Maturity (remove the role first)');
reset role; select test.login('');
delete from public.role_assignments where user_id = test.id('ul_b') and role = 'teci_coordinator';
delete from public.role_assignments where user_id = test.id('coord') and purpose_id = test.id('PM2');
update public.app_users set person_id = null where id = test.id('ul_b');
select test.ok(exists (select 1 from public.audit_log where table_name = 'app_users' and record_id = test.id('ul_b')),
               'L52: link changes are audited');
update public.app_users set person_id = null where id = test.id('ops');

-- ---------- Migration 53: settling in, notices, leaders as members, restore approval, KYC type
-- 1. Settling in: a Team Lead unticks a step (the bug: 'record "old" has no field "ended_on"').
select test.login('ul_a'); set role authenticated;
delete from public.assimilation_steps where person_id = test.id('pN') and step = 'values_session';
select test.lives(format($q$insert into public.assimilation_steps (person_id, step) values (%L, 'values_session')$q$, test.id('pN')),
                  'M53: a Team Lead ticks a Settling-in step');
select test.lives(format($q$delete from public.assimilation_steps where person_id = %L and step = 'values_session'$q$, test.id('pN')),
                  'M53: ... and unticks it again');
reset role;

-- 2. Notices: a link change tells the Resident Pastor; only the audience reads its notices.
select test.ok(exists (select 1 from public.leader_notices where kind = 'member_linked' and audience = 'resident_pastor'
                       and subject_user = test.id('ul_b')),
               'M53: the Resident Pastor is told when a login is linked to a member');
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 0 from public.leader_notices), 'M53: a Team Lead reads no notices');
reset role;
select test.login('coord'); set role authenticated;
select test.ok((select count(*) = 0 from public.leader_notices), 'M53: nor does the Coordinator');
select test.throws('insert into public.leader_notices (church_id, audience, kind) values (app.current_church_id(), ''resident_pastor'', ''member_linked'')',
                   'M53: nobody writes a notice by hand');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('update public.leader_notices set seen_by = %L where kind = %L', test.id('rp'), 'member_linked'),
                  'M53: the Resident Pastor ticks a notice as seen');
select test.throws(format('update public.leader_notices set detail = %L where kind = %L', '{}', 'member_linked'),
                   'M53: ... and changes nothing else');
reset role;

-- 3. Every leader is a member.
reset role; select test.login('');
insert into auth.users (id, email) values (gen_random_uuid(), 'nomember@example.org');
insert into test.ids select 'nomember', id from auth.users where email = 'nomember@example.org';
select test.login('ops'); set role authenticated;
select test.lives(format('insert into public.app_users (id, display_name) values (%L, %L)', test.id('nomember'), 'No Member'),
                  'M53: a new leader''s account is added');
select test.throws(format('insert into public.role_assignments (user_id, role, unit_id) values ((select id from public.app_users where display_name = %L), %L, %L)',
                          'No Member', 'deputy_unit_lead', test.id('A2')),
                   'M53: no leader role until the login is linked to a member record');
reset role; select test.login('');
insert into auth.users (id, email) values (gen_random_uuid(), 'invited@example.org');
insert into test.ids select 'invited', id from auth.users where email = 'invited@example.org';
insert into public.people (church_id, first_name, surname, date_joined) values (test.id('churchA'), 'Ivy', 'Invited', current_date - 20);
insert into test.ids select 'p_ivy', id from public.people where first_name = 'Ivy';
select test.login('ops'); set role authenticated;
select test.lives(format('insert into public.app_users (id, display_name, person_id) values (%L, %L, %L)', test.id('invited'), 'Ivy', test.id('p_ivy')),
                  'M53: the Operations Lead invites a leader linked to their member record');
select test.lives(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)', test.id('invited'), 'deputy_unit_lead', test.id('A3')),
                  'M53: ... and gives their role');
select test.throws(format('update public.app_users set person_id = %L where id = %L', test.id('p_gone'), test.id('invited')),
                   'M53: the Operations Lead still does not change an existing link');
reset role;
select test.ok(exists (select 1 from public.leader_notices where kind = 'member_linked' and subject_user = test.id('invited') and (detail->>'invited')::boolean),
               'M53: the Resident Pastor is told who was invited and linked');
select test.login('coord'); set role authenticated;
select test.ok(not exists (select 1 from public.unlinked_leaders() where user_id = test.id('pastoral')), 'M53: a linked leader is not listed as unlinked');
update public.church_settings set newsletter_live = false;
reset role; select test.login('');
update public.app_users set person_id = null where id = test.id('pastoral');
select test.login('coord'); set role authenticated;
select test.ok(exists (select 1 from public.unlinked_leaders() where user_id = test.id('pastoral')), 'M53: an unlinked leader is listed on Leaders');
select test.throws('update public.church_settings set newsletter_live = true',
                   'M53: sending to members is not switched on while a leader is unlinked');
reset role; select test.login('');
update public.app_users set person_id = (select id from public.people where first_name = 'Leader' and surname = 'Pastoral') where id = test.id('pastoral');

-- 4. Restore needs both the Resident Pastor and the Operations Lead.
select test.login('coord'); set role authenticated;
select test.throws($q$select public.restore_service_attendance('[]'::jsonb)$q$, 'M53: the one-step restore is closed');
select test.throws($q$select public.request_attendance_restore('[{"service_date":"x","section":"service_experience"}]'::jsonb)$q$,
                   'M53: a bad backup is refused at the request');
select test.lives($q$select public.request_attendance_restore('[{"service_date":"2026-01-04","section":"service_experience","males":10,"females":12,"infants":1,"cars":5}]'::jsonb, '2026-12-04')$q$,
                  'M53: the Coordinator asks for a restore');
select test.throws($q$select public.request_attendance_restore('[]'::jsonb)$q$, 'M53: only one waiting at a time');
select test.throws(format('select public.decide_attendance_restore((select id from public.attendance_restore_requests where status = %L), true)', 'pending'),
                   'M53: the Coordinator does not approve');
reset role;
select test.ok((select count(*) = 2 from public.leader_notices where kind = 'restore_requested'),
               'M53: the Resident Pastor and the Operations Lead are both told');
select test.login('ops'); set role authenticated;
select test.ok((select public.decide_attendance_restore((select id from public.attendance_restore_requests where status = 'pending'), true) = 'approved'),
               'M53: the Operations Lead approves; it waits for the Resident Pastor');
select test.throws(format('select public.decide_attendance_restore((select id from public.attendance_restore_requests where status = %L), true)', 'pending'),
                   'M53: not twice');
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select public.decide_attendance_restore((select id from public.attendance_restore_requests where status = 'pending'), true) = 'applied'),
               'M53: the Resident Pastor approves and the restore runs');
reset role; select test.login('');
select test.ok((select count(*) = 1 from public.service_attendance where church_id = test.id('churchA'))
               and (select rows = '[]'::jsonb and applied_count = 1 from public.attendance_restore_requests where status = 'applied'),
               'M53: the backup replaced the records, and the stored copy is cleared');
select test.ok((select count(*) = 2 from public.leader_notices where kind = 'restore_applied'), 'M53: both are told it ran');
select test.login('ops'); set role authenticated;
select test.lives($q$select public.request_attendance_restore('[]'::jsonb)$q$, 'M53: the Operations Lead asks (their request is their approval)');
select test.throws(format('select public.decide_attendance_restore((select id from public.attendance_restore_requests where status = %L), true)', 'pending'),
                   'M53: ... and cannot approve it again');
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select public.decide_attendance_restore((select id from public.attendance_restore_requests where status = 'pending'), false) = 'declined'),
               'M53: the Resident Pastor declines');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 0 from public.attendance_restore_requests), 'M53: a Team Lead sees no restore requests');
reset role;

-- 5. KYC is TECi Stage 1: one built-in type, which nobody marks, renames or deletes.
select test.ok((select count(*) = 1 from public.project_types where church_id = test.id('churchA') and is_builtin and is_teci_kyc),
               'M53: each church has the built-in KYC event type');
select test.login('ops'); set role authenticated;
select test.throws($q$insert into public.project_types (name, default_level, is_teci_kyc) values ('My KYC', 'church', true)$q$,
                   'M53: nobody marks a type as KYC');
select test.throws($q$update public.project_types set name = 'Renamed' where is_builtin$q$, 'M53: the built-in type is not renamed');
select test.throws($q$update public.project_types set is_active = false where is_builtin$q$, 'M53: nor switched off');
select test.throws($q$delete from public.project_types where is_builtin$q$, 'M53: nor deleted');
reset role;

-- ---------- Security review 56 fixes (migration 53) --------------------------------------
reset role; select test.login('');
-- S02: one older record at a time, and the Resident Pastor and Operations Lead are told.
insert into public.service_attendance (church_id, service_date, section, males, females, infants, cars) values
  (test.id('churchA'), current_date - 40, 'service_experience', 1, 1, 0, 0),
  (test.id('churchA'), current_date - 47, 'service_experience', 1, 1, 0, 0);
select test.login('ops'); set role authenticated;
select test.throws(format('delete from public.service_attendance where service_date in (%L, %L)', current_date - 40, current_date - 47),
                   'S02: older records are not wiped in one go');
select test.lives(format('delete from public.service_attendance where service_date = %L', current_date - 40),
                  'S02: one older wrong record can still be removed');
reset role;
select test.ok((select count(*) = 2 from public.leader_notices where kind = 'attendance_deleted'
                and (detail->>'service_date')::date = current_date - 40),
               'S02: the Resident Pastor and the Operations Lead are told');
-- S03: re-scoping a role needs a linked member; a leader's member record stays active.
update public.app_users set person_id = null where id = test.id('ul_b');
select test.login('coord'); set role authenticated;
select test.throws(format('update public.role_assignments set role = %L, unit_id = null where user_id = %L and is_active and role = %L',
                          'pastoral_lead', test.id('ul_b'), 'deputy_unit_lead'),
                   'S03: an unlinked leader''s role is not changed into another');
reset role; select test.login('');
update public.app_users set person_id = (select id from public.people where first_name = 'Leader' and surname = 'Ul_B') where id = test.id('ul_b');
select test.login('coord'); set role authenticated;
select test.throws(format('update public.people set status = %L where id = (select person_id from public.app_users where id = %L)', 'paused', test.id('ul_a')),
                   'S03: a leader''s member record is not paused while they hold roles');
reset role;
-- S10: switching back on an unlinked account with roles is refused.
reset role; select test.login('');
update public.app_users set is_active = false, person_id = null where id = test.id('ul_b');
select test.login('coord'); set role authenticated;
select test.throws(format('update public.app_users set is_active = true where id = %L', test.id('ul_b')),
                   'S10: an unlinked leader''s account is not switched back on');
reset role; select test.login('');
update public.app_users set is_active = true, person_id = (select id from public.people where first_name = 'Leader' and surname = 'Ul_B') where id = test.id('ul_b');
-- S06 and S07: bad backups are refused at the request.
select test.login('coord'); set role authenticated;
select test.throws($q$select public.request_attendance_restore('[{"service_date":"2026-01-04","section":"service_experience","males":1,"females":1,"infants":0,"cars":0,"padding":"x"}]'::jsonb)$q$,
                   'S06: a row with extra fields is refused');
select test.throws(format($q$select public.request_attendance_restore('[{"service_date":"%s","section":"service_experience","males":1,"females":1,"infants":0,"cars":0}]'::jsonb)$q$, current_date + 3),
                   'S07: a future date is refused');
select test.throws($q$select public.request_attendance_restore('[{"service_date":"2026-01-04","section":"service_experience","males":1,"females":1,"infants":0,"cars":0},{"service_date":"2026-01-04","section":"service_experience","males":2,"females":2,"infants":0,"cars":0}]'::jsonb)$q$,
                   'S07: a repeated date and section is refused');
select test.throws($q$select public.request_attendance_restore('[{"service_date":"2026-01-04","section":"service_experience","males":1,"females":1}]'::jsonb)$q$,
                   'S07: a row that breaks the table''s own rules is refused');
select test.lives($q$select public.request_attendance_restore('[{"service_date":"2026-01-04","section":"service_experience","males":1,"females":1,"infants":0,"cars":0},{"service_date":"2026-02-01","section":"service_experience","males":1,"females":1,"infants":0,"cars":0}]'::jsonb)$q$,
                  'S07: a good backup is asked for');
select test.ok((select first_date = '2026-01-04' and last_date = '2026-02-01' from public.attendance_restore_requests where status = 'pending'),
               'S07: approvers see its date range');
reset role;
-- S04: a lapsed request drops its stored backup.
reset role; select test.login('');
update public.attendance_restore_requests set created_at = now() - interval '8 days' where status = 'pending';
select app.restore_requests_tidy();
select test.ok(not exists (select 1 from public.attendance_restore_requests where rows <> '[]'::jsonb and status not in ('pending','applying')),
               'S04: no ended request keeps a stored backup');
-- S05: anonymising a leader-member takes their name out of notices.
select test.ok(exists (select 1 from public.leader_notices where detail->>'member_id' = test.id('p_ivy')::text), 'S05: (a notice names Ivy)');
select test.login('ops'); set role authenticated;
select test.lives(format('select public.anonymise_person(%L)', test.id('p_ivy')), 'S05: the Operations Lead anonymises a leader-member');
reset role; select test.login('');
select test.ok(not exists (select 1 from public.leader_notices where detail->>'member' like 'Ivy%'),
               'S05: their name is gone from the notices');

-- ---------- Migration 54: editing leader details, deletion requests -------------------
reset role; select test.login('');
insert into public.people (church_id, first_name, surname, date_joined) values
  (test.id('churchA'), 'Del', 'OneTeam', current_date - 90), (test.id('churchA'), 'Del', 'TwoTeams', current_date - 90);
insert into test.ids select 'p_del1', id from public.people where first_name = 'Del' and surname = 'OneTeam';
insert into test.ids select 'p_del2', id from public.people where first_name = 'Del' and surname = 'TwoTeams';
insert into public.unit_memberships (church_id, person_id, unit_id, status) values
  (test.id('churchA'), test.id('p_del1'), test.id('A1'), 'active'),
  (test.id('churchA'), test.id('p_del2'), test.id('A1'), 'active'),
  (test.id('churchA'), test.id('p_del2'), test.id('A2'), 'active');
set session_replication_role = replica;
update public.unit_memberships set status = 'active' where person_id in (test.id('p_del1'), test.id('p_del2'));
set session_replication_role = origin;

-- 1. A leader edits their own display name, but nothing else on their account.
select test.login('ul_a'); set role authenticated;
select test.lives(format('update public.app_users set display_name = %L where id = %L', 'Ul A (Production)', test.id('ul_a')),
                  'M54: a leader changes their own display name');
select test.lives(format('update public.app_users set display_name = %L where id = %L', 'Other', test.id('ul_b')),
                  'M54: another leader''s name: no rows change (row-level security)');
reset role; select test.login('');
select test.ok((select display_name = 'Ul B' from public.app_users where id = test.id('ul_b')), 'M54: ... which is unchanged');
select test.login('ul_a'); set role authenticated;
select test.lives(format('select public.set_leader_contact(%L, %L, array[%L])', test.id('ul_a'), 'ula@example.org', '+447700900111'),
                  'M54: a leader changes their own contact details');
select test.ok((select email = 'ula@example.org' from public.leader_contact(test.id('ul_a'))), 'M54: ... and reads them back');
select test.throws(format('select public.set_leader_contact(%L, %L, null)', test.id('ul_b'), 'x@example.org'),
                   'M54: ... but not another leader''s');
select test.ok((select count(*) = 0 from public.leader_contact(test.id('ul_b'))), 'M54: ... nor reads them');
select test.ok(not public.can_change_signin_email(test.id('ul_b')), 'M54: a Team Lead does not change sign-in emails');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format('select public.set_leader_contact(%L, %L, null)', test.id('ul_b'), 'ulb@example.org'),
                  'M54: the Coordinator changes a leader''s contact details');
select test.throws(format('select public.set_leader_contact(%L, %L, null)', test.id('rp'), 'rp@example.org'),
                   'M54: ... not the Resident Pastor''s');
select test.ok(public.can_change_signin_email(test.id('ul_b')), 'M54: the Coordinator may change a Team Lead''s sign-in email');
select test.ok(not public.can_change_signin_email(test.id('ops')) and not public.can_change_signin_email(test.id('coord')),
               'M54: ... never a senior leader''s or their own');
-- T01: the Coordinator only asks; the Resident Pastor approves before any link is sent.
select test.lives(format('select public.request_signin_email_change(%L, %L)', test.id('ul_b'), 'new-ulb@example.org'),
                  'T01: the Coordinator asks to change a Team Lead''s sign-in email');
select test.throws(format('select public.claim_signin_email_change((select id from public.signin_email_requests where user_id = %L))', test.id('ul_b')),
                   'T01: the Coordinator cannot approve it');
select test.throws('select new_email from public.signin_email_requests', 'T01: nobody reads the new address in the app');
reset role;
select test.ok((select count(*) = 2 from public.leader_notices where kind = 'signin_email_requested' and subject_user = test.id('ul_b')
                and audience in ('operations_lead', 'resident_pastor')),
               'M55: the Deputy Resident Pastor and the Resident Pastor are both told');
select test.login('rp'); set role authenticated;
select test.throws(format('select public.claim_signin_email_change((select id from public.signin_email_requests where user_id = %L))', test.id('ul_b')),
                   'M55: the Resident Pastor does not approve it (the Deputy does)');
reset role;
select test.login('ops'); set role authenticated;
select test.ok((select new_email = 'new-ulb@example.org' from public.claim_signin_email_change((select id from public.signin_email_requests where user_id = test.id('ul_b')))),
               'M55: the Deputy Resident Pastor (Operations Lead) approves (the function then sends the link)');
select test.lives(format('select public.finish_signin_email_change((select id from public.signin_email_requests where user_id = %L), true)', test.id('ul_b')),
                  'T01: ... and it is marked sent');
reset role; select test.login('');
select test.ok(exists (select 1 from public.leader_notices where kind = 'signin_email_changed' and audience = 'resident_pastor' and subject_user = test.id('ul_b')),
               'M55: the Resident Pastor is told it was approved and sent');
select test.ok((select status = 'sent' and new_email is null from public.signin_email_requests where user_id = test.id('ul_b')),
               'T01: the address is not kept once sent');
select test.login('coord'); set role authenticated;
select test.lives(format('select public.request_signin_email_change(%L, %L)', test.id('ul_b'), 'again@example.org'), 'T07: a second ask this week');
reset role;
select test.login('ops'); set role authenticated;
-- U02: "approved and sent" is recorded only for a request being sent.
select test.throws(format('select public.finish_signin_email_change((select id from public.signin_email_requests where user_id = %L and status = %L), true)', test.id('ul_b'), 'pending'),
                   'U02: a waiting request cannot be marked sent');
select test.throws('select public.finish_signin_email_change(gen_random_uuid(), true)', 'U02: nor a made-up one');
reset role;
-- U04: the Resident Pastor may decline (a veto).
select test.login('rp'); set role authenticated;
select test.lives(format('select public.decline_signin_email_change((select id from public.signin_email_requests where user_id = %L and status = %L))', test.id('ul_b'), 'pending'),
                  'U04: the Resident Pastor declines one (a veto)');
reset role;
select test.login('coord'); set role authenticated;
select test.throws(format('select public.request_signin_email_change(%L, %L)', test.id('ul_b'), 'third@example.org'),
                   'T07: not a third time in a week');
reset role;
-- T06: no two leaders share a name.
select test.login('ul_a'); set role authenticated;
select test.throws(format('update public.app_users set display_name = %L where id = %L', 'rp', test.id('ul_a')),
                   'T06: a leader cannot take another leader''s name');
reset role;

-- 2. Deleting a member: asked by a Team Lead or the Coordinator, approved by the Operations Lead.
select test.login('ul_a'); set role authenticated;
select test.throws(format('select public.request_member_deletion(%L)', test.id('p_del2')),
                   'M54: a Team Lead cannot ask for a member who also serves in another team');
select test.lives(format('select public.request_member_deletion(%L, %L)', test.id('p_del1'), 'Moved away'),
                  'M54: a Team Lead asks to delete a member of their own team');
select test.throws(format('select public.request_member_deletion(%L)', test.id('p_del1')), 'M54: not twice');
select test.throws(format('select public.request_leader_deletion(%L)', test.id('ul_b')), 'M54: a Team Lead does not ask to delete a leader');
select test.throws(format('select public.request_member_deletion(%L)', (select person_id from public.app_users where id = test.id('ul_b'))),
                   'M54: a leader-member is deleted as a leader first');
reset role;
select test.ok(exists (select 1 from public.leader_notices where kind = 'deletion_requested' and audience = 'operations_lead'),
               'M54: the Operations Lead is told');
select test.login('coord'); set role authenticated;
select test.throws(format('select public.decide_deletion((select id from public.deletion_requests where person_id = %L), true)', test.id('p_del1')),
                   'M54: the Coordinator does not approve');
reset role;
select test.login('ops'); set role authenticated;
select test.ok((select public.decide_deletion((select id from public.deletion_requests where person_id = test.id('p_del1')), true) = 'applied'),
               'M54: the Operations Lead approves and the member is anonymised');
reset role; select test.login('');
select test.ok((select anonymised_at is not null and first_name <> 'Del' from public.people where id = test.id('p_del1')),
               'M54: ... their name is gone');
select test.ok((select subject_name is null and reason is null from public.deletion_requests where person_id = test.id('p_del1')),
               'M54: ... and the request keeps no name or reason (T03)');

-- 3. Deleting a leader: asked by the Coordinator, approved by the Operations Lead, finished
-- with the service key; the Resident Pastor is told.
select test.login('coord'); set role authenticated;
select test.throws(format('select public.request_leader_deletion(%L)', test.id('rp')), 'M54: not the Resident Pastor''s login');
select test.lives(format('select public.request_leader_deletion(%L, %L)', test.id('ul_c'), 'Stepped down'),
                  'M54: the Coordinator asks to delete a leader');
reset role;
select test.ok((select count(*) = 2 from public.leader_notices where kind = 'deletion_requested' and subject_user = test.id('ul_c')
                and audience in ('operations_lead', 'resident_pastor')),
               'M54: the Operations Lead and the Resident Pastor are both told of the request');
select test.login('ops'); set role authenticated;
select test.ok((select public.decide_deletion((select id from public.deletion_requests where user_id = test.id('ul_c') and status = 'pending'), true) = 'approved'),
               'M54: the Operations Lead approves');
select test.throws(format('select app.finish_leader_deletion((select id from public.deletion_requests where user_id = %L))', test.id('ul_c')),
                   'M54: only the service key finishes it');
select test.throws(format('select public.finish_leader_deletion((select id from public.deletion_requests where user_id = %L))', test.id('ul_c')),
                   'M54: ... nor through the API');
reset role; select test.login('');
select app.finish_leader_deletion((select id from public.deletion_requests where user_id = test.id('ul_c') and status = 'approved'));
select test.ok((select not is_active from public.app_users where id = test.id('ul_c'))
               and not exists (select 1 from public.role_assignments where user_id = test.id('ul_c') and is_active),
               'M54: their roles end and their account is switched off');
select test.ok(exists (select 1 from public.leader_notices where kind = 'leader_deleted' and audience = 'resident_pastor' and subject_user = test.id('ul_c')),
               'M54: the Resident Pastor is told');
select test.ok((select p.status = 'active' from public.app_users u join public.people p on p.id = u.person_id where u.id = test.id('ul_c')),
               'M54: they stay a G-Squad member');
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 1 from public.deletion_requests), 'M54: a Team Lead sees only their own requests');
reset role;
-- T04: approval re-checks; T05: an approval not finished by the function is finished by the job.
select test.login('coord'); set role authenticated;
select test.lives(format('select public.request_leader_deletion(%L)', test.id('ops')), 'T04: (asked to delete the only Operations Lead)');
select test.lives(format('select public.request_leader_deletion(%L)', test.id('ph')), 'T05: (asked to delete the Purpose Head)');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format('select public.decide_deletion((select id from public.deletion_requests where user_id = %L and status = %L), true)', test.id('ops'), 'pending'),
                   'T04: the Operations Lead does not approve deleting themselves');
select test.ok((select public.decide_deletion((select id from public.deletion_requests where user_id = test.id('ph') and status = 'pending'), true) = 'approved'),
               'T05: approved directly, not through the function');
reset role; select test.login('');
update public.deletion_requests set decided_at = now() - interval '20 minutes' where user_id = test.id('ph') and status = 'approved';
select app.deletion_requests_tidy();
select test.ok((select status = 'applied' from public.deletion_requests where user_id = test.id('ph') order by created_at desc limit 1)
               and not exists (select 1 from public.role_assignments where user_id = test.id('ph') and is_active),
               'T05: the scheduled job finishes it');

-- =====================================================================================
-- Migration 57 (4 Dec 2026): units fill their own Sunday needs; member leaders on the grid;
-- service times; order-of-service templates; feedback marked done.
-- =====================================================================================
reset role; select test.login('');
insert into test.ids select 'm57_grid', id from public.service_grids where project_id = test.id('rota') order by service_date limit 1;
-- Units and roles this Sunday needs: the Team Lead (or Deputy) adds their own unit's needs only.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.team_demand (project_id, unit_id, on_date, slots_needed)
                            select %L, %L, service_date, 2 from public.service_grids where id = %L$q$,
                         test.id('rota'), test.id('A1'), test.id('m57_grid')),
                  'M57: a Team Lead adds their own unit''s needs for a Sunday');
select test.throws(format($q$insert into public.team_demand (project_id, unit_id, on_date, slots_needed)
                             select %L, %L, service_date, 2 from public.service_grids where id = %L$q$,
                          test.id('rota'), test.id('A2'), test.id('m57_grid')),
                   'M57: ... but not another unit''s');
select test.ok(test.err(format($q$update public.team_demand set unit_id = %L where project_id = %L and unit_id = %L and slots_needed = 2$q$,
                               test.id('A2'), test.id('rota'), test.id('A1'))) like 'Only the number of people or the role can change%',
               'M57: ... nor move a need to another unit');
with u as (update public.team_demand set slots_needed = 3
           where project_id = test.id('rota') and unit_id = test.id('A1') and slots_needed = 2 returning 1)
select test.ok(count(*) = 1, 'M57: ... and changes the number of people') from u;
reset role;
select test.login('ul_b'); set role authenticated;
with u as (delete from public.team_demand where project_id = test.id('rota') and unit_id = test.id('A1') and slots_needed = 3 returning 1)
select test.ok(count(*) = 1, 'M57: the unit''s Deputy may remove it') from u;
reset role;
select test.login('ops'); set role authenticated;
select test.lives(format($q$insert into public.team_demand (project_id, unit_id, on_date, slots_needed)
                            select %L, %L, service_date, 1 from public.service_grids where id = %L$q$,
                         test.id('rota'), test.id('A2'), test.id('m57_grid')),
                  'M57: the Operations Lead still adjusts any unit''s needs');
-- A member leading a segment: everyone reading the grid sees the name, nothing more.
select test.lives(format($q$insert into public.service_segments (grid_id, position, title, starts_at, duration_minutes, led_by_person_id)
                            values (%L, 150, 'Welcome', '10:00', 5, %L)$q$, test.id('m57_grid'), test.id('p4')),
                  'M57: the Operations Lead names a member to lead a segment');
select test.throws(format($q$insert into public.service_segments (grid_id, position, title, starts_at, duration_minutes, led_by_person_id)
                             values (%L, 151, 'Notices', '10:05', 5, %L)$q$, test.id('m57_grid'), test.id('p1')),
                   'M57: ... but never an anonymised one (review 61 X01)');
-- (A segment that named someone before they were anonymised: made here as a system change.)
reset role; select test.login('');
insert into public.service_segments (grid_id, church_id, position, title, starts_at, duration_minutes, led_by_person_id)
values (test.id('m57_grid'), test.id('churchA'), 151, 'Notices', '10:05', 5, test.id('p1'));
select test.login('ops'); set role authenticated;
reset role;
select test.login('ul_b'); set role authenticated;
select test.ok((select name <> '' from public.grid_segment_leaders(test.id('m57_grid')) where person_id = test.id('p4')),
               'M57: a leader reading the grid sees the member''s name');
select test.ok((select name is null from public.grid_segment_leaders(test.id('m57_grid')) where person_id = test.id('p1')),
               'M57: ... never an anonymised member''s');
select test.ok(app.segment_leader_name(test.id('p2')) is null, 'M57: ... but not the name of someone who leads no segment');
reset role;
-- Service times: the Operations Lead only, after the service, with sensible times.
select test.login('ops'); set role authenticated;
select test.lives($q$insert into public.service_timings (service_date, actual_start, actual_end, recorded_by)
                     values ((app.london_today() - (extract(isodow from app.london_today())::int % 7)), '10:32', '12:41', null)$q$,
                  'M57: the Operations Lead records the actual start and end');
select test.ok((select recorded_by = test.id('ops') from public.service_timings where service_date = (app.london_today() - (extract(isodow from app.london_today())::int % 7))),
               'M57: ... and the database records who did');
select test.throws($q$insert into public.service_timings (service_date, actual_start, actual_end) values ((app.london_today() - (extract(isodow from app.london_today())::int % 7)) + 7, '10:30', '12:30')$q$,
                   'M57: not for a Sunday still to come');
select test.throws($q$insert into public.service_timings (service_date, actual_start, actual_end) values ((app.london_today() - (extract(isodow from app.london_today())::int % 7)) - 7, '12:30', '10:30')$q$,
                   'M57: not an end before the start');
reset role;
select test.login('coord'); set role authenticated;
select test.throws($q$insert into public.service_timings (service_date, actual_start, actual_end) values ((app.london_today() - (extract(isodow from app.london_today())::int % 7)) - 7, '10:30', '12:30')$q$,
                   'M57: the Coordinator does not record service times');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 1 from public.service_timings), 'M57: every leader reads the times');
-- Templates: the Operations Lead or Coordinator saves; anyone reads.
select test.throws(format('select public.save_grid_as_template(%L, %L)', test.id('m57_grid'), 'Team Lead''s'),
                   'M57: a Team Lead cannot save a template');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format('select public.save_grid_as_template(%L, %L)', test.id('m57_grid'), 'Regular Sunday'),
                  'M57: the Coordinator saves a grid as a template');
select test.throws(format('select public.save_grid_as_template(%L, %L)', test.id('m57_grid'), 'Regular Sunday'),
                   'M57: ... names are unique');
select test.ok((select count(*) from public.service_template_segments ts join public.service_templates t on t.id = ts.template_id where t.name = 'Regular Sunday')
               = (select count(*) from public.service_segments where grid_id = test.id('m57_grid')),
               'M57: every segment is copied');
select test.ok(not exists (select 1 from public.service_template_segments where led_by_text = (select first_name from public.people where id = test.id('p4'))),
               'M57: ... but no member''s name: a member-led segment says "[name to add]"');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 1 from public.service_templates where name = 'Regular Sunday'), 'M57: anyone building a grid sees the templates');
with u as (delete from public.service_templates returning 1) select test.ok(count(*) = 0, 'M57: ... but cannot remove them') from u;
reset role;
-- Feedback marked done with a note of the fix; who and when come from the database.
select test.login('coord'); set role authenticated;
with u as (update public.app_feedback set status = 'done', fix_note = 'Fixed in PR 64'
           where body = 'Suggestion number 2' returning done_by, done_at)
select test.ok(count(*) = 1 and bool_and(done_by = test.id('coord') and done_at is not null), 'M57: the Coordinator marks feedback done') from u;
select test.throws($q$update public.app_feedback set body = 'Changed body text' where body = 'Suggestion number 3'$q$,
                   'M57: ... but cannot change what was said');
with u as (update public.app_feedback set status = 'open' where body = 'Suggestion number 2' returning done_by, fix_note)
select test.ok(count(*) = 1 and bool_and(done_by is null and fix_note is null), 'M57: opening it again clears who closed it and the note (X07)') from u;
reset role;
select test.login('ul_b'); set role authenticated;
with u as (update public.app_feedback set status = 'done' returning 1) select test.ok(count(*) = 0, 'M57: other leaders cannot mark feedback done') from u;
reset role;

-- Security review 61.
-- X04: service times are for Sundays only.
select test.login('ops'); set role authenticated;
select test.throws($q$insert into public.service_timings (service_date, actual_start, actual_end) values ((app.london_today() - (extract(isodow from app.london_today())::int % 7)) - 4, '10:30', '12:30')$q$,
                   'X04: not a weekday');
reset role;
-- X01: naming a member needs read access to them (an event owner cannot learn anyone's name).
-- (Someone ul_a cannot read, found as the system with ul_a's identity, so row-level security does not hide the search.)
select test.login('ul_a');
insert into test.ids select 'x01_person', p.id from public.people p
 where p.church_id = test.id('churchA') and p.status = 'active' and p.anonymised_at is null and not app.can_read_person(p.id)
 order by p.created_at limit 1;
set role authenticated;
select test.ok(test.err(format($q$insert into public.service_segments (grid_id, position, title, starts_at, duration_minutes, led_by_person_id)
                                  select g.id, 190, 'Probe', '10:00', 5, %L from public.service_grids g join public.projects p on p.id = g.project_id
                                  where p.name = 'Production training' limit 1$q$,
                               test.id('x01_person'))) like 'Choose an active member you can see%',
               'X01: an event owner cannot name someone they cannot see');
-- X02, X03: the unit route never changes hours, never moves a need, never removes a booked one.
reset role; select test.login('ul_b'); set role authenticated;
select test.ok(test.err(format($q$update public.team_demand set hours = 0.5 where project_id = %L and unit_id = %L$q$, test.id('rota'), test.id('A1')))
               like 'Only the number of people or the role can change%', 'X02: a Deputy cannot change the hours people give');
select test.ok(test.err(format($q$insert into public.team_demand (project_id, unit_id, on_date, slots_needed, hours)
                                  select %L, %L, service_date, 1, 0.5 from public.service_grids where id = %L$q$,
                               test.id('rota'), test.id('A1'), test.id('m57_grid'))) like 'The hours each person gives%',
               'X02: ... nor set them on a new need');
select test.ok(test.err(format($q$update public.team_demand set on_date = on_date + 7 where project_id = %L and unit_id = %L$q$, test.id('rota'), test.id('A1')))
               like 'Only the number of people or the role can change%', 'X03: ... nor move a need to another day');
reset role; select test.login('');
insert into public.assignments (church_id, project_id, person_id, unit_id, serve_date)
select test.id('churchA'), test.id('rota'), test.id('p4'), test.id('A1'), d.on_date
from public.team_demand d where d.project_id = test.id('rota') and d.unit_id = test.id('A1')
  and not exists (select 1 from public.assignments a where a.project_id = d.project_id and a.unit_id = d.unit_id and a.serve_date = d.on_date and a.status = 'planned')
order by d.on_date limit 1;
select test.login('ul_a'); set role authenticated;
select test.ok(test.err(format($q$delete from public.team_demand d where d.project_id = %L and d.unit_id = %L
                                  and exists (select 1 from public.assignments a where a.project_id = d.project_id and a.unit_id = d.unit_id
                                              and a.serve_date = d.on_date and a.status = 'planned')$q$, test.id('rota'), test.id('A1')))
               like 'People are already booked for this%', 'X03: a need with people booked cannot be removed by the unit');
reset role;

-- Migration 58 (Paul, 4 Dec 2026): every leader is a member of the Leadership team, led by
-- the Resident Pastor. The team is kept by the database and is not a serving team.
reset role; select test.login('');
insert into test.ids select 'lt_a', u.id from public.units u where u.church_id = test.id('churchA') and u.is_leadership;
select test.ok((select count(*) from public.units where is_leadership) = (select count(*) from public.churches)
               and test.id('lt_a') is not null, 'M58: every church has one Leadership team');
select test.ok((select purpose_id is null and is_active and regular_monthly_need = 0 from public.units where id = test.id('lt_a')),
               'M58: ... with no purpose, active, needing no regular volunteers');
select test.ok(not exists (select 1 from app.leadership_people(test.id('churchA')) l
                           where not exists (select 1 from public.unit_memberships m
                                             where m.unit_id = test.id('lt_a') and m.person_id = l.person_id and m.status = 'active')),
               'M58: every linked leader with a role is a member');
select test.ok(not exists (select 1 from public.unit_memberships m
                           where m.unit_id = test.id('lt_a') and m.status <> 'ended'
                             and not exists (select 1 from app.leadership_people(test.id('churchA')) l where l.person_id = m.person_id)),
               'M58: ... and nobody else is');
select test.ok(not exists (select 1 from public.unit_memberships m
                           where m.unit_id = test.id('lt_a') and m.status <> 'ended' and m.is_team_leader
                             and not exists (select 1 from app.leadership_people(test.id('churchA')) l where l.person_id = m.person_id and l.is_rp)),
               'M58: only a Resident Pastor''s record carries the Team Lead label');

-- Pick a leader whose login holds none of the three senior roles: person ids are random, so
-- without this the pick was sometimes the Coordinator or Operations Lead, and giving them
-- Resident Pastor below was (rightly) refused by migration 42, failing CI on some runs.
insert into test.ids select 'lt_member', m.person_id from public.unit_memberships m
 where m.unit_id = test.id('lt_a') and m.status = 'active' and not m.is_team_leader
   and not exists (select 1 from public.app_users u join public.role_assignments r on r.user_id = u.id and r.is_active
                    where u.person_id = m.person_id
                      and r.role in ('resident_pastor', 'gsquad_coordinator', 'operations_lead'))
 order by m.person_id limit 1;

-- Who leads it.
select test.login('rp'); set role authenticated;
select test.ok(app.is_unit_lead_of(test.id('lt_a')), 'M58: the Resident Pastor leads the Leadership team');
select test.ok((select count(*) > 0 from public.unit_memberships where unit_id = test.id('lt_a')), 'M58: ... and sees its members');
select test.lives(format('insert into public.one_to_ones (person_id, unit_id, quarter_start, held_on, feeling) values (%L, %L, %L, %L, %L)',
                         test.id('lt_member'), test.id('lt_a'), date_trunc('quarter', current_date)::date, current_date, 'doing_well'),
                  'M58: the Resident Pastor records a one-to-one with a leader');
select test.throws(format('update public.unit_memberships set leadership_stage_id = null, church_role_id = null where unit_id = %L and person_id = %L',
                          test.id('lt_a'), test.id('lt_member')),
                   'M58: ... but cannot change its places by hand');
select test.ok(not exists (select 1 from jsonb_array_elements(public.church_dashboard()->'units_table') e
                           where (e->>'unit_id')::uuid = test.id('lt_a')), 'M58: the dashboard''s Units table leaves it out');
select test.ok(not exists (select 1 from public.capacity_calendar(extract(year from current_date)::int) c where c.unit_id = test.id('lt_a')),
               'M58: ... and so does the capacity calendar');
reset role;
select test.login('ops'); set role authenticated;
select test.ok(not app.is_unit_lead_of(test.id('lt_a')), 'M58: the Operations Lead does not lead it');
select test.throws(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)', test.id('p1'), test.id('lt_a')),
                   'M58: nobody adds a member by hand');
select test.throws(format('insert into public.team_demand (project_id, unit_id, on_date, slots_needed, hours) select %L, %L, on_date, 1, 1 from public.team_demand where project_id = %L limit 1',
                          test.id('rota'), test.id('lt_a'), test.id('rota')),
                   'M58: no rota needs on it');
reset role;
select test.login('coord'); set role authenticated;
select test.throws(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)', test.id('ul_b'), 'deputy_unit_lead', test.id('lt_a')),
                   'M58: no Team Lead or Deputy assignment on it');
select test.throws(format('update public.units set is_active = false where id = %L', test.id('lt_a')), 'M58: it cannot be switched off');
select test.throws(format('update public.units set purpose_id = (select id from public.purposes limit 1) where id = %L', test.id('lt_a')),
                   'M58: ... nor put under a purpose (Purpose Heads never read leaders'' one-to-ones)');
select test.throws(format('update public.units set is_leadership = true where id = %L', test.id('A1')), 'M58: no other team can be made the Leadership team');
select test.throws(format('delete from public.units where id = %L', test.id('lt_a')), 'M58: it cannot be deleted');
reset role;

-- It follows roles: ending a leader's last role ends their place; giving one back restores it.
select test.login('');
insert into test.ids select 'lt_user', u.id from public.app_users u
 where u.church_id = test.id('churchA') and u.person_id = test.id('lt_member');
create temp table m58_roles as select id from public.role_assignments where user_id = test.id('lt_user') and is_active;
update public.role_assignments set is_active = false where id in (select id from m58_roles);
select test.ok(not exists (select 1 from public.unit_memberships where unit_id = test.id('lt_a') and person_id = test.id('lt_member') and status <> 'ended'),
               'M58: a leader with no role leaves the Leadership team');
update public.role_assignments set is_active = true where id in (select id from m58_roles);
select test.ok(exists (select 1 from public.unit_memberships where unit_id = test.id('lt_a') and person_id = test.id('lt_member') and status = 'active'),
               'M58: ... and rejoins when given a role again');
drop table m58_roles;
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('lt_user'), 'resident_pastor');
select test.ok((select is_team_leader from public.unit_memberships where unit_id = test.id('lt_a') and person_id = test.id('lt_member') and status = 'active'),
               'M58: a Resident Pastor with a member record is the team''s Team Lead');
update public.role_assignments set is_active = false where user_id = test.id('lt_user') and role = 'resident_pastor';
select test.ok((select not is_team_leader from public.unit_memberships where unit_id = test.id('lt_a') and person_id = test.id('lt_member') and status = 'active'),
               'M58: ... and goes back to Member when the role ends');

-- Leading is not serving: the Leadership team does not count towards the R3 team limit.
update public.church_settings set units_before_approval = 1 where church_id = test.id('churchA');
insert into test.ids
select 'lt_r3', l.person_id from app.leadership_people(test.id('churchA')) l
where not exists (select 1 from public.unit_memberships m where m.person_id = l.person_id and m.status <> 'ended' and m.unit_id <> test.id('lt_a'))
order by l.person_id limit 1;
insert into test.ids
select 'lt_r3_unit', u.id from public.units u
where u.church_id = test.id('churchA') and u.is_active and not u.is_leadership
  and not exists (select 1 from public.unit_memberships m where m.unit_id = u.id and m.person_id = test.id('lt_r3') and m.status <> 'ended')
order by u.name limit 1;
select test.login('ops'); set role authenticated;
select test.lives(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)', test.id('lt_r3'), test.id('lt_r3_unit')),
                  'M58: a leader joins one more serving team');
reset role;
select test.ok((select status = 'active' from public.unit_memberships
                where person_id = test.id('lt_r3') and unit_id = test.id('lt_r3_unit') and status <> 'ended'),
               'M58: ... without waiting for approval (the Leadership team is not counted)');
update public.church_settings set units_before_approval = 2 where church_id = test.id('churchA');
select test.ok(not has_function_privilege('authenticated', 'app.sync_leadership_team(uuid)', 'execute')
               and not has_function_privilege('authenticated', 'app.leadership_people(uuid)', 'execute')
               and not has_function_privilege('authenticated', 'app.add_leadership_team(uuid)', 'execute'),
               'M58: signed-in users cannot run the sync or add a Leadership team');

-- Security review 62 (migration 58).
select test.login('coord'); set role authenticated;
select test.ok(not exists (select 1 from public.one_to_ones where unit_id = test.id('lt_a')),
               'Z02: the Coordinator (a leader too) does not read leaders'' one-to-ones with the Resident Pastor');
reset role;
select test.login('rp'); set role authenticated;
select test.ok(exists (select 1 from public.one_to_ones where unit_id = test.id('lt_a')), 'Z02: ... the Resident Pastor does');
select test.ok(not app.can_edit_person(test.id('lt_member')) and not app.can_edit_faith(test.id('lt_member')),
               'Z01: leading the Leadership team does not give edit rights over leaders'' records');
select test.ok(not app.is_unit_lead_of((select id from public.units where church_id = test.id('churchB') and is_leadership)),
               'Z06: the Resident Pastor leads only their own church''s Leadership team');
reset role;
select test.login('');
select test.ok(exists (select 1 from pg_trigger where tgrelid = 'public.goals'::regclass and tgname = 'a_not_leadership_unit'),
               'Z07: the Leadership team has no team goals');
-- Z03: a leader's Leadership place does not split their serving capacity.
create temp table z03 as
select u.id as unit_id, app.unit_capacity(u.id, date_trunc('month', current_date)::date) as before
from public.units u where u.church_id = test.id('churchA') and u.is_active and not u.is_leadership;
update public.unit_memberships set status = 'ended', ended_on = current_date where unit_id = test.id('lt_a') and status <> 'ended';
select test.ok(not exists (select 1 from z03 where before is distinct from app.unit_capacity(unit_id, date_trunc('month', current_date)::date)),
               'Z03: serving teams'' capacity is the same with or without leaders'' Leadership places');
select app.sync_leadership_team(test.id('churchA'));
drop table z03;

-- ---------- migration 59: sample data and go-live reset (SECURITY REVIEW 67 X07) -------------
-- The actions run only with the service key (through the data-controls Edge Function); no
-- signed-in leader or anonymous caller may execute them, and the live date is the system's.
reset role;
select test.login('');
select test.ok(not has_function_privilege('authenticated', 'public.run_data_action(uuid, text, text)', 'execute')
               and not has_function_privilege('anon', 'public.run_data_action(uuid, text, text)', 'execute')
               and has_function_privilege('service_role', 'public.run_data_action(uuid, text, text)', 'execute'),
               'M59: only the service key runs the data actions');
select test.ok(not has_function_privilege('authenticated', 'app.go_live_reset(uuid, uuid)', 'execute')
               and not has_function_privilege('authenticated', 'app.sample_data_load(uuid)', 'execute')
               and not has_function_privilege('authenticated', 'app.sample_data_remove(uuid, boolean, jsonb, uuid)', 'execute')
               and not has_function_privilege('authenticated', 'app.data_controls_lock(uuid)', 'execute'),
               'M59: leaders cannot run the load, removal or reset functions');
select test.ok(not has_function_privilege('anon', 'public.data_controls_status()', 'execute'),
               'M59: the status is not open to anonymous callers');
select test.login('ops'); set role authenticated;
select test.throws($q$ select * from public.data_controls_status() $q$, 'M59: only the Coordinator sees the status');
select test.throws($q$ update public.church_settings set went_live_at = now() where church_id = test.id('churchA') and not exists (select 1 where false) returning 1 $q$,
                   'M59: a leader cannot mark the church live (or the row is out of reach)');
reset role;
select test.login('coord'); set role authenticated;
select test.ok((select went_live_at is null from public.data_controls_status()), 'M59: the Coordinator sees the status (not live)');
reset role;
select test.login('');
-- Even the system cannot run the action as someone who is not the Coordinator.
set role service_role;
select test.throws($q$ select public.run_data_action(test.id('ops'), 'load_sample', 'LOAD SAMPLE DATA') $q$,
                   'M59: the data actions refuse anyone but the Coordinator');
reset role;

-- ---------- Migration 60: member, team and time-off rules (Paul, 5 Dec 2026) -------------
-- 4. Adding a member to a team needs a name, email and phone; nothing else.
select test.login('ul_a'); set role authenticated;
select test.ok(test.err(format($q$select public.create_member('{"first_name":"No","surname":"Phone","email":"no.phone@example.org"}', %L)$q$, test.id('A1')))
                 = 'Give their phone number', 'M60: a new team member needs a phone number');
select test.ok(test.err(format($q$select public.create_member('{"first_name":"No","surname":"Email","phones":["07700 900601"]}', %L)$q$, test.id('A1')))
                 = 'Give their email address', 'M60: ... and an email address');
select test.ok(test.err(format($q$select public.create_member('{"first_name":"Blank","surname":"Phone","email":"blank.phone@example.org","phones":["  "]}', %L)$q$, test.id('A1')))
                 = 'Give their phone number', 'M60: ... a blank phone does not count');
select test.lives(format($q$select public.create_member('{"first_name":"Just","surname":"Three","email":"just.three@example.org","phones":["07700 900602"]}', %L)$q$, test.id('A1')),
                  'M60: name, email and phone are enough to add a member');
reset role;
-- 1. Bulk upload: the Coordinator's rows need the same three things (the row is named).
select test.login('coord'); set role authenticated;
do $$
declare d text;
begin
  perform public.import_members(format('[{"row": 4, "person": {"first_name": "Up", "surname": "Nophone", "email": "up.nophone@example.org"}, "unit_id": "%s"}]', test.id('A1'))::jsonb);
  perform test.ok(false, 'M60: an uploaded row without a phone is refused');
exception when others then
  get stacked diagnostics d = pg_exception_detail;
  perform test.ok((d::jsonb -> 0 ->> 'row')::int = 4 and d::jsonb -> 0 ->> 'message' = 'Give their phone number',
                  'M60: an uploaded row without a phone is refused, naming the row');
end $$;
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok(test.err($q$select public.import_members('[]'::jsonb)$q$) = 'Only the G-Squad Coordinator uploads members in bulk',
               'M60: other leaders learn only that bulk upload is the Coordinator''s');
reset role;

-- 2. Team needs through the year: a value for each month.
select test.login('');
create temp table m60_cap as select app.unit_capacity(test.id('A1'), date_trunc('month', current_date)::date) as before;
update public.units set target_headcount = 4 where id = test.id('A1');
select test.login('coord'); set role authenticated;
select test.lives(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need, target_headcount, updated_by)
                            values (%L, date_trunc('month', current_date)::date, 7, 9, %L),
                                   (%L, (date_trunc('month', current_date) + interval '1 month')::date, 2, null, null)$q$,
                         test.id('A1'), test.id('ops'), test.id('A1')),
                  'M60: the G-Squad Coordinator sets a team''s values for months');
select test.ok((select bool_and(updated_by = test.id('coord')) from public.unit_month_needs where unit_id = test.id('A1')),
               'M60: ... recorded as them (a supplied name is ignored)');
reset role;   -- the helpers are not offered to signed-in users (checked below)
select test.ok(app.unit_monthly_need(test.id('A1'), current_date) = 7
               and app.unit_monthly_need(test.id('A1'), (current_date + interval '1 month')::date) = 2
               and app.unit_monthly_need(test.id('A1'), (current_date + interval '3 months')::date) = (select regular_monthly_need from public.units where id = test.id('A1')),
               'M60: each month uses its own slots; a month with none uses the usual figure');
select test.ok(app.unit_target_headcount(test.id('A1'), (current_date + interval '1 month')::date) = 4
               and app.unit_target_headcount(test.id('A1'), (current_date + interval '3 months')::date) = 4,
               'M60: an empty target, or a month with no value, keeps the usual target size');
select test.ok(app.unit_capacity(test.id('A1'), date_trunc('month', current_date)::date) = (select before from m60_cap) - 7,
               'M60: spare capacity counts the month''s own slots');
set role authenticated;
select test.ok((public.unit_dashboard(test.id('A1')) ->> 'target')::int = 9,
               'M60: the team dashboard shows this month''s target size');
select test.ok((select (u ->> 'target')::int = 9 from jsonb_array_elements(public.church_dashboard() -> 'units_table') u
                where (u ->> 'unit_id')::uuid = test.id('A1')),
               'M60: ... and so does the church dashboard');
select test.throws(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need) values (%L, date_trunc('month', current_date)::date, 3)$q$, test.id('A1')),
                   'M60: one value per team per month');
select test.lives(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need) values (%L, date_trunc('month', current_date)::date, 8)
                            on conflict (church_id, unit_id, month) do update set monthly_need = excluded.monthly_need$q$, test.id('A1')),
                  'M60: ... which the screen updates in place');
select test.throws(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need) values (%L, date_trunc('month', current_date)::date + 14, 3)$q$, test.id('A2')),
                   'M60: a value is for a whole month (the first day names it)');
select test.throws(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need) values (%L, date_trunc('month', current_date)::date, 501)$q$, test.id('A2')),
                   'M60: at most 500 slots a month');
select test.throws(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need) values (%L, '9999-12-01', 3)$q$, test.id('A2')),
                   'Y11: months far in the future (or past) are refused');
select test.throws(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need) values (%L, date_trunc('month', current_date)::date, 3)$q$,
                          (select id from public.units where church_id = test.id('churchA') and is_leadership)),
                   'M60: the Leadership team has no monthly values');
do $$
begin
  update public.unit_month_needs set unit_id = test.id('A2'), month = month + 31 where unit_id = test.id('A1') and month = date_trunc('month', current_date)::date;
  perform test.ok(exists (select 1 from public.unit_month_needs where unit_id = test.id('A1') and month = date_trunc('month', current_date)::date),
                  'M60: a value keeps its team and month once made');
end $$;
-- Y13: the screen's upsert cannot move a row either.
select test.lives(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need) values (%L, date_trunc('month', current_date)::date, 6)
                            on conflict (unit_id, month, church_id) do update set church_id = %L, unit_id = %L, month = excluded.month + 31, monthly_need = 6$q$,
                         test.id('A1'), test.id('churchB'), test.id('A2')),
                  'Y13: an upsert that tries to move a value runs');
select test.ok((select church_id = test.id('churchA') and monthly_need = 6 from public.unit_month_needs
                where unit_id = test.id('A1') and month = date_trunc('month', current_date)::date),
               'Y13: ... but only changes the value, not its church, team or month');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 2 from public.unit_month_needs), 'M60: every leader reads the monthly values');
select test.throws(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need) values (%L, (date_trunc('month', current_date) + interval '4 months')::date, 1)$q$, test.id('A1')),
                   'M60: a Team Lead does not set monthly values (units are kept by the Ops Lead and Coordinator)');
do $$
declare n int;
begin
  update public.unit_month_needs set monthly_need = 0 where unit_id = test.id('A1');
  get diagnostics n = row_count;
  perform test.ok(n = 0, 'M60: ... nor change them');
end $$;
select test.ok(not has_function_privilege('authenticated', 'app.unit_monthly_need(uuid, date)', 'execute')
               and not has_function_privilege('authenticated', 'app.is_from_team(uuid[], uuid)', 'execute'),
               'M60: the helper functions are not offered to signed-in users');
reset role;
select test.login('b_ops'); set role authenticated;
select test.ok((select count(*) = 0 from public.unit_month_needs), 'M60: another church sees none of these values');
select test.throws(format($q$insert into public.unit_month_needs (church_id, unit_id, month, monthly_need)
                             values (%L, %L, (date_trunc('month', current_date) + interval '5 months')::date, 1)$q$,
                          test.id('churchA'), test.id('A1')),
                   'M60: ... and cannot set one for another church''s team');
select test.ok(test.err(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need) values (%L, date_trunc('month', current_date)::date, 1)
                                 on conflict (unit_id, month, church_id) do update set monthly_need = 1$q$, test.id('A1'))) <> ''
               and test.err(format($q$insert into public.unit_month_needs (unit_id, month, monthly_need) values (%L, date_trunc('month', current_date)::date, 1)$q$,
                                   (select id from public.units where church_id = test.id('churchA') and is_leadership))) not like '%Leadership%',
               'Y10/Y13: another church''s upsert fails, and does not learn which team is the Leadership team');
reset role;
set role anon;
select test.throws($q$select * from public.unit_month_needs$q$, 'M60: signed-out visitors cannot read monthly values');
reset role;
select test.login('ops'); set role authenticated;
select test.lives(format($q$delete from public.unit_month_needs where unit_id = %L$q$, test.id('A1')),
                  'M60: the Operations Lead removes monthly values');
reset role;
select test.login('');
select test.ok(app.unit_monthly_need(test.id('A1'), current_date) = (select regular_monthly_need from public.units where id = test.id('A1')),
               'M60: ... and the usual figure applies again');
select test.ok((select count(*) >= 3 from public.audit_log where table_name = 'unit_month_needs'), 'M60: monthly value changes are audited');
update public.units set target_headcount = null where id = test.id('A1');
drop table m60_cap;

-- 3. A time-off proxy comes from the leader's own team.
do $$
declare a uuid := test.id('churchA'); v uuid; u text;
begin
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P1'), 'Proxy rule team') returning id into v;
  insert into test.ids values ('M60T', v);
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P1'), 'Proxy rule other team') returning id into v;
  insert into test.ids values ('M60O', v);
  foreach u in array array['m60_tl','m60_dep','m60_mem','m60_out'] loop
    v := gen_random_uuid();
    insert into auth.users (id, email) values (v, u || '@example.org');
    insert into public.app_users (id, church_id, display_name) values (v, a, initcap(u));
    insert into test.ids values (u, v);
  end loop;
  insert into public.role_assignments (church_id, user_id, role, unit_id) values
    (a, test.id('m60_tl'), 'unit_lead', test.id('M60T')),
    (a, test.id('m60_dep'), 'deputy_unit_lead', test.id('M60T')),
    (a, test.id('m60_out'), 'unit_lead', test.id('M60O'));
  insert into public.role_assignments (church_id, user_id, role) values (a, test.id('m60_mem'), 'finance');
  -- m60_mem's own member record (linked to the login) serves in the team.
  insert into public.unit_memberships (church_id, person_id, unit_id)
    select a, person_id, test.id('M60T') from public.app_users where id = test.id('m60_mem');
end $$;
select test.login('m60_tl'); set role authenticated;
select test.ok(test.err(format('select public.request_absence(app.london_today() + 10, app.london_today() + 11, %L)', test.id('m60_out')))
                 like 'Choose someone from your own team%', 'M60: a Team Lead cannot name another team''s leader as proxy');
select test.ok((select count(*) = 2 and bool_and(user_id in (test.id('m60_dep'), test.id('m60_mem'))) from public.absence_proxy_options()),
               'M60: the proxy list offers only their own team (their Deputy and a member who signs in as a leader)');
select test.lives(format('select public.request_absence(app.london_today() + 10, app.london_today() + 11, %L)', test.id('m60_mem')),
                  'M60: a team member who signs in as a leader can be the proxy');
reset role;
select test.login('m60_dep'); set role authenticated;
select test.ok((select is_my_deputy from public.absence_proxy_options() where user_id = test.id('m60_tl')),
               'M60: a Deputy''s own Team Lead is suggested first');
select test.ok(test.err(format('select public.request_absence(app.london_today() + 20, app.london_today() + 21, %L)', test.id('m60_out')))
                 like 'Choose someone from your own team%', 'M60: a Deputy cannot name another team''s leader');
select test.lives(format('select public.request_absence(app.london_today() + 20, app.london_today() + 21, %L)', test.id('m60_tl')),
                  'M60: a Deputy names their Team Lead');
reset role;
select test.login('m60_tl'); set role authenticated;
select test.lives(format('select public.decide_absence((select id from public.absences where user_id = %L), true)', test.id('m60_dep')),
                  'M60: ... who still decides that time off');
reset role;
select test.ok((select handed_roles = '[]'::jsonb from public.absences where user_id = test.id('m60_dep')),
               'Y04: a Deputy''s time off hands no roles to their Team Lead');
select test.ok(not has_function_privilege('authenticated', 'app.unit_capacity(uuid, date, uuid)', 'execute'),
               'Y02: signed-in users cannot ask any unit''s capacity directly');
select test.login('m60_mem'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 30, app.london_today() + 31, %L)', test.id('m60_out')),
                  'M60: a leader with no team of their own (Leadership team) may name any leader');
reset role;
select test.login('abs_ph'); set role authenticated;
select test.lives(format('select public.request_absence(app.london_today() + 120, app.london_today() + 121, %L)', test.id('m60_tl')),
                  'M60: a Purpose Head names any leader (Leadership team)');
reset role;
select test.login('rp'); set role authenticated;
select test.ok(app.can_decide_absence((select id from public.absences where user_id = test.id('abs_ph') and starts_on = app.london_today() + 120)),
               'M60: ... decided by the Resident Pastor as before');
reset role;
select test.login('');

-- =====================================================================================
-- Migration 63 (Paul, 7 Dec 2026): leader resources. Who adds and changes them (Coordinator
-- and Operations Lead church-wide, Purpose Head for their purpose, Team Lead for their team),
-- who reads them (every leader church-wide; a purpose or team's own leaders; Coordinator,
-- Operations Lead and Resident Pastor all), SOPs approved by the Leadership (recorded by the
-- Operations Lead or Resident Pastor, never on their own version), versions, links and the
-- private file bucket.
-- =====================================================================================
reset role; select test.login('');
do $$
declare a uuid := test.id('churchA'); v uuid; u text;
begin
  insert into public.purposes (church_id, name) values (a, 'Resource Purpose One') returning id into v; insert into test.ids values ('RP1', v);
  insert into public.purposes (church_id, name) values (a, 'Resource Purpose Two') returning id into v; insert into test.ids values ('RP2', v);
  insert into public.units (church_id, purpose_id, name) values (a, test.id('RP1'), 'Resource Team One') returning id into v; insert into test.ids values ('RU1', v);
  insert into public.units (church_id, purpose_id, name) values (a, test.id('RP1'), 'Resource Team Two') returning id into v; insert into test.ids values ('RU2', v);
  insert into public.units (church_id, purpose_id, name) values (a, test.id('RP2'), 'Resource Team Three') returning id into v; insert into test.ids values ('RU3', v);
  foreach u in array array['r_ph', 'r_tl', 'r_dep', 'r_tl3', 'r_plain'] loop
    v := gen_random_uuid();
    insert into auth.users (id, email) values (v, u || '@example.org');
    insert into public.app_users (id, church_id, display_name) values (v, a, initcap(u));
    insert into test.ids values (u, v);
  end loop;
  insert into public.role_assignments (church_id, user_id, role, purpose_id, unit_id) values
    (a, test.id('r_ph'), 'purpose_head', test.id('RP1'), null),
    (a, test.id('r_tl'), 'unit_lead', null, test.id('RU1')),
    (a, test.id('r_dep'), 'deputy_unit_lead', null, test.id('RU1')),
    (a, test.id('r_tl3'), 'unit_lead', null, test.id('RU3')),
    (a, test.id('r_plain'), 'newsletter_editor', null, null);
end $$;
insert into test.ids select 'cat_events', id from public.resource_categories where church_id = test.id('churchA') and name = 'Events';
insert into test.ids select 'cat_team', id from public.resource_categories where church_id = test.id('churchA') and name = 'Leading your team';
select test.ok((select count(*) from public.resource_categories where church_id = test.id('churchA')) = 7
               and (select count(*) from public.resource_categories where church_id = test.id('churchB')) = 7,
               'M63: every church starts with the seven resource categories');

-- Categories: the Coordinator keeps the list; other leaders read it.
select test.login('r_plain'); set role authenticated;
select test.ok((select count(*) from public.resource_categories) = 7, 'M63: every leader reads the categories (own church only)');
select test.throws($q$insert into public.resource_categories (church_id, name) values (app.current_church_id(), 'Mine')$q$,
                   'M63: a leader who is not the Coordinator cannot add a category');
reset role; select test.login('coord'); set role authenticated;
select test.lives($q$insert into public.resource_categories (church_id, name, position) values (app.current_church_id(), 'Finance', 80)$q$,
                  'M63: the Coordinator adds a category');
reset role;

-- Adding resources, by scope.
select test.login('r_tl'); set role authenticated;
select test.lives(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, unit_id)
                            values (app.current_church_id(), 'toolkit', 'template', 'RU1 template', %L, %L)$q$, test.id('cat_team'), test.id('RU1')),
                  'M63: a Team Lead adds a resource for their own team');
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, unit_id)
                             values (app.current_church_id(), 'toolkit', 'template', 'RU3 template', %L, %L)$q$, test.id('cat_team'), test.id('RU3')),
                   'M63: ... not for another team');
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id)
                             values (app.current_church_id(), 'toolkit', 'template', 'Church template', %L)$q$, test.id('cat_team')),
                   'M63: ... nor for the whole church');
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, purpose_id)
                             values (app.current_church_id(), 'toolkit', 'template', 'Purpose template', %L, %L)$q$, test.id('cat_team'), test.id('RP1')),
                   'M63: ... nor for their purpose');
reset role; select test.login('r_ph'); set role authenticated;
select test.lives(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, purpose_id)
                            values (app.current_church_id(), 'toolkit', 'document', 'RP1 document', %L, %L)$q$, test.id('cat_team'), test.id('RP1')),
                  'M63: a Purpose Head adds a resource for their purpose');
select test.lives(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, unit_id)
                            values (app.current_church_id(), 'grow', 'video', 'RU2 video', %L, %L)$q$, test.id('cat_team'), test.id('RU2')),
                  'M63: ... and for a team in it');
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, unit_id)
                             values (app.current_church_id(), 'toolkit', 'template', 'RU3 by PH', %L, %L)$q$, test.id('cat_team'), test.id('RU3')),
                   'M63: ... not for a team in another purpose');
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id)
                             values (app.current_church_id(), 'grow', 'book', 'Church book by PH', %L)$q$, test.id('cat_team')),
                   'M63: ... nor for the whole church');
reset role; select test.login('coord'); set role authenticated;
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id)
                             values (app.current_church_id(), 'toolkit', 'sop', 'Church SOP no review', %L)$q$, test.id('cat_events')),
                   'M63: an SOP needs a review period');
select test.lives(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, review_every_months, places, prepared_by)
                            values (app.current_church_id(), 'toolkit', 'sop', 'Church SOP', %L, 12, '{projects}', 'Events committee')$q$, test.id('cat_events')),
                  'M63: the Coordinator adds a church-wide SOP');
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id)
                             values (app.current_church_id(), 'toolkit', 'book', 'Misplaced book', %L)$q$, test.id('cat_team')),
                   'M63: a book sits on the Grow shelf, not the Team toolkit');
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, places)
                             values (app.current_church_id(), 'grow', 'book', 'Bad place', %L, '{admin}')$q$, test.id('cat_team')),
                   'M63: only the app''s own places');
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, unit_id)
                             values (app.current_church_id(), 'grow', 'book', 'Leadership book', %L, %L)$q$, test.id('cat_team'), test.id('lt_a')),
                   'M63: never scoped to the Leadership team (use the whole church)');
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id)
                             values (%L, 'grow', 'book', 'Other church', %L)$q$, test.id('churchB'), test.id('cat_team')),
                   'M63: never into another church');
select test.lives(format($q$insert into public.resources (church_id, shelf, kind, title, category_id)
                            values (app.current_church_id(), 'grow', 'book', 'Church book', %L)$q$, test.id('cat_team')),
                  'M63: the Coordinator adds a church-wide book');
-- Paul, 7 Dec 2026: SOPs are submitted by the Purpose Heads and maintained by the Coordinator.
reset role; select test.login('ops'); set role authenticated;
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, review_every_months)
                             values (app.current_church_id(), 'toolkit', 'sop', 'Ops SOP', %L, 6)$q$, test.id('cat_events')),
                   'M63: the Operations Lead does not write SOPs');
reset role; select test.login('r_tl'); set role authenticated;
select test.throws(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, review_every_months, unit_id)
                             values (app.current_church_id(), 'toolkit', 'sop', 'TL SOP', %L, 6, %L)$q$, test.id('cat_events'), test.id('RU1')),
                   'M63: nor does a Team Lead, even for their own team');
reset role; select test.login('r_ph'); set role authenticated;
select test.lives(format($q$insert into public.resources (church_id, shelf, kind, title, category_id, review_every_months, is_sample)
                            values (app.current_church_id(), 'toolkit', 'sop', 'PH SOP', %L, 6, true)$q$, test.id('cat_events')),
                  'M63: a Purpose Head writes a church-wide SOP');
reset role; select test.login('');
insert into test.ids select 'res_' || replace(lower(title), ' ', '_'), id from public.resources
where title in ('RU1 template', 'RP1 document', 'RU2 video', 'Church SOP', 'Church book', 'PH SOP');
select test.ok((select not is_sample from public.resources where id = test.id('res_ph_sop')), 'AB03: only the sample load marks a resource as sample');
select test.ok((select owner_user_id from public.resources where id = test.id('res_ru1_template')) = test.id('r_tl'),
               'M63: the database records who added a resource');

-- Versions: a template is published by its editor straight away.
select test.login('r_tl'); set role authenticated;
select test.throws(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status) values (app.current_church_id(), %L, 'javascript:alert(1)', 'draft')$q$, test.id('res_ru1_template')),
                   'M63: a link must be https');
select test.throws(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status) values (app.current_church_id(), %L, 'https://tec.org@other.example/x', 'draft')$q$, test.id('res_ru1_template')),
                   'M63: ... and cannot hide its real site behind an @');
select test.lives(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status) values (app.current_church_id(), %L, 'https://tec.sharepoint.com/:w:/s/ops/template', 'draft')$q$, test.id('res_ru1_template')),
                  'M63: the Team Lead adds a draft version (a SharePoint link)');
select test.throws(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status) values (app.current_church_id(), %L, 'https://example.org/two', 'draft')$q$, test.id('res_ru1_template')),
                   'M63: one version in progress at a time');
reset role; select test.login('r_dep'); set role authenticated;
select test.ok(not exists (select 1 from public.resources where id = test.id('res_ru1_template')), 'M63: a draft is not shown to readers');
reset role; select test.login('r_tl'); set role authenticated;
select test.lives(format($q$update public.resource_versions set status = 'published', decided_by = %L where resource_id = %L$q$, test.id('rp'), test.id('res_ru1_template')),
                  'M63: ... and publishes it');
reset role;
select test.ok((select version_no = 1 and decided_by = test.id('r_tl') and published_at is not null from public.resource_versions where resource_id = test.id('res_ru1_template')),
               'M63: number, who and when are the database''s (a forged decider is ignored)');
select test.login('r_tl'); set role authenticated;
select test.throws(format($q$update public.resource_versions set link_url = 'https://example.org/changed' where resource_id = %L$q$, test.id('res_ru1_template')),
                   'M63: a published version never changes');
select test.throws(format($q$update public.resources set kind = 'sop', review_every_months = 12 where id = %L$q$, test.id('res_ru1_template')),
                   'M63: a resource''s kind never changes (no way round SOP approval)');
reset role;

-- Who reads a team's published resource.
select test.login('r_dep'); set role authenticated;
select test.ok(exists (select 1 from public.resource_library where id = test.id('res_ru1_template') and link_url like 'https://tec.sharepoint.com/%'),
               'M63: the team''s Deputy reads it');
reset role; select test.login('r_ph'); set role authenticated;
select test.ok(exists (select 1 from public.resources where id = test.id('res_ru1_template')), 'M63: ... and its Purpose Head');
reset role; select test.login('rp'); set role authenticated;
select test.ok(exists (select 1 from public.resources where id = test.id('res_ru1_template')), 'M63: ... and the Resident Pastor');
reset role; select test.login('r_tl3'); set role authenticated;
select test.ok(not exists (select 1 from public.resources where id = test.id('res_ru1_template'))
               and not exists (select 1 from public.resource_versions where resource_id = test.id('res_ru1_template')),
               'M63: ... not another team''s Team Lead');
reset role; select test.login('r_plain'); set role authenticated;
select test.ok(not exists (select 1 from public.resources where id = test.id('res_ru1_template')), 'M63: ... nor a leader with no part in the team');
reset role; select test.login('b_ops'); set role authenticated;
select test.ok(not exists (select 1 from public.resources) and not exists (select 1 from public.resource_versions),
               'M63: another church sees none');
reset role;

-- A purpose's resource: its teams' leaders read it, other purposes' do not.
select test.login('r_ph'); set role authenticated;
select test.lives(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status) values (app.current_church_id(), %L, 'https://youtube.com/@tec', 'published')$q$, test.id('res_rp1_document')),
                  'M63: a Purpose Head publishes in one step (an @ in the path is fine)');
reset role; select test.login('r_dep'); set role authenticated;
select test.ok(exists (select 1 from public.resources where id = test.id('res_rp1_document')), 'M63: a purpose''s resource is read by its teams'' Deputies');
reset role; select test.login('r_tl3'); set role authenticated;
select test.ok(not exists (select 1 from public.resources where id = test.id('res_rp1_document')), 'M63: ... not by another purpose''s Team Leads');
with x as (update public.resources set title = 'Taken' where id = test.id('res_rp1_document') returning 1)
select test.ok(0 = (select count(*) from x),
               'M63: ... who cannot change it');
reset role;

-- SOPs go to the Leadership.
select test.login('coord'); set role authenticated;
select test.throws(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status) values (app.current_church_id(), %L, 'https://example.org/sop', 'published')$q$, test.id('res_church_sop')),
                   'M63: an SOP cannot be published by its editor');
select test.lives(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status, change_note) values (app.current_church_id(), %L, 'https://example.org/sop', 'submitted', 'First')$q$, test.id('res_church_sop')),
                  'M63: ... it is submitted to the Leadership');
reset role; select test.login('r_plain'); set role authenticated;
select test.ok(not exists (select 1 from public.resources where id = test.id('res_church_sop')), 'M63: a waiting SOP is not shown to readers');
reset role; select test.login('r_ph'); set role authenticated;
with x as (update public.resource_versions set status = 'published' where resource_id = test.id('res_church_sop') returning 1)
select test.ok(0 = (select count(*) from x),
               'M63: a Purpose Head cannot approve an SOP');
reset role; select test.login('rp'); set role authenticated;
select test.ok(exists (select 1 from public.resource_versions where resource_id = test.id('res_church_sop') and status = 'submitted'),
               'M63: the Resident Pastor sees it waiting');
select test.throws(format($q$update public.resource_versions set status = 'returned' where resource_id = %L$q$, test.id('res_church_sop')),
                   'M63: sending it back needs a note');
select test.throws(format($q$update public.resource_versions set status = 'published', link_url = 'https://example.org/swapped' where resource_id = %L$q$, test.id('res_church_sop')),
                   'M63: the content cannot change as it is decided');
select test.lives(format($q$update public.resource_versions set status = 'returned', decision_note = 'Add the safeguarding step' where resource_id = %L$q$, test.id('res_church_sop')),
                  'M63: the Resident Pastor sends it back with a note');
reset role; select test.login('coord'); set role authenticated;
select test.lives(format($q$update public.resource_versions set link_url = 'https://example.org/sop-2' where resource_id = %L$q$, test.id('res_church_sop')),
                  'M63: the editor changes a version sent back');
select test.ok((select status = 'returned' and decision_note = 'Add the safeguarding step' from public.resource_versions where resource_id = test.id('res_church_sop')),
               'M63: ... which keeps the Leadership''s note until sent again');
select test.lives(format($q$update public.resource_versions set status = 'submitted' where resource_id = %L$q$, test.id('res_church_sop')),
                  'M63: ... and submits it again');
reset role; select test.login('ops'); set role authenticated;
select test.lives(format($q$update public.resource_versions set status = 'published', decision_note = 'Leadership meeting, 7 Dec' where resource_id = %L$q$, test.id('res_church_sop')),
                  'M63: the Operations Lead records the Leadership''s approval');
reset role;
select test.ok((select decided_by = test.id('ops') and published_at is not null and submitted_by = test.id('coord') from public.resource_versions where resource_id = test.id('res_church_sop')),
               'M63: ... recorded with who and when');
select test.login('r_plain'); set role authenticated;
select test.ok((select review_due_on = (app.london_today() + interval '12 months')::date from public.resource_library where id = test.id('res_church_sop')),
               'M63: every leader now reads the approved SOP, with its review date');
-- A Purpose Head's SOP: the Coordinator files the Leadership's acceptance.
reset role; select test.login('r_ph'); set role authenticated;
select test.lives(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status) values (app.current_church_id(), %L, 'https://example.org/ph-sop', 'submitted')$q$, test.id('res_ph_sop')),
                  'M63: the Purpose Head submits their SOP');
select test.throws(format($q$update public.resource_versions set status = 'published' where resource_id = %L$q$, test.id('res_ph_sop')),
                   'M63: ... and cannot approve it');
reset role; select test.login('coord'); set role authenticated;
select test.lives(format($q$update public.resource_versions set status = 'published', decision_note = 'Accepted' where resource_id = %L$q$, test.id('res_ph_sop')),
                  'M63: the Coordinator records the Leadership''s acceptance');
reset role; select test.login('r_ph'); set role authenticated;
select test.lives(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status) values (app.current_church_id(), %L, 'https://example.org/ph-sop-2', 'submitted')$q$, test.id('res_ph_sop')),
                  'M63: the Purpose Head submits a second version');
reset role; select test.login('coord'); set role authenticated;
select test.lives(format($q$update public.resource_versions set status = 'draft' where resource_id = %L and status = 'submitted'$q$, test.id('res_ph_sop')),
                  'AB01: the Coordinator takes it back to draft');
select test.lives(format($q$update public.resource_versions set link_url = 'https://example.org/changed' where resource_id = %L and status = 'draft'$q$, test.id('res_ph_sop')),
                  'AB01: ... and changes its link');
reset role; select test.login('r_ph'); set role authenticated;
select test.lives(format($q$update public.resource_versions set status = 'submitted' where resource_id = %L and status = 'draft'$q$, test.id('res_ph_sop')),
                  'AB01: the Purpose Head submits it again');
reset role; select test.login('coord'); set role authenticated;
select test.ok(test.err(format($q$update public.resource_versions set status = 'published' where resource_id = %L and status = 'submitted'$q$, test.id('res_ph_sop')))
                 like 'Someone else records%', 'AB01: the Coordinator cannot approve a version they changed');
reset role; select test.login('rp'); set role authenticated;
select test.lives(format($q$update public.resource_versions set status = 'published' where resource_id = %L and status = 'submitted'$q$, test.id('res_ph_sop')),
                  'AB01: ... the Resident Pastor records it');
reset role; select test.login('r_ph'); set role authenticated;
select test.throws(format($q$update public.resources set review_every_months = 60 where id = %L$q$, test.id('res_ph_sop')),
                   'AB05: the author cannot stretch an approved SOP''s review period');
select test.throws(format($q$update public.resources set purpose_id = %L where id = %L$q$, test.id('RP1'), test.id('res_ph_sop')),
                   'AB05: ... nor change who it is for');
select test.lives(format($q$update public.resources set summary = 'Clearer words' where id = %L$q$, test.id('res_ph_sop')),
                  'AB05: ... but may change its summary');
select test.throws(format($q$update public.resources set is_sample = true where id = %L$q$, test.id('res_ph_sop')),
                   'AB03: nobody marks a resource as sample');
reset role; select test.login('coord'); set role authenticated;
select test.lives(format($q$update public.resources set review_every_months = 12 where id = %L$q$, test.id('res_ph_sop')),
                  'AB05: the Coordinator, who maintains SOPs, may');
reset role;

-- History, retiring and deleting.
select test.login('coord'); set role authenticated;
select test.lives(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status, change_note) values (app.current_church_id(), %L, 'https://example.org/sop-3', 'submitted', 'Reviewed')$q$, test.id('res_church_sop')),
                  'M63: a new SOP version is submitted');
reset role; select test.login('r_plain'); set role authenticated;
select test.ok((select version_no = 1 and link_url = 'https://example.org/sop-2' from public.resource_library where id = test.id('res_church_sop')),
               'M63: readers keep the approved version while the next one waits');
reset role; select test.login('coord'); set role authenticated;
with x as (delete from public.resources where id = test.id('res_church_sop') returning 1)
select test.ok(0 = (select count(*) from x),
               'M63: a resource ever published is not deleted (it is retired)');
select test.lives(format($q$delete from public.resource_versions where resource_id = %L and status = 'submitted'$q$, test.id('res_church_sop')),
                  'M63: ... a waiting version cannot be deleted (no error, nothing goes)');
select test.ok(exists (select 1 from public.resource_versions where resource_id = test.id('res_church_sop') and status = 'submitted'),
               'M63: ... and it is still there');
reset role; select test.login('r_tl'); set role authenticated;
select test.lives(format($q$update public.resources set is_retired = true where id = %L$q$, test.id('res_ru1_template')),
                  'M63: the Team Lead retires their team''s resource');
reset role;
select test.ok((select retired_at is not null from public.resources where id = test.id('res_ru1_template')), 'M63: ... recorded with when');
select test.login('r_dep'); set role authenticated;
select test.ok(not exists (select 1 from public.resources where id = test.id('res_ru1_template')), 'M63: a retired resource is not shown to readers');
reset role; select test.login('r_tl'); set role authenticated;
select test.lives(format($q$update public.resources set is_retired = false where id = %L$q$, test.id('res_ru1_template')),
                  'M63: ... and can be brought back');
select test.lives(format($q$insert into public.resource_versions (church_id, resource_id, link_url, status) values (app.current_church_id(), %L, 'https://example.org/later', 'draft')$q$, test.id('res_ru1_template')),
                  'AB04: a draft is added');
select test.lives(format($q$update public.resources set is_retired = true where id = %L$q$, test.id('res_ru1_template')), 'AB04: the resource is retired');
select test.ok(test.err(format($q$update public.resource_versions set status = 'published' where resource_id = %L and status = 'draft'$q$, test.id('res_ru1_template')))
                 like 'This resource is retired%', 'AB04: nothing is published on a retired resource');
select test.lives(format($q$update public.resources set is_retired = false where id = %L$q$, test.id('res_ru1_template')), 'AB04: brought back');
select test.lives(format($q$delete from public.resource_versions where resource_id = %L and status = 'draft'$q$, test.id('res_ru1_template')), 'AB04: the draft is deleted');
reset role;

-- Files: the private bucket.
select test.ok((select not public and file_size_limit = 20971520 and not ('text/html' = any (allowed_mime_types)) and not ('image/svg+xml' = any (allowed_mime_types))
                from storage.buckets where id = 'leader-resources'),
               'M63: the file bucket is private, 20 MB, with no HTML or SVG');
insert into test.ids values ('file_ru1', gen_random_uuid());
select test.login('r_tl'); set role authenticated;
select test.lives(format($q$insert into storage.objects (bucket_id, name) values ('leader-resources', %L)$q$,
                         test.id('churchA') || '/' || test.id('res_ru1_template') || '/' || test.id('file_ru1') || '.pdf'),
                  'M63: the Team Lead uploads a file to their team''s resource');
select test.throws(format($q$insert into storage.objects (bucket_id, name) values ('leader-resources', %L)$q$,
                          test.id('churchA') || '/' || test.id('res_rp1_document') || '/x.pdf'),
                   'M63: ... not to a resource they do not look after');
select test.throws(format($q$insert into storage.objects (bucket_id, name) values ('leader-resources', %L)$q$,
                          test.id('churchB') || '/' || test.id('res_ru1_template') || '/y.pdf'),
                   'M63: ... nor under another church');
select test.throws(format($q$insert into storage.objects (bucket_id, name) values ('leader-resources', %L)$q$,
                          test.id('churchA') || '/' || test.id('res_ru1_template') || '/../z.html'),
                   'M63: ... nor a name the app did not make');
select test.throws(format($q$insert into public.resource_versions (church_id, resource_id, file_path, file_name, file_size, status) values (app.current_church_id(), %L, %L, 'a.pdf', 10, 'draft')$q$,
                          test.id('res_ru1_template'), test.id('churchA') || '/' || test.id('res_ru1_template') || '/missing.pdf'),
                   'M63: a version cannot name a file that was not uploaded');
select test.throws(format($q$insert into public.resource_versions (church_id, resource_id, file_path, file_name, file_size, status) values (app.current_church_id(), %L, %L, 'Template v2.exe', 1000, 'draft')$q$,
                          test.id('res_ru1_template'), test.id('churchA') || '/' || test.id('res_ru1_template') || '/' || test.id('file_ru1') || '.pdf'),
                   'AB02: a PDF cannot be offered under another extension');
select test.lives(format($q$insert into public.resource_versions (church_id, resource_id, file_path, file_name, file_size, status) values (app.current_church_id(), %L, %L, 'Template v2.pdf', 1000, 'draft')$q$,
                         test.id('res_ru1_template'), test.id('churchA') || '/' || test.id('res_ru1_template') || '/' || test.id('file_ru1') || '.pdf'),
                  'M63: ... and names the uploaded one');
reset role; select test.login('r_dep'); set role authenticated;
select test.ok(not exists (select 1 from storage.objects where bucket_id = 'leader-resources'), 'M63: a draft''s file is not served to readers');
reset role; select test.login('r_tl'); set role authenticated;
select test.lives(format($q$update public.resource_versions set status = 'published' where resource_id = %L and status = 'draft'$q$, test.id('res_ru1_template')),
                  'M63: ... until it is published');
reset role; select test.login('r_dep'); set role authenticated;
select test.ok(exists (select 1 from storage.objects where bucket_id = 'leader-resources') and
               (select version_no = 2 and file_name = 'Template v2.pdf' from public.resource_library where id = test.id('res_ru1_template')),
               'M63: ... then the team''s Deputy opens it (the latest version)');
reset role; select test.login('r_tl3'); set role authenticated;
select test.ok(not exists (select 1 from storage.objects where bucket_id = 'leader-resources'), 'M63: another team''s Team Lead cannot open it');
reset role; select test.login('r_tl'); set role authenticated;
with x as (delete from storage.objects where bucket_id = 'leader-resources' returning 1)
select test.ok(0 = (select count(*) from x),
               'M63: a published file is never deleted');
reset role; select test.login('r_ph'); set role authenticated;
select test.throws(format($q$insert into public.resource_versions (church_id, resource_id, file_path, file_name, file_size, status) values (app.current_church_id(), %L, %L, 'b.pdf', 10, 'draft')$q$,
                          test.id('res_ru2_video'), test.id('churchA') || '/' || test.id('res_ru1_template') || '/' || test.id('file_ru1') || '.pdf'),
                   'M63: a version cannot point at another resource''s file');
reset role; select test.login('');
select test.ok((select count(*) from public.audit_log where table_name in ('resources', 'resource_versions')) >= 15,
               'M63: changes to resources are in the audit log');
select test.ok(not has_function_privilege('anon', 'app.can_edit_resource(uuid)', 'execute')
               and not has_table_privilege('anon', 'public.resources', 'select')
               and not has_table_privilege('anon', 'public.resource_library', 'select'),
               'M63: nothing here for anyone not signed in');

-- =====================================================================================
-- Migration 64 (Paul, 8 Dec 2026): costed action points and bottom-up budgets. Money lines on
-- action points and milestones, the owner records actuals, Finance sets the alert tolerance,
-- the money summary, budget alerts, and the suggestion from past events.
-- =====================================================================================
reset role; select test.login('');
do $$
declare a uuid := test.id('churchA'); v uuid; i int;
begin
  -- An approved small event owned by the Operations Lead, with a 200 pound budget.
  insert into public.projects (church_id, level, name, starts_at, ends_at, type_id, status, owner_user_id)
  values (a, 'church', 'M64 gala', now() + interval '60 days', now() + interval '60 days 3 hours', test.id('tBible'), 'approved', test.id('ops'))
  returning id into v; insert into test.ids values ('m64ev', v);
  insert into public.event_plans (church_id, project_id, size, complexity, budget_estimate_gbp, budget_status)
  values (a, v, 'small', 'low', 200, 'pending');
  -- Three past events of the same type and size with actual costs 100, 200 and 300.
  for i in 1..3 loop
    insert into public.projects (church_id, level, name, starts_at, ends_at, type_id, status, owner_user_id)
    values (a, 'church', 'M64 past ' || i, now() - (i || ' months')::interval, now() - (i || ' months')::interval + interval '2 hours', test.id('tBible'), 'done', test.id('ops'))
    returning id into v;
    insert into public.event_plans (church_id, project_id, size, complexity) values (a, v, 'small', 'low');
    insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp, actual_gbp, status)
    values (a, v, 6, 'Venue', 'cost', 90, i * 100, 'done');
  end loop;
end $$;

-- Lines: a cost or an income; no amounts without a kind; never negative.
select test.login('ops'); set role authenticated;
select test.throws(format($q$insert into public.event_plan_actions (church_id, project_id, section_no, description, estimated_gbp) values (app.current_church_id(), %L, 6, 'No kind', 10)$q$, test.id('m64ev')),
                   'M64: an amount needs a kind (cost or income)');
select test.throws(format($q$insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp) values (app.current_church_id(), %L, 6, 'Negative', 'cost', -5)$q$, test.id('m64ev')),
                   'M64: an amount is never negative');
select test.lives(format($q$insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp, money_note, owner_user_id) values (app.current_church_id(), %L, 6, 'Hire the hall', 'cost', 150, 'Hall, 3 hours', %L)$q$, test.id('m64ev'), test.id('ul_a')),
                  'M64: the project''s manager adds a costed action point for a leader');
select test.lives(format($q$insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp) values (app.current_church_id(), %L, 10, 'Refreshments', 'cost', 40)$q$, test.id('m64ev')),
                  'M64: ... and another in a different section');
select test.lives(format($q$insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp) values (app.current_church_id(), %L, 9, 'Ticket sales', 'income', 60)$q$, test.id('m64ev')),
                  'M64: ... and an income line');
reset role; select test.login('');
insert into test.ids select 'm64hall', id from public.event_plan_actions where description = 'Hire the hall' and project_id = test.id('m64ev');

-- Actuals: the leader given the action point records what was spent, nothing else.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.event_plan_actions set actual_gbp = 210, status = 'done' where id = %L$q$, test.id('m64hall')),
                  'M64: the action point''s leader records the actual amount');
select test.throws(format($q$update public.event_plan_actions set estimated_gbp = 500 where id = %L$q$, test.id('m64hall')),
                   'M64: ... but cannot change the estimate');
reset role;
select test.login('ph'); set role authenticated;
update public.event_plan_actions set actual_gbp = 1 where id = test.id('m64hall');
reset role;
select test.ok((select actual_gbp = 210 from public.event_plan_actions where id = test.id('m64hall')),
               'M64: a leader who neither manages the project nor holds the action point cannot record an actual');

-- Tolerance: Finance sets it; every leader reads it; nobody else changes it.
select test.login('ops'); set role authenticated;
select test.throws($q$insert into public.budget_settings (church_id, tolerance_pct, tolerance_gbp) values (app.current_church_id(), 1, 1)$q$,
                   'M64: only Finance sets the alert tolerance');
reset role;
select test.login('finance'); set role authenticated;
select test.throws($q$insert into public.budget_settings (church_id, tolerance_pct, tolerance_gbp) values (app.current_church_id(), null, null)$q$,
                   'M64: the tolerance needs a percentage or an amount');
select test.lives($q$insert into public.budget_settings (church_id, tolerance_pct, tolerance_gbp, updated_by) values (app.current_church_id(), 10, 20, gen_random_uuid())$q$,
                  'M64: Finance sets a percentage and an amount');
select test.throws(format($q$insert into public.budget_settings (church_id, tolerance_pct) values (%L, 5)$q$, test.id('churchB')),
                   'M64: Finance cannot set another church''s tolerance');
reset role;
select test.ok((select updated_by = test.id('finance') from public.budget_settings where church_id = test.id('churchA')),
               'M64: who set the tolerance is recorded by the database');
select test.login('ul_a'); set role authenticated;
select test.ok((select tolerance_gbp = 20 from public.budget_settings), 'M64: every leader reads the tolerance');
update public.budget_settings set tolerance_gbp = 99999;
reset role;
select test.ok((select tolerance_gbp = 20 from public.budget_settings where church_id = test.id('churchA')),
               'M64: a leader who is not Finance cannot change it');
select test.ok(exists (select 1 from public.audit_log where table_name = 'budget_settings'), 'M64: tolerance changes are in the audit log');

-- Summary before Finance decides: no alert while the budget waits.
select test.login('ul_a'); set role authenticated;
select test.ok((select (m->>'cost_estimated')::numeric = 190 and (m->>'cost_actual')::numeric = 210
                       and (m->>'cost_forecast')::numeric = 250 and (m->>'income_forecast')::numeric = 60
                       and (m->>'net_forecast')::numeric = 190 and (m->>'top_down')::numeric = 200
                       and m->'approved' = 'null'::jsonb and not (m->>'alert')::boolean
                       from public.project_money(test.id('m64ev')) m),
               'M64: every leader sees the bottom-up, actual and forecast figures beside the estimate');
select test.ok((select (m->'suggestion'->>'events')::int = 3 and (m->'suggestion'->>'median')::numeric = 200
                       and (m->'suggestion'->>'suggested')::numeric = 220
                       from public.project_money(test.id('m64ev')) m),
               'M64: the suggestion is the median of three past events of the same type and size, plus 10%');
reset role;

-- Finance approves the 200 pound budget; 250 forecast is 50 over: past 10% and past 20 pounds.
select test.login('finance'); set role authenticated;
select test.lives(format($q$update public.event_plans set budget_status = 'approved' where project_id = %L$q$, test.id('m64ev')),
                  'M64: Finance approves once action points are costed');
reset role;
select test.ok((select status = 'approved' from public.projects where id = test.id('m64ev')),
               'M64: a bottom-up figure over the estimate does not by itself reopen the approval (option B)');
select test.login('ops'); set role authenticated;
select test.ok((select (m->>'alert')::boolean and (m->>'over')::numeric = 50 and (m->>'basis')::numeric = 200
                       from public.project_money(test.id('m64ev')) m),
               'M64: 50 pounds over a 200 pound budget passes both measures and alerts');
select test.ok(exists (select 1 from public.budget_alerts() b where b.project_id = test.id('m64ev') and b.over = 50),
               'M64: the project''s manager sees the budget alert');
reset role;
select test.login('finance'); set role authenticated;
select test.ok(exists (select 1 from public.budget_alerts() b where b.project_id = test.id('m64ev')),
               'M64: Finance sees the budget alert');
-- Both measures must be passed: raise the amount to 60 pounds and the 50 pound overrun is quiet.
update public.budget_settings set tolerance_gbp = 60;
select test.ok(not exists (select 1 from public.budget_alerts() b where b.project_id = test.id('m64ev')),
               'M64: with both measures set, an overrun below the amount does not alert');
update public.budget_settings set tolerance_gbp = 20;
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok(not exists (select 1 from public.budget_alerts() b where b.project_id = test.id('m64ev')),
               'M64: a leader who does not manage the project gets no alert for it');
reset role;
select test.login('b_ops'); set role authenticated;
select test.ok(public.project_money(test.id('m64ev')) is null, 'M64: another church''s project gives no figures');
select test.ok(not exists (select 1 from public.budget_alerts() b where b.project_id = test.id('m64ev')),
               'M64: ... and no alert');
reset role;

-- Goal-based projects: milestones carry money; once approved only the actual changes.
select test.login('ul_a'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, is_goal)
  values (test.id('churchA'), 'unit', test.id('A1'), 'M64 goal', now() + interval '1 month', now() + interval '6 months', true)
  returning id into v;
  perform set_config('test.m64goal', v::text, false);
end $$;
reset role; select test.login('');
insert into test.ids values ('m64goal', current_setting('test.m64goal')::uuid);
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.project_milestones (project_id, title, due_on, money_kind, estimated_gbp) values (%L, 'New lights', current_date + 40, 'cost', 500)$q$, test.id('m64goal')),
                  'M64: a goal project''s milestone carries a cost');
reset role; select test.login('');
update public.projects set status = 'approved' where id = test.id('m64goal');
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.project_milestones set actual_gbp = 560 where project_id = %L$q$, test.id('m64goal')),
                  'M64: after approval the manager records the actual amount');
select test.throws(format($q$update public.project_milestones set estimated_gbp = 900 where project_id = %L$q$, test.id('m64goal')),
                   'M64: ... but the approved estimate is fixed');
select test.ok((select (m->>'kind') = 'goal' and (m->>'basis')::numeric = 500 and (m->>'over')::numeric = 60
                       and (m->>'alert')::boolean from public.project_money(test.id('m64goal')) m),
               'M64: a goal project''s actuals are measured against its own estimates');
reset role;

-- Security review 74 (A03): a Team Lead who ticks for a committee member records no amount.
reset role; select test.login('');
insert into public.project_committee_members (church_id, project_id, person_id)
select test.id('churchA'), x, test.id('pX') from unnest(array[test.id('ev43'), test.id('m64goal')]) x
on conflict do nothing;
insert into public.event_plan_actions (church_id, project_id, section_no, description, person_id, money_kind, estimated_gbp)
values (test.id('churchA'), test.id('ev43'), 6, 'M64 member buys paint', test.id('pX'), 'cost', 25);
insert into public.project_milestones (church_id, project_id, title, due_on, person_id, money_kind, estimated_gbp)
values (test.id('churchA'), test.id('m64goal'), 'M64 member quotes', current_date + 20, test.id('pX'), 'cost', 80);
select test.login('ul_b'); set role authenticated;
select test.lives($q$update public.event_plan_actions set status = 'done' where description = 'M64 member buys paint'$q$,
                  'M64: the member''s Team Lead still ticks their costed action point');
select test.throws($q$update public.event_plan_actions set actual_gbp = 25 where description = 'M64 member buys paint'$q$,
                   'M64: ... but does not record what was spent');
select test.throws($q$update public.project_milestones set actual_gbp = 80 where title = 'M64 member quotes'$q$,
                   'M64: ... nor on the member''s milestone');
reset role;

-- Security review 74 (A01): with costed action points, "no budget needed" is Finance's call.
reset role; select test.login('');
do $$
declare v uuid;
begin
  insert into public.projects (church_id, level, unit_id, name, starts_at, ends_at, owner_user_id)
  values (test.id('churchA'), 'church', null, 'M64 waiver', now() + interval '60 days', now() + interval '60 days 2 hours', test.id('ul_a'))
  returning id into v;
  insert into test.ids values ('m64waive', v);
  insert into public.event_plans (church_id, project_id, size, complexity) values (test.id('churchA'), v, 'small', 'low');
  insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp)
  values (test.id('churchA'), v, 6, 'Big spend', 'cost', 5000);
end $$;
select test.login('ul_a'); set role authenticated;
update public.event_plans set funding_source_note = 'Donor gift' where project_id = test.id('m64waive');
select test.throws(format($q$update public.event_plans set budget_status = 'not_needed' where project_id = %L$q$, test.id('m64waive')),
                   'M64: the owner cannot waive the budget while action points carry costs');
reset role;
select test.login('finance'); set role authenticated;
select test.lives(format($q$update public.event_plans set budget_status = 'not_needed' where project_id = %L$q$, test.id('m64waive')),
                  'M64: ... Finance can, once the funding source is stated');
reset role;

-- Security review 74 (A02): money changes are in the audit log.
select test.ok(exists (select 1 from public.audit_log where table_name = 'event_plan_actions' and record_id = test.id('m64hall'))
               and exists (select 1 from public.audit_log where table_name = 'project_milestones'),
               'M64: who entered or changed money on action points and milestones is in the audit log');

-- Decision 9 (Paul, 8 Dec 2026): new costs on approved projects are allowed and flagged to the
-- Resident Pastor, the Operations Lead and Finance; costs after closure are still recorded.
select test.login('ops'); set role authenticated;
select test.lives(format($q$insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp) values (app.current_church_id(), %L, 6, 'Extra chairs', 'cost', 35)$q$, test.id('m64ev')),
                  'M64: an approved event adds a new cost');
reset role;
select test.login('finance'); set role authenticated;
select test.ok(exists (select 1 from public.leader_notices n where n.kind = 'unplanned_cost' and n.audience = 'finance'
                       and (n.detail->>'project')::uuid = test.id('m64ev') and (n.detail->>'amount')::numeric = 35
                       and n.detail->>'line' = 'Extra chairs' and n.seen_at is null),
               'M64: Finance is told of the new cost on an approved project');
reset role;
select test.login('rp'); set role authenticated;
select test.ok(exists (select 1 from public.leader_notices n where n.kind = 'unplanned_cost' and (n.detail->>'project')::uuid = test.id('m64ev')),
               'M64: ... and so is the Resident Pastor');
reset role;
select test.login('ul_a'); set role authenticated;
select test.ok(not exists (select 1 from public.leader_notices n where n.kind = 'unplanned_cost'),
               'M64: other leaders do not read these notices');
select test.lives(format($q$insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp) values (app.current_church_id(), %L, 6, 'Draft spend', 'cost', 10)$q$, test.id('m64waive')),
                  'M64: a cost on a project not yet approved ...');
reset role;
select test.ok(not exists (select 1 from public.leader_notices n where n.kind = 'unplanned_cost' and n.detail->>'line' = 'Draft spend'),
               'M64: ... is part of the plan and is not flagged');

-- Goal project, approved: a new money milestone is allowed and flagged; a plain one is not.
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$insert into public.project_milestones (project_id, title, due_on, money_kind, estimated_gbp) values (%L, 'Extra cabling', current_date + 10, 'cost', 120)$q$, test.id('m64goal')),
                  'M64: an approved goal project adds a new cost');
select test.throws(format($q$insert into public.project_milestones (project_id, title, due_on) values (%L, 'New scope', current_date + 10)$q$, test.id('m64goal')),
                   'M64: ... but not a new milestone without money (the plan stays fixed)');
reset role;
select test.ok(exists (select 1 from public.leader_notices n where n.kind = 'unplanned_cost' and n.audience = 'operations_lead'
                       and n.detail->>'line' = 'Extra cabling'),
               'M64: the new cost on the goal project is flagged');

-- Goal project, closed: actuals and after-the-fact costs only.
select test.login('');
update public.projects set status = 'done' where id = test.id('m64goal');
select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.project_milestones set actual_gbp = 130 where project_id = %L and title = 'Extra cabling'$q$, test.id('m64goal')),
                  'M64: after closure the manager still records what was spent');
select test.lives(format($q$insert into public.project_milestones (project_id, title, due_on, done_on, money_kind, actual_gbp) values (%L, 'Late invoice', current_date, current_date, 'cost', 45)$q$, test.id('m64goal')),
                  'M64: ... and adds a cost that came up after closure');
select test.throws(format($q$insert into public.project_milestones (project_id, title, due_on, money_kind, actual_gbp) values (%L, 'Open line', current_date, 'cost', 45)$q$, test.id('m64goal')),
                   'M64: ... already met, so the closed project gains no open milestone');
select test.throws(format($q$update public.project_milestones set title = 'Renamed' where project_id = %L and title = 'Late invoice'$q$, test.id('m64goal')),
                   'M64: ... and nothing else changes');
reset role;
select test.ok(exists (select 1 from public.leader_notices n where n.kind = 'unplanned_cost' and n.detail->>'line' = 'Late invoice'
                       and (n.detail->>'closed')::boolean and (n.detail->>'amount')::numeric = 45),
               'M64: a cost after closure is flagged too');
-- Security review 75: actual-only spend is flagged (B01); after approval only a costed line
-- is added (B02); raising a figure back is not flagged twice (B03); cancelled and finished
-- events' action points (B04).
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.project_milestones (project_id, title, due_on, done_on, money_kind) values (%L, 'Empty line', current_date, current_date, 'income')$q$, test.id('m64goal')),
                   'R75: a closed project gains no line without a cost and its amount');
select test.lives(format($q$insert into public.project_milestones (project_id, title, due_on, done_on, money_kind, actual_gbp) values (%L, 'Taxi', current_date, current_date, 'cost', 1)$q$, test.id('m64goal')),
                  'R75: ... a cost with its amount is added');
select test.lives(format($q$update public.project_milestones set actual_gbp = 600 where project_id = %L and title = 'Taxi'$q$, test.id('m64goal')),
                  'R75: ... and its amount raised later');
reset role;
select test.ok(exists (select 1 from public.leader_notices n where n.kind = 'unplanned_cost' and n.audience = 'finance'
                       and n.detail->>'line' = 'Taxi' and (n.detail->>'amount')::numeric = 599),
               'R75: raising an actual amount after closure is flagged');
select test.login('ops'); set role authenticated;
update public.event_plan_actions set estimated_gbp = 0 where description = 'Extra chairs';
update public.event_plan_actions set estimated_gbp = 35 where description = 'Extra chairs';
reset role;
select test.ok((select count(*) from public.leader_notices n where n.kind = 'unplanned_cost' and n.audience = 'finance' and n.detail->>'line' = 'Extra chairs') = 1,
               'R75: lowering and raising a figure again is not flagged twice');
select test.login('');
update public.projects set status = 'cancelled' where id = test.id('m64waive');
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, estimated_gbp) values (app.current_church_id(), %L, 6, 'After cancel', 'cost', 5)$q$, test.id('m64waive')),
                   'R75: a cancelled event''s action points do not change (add)');
select test.throws(format($q$delete from public.event_plan_actions where project_id = %L and description = 'Draft spend'$q$, test.id('m64waive')),
                   'R75: ... (delete)');
reset role;
select test.login('');
update public.projects set status = 'done' where id = test.id('m64ev');
select test.login('ops'); set role authenticated;
select test.lives($q$update public.event_plan_actions set actual_gbp = 40 where description = 'Refreshments'$q$,
                  'R75: a finished event still records what was spent');
select test.throws($q$update public.event_plan_actions set estimated_gbp = 1 where description = 'Refreshments'$q$,
                   'R75: ... but its plan is fixed');
select test.lives(format($q$insert into public.event_plan_actions (church_id, project_id, section_no, description, money_kind, actual_gbp) values (app.current_church_id(), %L, 12, 'Late hire invoice', 'cost', 25)$q$, test.id('m64ev')),
                  'R75: ... and can add a cost that came up afterwards');
reset role;
select test.ok(exists (select 1 from public.leader_notices n where n.kind = 'unplanned_cost' and n.detail->>'line' = 'Late hire invoice' and (n.detail->>'closed')::boolean),
               'R75: ... which is flagged');
select test.ok(not has_function_privilege('authenticated', 'app.flag_unplanned_cost()', 'execute'),
               'M64: the flagging function is not callable directly');

-- Nothing for anyone not signed in.
select test.ok(not has_function_privilege('anon', 'public.project_money(uuid)', 'execute')
               and not has_function_privilege('anon', 'public.budget_alerts()', 'execute')
               and not has_table_privilege('anon', 'public.budget_settings', 'select')
               and not has_function_privilege('authenticated', 'app.event_plan_money_rules()', 'execute'),
               'M64: nothing here for anyone not signed in, and the rule function is not callable');

-- ---------- Migration 65: network foundation (network sign-ins see no church data) -------
-- Fixture (as the database owner): a second network holding church B, and network sign-ins.
-- 'coord' (TEC Manchester's G-Squad Coordinator) also holds a network portfolio, to check
-- that holding both kinds of sign-in changes nothing on the church side.
do $$
declare
  n_a uuid := (select network_id from public.churches where id = test.id('churchA'));
  n_b uuid;
  u text;
  v uuid;
begin
  insert into test.ids values ('netA', n_a);
  insert into public.networks (name, slug) values ('Other Network', 'other-network') returning id into n_b;
  insert into test.ids values ('netB', n_b);
  update public.churches set network_id = n_b where id = test.id('churchB');
  foreach u in array array['net_admin','net_pastor','net_port','net_none','netb_pastor'] loop
    v := gen_random_uuid();
    insert into auth.users (id, email) values (v, u || '@example.org');
    insert into test.ids values (u, v);
    perform app.add_network_user(v, case when u = 'netb_pastor' then n_b else n_a end, initcap(u));
  end loop;
  perform app.add_network_user(test.id('coord'), n_a, 'Coord');
  insert into public.network_role_assignments (network_id, user_id, role, portfolio) values
    (n_a, test.id('net_admin'),   'network_admin', null),
    (n_a, test.id('net_pastor'),  'network_pastor', null),
    (n_a, test.id('net_port'),    'network_portfolio', 'Maturity'),
    (n_a, test.id('coord'),       'network_portfolio', 'Maturity'),
    (n_b, test.id('netb_pastor'), 'network_pastor', null);
end $$;

select test.ok((select count(*) = 0 from public.churches where network_id is null),
               'M65: every church belongs to a network');
select test.ok(not has_function_privilege('authenticated', 'app.add_network_user(uuid, uuid, text)', 'execute'),
               'M65: signed-in users cannot add network sign-ins (server only)');
select test.ok(not has_table_privilege('authenticated', 'public.network_role_assignments', 'insert'),
               'M65: no direct writes to network roles');
select test.ok(test.err(format('select app.add_network_user(%L, %L, %L)', test.id('netb_pastor'), test.id('netA'), 'X'))
                 like 'That account already belongs to another network%',
               'M65: a sign-in cannot be moved silently into another network');

-- Counts every row the current role can see in every public table that has row-level
-- security, except the network tables and churches/networks (checked separately).
create function test.visible_church_rows() returns bigint language plpgsql as $$
declare t record; n bigint; total bigint := 0;
begin
  for t in select c.relname from pg_class c join pg_namespace s on s.oid = c.relnamespace
           where s.nspname = 'public' and c.relkind = 'r' and c.relrowsecurity
             and c.relname not in ('networks','churches','network_users','network_role_assignments','network_audit_log','network_settings')
  loop
    begin
      execute format('select count(*) from public.%I', t.relname) into n;
    exception when insufficient_privilege then n := 0;
    end;
    total := total + n;
  end loop;
  return total;
end $$;
grant execute on function test.visible_church_rows() to authenticated;

-- Baseline: what the Coordinator sees as a church user, before network rights apply.
select test.login('coord'); select set_config('request.jwt.claim.aal', 'aal1', false); set role authenticated;
create temp table m65_coord_before as select test.visible_church_rows() as n;
reset role;

-- Network Pastor, two-step sign-in passed.
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.visible_church_rows() = 0, 'M65: a Network Pastor sees no row of any church table');
select test.ok((select count(*) from public.people) = 0 and (select count(*) from public.audit_log) = 0,
               'M65: ... including people and the church audit log');
select test.ok(app.current_church_id() is null, 'M65: a network sign-in has no church');
select test.ok((select count(*) from public.churches where network_id = test.id('netA')) >= 1
               and (select count(*) from public.churches where id = test.id('churchB')) = 0,
               'M65: a Network Pastor sees the churches of their own network only');
select test.ok((select count(*) from public.networks) = 1, 'M65: ... and only their own network');
select test.ok((select count(*) from public.network_users where id = test.id('netb_pastor')) = 0,
               'M65: another network''s sign-ins are hidden');
select test.ok((select count(*) from public.network_audit_log) > 0, 'M65: the Network Pastor reads the network log');
select test.ok(test.err(format('select public.grant_network_role(%L, %L)', test.id('net_none'), 'network_pastor'))
                 like 'Only a Network Admin%', 'M65: a Network Pastor cannot give network roles');
select test.throws(format('insert into public.people (church_id, first_name, surname, date_joined) values (%L, %L, %L, current_date)',
                          test.id('churchA'), 'X', 'Y'),
                   'M65: a Network Pastor cannot add a church member');
select test.lives(format('update public.churches set network_id = %L where id = %L', test.id('netB'), test.id('churchA')),
                  'M65: (an attempt to move a church runs but matches no row)');
reset role;
select test.ok((select network_id from public.churches where id = test.id('churchA')) = test.id('netA'),
               'M65: a Network Pastor cannot move a church to another network');
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;

-- Same Network Pastor without two-step sign-in: no network rights at all.
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal1', false); set role authenticated;
select test.ok(app.current_network_id() is null and not app.is_network_leader(),
               'M65: network rights need two-step sign-in');
select test.ok((select count(*) from public.churches) = 0 and (select count(*) from public.network_users) = 0,
               'M65: ... without it nothing network-level is visible');
reset role;

-- SECURITY REVIEW N01: on Supabase the verified JWT arrives as request.jwt.claims; when it is
-- there, a single-claim request.jwt.claim.aal (however set) must not override it.
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false);
select set_config('request.jwt.claims', '{"aal":"aal1"}', false); set role authenticated;
select test.ok(app.current_network_id() is null and not app.is_network_leader(),
               'N01: an aal1 JWT is not lifted to aal2 by request.jwt.claim.aal');
reset role;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false); set role authenticated;
select test.ok(app.current_network_id() = test.id('netA'), 'N01: ... and an aal2 JWT gives network rights');
reset role;
select set_config('request.jwt.claims', '', false);
select test.ok(not has_function_privilege('anon', 'public.grant_network_role(uuid, public.network_role, text)', 'execute')
               and not has_table_privilege('anon', 'public.network_users', 'select'),
               'N05: anon has no network rights');

-- A network sign-in with no role reads nothing.
select test.login('net_none'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select count(*) from public.churches) = 0 and (select count(*) from public.network_users) = 0
               and (select count(*) from public.network_audit_log) = 0,
               'M65: a network sign-in with no role sees nothing');
reset role;

-- Portfolio leader: no log, no church rows.
select test.login('net_port'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.visible_church_rows() = 0 and (select count(*) from public.network_audit_log) = 0,
               'M65: a portfolio leader sees no church rows and not the network log');
reset role;

-- The Coordinator also holds a network portfolio: church rights are unchanged.
select test.login('coord'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.visible_church_rows() = (select n from m65_coord_before),
               'M65: a church leader with a network portfolio sees exactly the same church rows');
select test.ok(app.current_church_id() = test.id('churchA'), 'M65: ... and keeps their own church');
select test.ok((select count(*) from public.churches where id = test.id('churchB')) = 0,
               'M65: ... and sees no church outside their network');
reset role;

-- Network Admin: gives and ends roles, never their own; everything is logged.
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.visible_church_rows() = 0, 'M65: a Network Admin sees no church rows');
-- (Migration 67: Network Admins give portfolio roles only, so these use one.)
select test.ok(test.err(format('select public.grant_network_role(%L, %L, %L)', test.id('net_admin'), 'network_portfolio', 'Maturity'))
                 like 'You cannot change your own%', 'M65: a Network Admin cannot give themselves a role');
select test.ok(test.err(format('select public.grant_network_role(%L, %L, %L)', test.id('netb_pastor'), 'network_portfolio', 'Maturity'))
                 like 'That person has no active network sign-in%', 'M65: ... nor give a role in another network');
select test.ok(test.err(format('select public.grant_network_role(%L, %L)', test.id('net_none'), 'network_portfolio'))
                 <> '', 'M65: a portfolio role must name its portfolio');
select test.lives(format('select public.grant_network_role(%L, %L, %L)', test.id('net_none'), 'network_portfolio', 'Pastoral Care'),
                  'M65: a Network Admin gives a portfolio role');
select test.ok(test.err(format('select public.deactivate_network_user(%L)', test.id('net_admin')))
                 like 'You cannot switch off your own%', 'M65: a Network Admin cannot switch off their own sign-in');
select test.lives(format('select public.end_network_role((select id from public.network_role_assignments where user_id = %L and is_active))',
                         test.id('net_none')), 'M65: a Network Admin ends a role');
select test.lives(format('select public.deactivate_network_user(%L)', test.id('net_port')),
                  'M65: a Network Admin switches off a leaver''s network sign-in');
reset role;
select test.ok((select count(*) from public.network_audit_log
                where action in ('grant_network_role','end_network_role','deactivate_network_user')
                  and actor_id = test.id('net_admin')) = 3,
               'M65: role changes are in the network log with who made them');
select test.ok((select count(*) = 0 from public.network_role_assignments where user_id = test.id('net_port') and is_active),
               'M65: switching off a sign-in ends its roles');
-- SECURITY REVIEW N05: remaining checks on the logged functions.
select test.login('net_port'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(not app.is_network_leader() and (select count(*) from public.churches) = 0,
               'N05: a switched-off sign-in has no network rights');
reset role;
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err('select public.rename_network(''X'')') like 'Only a Network Admin%',
               'N05: only a Network Admin renames the network');
reset role;
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.end_network_role((select id from public.network_role_assignments where user_id = %L and is_active))',
                               test.id('net_admin'))) ~ 'You cannot change your own|appointed by the host|changed by the host',
               'N05: a Network Admin cannot end their own role');
select test.ok(test.err(format('select public.end_network_role(%L)',
                               (select id from public.network_role_assignments where user_id = test.id('netb_pastor'))))
                 like 'No such active network role%',
               'N05: ... nor a role in another network');
select test.lives('select public.rename_network(''TEC Churches'')', 'N05: a Network Admin renames the network');
reset role;
select test.ok((select name from public.networks where id = test.id('netA')) = 'TEC Churches'
               and exists (select 1 from public.network_audit_log where action = 'rename_network' and actor_id = test.id('net_admin')),
               'N05: ... and the rename is logged');
-- SECURITY REVIEW N02: a church leader can only join their own church's network.
select test.ok(test.err(format('select app.add_network_user(%L, %L, %L)', test.id('rp'), test.id('netB'), 'X'))
                 like 'That account''s church is in another network%',
               'N02: a church leader cannot be given a sign-in in another network');
-- SECURITY REVIEW N03: switching a leaver back on is logged as such, and their roles stay ended.
select app.add_network_user(test.id('net_port'), test.id('netA'), 'Net_Port');
select test.ok((select (detail->>'reactivated')::boolean from public.network_audit_log
                where action = 'add_network_user' and record_id = test.id('net_port') order by id desc limit 1)
               and not exists (select 1 from public.network_role_assignments where user_id = test.id('net_port') and is_active),
               'N03: re-adding a sign-in is logged as a reactivation and gives back no role');
-- SECURITY REVIEW N04: moving a church between networks is logged in both networks.
select test.ok((select count(*) from public.network_audit_log where record_id = test.id('churchB')
                and action in ('church_left_network', 'church_joined_network')) = 2,
               'N04: a church move is in both networks'' logs');

-- A church Resident Pastor gains nothing network-level.
select test.login('rp'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select count(*) from public.network_users) = 0 and (select count(*) from public.network_audit_log) = 0,
               'M65: church leaders without a network role see no network sign-ins or log');
select test.ok((select count(*) from public.networks) = 1, 'M65: ... but can read their own church''s network name');
reset role;
select set_config('request.jwt.claim.aal', '', false);
select test.login('');
-- ---------- M66: time off reasons, decline comments, emails, leaders off this year ------
-- abs_dep (Deputy) books for their Team Lead abs_tl (also the proxy, the allowed case).
reset role;
select test.login('abs_dep'); set role authenticated;
select test.lives(format($q$select public.request_absence(app.london_today() + 200, app.london_today() + 201, %L, '  Family matter  ')$q$, test.id('abs_tl')),
                  'M67: a leader books time off with a reason');
select test.throws(format($q$select public.request_absence(app.london_today() + 205, app.london_today() + 206, %L, repeat('x', 501))$q$, test.id('abs_tl')),
                   'M67: a reason over 500 characters is refused');
select test.ok((select reason = 'Family matter' from public.absence_list() where mine and starts_on = app.london_today() + 200),
               'M67: the leader sees their own reason (trimmed)');
reset role;
select test.login('abs_ph'); set role authenticated;
select test.ok((select reason is null from public.absence_list() where starts_on = app.london_today() + 200 and person_name = 'Abs_Dep'),
               'M67: another leader sees the time off but not the reason');
select test.throws($q$select reason from public.absences limit 1$q$, 'M67: the reason cannot be read from the table');
select test.throws($q$select decision_note from public.absences limit 1$q$, 'M67: nor the decision note');
select test.lives($q$select id, starts_on, status, cancelled_at from public.absences limit 1$q$, 'M67: ... the other columns still can');
select test.ok(not has_table_privilege('authenticated', 'public.absence_emails', 'select')
               and not has_table_privilege('authenticated', 'public.absence_emails', 'insert')
               and not has_table_privilege('anon', 'public.absence_emails', 'select'),
               'M67: nobody signed in reads or writes the email queue');
select test.throws($q$select * from public.absence_email_claim(10)$q$, 'M67: a leader cannot claim the queue');
select test.throws(format($q$select public.absence_email_finish(%L)$q$, gen_random_uuid()), 'M67: ... nor mark an email sent');
reset role;
select test.ok((select count(*) = 1 from public.absence_emails e join public.absences a on a.id = e.absence_id
                where a.starts_on = app.london_today() + 200 and e.kind = 'approval_needed' and e.recipient = test.id('abs_tl')),
               'M67: the Team Lead who decides is emailed (and only them)');
select test.login('rp'); set role authenticated;
select test.ok((select reason is null and can_decide from public.absence_list() where starts_on = app.london_today() + 200 and person_name = 'Abs_Dep'),
               'R77 C01: the Resident Pastor may decide it but, off its route, does not see the reason');
reset role;
select test.login('abs_tl'); set role authenticated;
select test.ok((select reason = 'Family matter' and can_decide from public.absence_list() where starts_on = app.london_today() + 200 and person_name = 'Abs_Dep'),
               'M67: the leader who decides sees the reason');
select test.throws(format($q$select public.decide_absence((select id from public.absences where user_id = %L and starts_on = app.london_today() + 200), false)$q$, test.id('abs_dep')),
                   'M67: declining needs a comment');
select test.throws(format($q$select public.decide_absence((select id from public.absences where user_id = %L and starts_on = app.london_today() + 200), false, '   ')$q$, test.id('abs_dep')),
                   'M67: ... a blank one does not count');
select test.lives(format($q$select public.decide_absence((select id from public.absences where user_id = %L and starts_on = app.london_today() + 200), false, 'Christmas services need you')$q$, test.id('abs_dep')),
                  'M67: declined with a comment');
select test.ok((select reason is null and decision_note = 'Christmas services need you' from public.absence_list() where starts_on = app.london_today() + 200 and person_name = 'Abs_Dep'),
               'R77 C02: declining clears the reason; the decider sees their comment');
reset role;
select test.login('abs_dep'); set role authenticated;
select test.ok((select decision_note = 'Christmas services need you' from public.absence_list() where mine and starts_on = app.london_today() + 200),
               'M67: the leader sees why it was declined');
reset role;
select test.login('abs_ph'); set role authenticated;
select test.ok((select decision_note is null from public.absence_list() where starts_on = app.london_today() + 200 and person_name = 'Abs_Dep'),
               'M67: other leaders do not see the comment');
reset role;
select test.ok((select count(*) = 1 from public.absence_emails e join public.absences a on a.id = e.absence_id
                where a.starts_on = app.london_today() + 200 and e.kind = 'declined' and e.recipient = test.id('abs_dep')),
               'M67: the leader is emailed the decision');

-- Approved with a comment: the leader and the proxy are told; cancelled while waiting: the
-- decider is told it was withdrawn.
select test.login('abs_dep'); set role authenticated;
select test.lives(format($q$select public.request_absence(app.london_today() + 210, app.london_today() + 211, %L)$q$, test.id('abs_tl')),
                  'M67: a reason is optional');
select test.lives(format($q$select public.request_absence(app.london_today() + 220, app.london_today() + 221, %L, 'Course')$q$, test.id('abs_tl')),
                  'M67: another booking');
select test.lives($q$select public.cancel_absence((select id from public.absences where user_id = auth.uid() and starts_on = app.london_today() + 220))$q$,
                  'M67: withdrawn while waiting');
select test.lives(format($q$select public.request_absence(app.london_today() + 230, app.london_today() + 231, %L, 'Appointment')$q$, test.id('abs_tl')),
                  'R77 C02: one more booking with a reason');
select test.lives($q$select public.clear_absence_reason((select id from public.absences where user_id = auth.uid() and starts_on = app.london_today() + 230))$q$,
                  'R77 C02: the leader removes their own reason');
reset role;
select test.ok((select reason is null from public.absences where user_id = test.id('abs_dep') and starts_on = app.london_today() + 230)
               and (select reason is null from public.absences where user_id = test.id('abs_dep') and starts_on = app.london_today() + 220),
               'R77 C02: ... and a cancelled request keeps no reason');
select test.login('abs_tl'); set role authenticated;
select test.throws($q$select public.clear_absence_reason((select id from public.absences where starts_on = app.london_today() + 230))$q$,
                   'R77 C02: nobody else removes it');
reset role;
select test.login('abs_dep'); set role authenticated;
select test.lives($q$select public.cancel_absence((select id from public.absences where user_id = auth.uid() and starts_on = app.london_today() + 230))$q$,
                  'R77: tidy up');
reset role;
select test.login('abs_tl'); set role authenticated;
select test.lives(format($q$select public.decide_absence((select id from public.absences where user_id = %L and starts_on = app.london_today() + 210), true, 'Enjoy it')$q$, test.id('abs_dep')),
                  'M67: approved with a comment');
reset role;
select test.ok((select array_agg(e.kind || ':' || case e.recipient when test.id('abs_dep') then 'leader' when test.id('abs_tl') then 'tl' else 'other' end order by e.kind)
                  = array['approval_needed:tl', 'approved:leader', 'proxy_start:tl']
                from public.absence_emails e join public.absences a on a.id = e.absence_id where a.starts_on = app.london_today() + 210),
               'M67: approval emails the leader and the proxy');
select test.ok((select array_agg(e.kind order by e.kind) = array['approval_needed', 'withdrawn']
                from public.absence_emails e join public.absences a on a.id = e.absence_id where a.starts_on = app.london_today() + 220),
               'M67: a withdrawn request tells the decider');

-- The server's side: claim closes what no longer applies, gives what to send (never the
-- reason), and records the outcome.
select test.login('');
create temp table m65_claim as select * from public.absence_email_claim(100);
select test.ok((select bool_and(e.outcome = 'No longer needed') from public.absence_emails e join public.absences a on a.id = e.absence_id
                where e.kind = 'approval_needed' and a.starts_on in (app.london_today() + 200, app.london_today() + 220)),
               'M67: emails for requests already decided or withdrawn are closed unsent');
select test.ok((select bool_and(e.outcome = 'No longer needed') from public.absence_emails e join public.absences a on a.id = e.absence_id
                where e.kind = 'withdrawn' and a.starts_on = app.london_today() + 220),
               'R77 C03: no "withdrawn" email to a decider never told of the request');
select test.ok(not exists (select 1 from m65_claim where kind = 'withdrawn'), 'R77 C03: ... so none is handed out');
select test.ok((select count(*) > 0 and bool_and(to_email like '%@%') from m65_claim), 'M67: the server gets the addresses to send to');
select test.ok((select decision_note = 'Christmas services need you' from m65_claim where kind = 'declined' and starts_on = app.london_today() + 200),
               'M67: the decline email carries the comment');
select test.ok((select bool_and(decision_note is null) from m65_claim where kind not in ('approved', 'declined')),
               'M67: ... no other email does');
select test.ok(not exists (select 1 from information_schema.routines r join information_schema.parameters p on p.specific_name = r.specific_name
                           where r.routine_schema = 'public' and r.routine_name = 'absence_email_claim' and p.parameter_name = 'reason'),
               'M67: the email queue never hands out the reason');
select test.lives(format($q$select public.absence_email_finish(%L)$q$, (select id from m65_claim limit 1)), 'M67: the server marks an email sent');
select test.ok((select sent_at is not null and outcome is null from public.absence_emails where id = (select id from m65_claim limit 1)),
               'M67: ... recorded');
select test.ok(not exists (select 1 from public.absence_email_claim(100) c where c.id = (select id from m65_claim limit 1)),
               'M67: ... and never claimed again');
drop table m65_claim;

-- Leaders off this year, and the reason is cleared once the time off has ended.
update public.absences set starts_on = app.london_today(), ends_on = app.london_today(), reason = 'Rest'
 where user_id = test.id('abs_dep') and starts_on = app.london_today() + 210;
select test.login('abs_ph'); set role authenticated;
select test.ok((select taken_this_year >= 1 from public.absence_counts()), 'M67: the Dashboard counts leaders who have taken time off this year');
reset role; select test.login('');
update public.absences set starts_on = app.london_today() - 3, ends_on = app.london_today() - 1
 where user_id = test.id('abs_dep') and reason = 'Rest';
select app.absence_retention();
select test.ok(not exists (select 1 from public.absences where user_id = test.id('abs_dep') and reason is not null and ends_on < app.london_today()),
               'M67: the reason is cleared once the time off has ended');
select test.ok(not has_function_privilege('authenticated', 'app.absence_deciders(uuid)', 'execute')
               and not has_function_privilege('authenticated', 'app.queue_absence_email(uuid, text, uuid)', 'execute')
               and not has_function_privilege('anon', 'public.request_absence(date, date, uuid, text)', 'execute'),
               'M67: the helper functions are not callable directly');
-- C03: at most 10 bookings a day per leader.
select test.login('abs_dep'); set role authenticated;
do $$ begin
  for i in 1..12 loop
    begin
      perform public.request_absence(app.london_today() + 300 + i * 2, app.london_today() + 300 + i * 2, test.id('abs_tl'));
      perform public.cancel_absence((select id from public.absences where user_id = auth.uid() and starts_on = app.london_today() + 300 + i * 2 and status = 'pending'));
    exception when others then null;
    end;
  end loop;
end $$;
select test.ok((select count(*) <= 10 from public.absences where user_id = auth.uid() and created_at > now() - interval '1 day'),
               'R77 C03: at most 10 bookings a day');
reset role;
select test.ok(exists (select 1 from information_schema.table_constraints where table_name = 'absence_emails' and constraint_type = 'FOREIGN KEY'
                       and constraint_name like '%church_id_absence_id%'),
               'R77 C05: the queue''s links are two-part (church, row)');

-- ---------- Migration 67: adding a church and its first Resident Pastor -------------------
-- Uses the network fixture from migration 65's checks (net_admin, net_pastor in network A).
do $$
declare v uuid;
begin
  -- A second Network Admin in network A, to check "someone else decides".
  v := gen_random_uuid();
  insert into auth.users (id, email) values (v, 'net_admin2@example.org');
  insert into test.ids values ('net_admin2', v);
  perform app.add_network_user(v, test.id('netA'), 'Net Admin2');
  insert into public.network_role_assignments (network_id, user_id, role) values (test.id('netA'), v, 'network_admin');
  update auth.users set email = 'net_admin@example.org' where id = test.id('net_admin');
end $$;

select test.ok(not has_function_privilege('authenticated', 'public.server_complete_first_pastor(uuid, uuid, uuid)', 'execute')
               and not has_function_privilege('authenticated', 'public.server_user_id_by_email(text)', 'execute')
               and not has_function_privilege('authenticated', 'public.server_create_church(uuid, text, text)', 'execute')
               and not has_function_privilege('authenticated', 'public.server_add_network_user(uuid, uuid, text)', 'execute')
               and not has_function_privilege('authenticated', 'app.add_starter_lists(uuid)', 'execute'),
               'M67: the server-only functions are closed to signed-in users');
select test.ok(not has_function_privilege('anon', 'public.can_add_church()', 'execute'),
               'M67: anon cannot ask to add a church');

-- A Network Pastor cannot add a church; a Network Admin may (two-step sign-in), and the
-- server then adds it to their own network.
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err('select public.can_add_church()') like 'Only a Network Admin%',
               'M67: a Network Pastor cannot add a church');
reset role;
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal1', false); set role authenticated;
select test.ok(test.err('select public.can_add_church()') like 'Only a Network Admin%',
               'M67: adding a church needs two-step sign-in');
reset role;
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(public.can_add_church() = test.id('netA'), 'M67: a Network Admin may add a church to their own network');
reset role;
select set_config('request.jwt.claim.aal', '', false); select test.login('');
-- As the server (the Edge Function), naming the actor.
select test.ok(test.err(format('select public.server_create_church(%L, %L, %L)', test.id('net_pastor'), 'X', 'tec-x'))
                 like 'Only a Network Admin%', 'M67: the server refuses an actor who is not a Network Admin');
select test.ok(test.err(format('select public.server_create_church(%L, %L, %L)', test.id('net_admin'), 'X', 'Bad Slug!'))
                 like 'The short name can use only%', 'M67: short names are checked');
select test.lives(format('select public.server_create_church(%L, %L, %L)', test.id('net_admin'), 'TEC Leeds', 'tec-leeds'),
                  'M67: a Network Admin adds a church');
select test.ok(test.err(format('select public.server_create_church(%L, %L, %L)', test.id('net_admin'), 'Another', 'tec-leeds'))
                 like 'That short name is already in use%', 'M67: short names are unique');
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select count(*) from public.churches where slug = 'tec-leeds') = 1,
               'M67: the Network Admin sees the new church in their network');
select test.ok(test.visible_church_rows() = 0, 'M67: ... but still no row of its church tables');
reset role;
select set_config('request.jwt.claim.aal', '', false); select test.login('');
insert into test.ids select 'leeds', id from public.churches where slug = 'tec-leeds';
select test.ok((select network_id from public.churches where id = test.id('leeds')) = test.id('netA'),
               'M67: the new church joins the Network Admin''s own network');
select test.ok((select count(*) from public.teci_stages where church_id = test.id('leeds')) = 5
               and (select count(*) from public.core_values where church_id = test.id('leeds')) = 6
               and (select count(*) from public.pathway_stages where church_id = test.id('leeds')) = 5
               and (select count(*) from public.project_types where church_id = test.id('leeds') and name = 'Bible study' and maturity_habit) = 1
               and exists (select 1 from public.church_settings where church_id = test.id('leeds'))
               and exists (select 1 from public.units where church_id = test.id('leeds') and is_leadership),
               'M67: the new church gets its settings, starting lists and Leadership team');
select test.ok((select count(*) from public.network_audit_log where action = 'create_church' and record_id = test.id('leeds')) = 1,
               'M67: adding a church is in the network log');

-- First Resident Pastor: asked by one Network Admin, decided by someone else.
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.request_first_pastor(%L, %L, %L, %L)', test.id('leeds'), 'Self', 'Me', 'NET_ADMIN@example.org'))
                 like 'You cannot ask for yourself%', 'M67: a Network Admin cannot ask for themselves');
select test.ok(test.err(format('select public.request_first_pastor(%L, %L, %L, %L)', test.id('churchB'), 'A', 'B', 'x@example.org'))
                 like 'That church is not in your network%', 'M67: ... nor for a church outside their network');
select test.ok(test.err(format('select public.request_first_pastor(%L, %L, %L, %L)', test.id('churchA'), 'A', 'B', 'x@example.org'))
                 like 'This church already has a Resident Pastor%', 'M67: ... nor for a church that has a Resident Pastor');
select test.lives(format('select public.request_first_pastor(%L, %L, %L, %L)', test.id('leeds'), 'Grace', 'Okafor', 'grace@example.org'),
                  'M67: a Network Admin asks for a first Resident Pastor');
select test.ok(test.err(format('select public.request_first_pastor(%L, %L, %L, %L)', test.id('leeds'), 'Other', 'One', 'other@example.org'))
                 like 'This church already has a request waiting%', 'M67: one open request per church');
reset role;
insert into test.ids select 'fp_req', id from public.first_pastor_requests where church_id = test.id('leeds');
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.decide_first_pastor(%L, true)', test.id('fp_req')))
                 like 'Someone other than the person who asked%', 'M67: the person who asked cannot approve');
select test.ok((select count(*) from public.first_pastor_to_send(test.id('fp_req'))) = 0,
               'M67: nothing can be sent before approval');
reset role;
select test.login('net_port'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select count(*) from public.first_pastor_requests) = 0, 'M67: portfolio leaders do not see requests');
reset role;
select test.login('netb_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.decide_first_pastor(%L, true)', test.id('fp_req'))) like 'No such request%',
               'M67: another network''s pastor cannot decide');
reset role;
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select count(*) from public.first_pastor_requests) = 1, 'M67: the Network Pastor sees the request');
select test.lives(format('select public.decide_first_pastor(%L, true)', test.id('fp_req')),
                  'M67: the Network Pastor approves it');
select test.ok(test.err(format('select public.first_pastor_to_send(%L)', test.id('fp_req'))) like 'Only a Network Admin%',
               'M67: only a Network Admin sends the invitation');
reset role;
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select email from public.first_pastor_to_send(test.id('fp_req'))) = 'grace@example.org',
               'M67: once approved, the Network Admin may send it');
reset role;
select set_config('request.jwt.claim.aal', '', false);
select test.login('');

-- Completion (as the server, after the invitation): the email must match.
do $$
declare v uuid := gen_random_uuid(); w uuid := gen_random_uuid();
begin
  insert into auth.users (id, email) values (v, 'grace@example.org'), (w, 'someone@example.org');
  insert into test.ids values ('grace', v), ('someone', w);
end $$;
select test.ok(test.err(format('select public.server_complete_first_pastor(%L, %L, %L)', test.id('net_admin'), test.id('fp_req'), test.id('someone')))
                 like 'The sign-in does not match%', 'M67: completion needs the approved email''s sign-in');
select test.ok(test.err(format('select public.server_complete_first_pastor(%L, %L, %L)', test.id('netb_pastor'), test.id('fp_req'), test.id('grace')))
                 like 'Only a Network Admin of that network%', 'M67: only a Network Admin of that network completes it');
select test.lives(format('select public.server_complete_first_pastor(%L, %L, %L)', test.id('net_admin'), test.id('fp_req'), test.id('grace')),
                  'M67: the server completes an approved request');
select test.ok(app.church_has_pastor(test.id('leeds'))
               and (select church_id from public.app_users where id = test.id('grace')) = test.id('leeds')
               and (select person_id is not null from public.app_users where id = test.id('grace')),
               'M67: the new church has its Resident Pastor, with a member record');
select test.ok(test.err(format('select public.server_complete_first_pastor(%L, %L, %L)', test.id('net_admin'), test.id('fp_req'), test.id('grace')))
                 like 'This request is not approved%', 'M67: a request completes once');
select test.ok((select count(*) from public.network_audit_log
                where action in ('request_first_pastor','approve_first_pastor','complete_first_pastor')) = 3,
               'M67: each step is in the network log');

-- The new Resident Pastor sees their own church only.
select test.login('grace'); set role authenticated;
select test.ok((select count(*) from public.churches) = 1 and app.current_church_id() = test.id('leeds')
               and (select count(*) from public.people where church_id = test.id('churchA')) = 0,
               'M67: the new Resident Pastor sees only their own church');
reset role;
select test.login('');

-- Network leader sign-ins through the server.
select test.ok(test.err(format('select public.server_add_network_user(%L, %L, %L)', test.id('net_pastor'), test.id('someone'), 'S'))
                 like 'Only a Network Admin%', 'M67: only a Network Admin adds network sign-ins');
select test.ok(test.err(format('select public.server_add_network_user(%L, %L, %L)', test.id('net_admin'), test.id('net_admin'), 'S'))
                 like 'You cannot invite yourself%', 'M67: a Network Admin cannot invite themselves');
select test.lives(format('select public.server_add_network_user(%L, %L, %L)', test.id('net_admin'), test.id('someone'), 'Someone'),
                  'M67: a Network Admin adds a network sign-in');
select test.ok((select network_id from public.network_users where id = test.id('someone')) = test.id('netA')
               and exists (select 1 from public.network_audit_log where action = 'invite_network_user'
                           and record_id = test.id('someone') and actor_id = test.id('net_admin')),
               'M67: ... in their own network, logged with who did it');
select test.ok(public.server_user_id_by_email('GRACE@example.org') = test.id('grace'),
               'M67: the server finds an existing sign-in by email');
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(public.can_invite_network_leader() = test.id('netA'), 'M67: a Network Admin may invite network leaders');
reset role;
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err('select public.can_invite_network_leader()') like 'Only a Network Admin%',
               'M67: a Network Pastor may not');
reset role;
select set_config('request.jwt.claim.aal', '', false); select test.login('');

-- ---------- Migration 67 security review 79 (P01-P07) ---------------------------------------
select test.ok(not has_function_privilege('anon', 'public.request_first_pastor(uuid, text, text, text)', 'execute')
               and not has_function_privilege('anon', 'public.decide_first_pastor(uuid, boolean)', 'execute')
               and not has_function_privilege('anon', 'public.withdraw_first_pastor(uuid)', 'execute')
               and not has_function_privilege('anon', 'public.first_pastor_to_send(uuid)', 'execute')
               and not has_function_privilege('anon', 'public.can_invite_network_leader()', 'execute')
               and not has_function_privilege('authenticated', 'app.church_has_pastor(uuid)', 'execute')
               and not has_function_privilege('authenticated', 'app.network_audit_as(uuid, uuid, text, text, uuid, jsonb)', 'execute')
               and not has_function_privilege('authenticated', 'app.admin_network_of(uuid)', 'execute')
               and not has_table_privilege('authenticated', 'public.first_pastor_requests', 'insert')
               and not has_table_privilege('authenticated', 'public.first_pastor_requests', 'update')
               and not has_table_privilege('authenticated', 'public.first_pastor_requests', 'delete')
               and not has_table_privilege('anon', 'public.first_pastor_requests', 'select'),
               'M66 P07: request functions closed to anon; helpers and direct table writes closed to signed-in users');
-- P06: a church name is one line.
select test.ok(test.err(format('select public.server_create_church(%L, %L, %L)', test.id('net_admin'), E'TEC\nClick here', 'tec-nl'))
                 like 'Give the church a name on one line%', 'M66 P06: a church name with a line break is refused');
select test.lives(format('select public.server_create_church(%L, %L, %L)', test.id('net_admin'), 'TEC York', 'tec-york'),
                  'M66 P06: a second new church for the checks below');
insert into test.ids select 'york', id from public.churches where slug = 'tec-york';
-- P02: the nominee cannot approve their own appointment.
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.lives(format('select public.request_first_pastor(%L, %L, %L, %L)', test.id('york'), 'Net', 'Two', ' Net_Admin2@Example.org '),
                  'M66 P02: a Network Admin names another network leader (email trimmed and lower-cased)');
reset role;
insert into test.ids select 'fp_york1', id from public.first_pastor_requests where church_id = test.id('york') and status = 'waiting';
select test.login('net_admin2'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.decide_first_pastor(%L, true)', test.id('fp_york1')))
                 like 'You cannot approve your own appointment%', 'M66 P02: the nominee cannot approve their own appointment');
reset role;
-- Withdrawn requests can never be completed.
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.lives(format('select public.withdraw_first_pastor(%L)', test.id('fp_york1')), 'M67: a request is withdrawn');
reset role;
select set_config('request.jwt.claim.aal', '', false); select test.login('');
do $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email) values (v, 'net_admin2+fp@example.org');
  insert into test.ids values ('fp_alias', v);
end $$;
select test.ok(test.err(format('select public.server_complete_first_pastor(%L, %L, %L)', test.id('net_admin'), test.id('fp_york1'), test.id('net_admin2')))
                 like 'This request is not approved%', 'M67: a withdrawn request cannot be completed');
-- P01: an approver whose role the requester granted is flagged in the network log.
update public.network_role_assignments set granted_by = test.id('net_admin')
 where user_id = test.id('net_admin2') and role = 'network_admin';
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.lives(format('select public.request_first_pastor(%L, %L, %L, %L)', test.id('york'), 'Alias', 'Person', 'net_admin2+fp@example.org'),
                  'M66 P01: a second request for the church');
reset role;
insert into test.ids select 'fp_york2', id from public.first_pastor_requests where church_id = test.id('york') and status = 'waiting';
select test.login('net_admin2'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.lives(format('select public.decide_first_pastor(%L, true)', test.id('fp_york2')), 'M66 P01: approved by a leader the requester appointed');
reset role;
select set_config('request.jwt.claim.aal', '', false); select test.login('');
select test.ok((select (detail ->> 'approver_appointed_by_requester')::boolean from public.network_audit_log
                where action = 'approve_first_pastor' and record_id = test.id('fp_york2')) is true
               and (select (detail ->> 'approver_appointed_by_requester')::boolean from public.network_audit_log
                    where action = 'approve_first_pastor' and record_id = test.id('fp_req')) is false,
               'M66 P01: the log says when the approver was appointed by the requester');
-- P05: a sign-in of another network never becomes this church's Resident Pastor.
insert into public.network_users (id, network_id, display_name)
  select test.id('fp_alias'), network_id, 'Other network' from public.network_users where id = test.id('netb_pastor');
select test.ok(test.err(format('select public.server_complete_first_pastor(%L, %L, %L)', test.id('net_admin'), test.id('fp_york2'), test.id('fp_alias')))
                 like 'That sign-in belongs to another network%', 'M66 P05: another network''s sign-in cannot complete a request');
select test.ok(not app.church_has_pastor(test.id('york')), 'M66 P05: ... and the church still has no Resident Pastor');

-- ---------- Security review 79 P01: senior network roles are appointed by the host -------
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.grant_network_role(%L, %L)', test.id('someone'), 'network_pastor'))
                 like '%appointed by the host%', 'P01: a Network Admin cannot appoint a Network Pastor');
select test.ok(test.err(format('select public.grant_network_role(%L, %L)', test.id('someone'), 'network_admin'))
                 like '%appointed by the host%', 'P01: ... nor another Network Admin');
-- Migration 77 (Paul chose "Network Admin sets it"): the Network Admin may now end the Network
-- Pastor role (tested in the M77 block); another Network Admin's role still stays with the host.
reset role;
insert into public.network_role_assignments (network_id, user_id, role)
values (test.id('netA'), test.id('net_none'), 'network_admin');
set role authenticated;
select test.ok(test.err(format('select public.end_network_role((select id from public.network_role_assignments where user_id = %L and role = %L and is_active))',
                               test.id('net_none'), 'network_admin')) like '%changed by the host%',
               'P01: a Network Admin cannot remove another Network Admin''s role');
reset role;
delete from public.network_role_assignments where user_id = test.id('net_none') and role = 'network_admin';
set role authenticated;
select test.ok(test.err(format('select public.deactivate_network_user(%L)', test.id('net_pastor'))) like '%switched off by the host%',
               'P01: ... nor switch off the Network Pastor''s sign-in');
reset role;
select set_config('request.jwt.claim.aal', '', false); select test.login('');

-- ---------- Migration 68: the Operations Lead is Interim Resident Pastor -------------------
-- While churchA has a Resident Pastor the Operations Lead is not interim.
select test.login('ops'); set role authenticated;
select test.ok(not app.is_interim_resident_pastor(), 'M68: no interim while the church has a Resident Pastor');
select test.ok(not app.acting_has_role('resident_pastor'), 'M68: ... so the Operations Lead makes no Resident Pastor decisions');
select test.ok((select has_resident_pastor and interim_name is null from public.church_resident_pastor_cover()),
               'M68: the church screen shows a Resident Pastor in post');
reset role; select test.login('');

-- The Resident Pastor's account is switched off (as the system): the church has none.
update public.app_users set is_active = false where id = test.id('rp');

select test.login('ops'); set role authenticated;
select test.ok(app.is_interim_resident_pastor(), 'M68: the Operations Lead becomes interim at once');
select test.ok(app.acting_has_role('resident_pastor') and not app.has_role('resident_pastor'),
               'M68: ... acting as Resident Pastor without holding the role');
select test.ok(app.can_decide_goal_acting(test.id('A1')), 'M68: the interim decides team goals');
-- The Operations Lead keeps church goals, so deciding them would be approving their own (P01):
-- they wait for the new Resident Pastor.
select test.ok(not app.can_decide_goal_acting(null), 'M68: ... but not church goals, which the Operations Lead keeps');
-- I01: the Operations Lead manages every project, so goal-based projects wait.
select test.ok(not app.can_approve_project_acting(test.id('goal')),
               'I01: the interim does not approve goal-based projects (they manage them all)');
-- I02: the Operations Lead edits every Sunday run of show, so it waits too.
select test.ok(not app.can_approve_run_of_show_acting((select id from public.service_grids where is_sunday limit 1)),
               'I02: the interim does not approve a Sunday run of show they edit');
select test.ok(not app.has_role('resident_pastor') and not app.has_any_role(array['resident_pastor','pastoral_lead']::public.app_role[]),
               'M68: decisions only: the read checks (by held role) do not see a Resident Pastor');
reset role; select test.login('');

-- Other leaders are not interim, and can see who is.
select test.login('coord'); set role authenticated;
select test.ok(not app.is_interim_resident_pastor() and not app.acting_has_role('resident_pastor'),
               'M68: only the Operations Lead is interim');
select test.ok((select not has_resident_pastor and interim_name = (select display_name from public.app_users where id = test.id('ops'))
                from public.church_resident_pastor_cover()),
               'M68: leaders see that the Operations Lead is interim');
reset role; select test.login('');

-- I03: a sign-in with no leader role gets nothing from the church view.
do $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email) values (v, 'm68_member@example.org');
  insert into test.ids values ('m68_member', v);
  insert into public.app_users (id, church_id, display_name) values (v, test.id('churchA'), 'M68 Member');
end $$;
select test.login('m68_member'); set role authenticated;
select test.ok(not exists (select 1 from public.church_resident_pastor_cover()), 'I03: a member sign-in without a role sees nothing');
reset role; select test.login('');

-- An interim decision is logged and marked as interim.
select test.login('ops'); set role authenticated;
select app.log_acting('goals', test.id('goal'), 'approved');
reset role; select test.login('');
select test.ok((select (detail->>'interim_resident_pastor')::boolean and detail->'for' = '[]'::jsonb
                from public.audit_log where action = 'acting_decision' and actor_id = test.id('ops')
                order by id desc limit 1),
               'M68: an interim decision is logged as interim');

-- The network sees the gap and the interim's name (two-step sign-in), and nothing without it.
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select not has_resident_pastor and interim_name is not null
                from public.network_resident_pastor_cover() where church_id = test.id('churchA')),
               'M68: the network sees the church has no Resident Pastor and who is interim');
select test.ok(not exists (select 1 from public.church_resident_pastor_cover()),
               'M68: a network-only sign-in gets nothing from the church view');
reset role;
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal1', false); set role authenticated;
select test.ok(not exists (select 1 from public.network_resident_pastor_cover()), 'M68: ... and nothing without two-step sign-in');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
select test.login('netb_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(not exists (select 1 from public.network_resident_pastor_cover() where church_id = test.id('churchA')),
               'M68: another network does not see the church');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');

-- The Resident Pastor is back: the interim ends by itself.
update public.app_users set is_active = true where id = test.id('rp');
select test.login('ops'); set role authenticated;
select test.ok(not app.is_interim_resident_pastor() and not app.acting_has_role('resident_pastor'),
               'M68: the interim ends when a Resident Pastor is in post');
reset role; select test.login('');

-- ---------- Migration 69: the Network Pastor decides while a church has no Resident Pastor ---
-- Items waiting for the Resident Pastor in churchA (set up as the system).
insert into public.goals (church_id, goal_year, statement, focus_area)
values (test.id('churchA'), test.y() + 1, 'M69 church goal for next year', 'discipleship');
insert into test.ids select 'm69_goal', id from public.goals where statement = 'M69 church goal for next year';
-- The Pastoral Lead's time off, booked on their real route (to the Resident Pastor).
insert into public.absences (church_id, user_id, starts_on, ends_on, proxy_user_id, approver_role, approver_purpose_ids, approver_unit_ids)
select test.id('churchA'), test.id('pastoral'), app.london_today() + 40, app.london_today() + 42, test.id('ops'),
       r.approver_role, coalesce(r.purpose_ids, '{}'), coalesce(r.unit_ids, '{}')
from app.absence_route(test.id('pastoral')) r;
select test.ok((select approver_role = 'resident_pastor' from public.absences where user_id = test.id('pastoral') and starts_on = app.london_today() + 40),
               'M69: (set-up) the Pastoral Lead''s time off goes to the Resident Pastor');
insert into test.ids select 'm69_off', id from public.absences where user_id = test.id('pastoral') and starts_on = app.london_today() + 40;
update public.projects set status = 'submitted' where id = test.id('goal');
insert into test.ids select 'm69_sunday', id from public.service_grids where is_sunday and church_id = test.id('churchA')
  order by service_date desc limit 1;
update public.service_grids set status = 'finalised', approved_by = null, approved_at = null where id = test.id('m69_sunday');

-- With a Resident Pastor in post, the Network Pastor decides nothing.
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(not exists (select 1 from public.network_waiting_decisions() where church_id = test.id('churchA')),
               'M69: nothing waits for the Network Pastor while the church has a Resident Pastor');
select test.ok(test.err(format('select public.network_decide(%L, %L, true)', 'goal', test.id('m69_goal'))) like '%no Resident Pastor%',
               'M69: ... and they cannot decide');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');

update public.app_users set is_active = false where id = test.id('rp');

select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select count(distinct kind) >= 3 from public.network_waiting_decisions() where church_id = test.id('churchA')),
               'M69: the Network Pastor sees the goals, goal-based projects and time off waiting');
select test.lives(format('select public.network_decide(%L, %L, true)', 'goal', test.id('m69_goal')), 'M69: the Network Pastor approves a church goal');
select test.lives(format('select public.network_decide(%L, %L, false, %L)', 'project', test.id('goal'), 'Please add the measures'),
                  'M69: ... sends a goal-based project back with a note');
select test.ok(test.err(format('select public.network_decide(%L, %L, false)', 'time_off', test.id('m69_off'))) like 'Say why%',
               'M69: a decline says why');
select test.lives(format('select public.network_decide(%L, %L, true)', 'time_off', test.id('m69_off')), 'M69: ... and approves time off on the Resident Pastor''s route');
select test.ok(test.err(format('select public.network_decide(%L, %L, false, %L)', 'sunday', test.id('m69_sunday'), 'x')) like '%approved; changes go%',
               'M69: a Sunday run of show is approved, not sent back, by the network');
select test.lives(format('select public.network_decide(%L, %L, true)', 'sunday', test.id('m69_sunday')), 'M69: the Network Pastor approves a finalised Sunday run of show');
select test.ok(coalesce(current_setting('gsquad.network_acting', true), '') = '', 'M69: network acting is off again after the decision');
select test.ok(app.current_church_id() is null, 'M69: ... so the Network Pastor is in no church''s context');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');

select test.ok((select status = 'approved' and approved_by = test.id('net_pastor') from public.goals where id = test.id('m69_goal')),
               'M69: the goal is approved in the Network Pastor''s name');
select test.ok((select status = 'draft' and decision_note = 'Please add the measures' from public.projects where id = test.id('goal')),
               'M69: the project is back in draft with the note');
select test.ok((select status = 'approved' and decided_by = test.id('net_pastor') from public.absences where id = test.id('m69_off')),
               'M69: the time off is approved');
select test.ok((select status = 'approved' and approved_by = test.id('net_pastor') from public.service_grids where id = test.id('m69_sunday')),
               'M69: the Sunday run of show is approved');
select test.ok((select count(*) >= 1 from public.audit_log where action = 'acting_decision' and actor_id = test.id('net_pastor')
                  and (detail->>'network_pastor')::boolean and church_id = test.id('churchA')),
               'M69: the church''s log shows the Network Pastor''s decisions');
select test.ok((select count(*) = 4 from public.network_audit_log where action = 'network_decision' and actor_id = test.id('net_pastor')),
               'M69: ... and so does the network log');

-- Who cannot: a one-step sign-in, a Network Admin, another network, a church leader.
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal1', false); set role authenticated;
select test.ok(test.err(format('select public.network_decide(%L, %L, true)', 'goal', test.id('m69_goal'))) like 'Only the Network Pastor%',
               'M69: not without two-step sign-in');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.network_decide(%L, %L, true)', 'goal', test.id('m69_goal'))) like 'Only the Network Pastor%',
               'M69: not a Network Admin');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
select test.login('netb_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.network_decide(%L, %L, true)', 'project', test.id('goal'))) like '%in their network%',
               'M69: not another network''s Network Pastor');
select test.ok(not exists (select 1 from public.network_waiting_decisions() where church_id = test.id('churchA')),
               'M69: ... who sees nothing waiting there either');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
-- Q03/Q04: nothing that is not waiting.
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.network_decide(%L, %L, true)', 'sunday', test.id('m69_sunday'))) like '%no longer waiting%',
               'Q04: an approved Sunday run of show is not approved again');
select test.ok(test.err(format('select public.network_decide(%L, %L, false, %L)', 'goal', test.id('m69_goal'), 'x')) like '%no longer waiting%',
               'Q03: an approved goal is not sent back through the network');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
-- Q01: time off on another route is not the network's.
insert into public.absences (church_id, user_id, starts_on, ends_on, proxy_user_id, approver_role)
values (test.id('churchA'), test.id('finance'), app.london_today() + 60, app.london_today() + 61, test.id('ops'), 'purpose_head');
insert into test.ids select 'm69_off2', id from public.absences where user_id = test.id('finance') and starts_on = app.london_today() + 60;
select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.network_decide(%L, %L, true)', 'time_off', test.id('m69_off2'))) like 'Nothing to decide%',
               'Q01: the Network Pastor does not decide time off on another leader''s route');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
-- Q01/Q02: a Network Pastor who also has a church sign-in decides nothing this way.
insert into public.network_role_assignments (network_id, user_id, role)
values (test.id('netA'), test.id('coord'), 'network_pastor');
select test.login('coord'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.network_decide(%L, %L, true)', 'project', test.id('goal'))) like '%in their network%',
               'Q01: a Network Pastor with a church sign-in cannot decide through the network');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
update public.network_role_assignments set is_active = false where user_id = test.id('coord') and role = 'network_pastor';
select test.login('ops'); set role authenticated;
select test.ok(test.err(format('select public.network_decide(%L, %L, true)', 'project', test.id('goal'))) like 'Only the Network Pastor%',
               'M69: not a church leader (the interim included)');
reset role; select test.login('');

update public.app_users set is_active = true where id = test.id('rp');

-- ---------- Migration 70: leadership roles kept apart from team roles ----------
-- ul_a is the Team Lead of A1; ops is the Operations Lead. A fresh member of A1 for these checks.
select test.login('');
insert into public.people (church_id, first_name, surname, date_joined)
values (test.id('churchA'), 'Mseventy', 'Deputy', current_date - 30);
insert into test.ids select 'm70_person', id from public.people where first_name = 'Mseventy' and surname = 'Deputy';
insert into public.unit_memberships (church_id, person_id, unit_id, church_role_id)
values (test.id('churchA'), test.id('m70_person'), test.id('A1'),
        (select id from public.church_roles where church_id = test.id('churchA') and default_key = 'member'));

-- Kinds of the default roles, and of roles added without a kind.
select test.ok((select bool_and(role_kind = case when default_key in ('team_lead', 'deputy_team_lead') then 'leadership' else 'team' end::public.church_role_kind)
                from public.church_roles where default_key is not null),
               'M70: Team Lead and Deputy Team Lead are leadership roles; Member and Welfare and Pastoral Coordinator are team roles');
select test.login('coord'); set role authenticated;
select test.lives($q$insert into public.church_roles (name) values ('M70 Elder')$q$, 'M70: a church-wide role can be added');
select test.ok((select role_kind = 'leadership' from public.church_roles where name = 'M70 Elder'),
               'M70: ... and, with no unit, it is a leadership role');
select test.lives(format($q$insert into public.church_roles (name, unit_id) values ('M70 Sound', %L)$q$, test.id('A1')),
                  'M70: a team''s own role can be added');
select test.ok((select role_kind = 'team' from public.church_roles where name = 'M70 Sound'), 'M70: ... and it is a team role');
select test.ok(test.err($q$insert into public.church_roles (name, role_kind) values ('M70 Floating', 'team')$q$) like 'A team role belongs to one team%',
               'M70: a team role needs its unit');
select test.ok(test.err(format($q$insert into public.church_roles (name, unit_id, role_kind) values ('M70 Pinned', %L, 'leadership')$q$, test.id('A1')))
                 like 'A leadership role is church-wide%',
               'M70: a leadership role has no unit');
update public.church_roles set role_kind = 'team' where default_key = 'team_lead';
reset role; select test.login('');
select test.ok((select bool_and(role_kind = 'leadership') from public.church_roles where default_key = 'team_lead'),
               'M70: the default roles keep their kind');

-- The Team Lead gives team roles and Deputy Team Lead only.
select test.login('ul_a'); set role authenticated;
select test.ok(test.err(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where name = 'M70 Elder')
                                  where person_id = %L$q$, test.id('m70_person'))) like 'Leadership roles are given by%',
               'M70: a Team Lead cannot give a church-wide leadership role');
select test.ok(test.err(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'team_lead')
                                  where person_id = %L$q$, test.id('m70_person'))) like 'Leadership roles are given by%',
               'M70: ... nor the Team Lead label');
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where name = 'M70 Sound')
                            where person_id = %L$q$, test.id('m70_person')),
                  'M70: ... but gives their team''s own role');
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'deputy_team_lead')
                            where person_id = %L$q$, test.id('m70_person')),
                  'M70: ... and Deputy Team Lead');
reset role; select test.login('');
select test.ok((select count(*) = 1 from public.leader_notices
                where kind = 'deputy_named' and audience = 'operations_lead' and church_id = test.id('churchA')
                  and detail ->> 'member_id' = test.id('m70_person')::text and detail ->> 'unit_id' = test.id('A1')::text
                  and (detail ->> 'has_login')::boolean = false and seen_at is null),
               'M70: naming a Deputy Team Lead tells the Operations Lead (unseen, with the member and team)');
select test.login('ul_a'); set role authenticated;
select test.ok(not exists (select 1 from public.leader_notices), 'M70: the Team Lead does not read the Operations Lead''s notices');
-- Changing something other than the label sends nothing new.
update public.unit_memberships set leadership_stage_id = null where person_id = test.id('m70_person');
reset role; select test.login('');
select test.ok((select count(*) = 1 from public.leader_notices where kind = 'deputy_named' and detail ->> 'member_id' = test.id('m70_person')::text),
               'M70: ... once, not again when the place is edited otherwise');
-- Review 85 L4: switching the label off and on again while the notice is unseen adds nothing.
select test.login('ul_a'); set role authenticated;
update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'member') where person_id = test.id('m70_person');
update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'deputy_team_lead') where person_id = test.id('m70_person');
reset role; select test.login('');
-- Migration 71: switching it off closes the to-do, so switching it on again opens one fresh
-- to-do; still never more than one open at a time.
select test.ok((select count(*) = 1 from public.leader_notices where kind = 'deputy_named' and seen_at is null and detail ->> 'member_id' = test.id('m70_person')::text),
               'L4: switching Deputy Team Lead off and on again leaves one open notice');

-- A leadership role given by the Operations Lead is not changed by the Team Lead.
select test.login('ops'); set role authenticated;
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where name = 'M70 Elder')
                            where person_id = %L$q$, test.id('m70_person')),
                  'M70: the Operations Lead gives a leadership role');
reset role; select test.login('ul_a'); set role authenticated;
select test.ok(test.err(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'member')
                                  where person_id = %L$q$, test.id('m70_person'))) like 'This member holds a leadership role%',
               'M70: ... which the Team Lead cannot take away');
select test.ok(test.err(format($q$update public.unit_memberships set status = 'ended', ended_on = current_date where person_id = %L$q$, test.id('m70_person')))
                 like 'This member holds a leadership role%',
               'L1: ... nor by ending the member''s place');
select test.ok(test.err(format($q$select public.create_member('{"first_name":"Mseventy","surname":"New","email":"m70.new@example.org","phones":["07700 900700"]}', %L, (select id from public.church_roles where name = 'M70 Elder'))$q$,
                                  test.id('A1'))) like 'Leadership roles are given by%',
               'M70: a Team Lead cannot add a new member with a leadership role either');
reset role; select test.login('ops'); set role authenticated;
-- The Operations Lead ticks the Team Lead's notice as seen; their own change then comes seen.
update public.leader_notices set seen_by = test.id('ops') where kind = 'deputy_named';
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'deputy_team_lead')
                            where person_id = %L$q$, test.id('m70_person')),
                  'M70: the Operations Lead can name a Deputy Team Lead too');
reset role; select test.login('');
select test.ok((select count(*) >= 2 and bool_and(seen_at is not null) from public.leader_notices where kind = 'deputy_named' and detail ->> 'member_id' = test.id('m70_person')::text),
               'M70: ... and their own change comes already seen');
-- Clean up: back to Member (as the system, so no further notices).
update public.unit_memberships set church_role_id = (select id from public.church_roles where church_id = test.id('churchA') and default_key = 'member')
 where person_id = test.id('m70_person');

-- ---------- Migration 71: roles visible, one Deputy / Welfare per team, Deputy to-do closes ----------
-- As the system: three fresh members (two in A1, one in A2) and no other Deputy or Welfare
-- labels in A1 or A2, so the checks below start from a known state.
select test.login('');
update public.unit_memberships set church_role_id = (select id from public.church_roles where church_id = test.id('churchA') and default_key = 'member')
 where unit_id in (test.id('A1'), test.id('A2'))
   and church_role_id in (select id from public.church_roles where default_key in ('deputy_team_lead', 'welfare_pastoral'));
insert into public.people (church_id, first_name, surname, date_joined)
values (test.id('churchA'), 'Mseventyone', 'Alpha', current_date - 30),
       (test.id('churchA'), 'Mseventyone', 'Bravo', current_date - 30),
       (test.id('churchA'), 'Mseventyone', 'Charlie', current_date - 30);
insert into test.ids select 'm71_' || lower(left(surname, 1)), id from public.people where first_name = 'Mseventyone';
insert into public.unit_memberships (church_id, person_id, unit_id, church_role_id)
select test.id('churchA'), test.id(x.p), test.id(x.u), (select id from public.church_roles where church_id = test.id('churchA') and default_key = 'member')
from (values ('m71_a', 'A1'), ('m71_b', 'A1'), ('m71_c', 'A2')) as x(p, u);
-- An ended role of another leader, which stays private.
insert into public.role_assignments (church_id, user_id, role, is_active)
values (test.id('churchA'), test.id('ul_b'), 'newsletter_editor', false);

-- 1. A Team Lead reads the other leaders' current roles, not their ended ones.
select test.login('ul_a'); set role authenticated;
select test.ok((select count(distinct user_id) from public.role_assignments where is_active and user_id <> test.id('ul_a')) >= 5,
               'M71: a Team Lead sees the other leaders'' current roles');
select test.ok(not exists (select 1 from public.role_assignments where not is_active and user_id <> test.id('ul_a')),
               'M71: ... but not their ended roles');
select test.ok(test.err(format('update public.role_assignments set is_active = false where user_id = %L', test.id('ops'))) = ''
               and (select count(*) from public.role_assignments where user_id = test.id('ops') and role = 'operations_lead' and is_active) = 1,
               'M71: ... and still cannot change them');
reset role; select test.login('b_ops'); set role authenticated;
select test.ok(not exists (select 1 from public.role_assignments where church_id = test.id('churchA')),
               'M71: another church sees none of them');

-- 2. One Deputy Team Lead and one Welfare and Pastoral Coordinator per team.
reset role; select test.login('ul_a'); set role authenticated;
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'deputy_team_lead')
                            where person_id = %L$q$, test.id('m71_a')),
                  'M71: a Team Lead names a Deputy Team Lead');
select test.ok(test.err(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'deputy_team_lead')
                                  where person_id = %L$q$, test.id('m71_b'))) like 'This team already has a Deputy Team Lead%',
               'M71: ... but not a second one in the same team');
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'welfare_pastoral')
                            where person_id = %L$q$, test.id('m71_b')),
                  'M71: a Team Lead names a Welfare and Pastoral Coordinator');
select test.ok(test.err(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'welfare_pastoral')
                                  where person_id = %L$q$, test.id('m71_a'))) like 'This team already has a Welfare and Pastoral Coordinator%',
               'M71: ... but not a second one in the same team');
reset role; select test.login('');
-- m71_b (Welfare in A1) also serves in A2.
insert into public.unit_memberships (church_id, person_id, unit_id, church_role_id)
values (test.id('churchA'), test.id('m71_b'), test.id('A2'), (select id from public.church_roles where church_id = test.id('churchA') and default_key = 'member'));
select test.login('ops'); set role authenticated;
select test.ok(test.err(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'deputy_team_lead')
                                  where person_id = %L and unit_id = %L$q$, test.id('m71_b'), test.id('A2'))) like 'This member is already a Welfare and Pastoral Coordinator%',
               'M71: one person is not a Deputy Team Lead in one team and Welfare and Pastoral Coordinator in another');
reset role; select test.login('ul_b'); set role authenticated;
select test.ok(test.err(format($q$select public.create_member('{"first_name":"Mseventyone","surname":"Delta","email":"m71.d@example.org","phones":["07700 900710"]}', %L, (select id from public.church_roles where default_key = 'deputy_team_lead'))$q$,
                                  test.id('A2'))) = '',
               'M71: a team''s first Deputy can be added as a new member');
select test.ok(test.err(format($q$select public.create_member('{"first_name":"Mseventyone","surname":"Echo","email":"m71.e@example.org","phones":["07700 900711"]}', %L, (select id from public.church_roles where default_key = 'deputy_team_lead'))$q$,
                                  test.id('A2'))) like 'This team already has a Deputy Team Lead%',
               'M71: ... but adding a second Deputy as a new member is refused too');

-- 3. The Deputy to-do closes itself once the Deputy has the role ...
reset role; select test.login('');
select test.ok((select count(*) = 1 from public.leader_notices where kind = 'deputy_named' and seen_at is null and detail ->> 'member_id' = test.id('m71_a')::text),
               'M71: naming m71_a Deputy opened one to-do for the Operations Lead');
insert into auth.users (id, email) values (gen_random_uuid(), 'm71.alpha@example.org');
insert into test.ids select 'm71_login', id from auth.users where email = 'm71.alpha@example.org';
insert into public.app_users (id, church_id, display_name, person_id) values (test.id('m71_login'), test.id('churchA'), 'M71 Alpha', test.id('m71_a'));
select test.login('ops'); set role authenticated;
select test.lives(format('insert into public.role_assignments (user_id, role, unit_id) values (%L, %L, %L)', test.id('m71_login'), 'deputy_unit_lead', test.id('A1')),
                  'M71: the Operations Lead gives the new login the Deputy Team Lead role');
reset role; select test.login('');
select test.ok((select count(*) = 1 from public.leader_notices where kind = 'deputy_named' and detail ->> 'member_id' = test.id('m71_a')::text
                  and seen_by = test.id('ops') and detail ->> 'outcome' = 'role_given'),
               'M71: ... which closes the to-do, marked done by the Operations Lead');
-- ... or once the member is no longer the Deputy.
select test.login('ul_b'); set role authenticated;
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'member')
                            where unit_id = %L and church_role_id = (select id from public.church_roles where default_key = 'deputy_team_lead')$q$, test.id('A2')),
                  'M71: a Team Lead takes the Deputy label off again');
reset role; select test.login('');
select test.ok(not exists (select 1 from public.leader_notices n join public.people p on n.detail ->> 'member_id' = p.id::text
                           where n.kind = 'deputy_named' and p.surname = 'Delta' and n.seen_at is null)
               and exists (select 1 from public.leader_notices n join public.people p on n.detail ->> 'member_id' = p.id::text
                           where n.kind = 'deputy_named' and p.surname = 'Delta' and n.detail ->> 'outcome' = 'no_longer_deputy'),
               'M71: ... which closes that to-do too');
select test.login('ops'); set role authenticated;
select test.ok(test.err($q$update public.leader_notices set detail = detail || '{"outcome":"x"}' where kind = 'deputy_named'$q$) <> '',
               'M71: a reader still cannot change a notice beyond the seen tick');
reset role; select test.login('');
-- Review 89 M03: the Deputy role taken away while the label stays brings the to-do back.
select test.login('coord'); set role authenticated;
select test.lives(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('m71_login'), 'deputy_unit_lead'),
                  'M71: the Coordinator takes the Deputy role off m71_a''s login');
reset role; select test.login('');
select test.ok((select count(*) = 1 from public.leader_notices where kind = 'deputy_named' and seen_at is null and detail ->> 'member_id' = test.id('m71_a')::text
                  and (detail ->> 'has_login')::boolean),
               'M03: ... while m71_a is still labelled Deputy, so the to-do is back (Add role)');
-- Review 89 M01, route (b): a login given the role first and linked to the member afterwards.
-- (Leaders give roles only to linked logins, so here the system does it, as for a login unlinked later.)
update public.app_users set person_id = null where id = test.id('m71_login');
insert into public.role_assignments (church_id, user_id, role, unit_id)
values (test.id('churchA'), test.id('m71_login'), 'deputy_unit_lead', test.id('A1'));
select test.ok(exists (select 1 from public.leader_notices where kind = 'deputy_named' and seen_at is null and detail ->> 'member_id' = test.id('m71_a')::text),
               'M71: a Deputy role on a login not linked to the member leaves the to-do open');
select test.login('coord'); set role authenticated;
select test.lives(format('update public.app_users set person_id = %L where id = %L', test.id('m71_a'), test.id('m71_login')),
                  'M71: the Coordinator links the login to the member');
reset role; select test.login('');
select test.ok(not exists (select 1 from public.leader_notices where kind = 'deputy_named' and seen_at is null and detail ->> 'member_id' = test.id('m71_a')::text),
               'M01: ... which closes the to-do');
-- A system change (no signed-in leader) leaves a to-do open for the Operations Lead.
select test.login('ul_a'); set role authenticated;
update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'member') where person_id = test.id('m71_b') and unit_id = test.id('A1');
update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'member') where person_id = test.id('m71_a');
update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'deputy_team_lead') where person_id = test.id('m71_b') and unit_id = test.id('A1');
reset role; select test.login('');
update public.unit_memberships set church_role_id = (select id from public.church_roles where church_id = test.id('churchA') and default_key = 'member')
 where person_id = test.id('m71_b') and unit_id = test.id('A1');
select test.ok(exists (select 1 from public.leader_notices where kind = 'deputy_named' and seen_at is null and detail ->> 'member_id' = test.id('m71_b')::text),
               'M01: a system change leaves the to-do open for the Operations Lead to tick');
-- Reopening an ended Deputy place is checked like naming one.
update public.unit_memberships set church_role_id = (select id from public.church_roles where church_id = test.id('churchA') and default_key = 'deputy_team_lead')
 where person_id = test.id('m71_b') and unit_id = test.id('A1');
update public.unit_memberships set status = 'ended', ended_on = current_date where person_id = test.id('m71_b') and unit_id = test.id('A1');
update public.unit_memberships set church_role_id = (select id from public.church_roles where church_id = test.id('churchA') and default_key = 'deputy_team_lead')
 where person_id = test.id('m71_a');
select test.ok(test.err(format($q$update public.unit_memberships set status = 'active', ended_on = null where person_id = %L and unit_id = %L$q$,
                                  test.id('m71_b'), test.id('A1'))) like 'This team already has a Deputy Team Lead%',
               'M01: reopening an ended Deputy place while the team has another Deputy is refused');
-- Clean up: back to Member (as the system).
update public.unit_memberships set church_role_id = (select id from public.church_roles where church_id = test.id('churchA') and default_key = 'member')
 where person_id in (select id from public.people where first_name = 'Mseventyone');
-- ---------- Migration 72: go-live set-up by the Coordinator, then hand-over (Paul, 18 Dec 2026)
-- Church B plays a church that has reset for go-live; church A has not (invitations go at once).
reset role; select test.login('');
do $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email) values (v, 'b_coord@example.org');
  insert into public.app_users (id, church_id, display_name) values (v, test.id('churchB'), 'B Coord');
  insert into test.ids values ('b_coord', v);
  insert into public.role_assignments (church_id, user_id, role) values (test.id('churchB'), v, 'gsquad_coordinator');
end $$;
update public.church_settings set went_live_at = now() where church_id = test.id('churchB');
select test.ok((select invite_held = false from public.app_users where id = test.id('b_coord')),
               'M72: an account made by the system is never held');

select test.login('b_coord'); set role authenticated;
select test.ok(public.leader_invite_mode() = 'hold', 'M72: in the set-up window new invitations are held');
reset role; select test.login('coord'); set role authenticated;
select test.ok(public.leader_invite_mode() = 'send', 'M72: before go-live invitations are emailed at once');
reset role; select test.login('ul_a'); set role authenticated;
select test.ok(public.leader_invite_mode() is null, 'M72: a leader who may not invite gets no mode');
reset role; select test.login('');

-- The Coordinator adds a leader in the window: held, whatever the browser sends.
insert into auth.users (id, email) values (gen_random_uuid(), 'b_held@example.org');
insert into test.ids select 'b_held', id from auth.users where email = 'b_held@example.org';
select test.login('b_coord'); set role authenticated;
select test.lives(format($q$insert into public.app_users (id, display_name, invite_held) values (%L, 'B Held', false)$q$, test.id('b_held')),
                  'M72: the Coordinator adds a leader during set-up');
reset role; select test.login('');
select test.ok((select invite_held from public.app_users where id = test.id('b_held')), 'M72: ... and the database holds their invitation');
select test.login('b_coord'); set role authenticated;
select test.ok(test.err(format($q$update public.app_users set invite_held = false where id = %L$q$, test.id('b_held')))
                 = 'Held invitations are sent at hand-over', 'M72: a leader cannot release a held invitation');
select test.ok(public.claim_invitation_email(test.id('b_held'), 20) = 'held', 'M72: a held invitation is not resent by hand');
select test.ok((select invite_held from public.pending_invitations() where user_id = test.id('b_held')),
               'M72: the Leaders page sees the invitation as held');
select test.ok(test.err(format($q$update public.church_settings set handed_over_at = now() where church_id = %L$q$, test.id('churchB')))
                 <> '' or (select handed_over_at is null from public.church_settings where church_id = test.id('churchB')),
               'M72: a leader cannot mark the set-up handed over');
select test.ok((select held_invitations = 1 and went_live_at is not null and handed_over_at is null from public.setup_status()),
               'M72: the Coordinator sees the set-up checklist');
reset role; select test.login('b_ops'); set role authenticated;
select test.throws($q$ select * from public.setup_status() $q$, 'M72: only the Coordinator sees the set-up checklist');
reset role; select test.login('');

-- Church A (not live): a new account is not held.
insert into auth.users (id, email) values (gen_random_uuid(), 'a_new71@example.org');
insert into test.ids select 'a_new71', id from auth.users where email = 'a_new71@example.org';
select test.login('coord'); set role authenticated;
insert into public.app_users (id, display_name, invite_held) values (test.id('a_new71'), 'A New71', true);
reset role; select test.login('');
select test.ok((select not invite_held from public.app_users where id = test.id('a_new71')),
               'M72: outside the set-up window nothing is held, even if the browser asks');

-- ---------- Migration 85: the Resident Pastor names the Operations Lead for hand-over (Paul, 26 Dec 2026)
-- Church B gets a Resident Pastor; b_held (still held) holds the "Deputy Resident Pastor" label.
do $$
declare b uuid := test.id('churchB'); v uuid; r uuid; pr uuid;
begin
  insert into auth.users (id, email) values (gen_random_uuid(), 'b_rp@example.org') returning id into v;
  insert into public.app_users (id, church_id, display_name) values (v, b, 'B Rp');
  insert into test.ids values ('b_rp', v);
  insert into public.role_assignments (church_id, user_id, role) values (b, v, 'resident_pastor');
  insert into public.church_roles (church_id, name, role_kind) values (b, 'Deputy Resident Pastor', 'leadership') returning id into r;
  insert into public.people (church_id, first_name, surname, date_joined) values (b, 'Bheld', 'Deputy', current_date - 100) returning id into pr;
  update public.app_users set person_id = pr where id = test.id('b_held');
  insert into public.unit_memberships (church_id, person_id, unit_id, church_role_id) values (b, pr, test.id('B1'), r);
  -- A leader whose member record has left (review 105 H02).
  insert into auth.users (id, email) values (gen_random_uuid(), 'b_plain@example.org') returning id into v;
  insert into public.app_users (id, church_id, display_name) values (v, b, 'B Plain');
  insert into test.ids values ('b_plain', v);
  update public.people set status = 'left', date_left = current_date where id = (select person_id from public.app_users where id = v);
end $$;
select test.ok(not has_table_privilege('authenticated', 'public.handover_ops_lead', 'select')
               and not has_table_privilege('authenticated', 'public.handover_ops_lead', 'insert')
               and not has_table_privilege('anon', 'public.handover_ops_lead', 'select'),
               'M85: nobody reads or writes the hand-over choice directly');
select test.login('b_ops'); set role authenticated;
select test.ok(test.err(format('select public.set_handover_ops_lead(%L)', test.id('b_held'))) like 'Only the Resident Pastor names%',
               'M85: the Operations Lead cannot name their own successor');
select test.ok((select not can_name and current_names = array['B_Ops'] from public.handover_ops_lead_state()),
               'M85: ... but sees the plan for their role');
reset role; select test.login('b_coord'); set role authenticated;
select test.ok(test.err(format('select public.set_handover_ops_lead(%L)', test.id('b_held'))) like 'Only the Resident Pastor names%',
               'M85: the Coordinator cannot name the Operations Lead (U01)');
reset role; select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 0 from public.handover_ops_lead_state()), 'M85: a Team Lead sees nothing of it');
reset role; select test.login('b_rp'); set role authenticated;
select test.ok((select in_setup and can_name and named_user_id is null and suggested_user_id = test.id('b_held') and suggested_name = 'B Held'
                from public.handover_ops_lead_state()),
               'M85: the Resident Pastor is offered the Deputy Resident Pastor label holder first');
-- Migration 90: a kept connection reads the support-view setting back as '' once a view has run on it.
select set_config('gsquad.support_view', '', false);
select test.ok((select can_name from public.handover_ops_lead_state()), 'M90: ... and still after a support view ran on the same connection');
select test.ok(test.err(format('select public.set_handover_ops_lead(%L)', test.id('b_rp'))) = 'The Resident Pastor cannot also be the Operations Lead',
               'M85: the Resident Pastor cannot name themselves');
select test.ok(test.err(format('select public.set_handover_ops_lead(%L)', test.id('b_coord'))) like 'The G-Squad Coordinator cannot also be%',
               'M85: ... nor the Coordinator (two senior roles)');
select test.ok(test.err(format('select public.set_handover_ops_lead(%L)', test.id('rp'))) = 'Choose an active leader of this church',
               'M85: ... nor a leader of another church');
select test.lives(format('select public.set_handover_ops_lead(%L)', test.id('b_held')), 'M85: the Resident Pastor names a leader');
select test.ok((select named_user_id = test.id('b_held') and named_by_name = 'B Rp' and applied_at is null from public.handover_ops_lead_state()),
               'M85: ... which the screens show');
select test.ok((select named_email = 'b_held@example.org' and suggested_email = 'b_held@example.org' and problem is null
                from public.handover_ops_lead_state()),
               'R105 H01: the Resident Pastor sees the sign-in address of the leader they choose');
select test.ok(test.err(format('select public.set_handover_ops_lead(%L)', test.id('b_plain'))) = 'Link this leader to an active member record first',
               'R105 H02: a leader whose member record has left cannot be named');
select public.set_handover_ops_lead(null);
select test.ok((select named_user_id is null from public.handover_ops_lead_state()), 'M85: the Resident Pastor can clear the choice');
select public.set_handover_ops_lead(test.id('b_held'));
reset role; select test.login('');
select test.ok((select count(*) = 3 from public.audit_log where church_id = test.id('churchB')
                  and action in ('handover_ops_lead_named', 'handover_ops_lead_cleared') and actor_id = test.id('b_rp')),
               'M85: every choice is in the audit log');
select test.login('rp'); set role authenticated;
select test.ok(test.err(format('select public.set_handover_ops_lead(%L)', test.id('ops'))) like 'This is only for the go-live hand-over%',
               'M85: a church not waiting to hand over cannot use it');
reset role; select test.login('');
select test.login('b_ops'); set role authenticated;
select test.ok((select named_email is null and suggested_email is null from public.handover_ops_lead_state()),
               'R105 H01: only the Resident Pastor sees sign-in addresses');
reset role; select test.login('');
-- Review 105 H01/H03: a changed sign-in address stops the hand-over with the reason.
update auth.users set email = 'someone-else@example.org' where id = test.id('b_held');
set role service_role;
select test.ok(test.err(format($q$ select * from public.run_handover(%L, 'HAND OVER') $q$, test.id('b_coord'))) like 'The sign-in address of the leader named for Operations Lead has changed%',
               'R105 H01: the hand-over refuses if the named leader''s sign-in address changed');
reset role; select test.login('');
select test.ok((select handed_over_at is null from public.church_settings where church_id = test.id('churchB')),
               'R105 H03: ... and nothing is handed over');
update auth.users set email = 'b_held@example.org' where id = test.id('b_held');

-- Hand-over: service key only, the Coordinator only, the phrase, go-live first, once.
select test.ok(not has_function_privilege('authenticated', 'public.run_handover(uuid, text, integer)', 'execute')
               and not has_function_privilege('authenticated', 'public.mark_held_invite_sent(uuid, uuid)', 'execute')
               and not has_function_privilege('anon', 'public.run_handover(uuid, text, integer)', 'execute'),
               'M72: only the service key hands over and marks invitations sent');
set role service_role;
select test.throws(format($q$ select * from public.run_handover(%L, 'HAND OVER') $q$, test.id('b_ops')),
                   'M72: only the Coordinator hands over');
select test.ok(test.err(format($q$ select * from public.run_handover(%L, 'hand it over') $q$, test.id('b_coord'))) = 'Type HAND OVER to confirm',
               'M72: the phrase must be typed');
select test.ok(test.err(format($q$ select * from public.run_handover(%L, null) $q$, test.id('b_coord'))) = 'Hand over first',
               'M72: "send the remaining" waits for the hand-over');
select test.ok(test.err(format($q$ select * from public.run_handover(%L, 'HAND OVER') $q$, test.id('coord'))) like 'Reset all data for go-live first%',
               'M72: a church that has not gone live cannot hand over');
select test.ok((select array_agg(user_id) = array[test.id('b_held')] and min(held_total) = 1 from public.run_handover(test.id('b_coord'), ' hand over ')),
               'M72: the hand-over returns the held invitations to email');
-- Review 90 G05: a second press at the same moment does not pick the same leader again.
select test.ok((select bool_and(user_id is null) and min(held_total) = 1 from public.run_handover(test.id('b_coord'), null)),
               'G05: a leader just picked is not emailed twice');
reset role; select test.login('');
select test.ok((select handed_over_at is not null from public.church_settings where church_id = test.id('churchB')),
               'M72: ... and marks the set-up handed over');
select test.ok((select count(*) = 1 from public.role_assignments where church_id = test.id('churchB') and role = 'operations_lead' and is_active
                  and user_id = test.id('b_held'))
               and not exists (select 1 from public.role_assignments where user_id = test.id('b_ops') and role = 'operations_lead' and is_active),
               'M85: at hand-over the named leader becomes Operations Lead and the old role ends');
select test.ok((select applied_at is not null from public.handover_ops_lead where church_id = test.id('churchB'))
               and exists (select 1 from public.audit_log where action = 'handover_ops_lead_applied' and record_id = test.id('churchB')
                             and detail -> 'from' = jsonb_build_array(test.id('b_ops'))),
               'M85: ... recorded, with who held it before');
select test.login('b_rp'); set role authenticated;
select test.ok(test.err(format('select public.set_handover_ops_lead(%L)', test.id('b_ops'))) like 'This is only for the go-live hand-over%',
               'M85: after hand-over the Operations Lead is given as usual');
reset role; select test.login('');
select test.ok((select count(*) = 2 from public.leader_notices where church_id = test.id('churchB') and kind = 'setup_handed_over'
                  and subject_user = test.id('b_coord')),
               'M72: the Resident Pastor and Operations Lead are told');
set role service_role;
select test.ok(test.err(format($q$ select * from public.run_handover(%L, 'HAND OVER') $q$, test.id('b_coord'))) = 'The set-up has already been handed over',
               'M72: hand-over happens once');
select public.mark_held_invite_sent(test.id('b_coord'), test.id('b_held'));
reset role; select test.login('');
select test.ok((select not invite_held from public.app_users where id = test.id('b_held'))
               and exists (select 1 from public.audit_log where action = 'invitation_email' and record_id = test.id('b_held') and detail ->> 'kind' = 'hand_over'),
               'M72: an emailed invitation is released and recorded');
select test.throws($q$ update public.church_settings set handed_over_at = now() - interval '1 day' where church_id = test.id('churchB') $q$,
                   'M72: the hand-over date never changes');
select test.login('b_coord'); set role authenticated;
select test.ok(public.leader_invite_mode() = 'send', 'M72: after hand-over invitations are emailed at once again');
reset role; select test.login('');
-- M85 clean-up: church B goes back to b_ops as Operations Lead and no Resident Pastor (later checks use it).
update public.role_assignments set is_active = false where user_id in (test.id('b_held'), test.id('b_rp')) and is_active;
update public.role_assignments set is_active = true where user_id = test.id('b_ops') and role = 'operations_lead';

-- ---------- Migration 73: Super-Admin "view as a leader", read-only (Paul, 18 Dec 2026) ----
do $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email) values (v, 'support@example.org');
  insert into test.ids values ('sa', v);
  insert into public.support_admins (user_id, church_id, display_name) values (v, test.id('churchA'), 'Support');
end $$;
select test.throws(format($q$ insert into public.support_admins (user_id, church_id, display_name) values (%L, %L, 'X') $q$, test.id('ops'), test.id('churchA')),
                   'M73: a leader''s sign-in cannot also be a Super-Admin');
select test.throws(format($q$ insert into public.app_users (id, church_id, display_name) values (%L, %L, 'X') $q$, test.id('sa'), test.id('churchA')),
                   'M73: a Super-Admin''s sign-in cannot also be a leader');
select test.ok(not has_table_privilege('authenticated', 'public.support_admins', 'insert')
               and not has_table_privilege('authenticated', 'public.support_sessions', 'select')
               and not has_table_privilege('authenticated', 'public.support_sessions', 'insert'),
               'M73: nobody grants Super-Admin or touches sessions through the API');

-- On their own, a Super-Admin sees nothing of the church.
select count(*) as a_leaders from public.app_users where church_id = test.id('churchA') and is_active \gset
select test.login('sa'); set role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', test.id('sa'), 'role', 'authenticated', 'aal', 'aal1')::text, false);
select test.ok((select count(*) = 0 from public.units) and (select count(*) = 0 from public.role_assignments),
               'M73: a Super-Admin on their own reads nothing');
select test.ok((select not two_step from public.my_support_admin()), 'M73: the start page knows two-step is still to do');
select test.ok(test.err('select * from public.support_view_targets()') = 'Finish two-step sign-in first',
               'M73: choosing a leader needs two-step sign-in');
select set_config('request.jwt.claims', json_build_object('sub', test.id('sa'), 'role', 'authenticated', 'aal', 'aal2')::text, false);
select test.ok((select count(*) from public.support_view_targets()) = :a_leaders,
               'M73: the Super-Admin chooses from their own church''s active leaders');
select test.ok(test.err(format('select * from public.support_view_start(%L)', test.id('b_ops'))) = 'Choose an active leader of a church you look after',
               'M73: ... never another church''s');
select session_id as sv_session from public.support_view_start(test.id('ul_a')) \gset
reset role;
select set_config('request.jwt.claims', '', false); select test.login('');
select test.ok(exists (select 1 from public.audit_log where action = 'support_view_started' and record_id = test.id('ul_a')
                         and church_id = test.id('churchA') and detail ->> 'super_admin' = 'Support'),
               'M73: each view is recorded in the church''s audit log');
-- What Team Lead A sees on their own, to compare.
select test.login('ul_a'); set role authenticated;
select (select count(*) from public.units) as ul_units, (select count(*) from public.people) as ul_people,
       (select count(*) from public.role_assignments) as ul_roles \gset
reset role; select test.login('');

-- A request in the view: as Team Lead A, read-only, restricted content hidden.
begin;
select test.login('sa');
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', test.id('sa'), 'role', 'authenticated', 'aal', 'aal2')::text, true);
select set_config('request.headers', json_build_object('x-support-session', :'sv_session')::text, true);
select set_config('request.path', '/units', true);
select public.gsquad_pre_request();
select auth.uid() = test.id('ul_a') as sv_is_ul,
       (select count(*) from public.units) as sv_units,
       (select count(*) from public.role_assignments) as sv_roles,
       (select count(*) from public.people) as sv_people_direct,
       (select count(*) from public.support_people()) as sv_people,
       (select count(email) + count(phones) + count(birth_day) from public.support_people()) as sv_contacts,
       (select count(*) from public.audit_log) as sv_audit,
       coalesce(app.session_aal(), '') as sv_aal,
       test.err($q$update public.units set name = name$q$) as sv_write,
       -- A security-definer function that writes (it runs as the table owner, past RLS).
       test.err($q$select app.audit('m72_probe', 'units', null, '{}'::jsonb)$q$) as sv_rpc_write \gset
commit;
select test.ok(:'sv_is_ul', 'M73: in the view, the database answers as the leader being viewed');
select test.ok(:sv_units = :ul_units and :sv_roles = :ul_roles, 'M73: ... seeing exactly what that leader sees');
select test.ok(:sv_people_direct = 0 and :sv_people = :ul_people and :sv_contacts = 0,
               'M73: members come with contact and personal details blank');
select test.ok(:sv_audit = 0, 'M73: the audit log is hidden in the view');
select test.ok(:'sv_aal' = 'aal1', 'G01: in the view the two-step level is aal1, so the leader''s network roles stay off');
select test.ok(:'sv_write' like '%read-only transaction%', 'M73: nothing can be changed in the view');
select test.ok(:'sv_rpc_write' like '%read-only transaction%', 'M73: ... not even through a function that runs with the owner''s rights');

-- Restricted functions are refused; a wrong caller, no two-step or an ended view are refused.
create or replace function pg_temp.sv_try(p_sub text, p_aal text, p_session text, p_path text) returns text
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_sub, 'role', 'authenticated', 'aal', p_aal)::text, true);
  perform set_config('request.headers', json_build_object('x-support-session', p_session)::text, true);
  perform set_config('request.path', p_path, true);
  perform public.gsquad_pre_request();
  return '';
exception when others then return sqlerrm;
end $$;
grant execute on function pg_temp.sv_try(text, text, text, text) to authenticated;
set role authenticated;
select test.ok(pg_temp.sv_try(test.id('sa')::text, 'aal2', :'sv_session', '/rpc/get_person_faith') = 'Hidden in support view: restricted content',
               'M73: faith fields are refused in the view');
select test.ok(pg_temp.sv_try(test.id('sa')::text, 'aal2', :'sv_session', '/rpc/get_pastoral_notes') = 'Hidden in support view: restricted content',
               'M73: ... and pastoral notes');
select test.ok(pg_temp.sv_try(test.id('sa')::text, 'aal1', :'sv_session', '/units') = 'Finish two-step sign-in first',
               'M73: the view needs two-step sign-in on every request');
select test.ok(pg_temp.sv_try(test.id('rp')::text, 'aal2', :'sv_session', '/units') = 'This support view has ended',
               'M73: someone else cannot use the Super-Admin''s view');
select test.ok(pg_temp.sv_try(test.id('sa')::text, 'aal2', 'not-a-session', '/units') = 'This support view has ended',
               'M73: a made-up view id is refused');
-- Review 90 G02/G03: only listed functions run in a view: GraphQL, unlisted or oddly spelt names are refused.
select test.ok(pg_temp.sv_try(test.id('sa')::text, 'aal2', :'sv_session', '/rpc/graphql') = 'Hidden in support view: restricted content',
               'G02: GraphQL is refused in the view');
select test.ok(pg_temp.sv_try(test.id('sa')::text, 'aal2', :'sv_session', '/rpc/newsletter_celebrations') = 'Hidden in support view: restricted content'
               and pg_temp.sv_try(test.id('sa')::text, 'aal2', :'sv_session', '/rpc/kyc_duplicate_chec%6B') = 'Hidden in support view: restricted content'
               and pg_temp.sv_try(test.id('sa')::text, 'aal2', :'sv_session', '/rpc/church_dashboard/') = 'Hidden in support view: restricted content',
               'G03: functions not on the list, however spelt, are refused');
select test.ok(pg_temp.sv_try(test.id('sa')::text, 'aal2', :'sv_session', '/rpc/church_dashboard') = '',
               'G03: a listed read-only function runs');
reset role;
select test.ok(not has_function_privilege('authenticated', 'public.support_people()', 'execute')
               or test.err('select * from public.support_people()') = 'Only in a support view',
               'M73: the blanked member list exists only inside a view');
select test.login('sa'); set role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', test.id('sa'), 'role', 'authenticated', 'aal', 'aal2')::text, false);
select public.support_view_end(:'sv_session');
select test.ok(pg_temp.sv_try(test.id('sa')::text, 'aal2', :'sv_session', '/units') = 'This support view has ended',
               'M73: an ended view is refused');
reset role; select set_config('request.jwt.claims', '', false); select test.login('');
select test.ok(exists (select 1 from public.audit_log where action = 'support_view_ended' and record_id = test.id('ul_a')),
               'G08: the end of a view is recorded too');
reset role;
select set_config('request.jwt.claims', '', false); select test.login('');
-- Every restricted table carries the support-view policy.
select test.ok((select count(*) = 33 from pg_policy where polname = 'support_view_hidden' and not polpermissive),
               'M73: the restricted tables are hidden in a view');

-- ---------- Migration 74: network figures packs, leaders list, network status ------------
-- The Resident Pastor previews and sends last month's pack; the database works it out.
select test.login('rp'); set role authenticated;
select test.ok((select (public.figures_pack_preview((app.london_today() - interval '1 month')::date)->'figures') ?& array['members_total','members_active','courses_completed','one_to_ones','decisions_for_christ']),
               'M74: the Resident Pastor previews last month''s figures, all four focus areas included');
select test.ok((select (public.figures_pack_preview((app.london_today() - interval '1 month')::date)->>'active_window_months')::int = 3),
               'M74: "active" is counted over 3 months by default');
select test.lives(format('select public.submit_figures_pack(%L)', (app.london_today() - interval '1 month')::date), 'M74: the Resident Pastor sends last month''s pack');
select test.lives(format('select public.submit_figures_pack(%L)', (app.london_today() - interval '1 month')::date), 'M74: ... and can send it again');
select test.ok((select max(version) = 2 and count(*) = 2 from public.figures_packs where period = date_trunc('month', app.london_today() - interval '1 month')::date),
               'M74: sending again makes version 2; version 1 is kept');
select test.ok(test.err(format('select public.submit_figures_pack(%L)', app.london_today())) like 'Choose a month that has finished%',
               'M74: the current month cannot be sent');
select test.ok(test.err(format('select public.submit_figures_pack(%L)', (app.london_today() - interval '30 months')::date)) like 'Choose a month in the last two years%',
               'M74: nor one more than two years back');
select test.throws(format('update public.figures_packs set figures = %L', '{}'), 'M74: a pack cannot be changed');
select test.throws('delete from public.figures_packs', 'M74: ... nor deleted');
reset role; select test.login('');
select test.ok((select bool_and(checksum = md5(concat_ws('|', church_id, network_id, period, version, figures::text, active_window_months, small_number_threshold, submitted_by))) from public.figures_packs),
               'M74: each pack carries a checksum of what was sent');

-- Review 94: the guard trigger itself refuses changes, even with table rights.
-- (Signed in as a person but with the owner's table rights, so only the trigger stands in the way.)
select test.login('rp');
select test.throws(format('update public.figures_packs set figures = %L', '{}'), 'R94: the guard refuses a change even with table rights');
select test.throws('delete from public.figures_packs', 'R94: ... and a delete by anyone but the system (the go-live reset)');
select test.login('');
set role authenticated;
select test.throws(format('insert into public.figures_packs (church_id, network_id, period, version, figures, active_window_months, checksum, submitted_by) values (%L, %L, %L, 9, %L, 3, %L, %L)',
                          test.id('churchA'), test.id('netA'), date_trunc('month', app.london_today() - interval '5 months')::date, '{}', 'x', test.id('rp')),
                   'R94: nobody writes a pack directly');
select test.throws(format('insert into public.network_settings (network_id) values (%L)', test.id('netA')), 'R94: ... nor the network settings');
reset role; select test.login('');
select test.login('b_ops'); set role authenticated;
select test.ok((select count(*) = 0 from public.figures_packs), 'R94: another church''s senior leader reads none of the packs');
reset role; select test.login('');

-- Who else: the Coordinator reads but does not send; a Team Lead neither.
select test.login('coord'); set role authenticated;
select test.ok(test.err(format('select public.submit_figures_pack(%L)', (app.london_today() - interval '1 month')::date)) like 'Only the Resident Pastor%',
               'M74: the Coordinator does not send the pack');
select test.ok((select count(*) = 2 from public.figures_packs), 'M74: ... but reads the church''s packs');
reset role; select test.login('');
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) = 0 from public.figures_packs), 'M74: a Team Lead does not read the packs');
select test.ok(test.err(format('select public.figures_pack_preview(%L)', (app.london_today() - interval '1 month')::date)) like 'Only the Resident Pastor%',
               'M74: ... nor preview them');
reset role; select test.login('');

-- The interim sends while there is no Resident Pastor.
update public.app_users set is_active = false where id = test.id('rp');
select test.login('ops'); set role authenticated;
select test.lives(format('select public.submit_figures_pack(%L)', (app.london_today() - interval '2 months')::date), 'M74: the interim sends the pack while there is no Resident Pastor');
reset role; select test.login('');
update public.app_users set is_active = true where id = test.id('rp');

-- A pack with small numbers, to check what the network sees (set up as the system).
insert into public.figures_packs (church_id, network_id, period, version, figures, active_window_months, checksum, submitted_by)
select test.id('churchA'), network_id, date_trunc('month', app.london_today() - interval '3 months')::date, 1,
       '{"members_total": 12, "checkins_raised": 2, "courses_completed": 0, "members_joined": 0, "members_left": 2}'::jsonb, 3, 'test', test.id('rp')
from public.churches where id = test.id('churchA');

select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select count(*) = 1 from public.network_figures((app.london_today() - interval '1 month')::date, (app.london_today() - interval '1 month')::date)
                where church_id = test.id('churchA') and version = 2),
               'M74: the network sees the latest version of the month only');
select test.ok((select figures->'checkins_raised' = 'null'::jsonb and figures->'members_total' = '12'::jsonb and figures->'courses_completed' = '0'::jsonb
                       and small_number_threshold = 5
                from public.network_figures((app.london_today() - interval '3 months')::date, (app.london_today() - interval '3 months')::date)
                where church_id = test.id('churchA')),
               'M74: counts from 1 to 4 are hidden from the network; 0 and larger counts show');
select test.ok((select figures->'members_joined' = 'null'::jsonb and figures->'members_left' = 'null'::jsonb and not church_is_live
                from public.network_figures((app.london_today() - interval '3 months')::date, (app.london_today() - interval '3 months')::date)
                where church_id = test.id('churchA')),
               'R94: joined and left are hidden together when either is small; a sample-data church is marked');
select test.ok((select count(*) > 0 and bool_and(role is not null and display_name is not null) from public.network_church_leaders() where church_id = test.id('churchA')),
               'M74: the network sees the church''s leaders, names and roles');
select test.ok((select count(*) = 0 from public.figures_packs), 'M74: the network never reads raw packs');
select test.ok(test.err('select public.set_network_settings(4, 5)') = '', 'M74: the Network Pastor changes the definitions');
select test.ok(test.err('select public.set_network_settings(13, 5)') like 'The active window%', 'M74: ... within limits');
select test.ok(test.err('select public.set_network_settings(3, 2)') like 'The small-number threshold%'
               and test.err('select public.set_network_settings(3, 11)') like 'The small-number threshold%', 'R94: the threshold stays 3 to 10');
-- Lowering the threshold never reveals counts in packs already sent at 5.
select public.set_network_settings(4, 3);
select test.ok((select figures->'checkins_raised' = 'null'::jsonb and small_number_threshold = 5
                from public.network_figures((app.london_today() - interval '3 months')::date, (app.london_today() - interval '3 months')::date)
                where church_id = test.id('churchA')),
               'R94: a lower threshold later does not reveal small numbers already sent');
select public.set_network_settings(4, 5);
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
select test.ok((select active_window_months = 4 from public.network_settings where network_id = test.id('netA')), 'M74: the new window is saved');
select test.ok((select count(*) = 3 from public.network_audit_log where action = 'network_settings'), 'M74: ... and every change is logged');

-- (net_port's portfolio was ended in an earlier check; give a fresh one.)
insert into public.network_role_assignments (network_id, user_id, role, portfolio)
values (test.id('netA'), test.id('net_port'), 'network_portfolio', 'Soul winning');
select test.login('net_port'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err('select public.set_network_settings(3, 5)') like 'Only the Network Pastor%', 'M74: a portfolio holder does not change the definitions');
select test.ok((select count(*) > 0 from public.network_figures((app.london_today() - interval '1 month')::date, (app.london_today() - interval '1 month')::date)),
               'M74: ... but reads the figures');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');

select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select count(*) = 0 from public.network_figures((app.london_today() - interval '24 months')::date, app.london_today())),
               'R94: the Network Admin sees no church figures');
select test.ok(test.err('select public.set_network_settings(3, 5)') like 'Only the Network Pastor%', 'R94: ... nor changes how they are counted');
select test.ok((select count(*) > 0 from public.network_church_leaders()), 'R94: ... but sees the leaders list, for setting up churches');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');

select test.login('net_pastor'); select set_config('request.jwt.claim.aal', 'aal1', false); set role authenticated;
select test.ok((select count(*) = 0 from public.network_figures((app.london_today() - interval '24 months')::date, app.london_today())), 'M74: no figures without two-step sign-in');
select test.ok((select count(*) = 0 from public.network_church_leaders()), 'M74: ... and no leaders list');
select test.ok((select is_network_user and not has_two_step and 'network_pastor' = any(roles) from public.my_network_status()),
               'M74: a network sign-in learns it needs the two-step code');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
select test.login('netb_pastor'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok((select count(*) = 0 from public.network_figures((app.london_today() - interval '24 months')::date, app.london_today()) where church_id = test.id('churchA')),
               'M74: another network sees none of the church''s figures');
select test.ok((select count(*) = 0 from public.network_church_leaders() where church_id = test.id('churchA')), 'M74: ... nor its leaders');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
select test.login('ops'); set role authenticated;
select test.ok((select not is_network_user and has_church_account and roles = '{}' from public.my_network_status()),
               'M74: a church sign-in is told it is not a network sign-in');
reset role; select test.login('');
select test.ok((select prosrc like '%''figures_packs''%' from pg_proc where proname = 'go_live_reset'), 'M74: the go-live reset empties figures packs');
-- Put the window back for later checks.
update public.network_settings set active_window_months = 3 where network_id = test.id('netA');

-- ---------- Migration 75: a network-wide Super-Admin (Paul, 22 Dec 2026) -------------------
do $$
declare v uuid := gen_random_uuid(); l uuid := gen_random_uuid();
begin
  insert into auth.users (id, email) values (v, 'netsupport@example.org');
  insert into test.ids values ('nsa', v);
  insert into public.support_admins (user_id, church_id, display_name, scope) values (v, test.id('churchA'), 'Net Support', 'network');
  -- A leader of another church in the same network, to view across churches.
  insert into auth.users (id, email) values (l, 'leedslead@example.org');
  insert into test.ids values ('leeds_lead', l);
  insert into public.app_users (id, church_id, display_name) values (l, test.id('leeds'), 'Leeds Lead');
end $$;
-- Migration 76 (Paul): the network Super-Admin is also the Network Admin, on the same sign-in.
select app.add_network_user(test.id('nsa'), test.id('netA'), 'Net Support');
insert into public.network_role_assignments (network_id, user_id, role) values (test.id('netA'), test.id('nsa'), 'network_admin');
select test.login('nsa'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(app.has_network_role('network_admin'), 'M76: signed in normally, the Super-Admin works as the Network Admin');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');

-- Whom each kind of Super-Admin may choose.
select test.login('nsa'); set role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', test.id('nsa'), 'role', 'authenticated', 'aal', 'aal2')::text, false);
select test.ok((select scope = 'network' and network_name is not null from public.my_support_admin()), 'M75: the start page knows the Super-Admin covers the network');
select test.ok(exists (select 1 from public.support_view_targets() where user_id = test.id('leeds_lead') and kind = 'church')
               and exists (select 1 from public.support_view_targets() where user_id = test.id('net_pastor') and kind = 'network')
               and not exists (select 1 from public.support_view_targets() where user_id = test.id('netb_pastor')),
               'M75: a network Super-Admin chooses leaders of every church in the network, and its network leaders, not another network''s');
select test.ok(not exists (select 1 from public.support_view_targets() where user_id = test.id('nsa')), 'M76: ... never themself');
select test.ok(test.err(format('select * from public.support_view_start(%L, %L)', test.id('nsa'), 'network')) = 'Choose someone other than yourself',
               'M76: ... and cannot start a view as themself');
select test.ok(test.err(format('select * from public.support_view_start(%L, %L)', test.id('netb_pastor'), 'network')) = 'Choose an active network leader of your network',
               'M75: ... never another network''s leader');
select test.ok(test.err(format('select * from public.support_view_start(%L, %L)', test.id('net_pastor'), 'church')) = 'Choose an active leader of a church you look after',
               'M75: a network leader is viewed as a network leader only');
select session_id as nsv_church from public.support_view_start(test.id('leeds_lead'), 'church') \gset
select session_id as nsv_net from public.support_view_start(test.id('net_pastor'), 'network') \gset
reset role; select set_config('request.jwt.claims', '', false); select test.login('');
select test.ok(exists (select 1 from public.audit_log where action = 'support_view_started' and church_id = test.id('leeds') and record_id = test.id('leeds_lead')),
               'M75: a view of another church''s leader is recorded in that church''s audit log');
select test.ok(exists (select 1 from public.network_audit_log where action = 'support_view_started' and network_id = test.id('netA') and record_id = test.id('net_pastor')),
               'M75: a view of a network leader is recorded in the network''s log');
select test.ok((select ended_at is not null from public.support_sessions where id = :'nsv_church'), 'M75: starting a new view ends the last one');

-- The church-scope Super-Admin still sees only their own church, and no network leaders.
select test.login('sa'); set role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', test.id('sa'), 'role', 'authenticated', 'aal', 'aal2')::text, false);
select test.ok(not exists (select 1 from public.support_view_targets() where kind = 'network' or user_id = test.id('leeds_lead')),
               'M75: a church Super-Admin is unchanged: own church only, no network leaders');
select test.ok(test.err(format('select * from public.support_view_start(%L, %L)', test.id('net_pastor'), 'network')) = 'Choose an active network leader of your network',
               'M75: ... and cannot view a network leader');
reset role; select set_config('request.jwt.claims', '', false); select test.login('');

-- A request in the network view: as the Network Pastor, read-only, restricted content hidden.
begin;
select test.login('nsa');
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', test.id('nsa'), 'role', 'authenticated', 'aal', 'aal2')::text, true);
select set_config('request.headers', json_build_object('x-support-session', :'nsv_net')::text, true);
select set_config('request.path', '/rpc/network_figures', true);
select public.gsquad_pre_request();
select auth.uid() = test.id('net_pastor') as nsv_is_np,
       coalesce(app.session_aal(), '') as nsv_aal,
       (select count(*) from public.network_figures((app.london_today() - interval '24 months')::date, app.london_today())) as nsv_figures,
       (select count(*) from public.network_users) as nsv_net_users,
       (select count(*) from public.network_audit_log) as nsv_net_log,
       (select count(*) from public.first_pastor_requests) as nsv_fpr,
       (select count(*) from public.audit_log) as nsv_audit,
       app.has_network_role('network_admin') as nsv_admin_role,
       test.err(format('select public.set_network_settings(%s, %s)', 3, 5)) as nsv_write \gset
commit;
select test.ok(:'nsv_is_np' and :'nsv_aal' = 'aal2', 'M75: in a network view the database answers as the network leader, with network rights on');
select test.ok(:nsv_figures > 0 and :nsv_net_users > 0, 'M75: ... seeing the figures and the network team as they do');
select test.ok(:nsv_net_log = 0 and :nsv_fpr = 0 and :nsv_audit = 0, 'M75: ... but not the logs or first Resident Pastor requests (email addresses)');
select test.ok(:'nsv_write' like '%read-only transaction%', 'M75: nothing can be changed in a network view');
select test.ok(not :'nsv_admin_role', 'M76: in a view, the Super-Admin''s own Network Admin rights are off');
set role authenticated;
select test.ok(pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'nsv_net', '/rpc/grant_network_role') = 'Hidden in support view: restricted content'
               and pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'nsv_net', '/rpc/end_network_role') = 'Hidden in support view: restricted content',
               'R96: Network Admin functions are refused in a view');
reset role;
select test.ok(not has_function_privilege('authenticated', 'app.support_view_start_checked(uuid,text)', 'execute'),
               'R96: only the checked wrapper starts a view');
select test.login('nsa'); set role authenticated;
select test.ok(public.my_support_view_open(), 'R96: the Edge Function can tell a support view is open, and refuses');
reset role; select test.login('');
select test.login('rp'); set role authenticated;
select test.ok(not public.my_support_view_open(), 'R96: ... and answers only about the caller');
select test.ok(test.err(format('select * from public.support_view_start(%L)', test.id('rp'))) = 'Only a Super-Admin can do this',
               'R96: someone else gets the right refusal');
reset role; select test.login('');
set role authenticated;
select test.ok(pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'nsv_net', '/rpc/network_decide') = 'Hidden in support view: restricted content'
               and pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'nsv_net', '/rpc/get_person_faith') = 'Hidden in support view: restricted content',
               'M75: deciding and faith fields are refused in a network view');
select test.ok(pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'nsv_net', '/rpc/network_church_leaders') = ''
               and pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'nsv_net', '/rpc/my_network_status') = '',
               'M75: the network screens'' read-only functions run in a network view');
select test.ok(pg_temp.sv_try(test.id('sa')::text, 'aal2', :'nsv_net', '/units') = 'This support view has ended',
               'M75: another Super-Admin cannot use the view');
select test.ok(pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'nsv_net', '/units') = 'Hidden in support view: restricted content'
               and pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'nsv_net', '/rpc/church_dashboard') = 'Hidden in support view: restricted content',
               'R95: a network view reaches no church tables or church functions');
reset role;
-- Network scope is checked on every request: taken away, the open network view stops.
update public.support_admins set scope = 'church' where user_id = test.id('nsa');
set role authenticated;
select test.ok(pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'nsv_net', '/rpc/my_network_status') = 'This support view has ended',
               'M75: without network scope, an open network view ends at once');
reset role;
update public.support_admins set scope = 'network' where user_id = test.id('nsa');

-- In a church view, network functions and network leaders stay hidden (as migration 73).
select test.login('sa'); set role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', test.id('sa'), 'role', 'authenticated', 'aal', 'aal2')::text, false);
select session_id as csv from public.support_view_start(test.id('ul_a')) \gset
reset role; select set_config('request.jwt.claims', '', false); select test.login('');
set role authenticated;
select test.ok(pg_temp.sv_try(test.id('sa')::text, 'aal2', :'csv', '/rpc/network_figures') = 'Hidden in support view: restricted content',
               'M75: a church view still refuses the network functions');
reset role;
begin;
select test.login('sa');
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', test.id('sa'), 'role', 'authenticated', 'aal', 'aal2')::text, true);
select set_config('request.headers', json_build_object('x-support-session', :'csv')::text, true);
select set_config('request.path', '/network_users', true);
select public.gsquad_pre_request();
select (select count(*) from public.network_users) as csv_net_users \gset
commit;
select test.ok(:csv_net_users = 0, 'M75: ... and hides the network leaders');

-- R95 F1: a network leader who also has a church sign-in shows nothing of the church in a network view.
reset role;
select test.ok(exists (select 1 from public.network_users where id = test.id('coord') and is_active), 'R95: (the Coordinator is also a network sign-in)');
select test.login('nsa'); set role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', test.id('nsa'), 'role', 'authenticated', 'aal', 'aal2')::text, false);
select session_id as dsv from public.support_view_start(test.id('coord'), 'network') \gset
reset role; select set_config('request.jwt.claims', '', false); select test.login('');
set role authenticated;
select test.ok(pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'dsv', '/people') = 'Hidden in support view: restricted content'
               and pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'dsv', '/rpc/unit_dashboard') = 'Hidden in support view: restricted content'
               and pg_temp.sv_try(test.id('nsa')::text, 'aal2', :'dsv', '/network_users') = '',
               'R95: viewing a network leader who also leads in a church shows network screens only');
reset role;

-- Ending a network view is logged in the network log.
select test.login('nsa'); set role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', test.id('nsa'), 'role', 'authenticated', 'aal', 'aal2')::text, false);
select public.support_view_end(:'dsv');
reset role; select set_config('request.jwt.claims', '', false); select test.login('');
select test.ok(exists (select 1 from public.network_audit_log where action = 'support_view_ended' and record_id = test.id('coord')),
               'M75: the end of a network view is recorded too');
select test.ok((select count(*) = 33 from pg_policy where polname = 'support_view_hidden' and not polpermissive),
               'M75: the restricted tables still carry the support-view policy');

-- ---------- Migration 77: one pastor as Resident Pastor and Network Pastor (Paul, 22 Dec 2026) ----
select test.ok(app.is_resident_pastor_only(test.id('rp')) and not app.is_resident_pastor_only(test.id('coord'))
               and not app.is_resident_pastor_only(test.id('net_pastor')),
               'M77: a Resident Pastor with no other church role is recognised (not the Coordinator, not a network-only sign-in)');
select id as np_assignment from public.network_role_assignments where user_id = test.id('net_pastor') and role = 'network_pastor' and is_active \gset
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.appoint_network_pastor(%L)', test.id('rp'))) like 'The network already has a Network Pastor%',
               'M77: one Network Pastor per network');
select test.lives(format('select public.end_network_role(%L)', :'np_assignment'), 'M77: the Network Admin ends the Network Pastor role');
select test.ok(test.err(format('select public.appoint_network_pastor(%L)', test.id('ul_a'))) like 'Choose an active Resident Pastor%',
               'M77: only a Resident Pastor can be made Network Pastor');
select test.ok(test.err(format('select public.appoint_network_pastor(%L)', test.id('net_admin'))) = 'You cannot appoint yourself',
               'M77: never themself');
select test.lives(format('select public.appoint_network_pastor(%L)', test.id('rp')), 'M77: the Network Admin makes the Resident Pastor the Network Pastor');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
select test.ok(exists (select 1 from public.network_audit_log where action = 'appoint_network_pastor' and detail->>'user_id' = test.id('rp')::text)
               and exists (select 1 from public.audit_log where action = 'network_pastor_appointed' and record_id = test.id('rp') and church_id = test.id('churchA')),
               'M77: recorded in the network log and in the pastor''s church log');
select test.login('net_port'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.appoint_network_pastor(%L)', test.id('rp'))) = 'Only a Network Admin can do this',
               'M77: nobody else appoints the Network Pastor');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');

-- The one sign-in: church side as Resident Pastor, network side as Network Pastor.
-- (Leeds has its first Resident Pastor from the P03 checks; switch it off here to have a church
-- with none, and back on afterwards.)
update public.role_assignments set is_active = false where church_id = test.id('leeds') and role = 'resident_pastor' and is_active;
select test.login('rp'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(app.has_role('resident_pastor') and app.has_network_role('network_pastor')
               and (select is_network_user and has_church_account from public.my_network_status()),
               'M77: one sign-in holds both roles');
select test.ok((select can_decide_for_churches from public.my_network_status()), 'M77: ... and the app is told it may decide');
select set_config('gsquad.network_acting', test.id('leeds')::text, false);
select test.ok(app.network_acting_church() = test.id('leeds') and app.current_church_id() = test.id('leeds'),
               'M77: ... and may decide for a church with no Resident Pastor');
select set_config('gsquad.network_acting', test.id('churchA')::text, false);
select test.ok(app.network_acting_church() is null, 'M77: ... never for their own church');
select set_config('gsquad.network_acting', '', false);
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
-- With any other church role as well, still no deciding (review 81 Q01/Q02 holds).
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('rp'), 'finance');
select test.login('rp'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select set_config('gsquad.network_acting', test.id('leeds')::text, false);
select test.ok(app.network_acting_church() is null, 'M77: a pastor with another church role as well does not decide for other churches');
select test.ok(not (select can_decide_for_churches from public.my_network_status()), 'M77: ... and the app is told so');
select set_config('gsquad.network_acting', '', false);
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
delete from public.role_assignments where user_id = test.id('rp') and role = 'finance';
-- Security review U03: nor while covering another leader's time off (their roles would carry).
insert into public.absences (church_id, user_id, starts_on, ends_on, proxy_user_id, status, approver_role)
values (test.id('churchA'), test.id('coord'), app.london_today(), app.london_today() + 1, test.id('rp'), 'approved', 'none');
select test.ok(not app.is_resident_pastor_only(test.id('rp')), 'U03: a Resident Pastor covering time off is not "Resident Pastor only"');
select test.login('rp'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select set_config('gsquad.network_acting', test.id('leeds')::text, false);
select test.ok(app.network_acting_church() is null, 'U03: ... and does not decide for other churches meanwhile');
select set_config('gsquad.network_acting', '', false);
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
delete from public.absences where user_id = test.id('coord') and proxy_user_id = test.id('rp') and starts_on = app.london_today();
select test.ok(app.is_resident_pastor_only(test.id('rp')), 'U03: ... and is again once the cover ends');
update public.role_assignments set is_active = true where church_id = test.id('leeds') and role = 'resident_pastor' and user_id = test.id('grace');
-- Security review U04: never someone holding the Network Admin role (host only), nor a sign-in
-- the host switched off with roles still on.
update public.network_role_assignments set is_active = false where user_id = test.id('rp') and role = 'network_pastor' and is_active;
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('ul_b'), 'resident_pastor');
insert into public.network_users (id, network_id, display_name) values (test.id('ul_b'), test.id('netA'), 'UL B')
  on conflict (id) do update set is_active = true;
insert into public.network_role_assignments (network_id, user_id, role) values (test.id('netA'), test.id('ul_b'), 'network_admin');
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.appoint_network_pastor(%L)', test.id('ul_b'))) like '%changed by the host%',
               'U04: a Network Admin is not also made Network Pastor in the app');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
update public.network_role_assignments set role = 'network_portfolio', portfolio = 'Maturity' where user_id = test.id('ul_b') and role = 'network_admin';
update public.network_users set is_active = false where id = test.id('ul_b');
select test.login('net_admin'); select set_config('request.jwt.claim.aal', 'aal2', false); set role authenticated;
select test.ok(test.err(format('select public.appoint_network_pastor(%L)', test.id('ul_b'))) like '%changed by the host%',
               'U04: a switched-off sign-in with roles still on is not switched back on');
reset role; select set_config('request.jwt.claim.aal', '', false); select test.login('');
select test.ok(not exists (select 1 from public.network_users where id = test.id('ul_b') and is_active),
               'U04: ... and stays off');
delete from public.network_role_assignments where user_id = test.id('ul_b');
delete from public.network_users where id = test.id('ul_b');
delete from public.role_assignments where user_id = test.id('ul_b') and role = 'resident_pastor';
update public.network_role_assignments set is_active = true where user_id = test.id('rp') and role = 'network_pastor';

-- ---------- Migration 79: Church setup details (Coordinator only) & Greatness Brief picture gallery ----------
select test.login('ops'); set role authenticated;
select test.ok(test.err($$update public.church_settings set church_website = 'https://tecmanchester.org' where church_id = app.current_church_id()$$) like '%Only the G-Squad Coordinator%',
               'M79: Operations Lead cannot change church setup details');
reset role; select test.login('coord'); set role authenticated;
select test.ok(test.err($$update public.church_settings set church_website = 'http://insecure.example' where church_id = app.current_church_id()$$) <> '',
               'M79: church website must be https');
update public.church_settings
   set church_display_name = 'TEC Manchester',
       service_times = 'Sundays 10:30am',
       church_address = 'University of Salford, M6 6PU',
       church_website = 'https://tecmanchester.org',
       church_phone = '+44 161 000 0000',
       church_email = 'hello@tecmanchester.org',
       social_instagram = 'https://instagram.com/tecmanchester'
 where church_id = app.current_church_id();
select test.ok(exists (select 1 from public.church_settings where church_website = 'https://tecmanchester.org'),
               'M79: G-Squad Coordinator saves church setup details');
reset role; select test.login('');

-- Newsletter photos: RLS, layout accepts gallery, R18 blocks submission when consent unticked.
select test.ok(app.newsletter_layout_ok(array['one_ask','gallery','poll']),
               'M79: newsletter layout accepts the gallery card');
do $$
declare v_issue uuid; v_church uuid; v_path text;
begin
  select id, church_id into v_issue, v_church from public.newsletter_issues where status = 'draft' limit 1;
  if v_issue is not null then
    v_path := v_church::text || '/' || v_issue::text || '/11111111-1111-4111-8111-111111111111.jpg';
    perform test.login('ul_a');
    set local role authenticated;
    perform test.ok(test.err(format('insert into public.newsletter_photos (issue_id, storage_path, alt_text) values (%L, %L, ''Sunday worship'')', v_issue, v_path)) <> '',
                    'M79: Team Lead cannot upload newsletter photos');
    reset role;
    perform test.login('ops');
    set local role authenticated;
    insert into public.newsletter_photos (issue_id, storage_path, alt_text, caption, identifies_people, agreement_ticked)
    values (v_issue, v_path, 'Worship team leading Sunday service', 'Sunday worship', true, false);
    perform test.ok(test.err(format('update public.newsletter_issues set status = ''awaiting_coordinator'' where id = %L', v_issue)) like '%agreement (R18)%',
                    'M79: photo identifying people without R18 consent blocks submission');
    update public.newsletter_photos set agreement_ticked = true where storage_path = v_path;
    delete from public.newsletter_photos where storage_path = v_path;
    reset role;
  end if;
end $$;
select test.login('');

-- ---------- Adding an existing member to one more team (screen added 24 Dec 2026) ----------
-- Who may add, the limit, and migration 81's guards, which the member page's "Add to another team" relies on.
-- Entered in a statement of its own: migration 81 treats someone entered in the same
-- transaction as a new member, not an existing one.
insert into public.people (church_id, first_name, surname)
select church_id, 'Twoteams', 'Example' from public.units where id = test.id('A1');
insert into test.ids select 'two', id from public.people where first_name = 'Twoteams';
do $$
declare v_church uuid; v_person uuid; v_limit int; v_unit uuid; t uuid[]; i int; v_place public.unit_memberships; e text;
begin
  select church_id into v_church from public.units where id = test.id('A1');
  select units_before_approval into v_limit from public.church_settings where church_id = v_church;
  v_person := test.id('two');
  -- Teams of their own, so other checks' members and Team Leads do not matter. One more than
  -- the limit, plus one for the Operations Lead's try.
  for i in 1 .. v_limit + 2 loop
    insert into public.units (church_id, purpose_id, name)
    select v_church, purpose_id, 'Extra team ' || i from public.units where id = test.id('A1') returning id into v_unit;
    t[i] := v_unit;
  end loop;
  insert into public.unit_memberships (church_id, person_id, unit_id) values (v_church, v_person, t[1]);

  -- The Coordinator adds places up to the limit, each with no word on status.
  perform test.login('coord'); set local role authenticated;
  for i in 2 .. v_limit loop
    insert into public.unit_memberships (person_id, unit_id) values (v_person, t[i]);
  end loop;
  perform test.ok((select count(*) from public.unit_memberships where person_id = v_person and status = 'active') = v_limit,
                  'Extra team: the Coordinator adds an existing member to another team, and the first place stays');
  e := test.err(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)', v_person, t[1]));
  perform test.ok(e like '%unit_memberships_live%', 'Extra team: a second live place in the same team is refused');
  reset role;

  -- Over the limit: the Operations Lead's addition waits; asking for "active" changes nothing.
  perform test.login('ops'); set local role authenticated;
  insert into public.unit_memberships (person_id, unit_id, status) values (v_person, t[v_limit + 1], 'active') returning * into v_place;
  perform test.ok(v_place.status = 'pending_approval' and v_place.approved_by is null,
                  'Extra team: over the limit, the Operations Lead''s addition waits for the Coordinator');
  reset role;
  -- ... and the Coordinator's is approved at once, in their name.
  perform test.login('coord'); set local role authenticated;
  insert into public.unit_memberships (person_id, unit_id) values (v_person, t[v_limit + 2]) returning * into v_place;
  perform test.ok(v_place.status = 'active' and v_place.approved_by = test.id('coord'),
                  'Extra team: over the limit, the Coordinator''s addition is approved in their name');
  reset role;

  -- Migration 81: who added each place is in the audit log, with ids only.
  perform test.ok((select count(*) from public.audit_log where action = 'team_place_added' and record_id = v_place.id
                     and actor_id = test.id('coord')
                     and detail = jsonb_build_object('person_id', v_person, 'unit_id', t[v_limit + 2], 'status', 'active')) = 1,
                  'M81: adding an existing member to a team is audited, ids only');
  perform test.ok(not exists (select 1 from public.audit_log where action = 'team_place_added' and record_id in
                    (select id from public.unit_memberships where person_id = v_person and unit_id = t[1])),
                  'M81: ... but not a place the system gave');

  -- Nobody else, even for a team they lead (F05) or as the Resident Pastor.
  perform test.login('ul_a'); set local role authenticated;
  perform test.ok(test.err(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)', v_person, test.id('A1'))) like '%row-level security%',
                  'Extra team: a Team Lead cannot add an existing member to their own team');
  reset role;
  perform test.login('rp'); set local role authenticated;
  perform test.ok(test.err(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)', v_person, test.id('A1'))) like '%row-level security%',
                  'Extra team: nor can the Resident Pastor');
  reset role;
end $$;
select test.login('');

-- Migration 81: not into a team that is switched off, nor for someone who has left. In new
-- statements, because a person entered in the same transaction counts as a new member.
insert into public.units (church_id, purpose_id, name, is_active)
select church_id, purpose_id, 'Switched-off team', false from public.units where id = test.id('A1');
insert into test.ids select 'off_team', id from public.units where name = 'Switched-off team';
select test.login('coord'); set role authenticated;
select test.ok(test.err(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)', test.id('two'), test.id('off_team')))
               like '%switched off%', 'M81: nobody joins a team that is switched off');
reset role; select test.login('');
update public.people set status = 'left', date_left = current_date where id = test.id('two');
select test.login('coord'); set role authenticated;
select test.ok(test.err(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)', test.id('two'), test.id('A1')))
               like '%has left G-Squad%', 'M81: someone who has left is not added to a team');
reset role; select test.login('');

-- ---------- Migration 82: taking a member out of a team ----------
insert into public.people (church_id, first_name, surname)
select church_id, 'Leaving', 'Example' from public.units where id = test.id('A1');
insert into test.ids select 'lv', id from public.people where first_name = 'Leaving' and surname = 'Example';
insert into public.unit_memberships (church_id, person_id, unit_id)
select church_id, test.id('lv'), id from public.units where id in (test.id('A1'), test.id('A2'));
insert into test.ids select 'lv1', id from public.unit_memberships where person_id = test.id('lv') and unit_id = test.id('A1');
insert into test.ids select 'lv2', id from public.unit_memberships where person_id = test.id('lv') and unit_id = test.id('A2');

select test.login('ul_a'); set role authenticated;
select test.ok(test.err(format('select public.end_team_place(%L)', test.id('lv2'))) like '%Only the G-Squad Coordinator%',
               'M82: a Team Lead cannot take a member out of another team');
select test.ok(test.err(format('select public.end_team_place(%L)', gen_random_uuid())) like '%Only the G-Squad Coordinator%',
               'M82: ... and a made-up place gives the same answer');
reset role; select test.login('rp'); set role authenticated;
select test.ok(test.err(format('select public.end_team_place(%L)', test.id('lv1'))) like '%Only the G-Squad Coordinator%',
               'M82: the Resident Pastor is refused by the function');
reset role; select test.login(''); set role anon;
select test.throws(format('select public.end_team_place(%L)', test.id('lv1')), 'M82: signed-out visitors cannot call it');
reset role;
select test.ok((select count(*) from public.unit_memberships where person_id = test.id('lv') and status = 'active') = 2,
               'M82: ... and none of those tries ended a place');

select test.login('coord'); set role authenticated;
select test.lives(format('select public.end_team_place(%L)', test.id('lv1')), 'M82: the Coordinator takes a member out of a team');
select test.ok(test.err(format('select public.end_team_place(%L)', test.id('lv1'))) like '%no longer in that team%',
               'M82: ... once');
-- The Coordinator gains only this: other changes to a place are still not theirs.
update public.unit_memberships set joined_on = '2020-01-01' where id = test.id('lv2');
reset role; select test.login('');
select test.ok((select joined_on from public.unit_memberships where id = test.id('lv2')) <> '2020-01-01',
               'M82: the Coordinator still cannot change a place directly');
select test.ok((select status = 'ended' and ended_on = current_date from public.unit_memberships where id = test.id('lv1'))
               and (select status = 'active' from public.unit_memberships where id = test.id('lv2')),
               'M82: the place is ended, kept as history, and their other team stays');
select test.ok((select count(*) from public.audit_log where action = 'team_place_ended' and record_id = test.id('lv1')
                  and actor_id = test.id('coord')
                  and detail = jsonb_build_object('person_id', test.id('lv'), 'unit_id', test.id('A1'))) = 1,
               'M82: ending a place is audited, ids only');

-- They can be put back, as a new place; and the team's own lead can end it.
select test.login('coord'); set role authenticated;
select test.lives(format('insert into public.unit_memberships (person_id, unit_id) values (%L, %L)', test.id('lv'), test.id('A1')),
                  'M82: ... and they can be added to the same team again');
reset role; select test.login('');
insert into test.ids select 'lv3', id from public.unit_memberships where person_id = test.id('lv') and unit_id = test.id('A1') and status = 'active';
select test.login('ul_a'); set role authenticated;
select test.lives(format('select public.end_team_place(%L)', test.id('lv3')), 'M82: a Team Lead takes a member out of their own team');
reset role;
-- A waiting place: the Coordinator declines it with the approvals; the Operations Lead withdraws it.
select test.login('');
insert into public.unit_memberships (church_id, person_id, unit_id, status)
select church_id, test.id('lv'), id, 'pending_approval' from public.units where id = test.id('A1');
insert into test.ids select 'lv4', id from public.unit_memberships where person_id = test.id('lv') and status = 'pending_approval';
select test.login('coord'); set role authenticated;
select test.ok(test.err(format('select public.end_team_place(%L)', test.id('lv4'))) like '%waiting for your approval%',
               'M82: the Coordinator declines a waiting place with the approvals, not here');
-- N4: they leave while it waits, so it can no longer be approved.
reset role; select test.login('');
update public.people set status = 'left', date_left = current_date where id = test.id('lv');
select test.login('coord'); set role authenticated;
select test.ok(test.err(format('select public.decide_serving_approval(''team'', %L, true)', test.id('lv4'))) like '%has left G-Squad%',
               'M81: a waiting place is not approved for someone who has left');
reset role; select test.login('');
update public.people set status = 'active', date_left = null where id = test.id('lv');
select test.login('ops'); set role authenticated;
select test.lives(format('select public.end_team_place(%L)', test.id('lv4')), 'M82: the Operations Lead withdraws a waiting place');
-- N3: opening an ended place again directly is logged like adding them.
update public.unit_memberships set status = 'active' where id = test.id('lv1');
reset role; select test.login('');
select test.ok((select count(*) from public.audit_log where record_id = test.id('lv4') and action = 'team_place_ended') = 0
               and (select count(*) from public.audit_log where record_id = test.id('lv4') and detail ->> 'decision' = 'withdrawn') = 1,
               'M82: a withdrawn place is logged once, as withdrawn');
select test.ok((select count(*) from public.audit_log where record_id = test.id('lv1') and action = 'team_place_added' and actor_id = test.id('ops')) = 1,
               'M81: opening an ended place again is audited');
-- N2: nobody signed in can change when a member was entered.
select test.login('coord'); set role authenticated;
update public.people set created_at = '2999-01-01' where id = test.id('lv');
reset role; select test.login('');
select test.ok((select created_at < now() from public.people where id = test.id('lv')), 'M81: when a member was entered cannot be changed');
-- N1: what is left is reported: a booking tomorrow, not yesterday's, and a sign-in that leads.
insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at)
select church_id, test.id('ops'), 'M82 event', 'For the check below', 'church', 'draft', now() - interval '3 days', now() + interval '3 days'
from public.units where id = test.id('A1');
insert into public.assignments (church_id, project_id, person_id, unit_id, serve_date)
select p.church_id, p.id, test.id('lv'), test.id('A1'), (now() at time zone 'Europe/London')::date + d
from public.projects p, (values (1), (-1)) v(d) where p.name = 'M82 event';
select test.login('coord'); set role authenticated;
select test.ok((select public.end_team_place(test.id('lv1')))
               = jsonb_build_object('upcoming', jsonb_build_array((now() at time zone 'Europe/London')::date + 1), 'still_leads', false),
               'M82: the dates still booked with that team are reported');
-- Leadership places follow roles, so they are refused; a switched-off sign-in is too.
select test.ok(test.err(format('select public.end_team_place(%L)', m.id)) like '%Leadership team follows%',
               'M82: a Leadership team place cannot be ended here')
from public.unit_memberships m join public.units u on u.id = m.unit_id where u.is_leadership and m.status = 'active' limit 1;
reset role; select test.login('');

-- ---------- migration 83: the bulk attendance upload --------------------------------------
-- Migration 45's import had no check, so nobody saw that it could never run. Dates in 2021 are
-- used by no other check.
select test.login('ops'); set role authenticated;
select test.ok((select public.import_service_attendance('[
  {"service_date":"2021-03-07","section":"service_experience","males":30,"females":40,"infants":2,"cars":10},
  {"service_date":"2021-03-07","section":"communications","youtube_viewers":null,"instagram_viewers":25}]'::jsonb)) = 2,
  'M83: the Operations Lead uploads past figures');
-- The same date and section again: corrected, not duplicated.
select test.ok((select public.import_service_attendance('[
  {"service_date":"2021-03-07","section":"service_experience","males":31,"females":40,"infants":2,"cars":10}]'::jsonb)) = 1,
  'M83: ... and uploads a correction');
-- SECURITY REVIEW 103 F2: the same figures again change nothing and log nothing.
select test.ok((select public.import_service_attendance('[
  {"service_date":"2021-03-07","section":"service_experience","males":31,"females":40,"infants":2,"cars":10}]'::jsonb)) = 1,
  'M83: the same file can be uploaded again');
select test.throws($q$select public.import_service_attendance('[
  {"service_date":"2021-03-14","section":"new_believers","males":1,"females":1},
  {"service_date":"2999-01-01","section":"new_believers","males":1,"females":1}]'::jsonb)$q$,
  'M83: a future date is refused');
select test.throws($q$select public.import_service_attendance('{}'::jsonb)$q$, 'M83: only a list is accepted');
reset role; select test.login('');
select test.ok((select count(*) = 2 and count(*) filter (where males = 31) = 1 and bool_and(entered_by = test.id('ops'))
                from public.service_attendance where church_id = test.id('churchA') and service_date = '2021-03-07'),
               'M83: one row per date and section, with the correction, entered by the uploader');
select test.ok((select count(*) = 1 and bool_and(detail->'before'->>'males' = '30') from public.audit_log
                where action = 'service_attendance_corrected' and detail->>'service_date' = '2021-03-07'),
               'M83: the correction is logged once, with the figures before it');
select test.ok(not exists (select 1 from public.service_attendance where service_date = '2021-03-14'),
               'M83: one bad row and nothing is uploaded');
select test.login('coord'); set role authenticated;
select test.lives($q$select public.import_service_attendance('[{"service_date":"2021-03-21","section":"assimilation","males":1,"females":2}]'::jsonb)$q$,
                  'M83: the Coordinator uploads too');
reset role; select test.login('ul_a'); set role authenticated;
select test.throws($q$select public.import_service_attendance('[]'::jsonb)$q$, 'M83: a Team Lead cannot upload');
reset role; select test.login('b_ops'); set role authenticated;
select test.lives($q$select public.import_service_attendance('[{"service_date":"2021-03-07","section":"service_experience","males":1,"females":1,"infants":1,"cars":1}]'::jsonb)$q$,
                  'M83: another church uploads its own figures');
reset role; select test.login('');
select test.ok((select males from public.service_attendance where church_id = test.id('churchA') and service_date = '2021-03-07' and section = 'service_experience') = 31,
               'M83: ... without touching this church''s');
select test.login(''); set role anon;
select test.throws($q$select public.import_service_attendance('[]'::jsonb)$q$, 'M83: the public key cannot upload');
reset role;

-- ---------- migration 86: how many senior roles one leader can hold ----------------------
-- (coord = Coordinator, ops = Operations Lead, rp = Resident Pastor, all in church A.)
select test.ok((select bool_and(senior_roles_max = 1) from public.church_settings), 'M86: every church starts at one senior role each');
select test.login('ops'); set role authenticated;
select test.ok(test.err(format('update public.church_settings set senior_roles_max = 2 where church_id = %L', test.id('churchA')))
               like 'Only the G-Squad Coordinator sets%', 'M86: the Operations Lead cannot change the limit');
reset role; select test.login('rp'); set role authenticated;
select test.ok(test.err(format('update public.church_settings set senior_roles_max = 2 where church_id = %L', test.id('churchA')))
               like 'Only the G-Squad Coordinator sets%', 'M86: nor can the Resident Pastor');
reset role; select test.login('ul_a'); set role authenticated;
update public.church_settings set senior_roles_max = 2 where church_id = test.id('churchA');
reset role; select test.login('coord'); set role authenticated;
update public.church_settings set senior_roles_max = 2 where church_id = test.id('churchB');
reset role; select test.login('');
select test.ok((select bool_and(senior_roles_max = 1) from public.church_settings),
               'M86: a Team Lead changes nothing, and the Coordinator changes only their own church');
select test.login('coord'); set role authenticated;
select test.throws(format('update public.church_settings set senior_roles_max = 0 where church_id = %L', test.id('churchA')), 'M86: 0 is refused');
select test.throws(format('update public.church_settings set senior_roles_max = 4 where church_id = %L', test.id('churchA')), 'M86: 4 is refused');
select test.lives(format('update public.church_settings set senior_roles_max = 2 where church_id = %L', test.id('churchA')),
                  'M86: the Coordinator allows two');
-- Raising the limit gives the Coordinator no new power over roles.
select test.ok(test.err(format($q$insert into public.role_assignments (church_id, user_id, role) values (%L, %L, 'operations_lead')$q$,
                               test.id('churchA'), test.id('coord'))) like 'You cannot change your own%',
               'M86: ... but still cannot give themselves a second role');
select test.ok(test.err(format($q$insert into public.role_assignments (church_id, user_id, role) values (%L, %L, 'operations_lead')$q$,
                               test.id('churchA'), test.id('ul_a'))) like any (array['Only the Resident Pastor appoints%', 'There is already an Operations Lead%']),
               'M86: ... nor appoint an Operations Lead');
reset role; select test.login('');
select test.ok((select count(*) = 1 from public.audit_log where action = 'senior_roles_limit_changed' and church_id = test.id('churchA')
                and actor_id = test.id('coord') and detail = '{"from": 1, "to": 2}'), 'J06: the change is logged with both numbers');
-- Every leader is a member (migration 53), so the Operations Lead is linked to a record first.
select test.login('');
insert into test.ids values ('m86_person', gen_random_uuid());
insert into public.people (id, church_id, first_name, surname) values (test.id('m86_person'), test.id('churchA'), 'Ola', 'Limit');
update public.app_users set person_id = test.id('m86_person') where id = test.id('ops');
-- With two allowed: the Resident Pastor makes the Operations Lead a Resident Pastor too.
select test.login('rp'); set role authenticated;
select test.lives(format($q$insert into public.role_assignments (church_id, user_id, role) values (%L, %L, 'resident_pastor')$q$,
                         test.id('churchA'), test.id('ops')), 'M86: a second senior role can then be given');
select test.ok((select count(*) from public.combined_senior_roles()) = 0, 'M86: ... and is within the limit, so nobody is marked');
reset role; select test.login('');
-- A third is over the limit, even for a system change (the Coordinator's own role is paused:
-- one Coordinator at a time, migration 56).
insert into test.ids select 'm86_coord_role', id from public.role_assignments
  where user_id = test.id('coord') and role = 'gsquad_coordinator' and is_active;
update public.role_assignments set is_active = false where id = test.id('m86_coord_role');
select test.ok(test.err(format($q$insert into public.role_assignments (church_id, user_id, role) values (%L, %L, 'gsquad_coordinator')$q$,
                               test.id('churchA'), test.id('ops'))) like 'Nobody holds more than 2 of%',
               'M86: a third is refused while the limit is two');
update public.role_assignments set is_active = true where id = test.id('m86_coord_role');
-- J02: one leader holding both approving roles gives only one approval on a restore.
insert into public.attendance_restore_requests (id, church_id, requested_by, rows, row_count)
  values (test.id('m86_person'), test.id('churchA'), test.id('coord'), '[]', 1);
select test.login('ops'); set role authenticated;
select test.ok(public.decide_attendance_restore(test.id('m86_person'), true) = 'approved', 'J02: they give the first approval on a restore');
select test.ok(test.err(format('select public.decide_attendance_restore(%L, true)', test.id('m86_person'))) like 'You have already approved%',
               'J02: ... and someone else gives the second');
reset role; select test.login('');
delete from public.attendance_restore_requests where id = test.id('m86_person');
select test.login('coord'); set role authenticated;
-- (Other test leaders have no member record, which the next trigger refuses. Reaching that
-- message shows the senior role check, which runs first, let it through.)
select test.ok(test.err('update public.church_settings set newsletter_live = true') like 'Every leader must be linked%',
               'M86: two within the limit does not hold up sending to members');
-- Lowering it again ends nothing, but marks them and holds up go-live.
select test.lives(format('update public.church_settings set senior_roles_max = 1 where church_id = %L', test.id('churchA')),
                  'M86: the limit can be lowered while someone is above it');
select test.ok((select array_agg(user_id) from public.combined_senior_roles()) = array[test.id('ops')], 'M86: ... they are then marked');
select test.ok(test.err('update public.church_settings set newsletter_live = true') like 'Someone still holds two%',
               'M86: ... and sending to members waits');
reset role; select test.login('');
select test.ok((select count(*) from public.role_assignments where user_id = test.id('ops') and is_active and role in ('operations_lead', 'resident_pastor')) = 2,
               'M86: ... and they keep both roles until one is ended');
-- J01: raising the limit does not lift the go-live check on the Coordinator themselves.
update public.role_assignments set is_active = false where id = test.id('m86_coord_role');
alter table public.role_assignments disable trigger b_senior_roles_not_combined;
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchA'), test.id('ops'), 'gsquad_coordinator');
alter table public.role_assignments enable trigger b_senior_roles_not_combined;
select test.login('ops'); set role authenticated;
select test.ok(test.err(format('update public.church_settings set senior_roles_max = 3, newsletter_live = true where church_id = %L', test.id('churchA')))
               like 'You also hold%', 'J01: a Coordinator holding two cannot go live by raising the limit in the same step');
select test.lives(format('update public.church_settings set senior_roles_max = 3 where church_id = %L', test.id('churchA')),
                  'J01: ... they can raise the limit');
select test.ok(test.err(format('update public.church_settings set newsletter_live = true where church_id = %L', test.id('churchA')))
               like 'You also hold%', 'J01: ... but still cannot go live until they hold one');
update public.church_settings set senior_roles_max = 1 where church_id = test.id('churchA');
reset role; select test.login('');
delete from public.role_assignments where user_id = test.id('ops') and is_active and role in ('resident_pastor', 'gsquad_coordinator');
update public.role_assignments set is_active = true where id = test.id('m86_coord_role');
select test.ok(not has_function_privilege('authenticated', 'app.senior_roles_max(uuid)', 'execute')
               and not has_function_privilege('anon', 'public.combined_senior_roles()', 'execute'),
               'M86: the helper is not callable by people');

-- ---------- 87: the goal scorecard (migration 87) ----------------------------------------
-- Lead, quarter targets and network priority on a goal.
select test.login('rp'); set role authenticated;
do $$
declare v uuid;
begin
  insert into public.goals (goal_year, statement, focus_area, measure, baseline, target, q1_target, q2_target, q3_target, network_priority, lead_user_id, lead_role)
  values (test.y(), 'M87 grow groups', 'discipleship', 'groups', 6, 23, 10, 14, 18, 'greatness_communities', test.id('ul_a'), 'Small Groups Coordinator') returning id into v;
  perform set_config('test.m87g', v::text, false);
end $$;
select test.throws(format($q$insert into public.goals (goal_year, statement, focus_area, q1_target) values (%s, 'No measure', 'discipleship', 5)$q$, test.y()),
                   'M87: a quarter target is for something counted');
reset role; select test.login('');
insert into test.ids values ('m87g', current_setting('test.m87g')::uuid);
insert into test.ids select 'm87otherchurch', id from public.app_users where church_id <> test.id('churchA') limit 1;
select test.ok((select count(*) from test.ids where name = 'm87otherchurch') = 1, 'M87: (fixture) a leader of another church exists');
select test.login('rp'); set role authenticated;
select test.throws(format($q$update public.goals set lead_user_id = %L where id = %L$q$, test.id('m87otherchurch'), test.id('m87g')),
                   'M87: the lead is a leader of the same church');
select test.lives(format($q$update public.goals set q1_target = 9 where id = %L$q$, test.id('m87g')), 'M87: quarter targets change while a draft');
select test.lives(format($q$update public.goals set status = 'approved' where id = %L$q$, test.id('m87g')), 'M87: the goal is approved');
select test.throws(format($q$update public.goals set q1_target = 1 where id = %L$q$, test.id('m87g')), 'M87: an approved goal keeps its quarter targets');
select test.throws(format($q$update public.goals set network_priority = null where id = %L$q$, test.id('m87g')), 'M87: ... and its network priority');
select test.lives(format($q$update public.goals set lead_user_id = %L where id = %L$q$, test.id('ops'), test.id('m87g')), 'M87: its lead can still change');
reset role;
-- Naming a lead gives no rights: the lead of a church goal who does not keep it records nothing.
select test.login(''); update public.goals set lead_user_id = test.id('ul_a') where id = test.id('m87g');
select test.login('ul_a'); set role authenticated;
select test.throws(format($q$insert into public.goal_progress (goal_id, quarter, status) values (%L, date_trunc('year', now())::date, 'on_track')$q$, test.id('m87g')),
                   'M87: leading a goal gives no right to record it');
update public.goals set lead_role = 'Mine' where id = test.id('m87g');
reset role; select test.login('');
select test.ok((select lead_role = 'Small Groups Coordinator' from public.goals where id = test.id('m87g')), 'M87: ... nor to change it');
-- A decider who does not keep a team goal does not name its lead. (A fresh submitted goal of
-- team A1; whoever leads and decides for A1 at this point in the file is asked, not assumed.)
insert into public.goals (id, church_id, unit_id, goal_year, statement, focus_area, status)
values (gen_random_uuid(), test.id('churchA'), test.id('A1'), test.y(), 'M87 team goal', 'discipleship', 'submitted');
insert into test.ids select 'm87tg', id from public.goals where statement = 'M87 team goal';
select test.login('rp'); set role authenticated;
select test.ok((select app.can_decide_goal(test.id('A1')) and not app.can_keep_goal(test.id('A1'))), 'M87: (fixture) the Resident Pastor decides but does not keep it');
select test.throws(format($q$update public.goals set lead_role = 'Mine' where id = %L$q$, test.id('m87tg')), 'M87: the decider does not name a team goal''s lead');
reset role; select test.login('');
delete from public.goals where id = test.id('m87tg');
-- Removing the lead's account clears the lead, even when the remover does not keep the goal.
insert into auth.users (id, email) values ('00000000-0000-4000-8000-000000000087', 'm87.lead@example.org');
insert into public.app_users (id, church_id, display_name) values ('00000000-0000-4000-8000-000000000087', test.id('churchA'), 'M87 Lead');
update public.goals set lead_user_id = '00000000-0000-4000-8000-000000000087' where id = test.id('m87g');
select test.login('coord'); set role authenticated;
select test.lives($q$delete from public.app_users where id = '00000000-0000-4000-8000-000000000087'$q$, 'M87: an account that leads a goal can be removed');
reset role; select test.login('');
select test.ok((select lead_user_id is null and lead_role = 'Small Groups Coordinator' from public.goals where id = test.id('m87g')), 'M87: ... which clears the lead and nothing else');
-- The quarter: status, wins, challenges, adjustments.
select test.login('ops'); set role authenticated;
select test.throws(format($q$insert into public.goal_progress (goal_id, quarter, wins) values (%L, date_trunc('year', now())::date, 'Only words')$q$, test.id('m87g')),
                   'M87: a quarter needs a figure or a status');
select test.lives(format($q$insert into public.goal_progress (goal_id, quarter, value, status, wins, challenges, adjustments)
                           values (%L, date_trunc('year', now())::date, 8, 'at_risk', 'Two launched', 'Few leaders', 'Train more')$q$, test.id('m87g')),
                  'M87: a quarter holds a figure, a status and words');
select test.lives(format($q$update public.goal_progress set value = null, status = 'on_track' where goal_id = %L$q$, test.id('m87g')),
                  'M87: a status alone is enough');
select test.ok((select latest_value is null from public.goals_overview(test.y()) where goal_id = test.id('m87g')),
               'M87: a quarter with no figure is not shown as the latest figure');
reset role; select test.login('');
select test.ok(exists (select 1 from public.audit_log where table_name = 'goal_progress' and actor_id = test.id('ops') and detail -> 'columns' ? 'value')
               and exists (select 1 from public.audit_log where table_name = 'goals' and record_id = test.id('m87g') and detail -> 'columns' ? 'lead_user_id'),
               'K04: changes to a quarter and to a goal''s lead are audited');
select test.login('ops'); set role authenticated;
-- Risks, resources and support: kept by whoever keeps church goals, read by every leader.
do $$
declare v uuid;
begin
  insert into public.goal_plan_items (plan_year, kind, title, detail, risk_level, created_by)
  values (test.y(), 'risk', 'Too few trained leaders', 'Train every quarter', 'high', test.id('rp')) returning id into v;
  perform set_config('test.m87i', v::text, false);
end $$;
select test.throws(format($q$insert into public.goal_plan_items (plan_year, kind, title) values (%s, 'risk', 'No level')$q$, test.y()), 'M87: a risk has a level');
select test.throws(format($q$insert into public.goal_plan_items (plan_year, kind, title, risk_level) values (%s, 'support', 'Network', 'low')$q$, test.y()), 'M87: ... and nothing else does');
select test.throws(format($q$update public.goal_plan_items set kind = 'resource', risk_level = null where id = %L$q$, current_setting('test.m87i')), 'M87: an item keeps its kind');
-- (The guard puts every new item in the writer's own church, whatever is sent.)
select test.lives(format($q$insert into public.goal_plan_items (church_id, plan_year, kind, title) values (%L, %s, 'resource', 'M87 other church')$q$, test.id('churchB'), test.y()),
                  'M87: an item sent for another church ...');
reset role; select test.login('');
insert into test.ids values ('m87i', current_setting('test.m87i')::uuid);
select test.ok((select created_by = test.id('ops') from public.goal_plan_items where id = test.id('m87i')), 'M87: who added it is set by the database');
select test.ok(exists (select 1 from public.audit_log where table_name = 'goal_plan_items' and record_id = test.id('m87i')), 'M87: ... and audited');
select test.login('ul_a'); set role authenticated;
select test.ok((select count(*) from public.goal_plan_items where id = test.id('m87i')) = 1, 'M87: a Team Lead reads the plan items');
select test.throws(format($q$insert into public.goal_plan_items (plan_year, kind, title) values (%s, 'resource', 'By a Team Lead')$q$, test.y()), 'M87: ... but adds none');
update public.goal_plan_items set is_settled = true where id = test.id('m87i');
delete from public.goal_plan_items where id = test.id('m87i');
reset role; select test.login('');
select test.ok((select not is_settled from public.goal_plan_items where id = test.id('m87i')), 'M87: ... nor changes or deletes one');
select test.ok((select church_id = test.id('churchA') from public.goal_plan_items where title = 'M87 other church'), 'M87: ... lands in the writer''s own church');
-- Another church sees none of it.
select test.login('m87otherchurch'); set role authenticated;
select test.ok((select count(*) from public.goal_plan_items) = 0, 'M87: another church''s leader sees none');
reset role; select test.login('');
select test.ok(not has_table_privilege('anon', 'public.goal_plan_items', 'select'), 'M87: signed-out visitors have no access');

-- Migration 88: before the hand-over nobody is called inactive, and no check-ins are raised.
-- (The settings are changed as the system, then put back; churchA has not run its reset.)
select test.login('');
create temp table m88 as select went_live_at, handed_over_at from public.church_settings where church_id = test.id('churchA');
insert into public.people (church_id, first_name, surname, date_joined, status) values
  (test.id('churchA'), 'Longstanding', 'M88', current_date - 900, 'active'), (test.id('churchA'), 'Resting', 'M88', current_date - 900, 'paused');
insert into test.ids select 'm88_' || lower(first_name), id from public.people where surname = 'M88';
select test.ok(app.engagement_of(test.id('m88_longstanding')) = 'inactive', 'M88: with no go-live reset, no serving still means inactive');
update public.church_settings set went_live_at = now() - interval '300 days' where church_id = test.id('churchA');
select test.ok(app.engagement_of(test.id('m88_longstanding')) = 'unmeasured', 'M88: before the hand-over a member is not called inactive');
select test.ok(app.engagement_of(test.id('m88_resting')) = 'paused', 'M88: ... and a paused member is still paused');
delete from public.checkin_flags where person_id = test.id('m88_longstanding');
create temp table m88_flags as select count(*) n from public.checkin_flags where church_id = test.id('churchA');
select app.raise_automatic_flags();
select test.ok((select count(*) from public.checkin_flags where church_id = test.id('churchA')) = (select n from m88_flags),
               'M88: the nightly job raises no check-ins before the hand-over');
select test.login('rp'); set role authenticated;
select test.ok((public.church_dashboard() -> 'engagement' ->> 'unmeasured')::int >= 1 and (public.church_dashboard() -> 'engagement' ->> 'inactive')::int = 0,
               'M88: the dashboard counts them apart, and nobody as inactive');
reset role; select test.login('');
update public.church_settings set handed_over_at = now() - interval '10 days' where church_id = test.id('churchA');
select test.ok(app.engagement_of(test.id('m88_longstanding')) = 'unmeasured', 'M88: just after the hand-over there is still too little to go on');
-- (The hand-over date can't be changed once set, so an earlier one is written with triggers off.)
set session_replication_role = replica;
update public.church_settings set handed_over_at = now() - interval '200 days' where church_id = test.id('churchA');
set session_replication_role = origin;
select test.ok(app.engagement_of(test.id('m88_longstanding')) = 'inactive', 'M88: after the full period, no serving means inactive again');
select app.raise_automatic_flags();
select test.ok(exists (select 1 from public.checkin_flags where person_id = test.id('m88_longstanding') and source = 'inactive'), 'M88: ... and the nightly job raises the check-in');

set session_replication_role = replica;
update public.church_settings s set went_live_at = m.went_live_at, handed_over_at = m.handed_over_at from m88 m where s.church_id = test.id('churchA');
set session_replication_role = origin;

-- =====================================================================================
-- Migration 89 (29 Dec 2026): writing pastoral notes, covering a rota, decisions waiting
-- =====================================================================================
-- 1. Pastoral notes: only through the function, by whoever may read them.
select test.login('pastoral'); set role authenticated;
select test.lives(format('select public.add_pastoral_note(%L, %L, app.london_today() + 7)', test.id('m88_resting'), '  Will call again.  '), 'M89: the Pastoral Lead adds a note with a follow-up date');
select test.ok((select note = 'Will call again.' and author_id = test.id('pastoral') and follow_up_on = app.london_today() + 7
                from public.get_pastoral_notes(test.id('m88_resting')) order by created_at desc, (note = 'Will call again.') desc limit 1), 'M89: ... trimmed, and recorded as theirs');
select test.throws(format('select public.add_pastoral_note(%L, %L)', test.id('m88_resting'), '   '), 'M89: an empty note is refused');
select test.throws(format('select public.add_pastoral_note(%L, repeat(%L, 4001))', test.id('m88_resting'), 'x'), 'M89: a note over 4,000 characters is refused');
select test.throws(format('select public.add_pastoral_note(%L, %L, app.london_today() - 1)', test.id('m88_resting'), 'x'), 'M89: a follow-up date in the past is refused');
select test.ok(test.err(format('select public.add_pastoral_note(%L, %L)', test.id('p1'), 'x')) like '%anonymised%', 'M89: nothing is written about an anonymised member');
select test.throws(format('insert into public.pastoral_notes (person_id, note) values (%L, %L)', test.id('m88_resting'), 'x'), 'M89: the table takes no direct writes');
select test.throws(format('select public.add_pastoral_note(%L, %L)', gen_random_uuid(), 'x'), 'M89: a person who is not there is refused');
reset role;
select test.login('ops'); set role authenticated;
select test.throws(format('select public.add_pastoral_note(%L, %L)', test.id('m88_resting'), 'x'), 'M89: the Operations Lead cannot add pastoral notes');
reset role;
select test.login('ul_a'); set role authenticated;
select test.throws(format('select public.add_pastoral_note(%L, %L)', test.id('m88_resting'), 'x'), 'M89: a Team Lead cannot add pastoral notes');
reset role;
select test.login('b_ops');
select test.ok(not app.can_see_pastoral(test.id('m88_resting')), 'M89: nor anyone from another church');
reset role; select test.login('');
select test.ok(exists (select 1 from public.audit_log where table_name = 'pastoral_notes' and actor_id = test.id('pastoral') and action <> 'view_pastoral')
               and not exists (select 1 from public.audit_log where table_name = 'pastoral_notes' and detail::text like '%Will call again%'),
               'M89: adding a note is logged, without its words');
select test.ok(not has_function_privilege('anon', 'public.add_pastoral_note(uuid, text, date)', 'execute')
               and not has_function_privilege('anon', 'public.my_waiting_decisions()', 'execute')
               and not has_function_privilege('anon', 'public.rota_units_i_cover()', 'execute'), 'M89: signed-out visitors can call none of the new functions');

-- 2. Covering a Team Lead: a team of its own, with a Sunday, two members and three leaders.
do $$
declare a uuid := test.id('churchA'); v uuid; u text; n int;
begin
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P1'), 'M89 team') returning id into v;
  insert into test.ids values ('m89_team', v);
  insert into public.units (church_id, purpose_id, name) values (a, test.id('P1'), 'M89 other team') returning id into v;
  insert into test.ids values ('m89_other', v);
  foreach u in array array['m89_tl','m89_dep','m89_tl2'] loop
    v := gen_random_uuid();
    insert into auth.users (id, email) values (v, u || '@example.org');
    insert into public.app_users (id, church_id, display_name) values (v, a, initcap(u));
    insert into test.ids values (u, v);
  end loop;
  insert into public.role_assignments (church_id, user_id, role, unit_id) values
    (a, test.id('m89_tl'), 'unit_lead', test.id('m89_team')), (a, test.id('m89_dep'), 'deputy_unit_lead', test.id('m89_team')),
    (a, test.id('m89_tl2'), 'unit_lead', test.id('m89_other'));
  for n in 1..2 loop
    insert into public.people (church_id, first_name, surname, date_joined) values (a, 'Member' || n, 'M89', current_date - 300) returning id into v;
    insert into test.ids values ('m89_p' || n, v);
    insert into public.unit_memberships (church_id, person_id, unit_id, status) values (a, v, test.id('m89_team'), 'active');
  end loop;
  -- A project today, already approved, that asks both teams for people.
  insert into public.projects (church_id, name, type_id, level, starts_at, ends_at, status, owner_user_id)
  values (a, 'M89 event', (select id from public.project_types where church_id = a order by name limit 1), 'church',
          (app.london_today() + time '12:00') at time zone 'Europe/London', (app.london_today() + time '14:00') at time zone 'Europe/London', 'approved', test.id('ops'))
  returning id into v;
  insert into test.ids values ('m89_event', v);
  insert into public.team_demand (church_id, project_id, unit_id, on_date, slots_needed) values
    (a, v, test.id('m89_team'), app.london_today(), 2), (a, v, test.id('m89_other'), app.london_today(), 2);
end $$;
create or replace function test.m89_book(p text, t text) returns text language sql as $$
  select format('insert into public.assignments (project_id, person_id, unit_id, serve_date) values (%L, %L, %L, app.london_today())', test.id('m89_event'), test.id(p), test.id(t)) $$;
grant execute on function test.m89_book(text, text) to authenticated;
select test.login('m89_dep'); set role authenticated;
select test.throws(test.m89_book('m89_p1', 'm89_team'), 'M89: a Deputy who covers nobody still cannot fill the rota');
select test.throws(format('select * from public.rota_candidates(%L, app.london_today())', test.id('m89_team')), 'M89: ... nor list who can serve');
select test.ok((select count(*) from public.rota_units_i_cover()) = 0, 'M89: ... and covers no rota');
reset role; select test.login('');
-- The Team Lead's approved time off, with the Deputy as proxy, running today.
insert into public.absences (church_id, user_id, starts_on, ends_on, proxy_user_id, status, approver_role, approver_purpose_ids, handed_roles)
values (test.id('churchA'), test.id('m89_tl'), app.london_today(), app.london_today() + 5, test.id('m89_dep'), 'approved', 'purpose_head', array[test.id('P1')],
        jsonb_build_array(jsonb_build_object('role', 'unit_lead', 'unit_id', test.id('m89_team'), 'purpose_id', null)));
select test.login('m89_dep'); set role authenticated;
select test.ok((select array_agg(x) = array[test.id('m89_team')] from public.rota_units_i_cover() x), 'M89: the covering Deputy covers that team''s rota');
select test.lives(format('select * from public.rota_candidates(%L, app.london_today())', test.id('m89_team')), 'M89: ... lists who can serve');
select test.lives(test.m89_book('m89_p1', 'm89_team'), 'M89: ... fills a place');
with u as (update public.assignments set status = 'served' where person_id = test.id('m89_p1') returning 1)
select test.ok(count(*) = 1, 'M89: ... and marks who served') from u;
update public.assignments set assigned_by = test.id('ops'), override_reason = 'Noted' where person_id = test.id('m89_p1');
select test.ok((select assigned_by = test.id('m89_dep') from public.assignments where person_id = test.id('m89_p1')), 'M89: who booked a slot cannot be changed to someone else');
select test.throws(test.m89_book('m89_p1', 'm89_other'), 'M89: ... but not in another team');
select test.throws(format('insert into public.one_to_ones (person_id, unit_id, quarter_start, held_on, feeling) values (%L, %L, %L, %L, %L)',
                          test.id('m89_p1'), test.id('m89_team'), date_trunc('quarter', current_date)::date, current_date, 'doing_well'),
                   'M89: covering gives no one-to-ones');
with u as (update public.unit_memberships set status = 'ended', ended_on = current_date where unit_id = test.id('m89_team') returning 1)
select test.ok(count(*) = 0, 'M89: ... and no change to who is in the team') from u;
reset role; select test.login('');
select test.ok((select count(*) = 3 from public.audit_log where action = 'acting_decision' and table_name = 'assignments' and actor_id = test.id('m89_dep')),
               'M89: what the covering Deputy does on the rota is logged');
-- Review 110 M01: a Deputy who also leads another team moves a slot there: logged as well.
insert into public.role_assignments (church_id, user_id, role, unit_id) values (test.id('churchA'), test.id('m89_dep'), 'deputy_unit_lead', test.id('m89_other'));
update public.role_assignments set is_active = false where user_id = test.id('m89_tl2') and role = 'unit_lead';
update public.role_assignments set role = 'unit_lead' where user_id = test.id('m89_dep') and unit_id = test.id('m89_other');
select test.login('m89_dep'); set role authenticated;
update public.assignments set unit_id = test.id('m89_other'), status = 'cancelled' where person_id = test.id('m89_p1');
reset role; select test.login('');
select test.ok(exists (select 1 from public.audit_log where action = 'acting_decision' and table_name = 'assignments' and actor_id = test.id('m89_dep') and detail ->> 'decision' = 'moved'),
               'M89: moving a slot out of the covered team is logged');
update public.assignments set unit_id = test.id('m89_team') where person_id = test.id('m89_p1');
delete from public.role_assignments where user_id = test.id('m89_dep') and unit_id = test.id('m89_other');
update public.role_assignments set is_active = true where user_id = test.id('m89_tl2') and role = 'unit_lead';
-- A proxy who is not the Deputy gains nothing.
update public.absences set proxy_user_id = test.id('m89_tl2') where user_id = test.id('m89_tl');
select test.login('m89_tl2'); set role authenticated;
select test.throws(test.m89_book('m89_p2', 'm89_team'), 'M89: a proxy who is not the Deputy cannot fill the rota');
select test.ok((select count(*) from public.rota_units_i_cover()) = 0, 'M89: ... and covers no rota');
reset role;
select test.login('m89_dep'); set role authenticated;
select test.throws(test.m89_book('m89_p2', 'm89_team'), 'M89: nor the Deputy, once someone else is the proxy');
reset role; select test.login('');
-- Once the time off is over, so is the cover.
update public.absences set proxy_user_id = test.id('m89_dep'), starts_on = app.london_today() - 5, ends_on = app.london_today() - 1 where user_id = test.id('m89_tl');
select test.login('m89_dep'); set role authenticated;
select test.throws(test.m89_book('m89_p2', 'm89_team'), 'M89: cover ends with the time off');
with u as (update public.assignments set status = 'planned' where person_id = test.id('m89_p1') returning 1)
select test.ok(count(*) = 0, 'M89: ... for check-in too') from u;
reset role; select test.login('');

-- 3. Decisions waiting: exactly what the approval checks would allow.
update public.projects set status = 'submitted' where id = test.id('m89_event');
insert into public.goals (church_id, unit_id, goal_year, statement, focus_area, measure, target, status, created_by) values
  (test.id('churchA'), test.id('m89_team'), 2031, 'M89 team goal', 'discipleship', 'People', 5, 'submitted', test.id('m89_tl')),
  (test.id('churchA'), null, 2031, 'M89 church goal', 'discipleship', 'People', 5, 'draft', test.id('ops'));
select test.login('ops'); set role authenticated;
select test.ok(exists (select 1 from public.my_waiting_decisions() where kind = 'project' and item_id = test.id('m89_event')), 'M89: a submitted church project waits for the Operations Lead');
select test.ok(not exists (select 1 from public.my_waiting_decisions() where title = 'M89 church goal'), 'M89: ... but not the church goal they drafted');
select test.ok(not exists (select 1 from public.my_waiting_decisions() d where d.kind = 'project' and not app.can_approve_project_acting(d.item_id)), 'M89: every project listed is one they may approve');
reset role;
select test.login('rp'); set role authenticated;
select test.ok((select count(*) from public.my_waiting_decisions() where title in ('M89 team goal', 'M89 church goal')) = 2, 'M89: the Resident Pastor sees both goals waiting');
reset role;
select test.login('abs_ph'); set role authenticated;
select test.ok(exists (select 1 from public.my_waiting_decisions() where title = 'M89 team goal')
               and not exists (select 1 from public.my_waiting_decisions() where title = 'M89 church goal'), 'M89: the Purpose Head sees the team goal only');
reset role;
select test.login('m89_tl'); set role authenticated;
select test.ok((select count(*) from public.my_waiting_decisions()) = 0, 'M89: a Team Lead has nothing to decide, their own goal included');
reset role;
select test.login('b_ops'); set role authenticated;
select test.ok(not exists (select 1 from public.my_waiting_decisions() where title like 'M89%'), 'M89: another church''s leader sees none of them');
reset role; select test.login('');

-- =====================================================================================
-- Migrations 91-92: the Safeguarding Lead reads safeguarding notes, and nothing else restricted.
-- =====================================================================================
do $$
declare v uuid; u text;
begin
  foreach u in array array['m92_sg','m92_mem'] loop
    v := gen_random_uuid();
    insert into auth.users (id, email) values (v, u || '@example.org');
    insert into public.app_users (id, church_id, display_name) values (v, test.id('churchA'), initcap(u));
    insert into test.ids values (u, v);
  end loop;
end $$;
insert into test.ids select 'm92_event', id from public.projects where name = 'Harvest outreach' and church_id = test.id('churchA');
-- Written here, not reused from the M25 checks, so these don't depend on what ran before.
insert into public.event_safeguarding (project_id, church_id, notes) values (test.id('m92_event'), test.id('churchA'), 'M92 two adults per room')
  on conflict (project_id) do update set notes = excluded.notes;

-- 1. Who gives it.
select test.login('ops'); set role authenticated;
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('m92_sg'), 'safeguarding_lead'),
                   'M92: the Operations Lead cannot give the Safeguarding Lead role');
reset role;
select test.login('m92_sg'); set role authenticated;
select test.throws(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('m92_sg'), 'safeguarding_lead'),
                   'M92: nobody gives it to themselves');
select test.throws(format('select public.get_event_safeguarding(%L)', test.id('m92_event')), 'M92: without the role the notes are refused');
reset role;
select test.login('coord'); set role authenticated;
select test.lives(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('m92_sg'), 'safeguarding_lead'),
                  'M92: the G-Squad Coordinator gives it');
reset role;
select test.login('rp'); set role authenticated;
select test.lives(format('insert into public.role_assignments (user_id, role) values (%L, %L)', test.id('m92_mem'), 'safeguarding_lead'),
                  'M92: ... and the Resident Pastor, to a second leader too');
select test.lives(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('m92_mem'), 'safeguarding_lead'),
                  'M92: ... and removes it');
reset role; select test.login('');

-- 2. What it opens: the notes, logged, read-only.
select test.login('m92_sg'); set role authenticated;
select test.ok(public.get_event_safeguarding(test.id('m92_event')) = 'M92 two adults per room', 'M92: the Safeguarding Lead reads an event''s safeguarding notes');
select test.throws(format('select public.set_event_safeguarding(%L, %L)', test.id('m92_event'), 'x'), 'M92: ... but does not write them');
select test.throws('select * from public.event_safeguarding', 'M92: ... nor reads the table directly');
select test.ok(exists (select 1 from public.projects where id = test.id('m92_event')), 'M92: ... and can open the event they belong to');
select test.throws(format('select * from public.get_pastoral_notes(%L)', test.id('p1')), 'M92: no pastoral notes');
select test.throws(format('select * from public.get_person_faith(%L)', test.id('p1')), 'M92: no faith details');
select test.ok((select count(*) from public.people where id in (test.id('p1'), test.id('p2'))) = 0, 'M92: no member records');
select test.ok((select count(*) from public.checkin_flags) = 0, 'M92: no check-ins');
select test.ok((select count(*) from public.one_to_ones) = 0, 'M92: no one-to-ones');
reset role; select test.login('');
select test.ok(exists (select 1 from public.audit_log where action = 'view_safeguarding' and actor_id = test.id('m92_sg') and record_id = test.id('m92_event')),
               'M92: their view is logged');
-- Another church's holder reads nothing here.
insert into public.role_assignments (church_id, user_id, role) values (test.id('churchB'), test.id('b_ops'), 'safeguarding_lead');
select test.login('b_ops'); set role authenticated;
select test.throws(format('select public.get_event_safeguarding(%L)', test.id('m92_event')), 'M92: another church''s Safeguarding Lead is refused');
reset role; select test.login('');
delete from public.role_assignments where user_id = test.id('b_ops') and role = 'safeguarding_lead';

-- 3. The holder's account is protected like the other senior roles.
-- An email change asked for before they held the role is refused at approval.
insert into public.signin_email_requests (church_id, user_id, new_email, requested_by) values (test.id('churchA'), test.id('m92_sg'), 'm92-new@example.org', test.id('coord'));
select test.login('ops'); set role authenticated;
select test.throws(format('select public.claim_signin_email_change((select id from public.signin_email_requests where user_id = %L))', test.id('m92_sg')), 'M92: an earlier sign-in email request is refused once they hold the role');
select test.throws(format('update public.app_users set is_active = false where id = %L', test.id('m92_sg')), 'M92: the Operations Lead cannot switch the holder''s account off');
select test.throws(format('delete from public.role_assignments where user_id = %L and role = %L', test.id('m92_sg'), 'safeguarding_lead'), 'M92: ... nor remove the role');
-- Review 111 N01: the other ways a role row can change hands.
select test.throws(format('update public.role_assignments set role = %L where user_id = %L', 'safeguarding_lead', test.id('editor')), 'M92: ... nor turn another role into it');
select test.throws(format('update public.role_assignments set user_id = %L where user_id = %L and role = %L', test.id('m92_mem'), test.id('m92_sg'), 'safeguarding_lead'), 'M92: ... nor move it to someone else');
reset role;
select test.login('coord'); set role authenticated;
select test.ok(not public.can_change_signin_email(test.id('m92_sg')), 'M92: nobody else changes the holder''s sign-in email');
select test.throws(format('update public.role_assignments set user_id = %L where user_id = %L and role = %L', test.id('coord'), test.id('m92_sg'), 'safeguarding_lead'), 'M92: the Coordinator cannot move the role to themselves');
select test.lives(format('update public.role_assignments set is_active = false where user_id = %L and role = %L', test.id('m92_sg'), 'safeguarding_lead'), 'M92: the Coordinator ends the role');
select test.login('ops');
select test.throws(format('update public.role_assignments set is_active = true where user_id = %L and role = %L', test.id('m92_sg'), 'safeguarding_lead'), 'M92: the Operations Lead cannot switch it back on');
select test.login('coord');
select test.ok(public.can_change_signin_email(test.id('m92_sg')), 'M92: ... after which the email rule is the usual one');
reset role;
select test.login('m92_sg'); set role authenticated;
select test.throws(format('select public.get_event_safeguarding(%L)', test.id('m92_event')), 'M92: access ends with the role');
reset role; select test.login('');

-- ---------- migration 93: the note about a team's two roles ------------------------------
-- A team of its own, led by m93_lead, under a purpose headed by m93_ph.
insert into auth.users (id, email) values (gen_random_uuid(), 'm93.lead@example.org'), (gen_random_uuid(), 'm93.dep@example.org'),
  (gen_random_uuid(), 'm93.ph@example.org'), (gen_random_uuid(), 'm93.none@example.org');
insert into test.ids select 'm93_' || split_part(split_part(email, '@', 1), '.', 2), id from auth.users where email like 'm93.%';
insert into public.app_users (id, church_id, display_name)
  select id, test.id('churchA'), name from test.ids where name in ('m93_lead', 'm93_dep', 'm93_ph', 'm93_none');
with p as (insert into public.purposes (church_id, name) values (test.id('churchA'), 'M93 purpose') returning id) insert into test.ids select 'm93_purpose', id from p;
with u as (insert into public.units (church_id, purpose_id, name) values (test.id('churchA'), test.id('m93_purpose'), 'M93 team') returning id) insert into test.ids select 'm93_unit', id from u;
insert into public.role_assignments (church_id, user_id, role, unit_id) values
  (test.id('churchA'), test.id('m93_lead'), 'unit_lead', test.id('m93_unit')), (test.id('churchA'), test.id('m93_dep'), 'deputy_unit_lead', test.id('m93_unit'));
insert into public.role_assignments (church_id, user_id, role, purpose_id) values (test.id('churchA'), test.id('m93_ph'), 'purpose_head', test.id('m93_purpose'));
with p as (insert into public.people (church_id, first_name, surname) values (test.id('churchA'), 'Mninetythree', 'One') returning id) insert into test.ids select 'm93_p1', id from p;
with p as (insert into public.people (church_id, first_name, surname) values (test.id('churchA'), 'Mninetythree', 'Two') returning id) insert into test.ids select 'm93_p2', id from p;
insert into public.unit_memberships (church_id, person_id, unit_id, status) values
  (test.id('churchA'), test.id('m93_p1'), test.id('m93_unit'), 'active'), (test.id('churchA'), test.id('m93_p2'), test.id('m93_unit'), 'active');

select test.login('m93_lead'); set role authenticated;
select test.ok((select r ->> 'first' = 'true' and r ->> 'due' = 'true' and jsonb_array_length(r -> 'teams') = 1
                  and r #> '{teams,0}' @> '{"name":"M93 team","part":"lead","deputy":false,"welfare":false,"others":2}'
                from public.team_role_reminder() r), 'M93: a Team Lead gets the note at first sign-in, with both roles missing');
select test.throws(format('insert into public.team_role_notes (user_id, church_id) values (%L, %L)', test.id('m93_lead'), test.id('churchA')), 'M93: nobody writes the table directly');
select test.lives('select public.close_team_role_reminder()', 'M93: they close it');
select test.ok((select r ->> 'first' = 'false' and r ->> 'due' = 'false' from public.team_role_reminder() r), 'M93: ... and it stays away');
select test.throws('select * from public.team_role_notes', 'M93: nobody reads the table directly');
reset role; select test.login('');
update public.team_role_notes set last_closed_at = now() - interval '6 days 23 hours' where user_id = test.id('m93_lead');
select test.login('m93_lead'); set role authenticated;
select test.ok((select r ->> 'due' = 'false' from public.team_role_reminder() r), 'M93: ... for a full week');
reset role; select test.login('');
update public.team_role_notes set last_closed_at = now() - interval '7 days' where user_id = test.id('m93_lead');
select test.login('m93_lead'); set role authenticated;
select test.ok((select r ->> 'due' = 'true' and r ->> 'first' = 'false' from public.team_role_reminder() r), 'M93: ... then comes back');
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'deputy_team_lead' and church_id = %L) where person_id = %L$q$, test.id('churchA'), test.id('m93_p1')),
                  'M93: they choose a Deputy');
select test.ok((select r ->> 'due' = 'true' and r #> '{teams,0}' @> '{"deputy":true,"welfare":false,"others":1}' from public.team_role_reminder() r), 'M93: ... with one role left it still shows');
select test.lives(format($q$update public.unit_memberships set church_role_id = (select id from public.church_roles where default_key = 'welfare_pastoral' and church_id = %L) where person_id = %L$q$, test.id('churchA'), test.id('m93_p2')),
                  'M93: they choose a Welfare and Pastoral Coordinator');
select test.ok((select r ->> 'due' = 'false' from public.team_role_reminder() r), 'M93: ... and it stops by itself');
reset role; select test.login('');
-- A holder who leaves the church, though their place is still open (review 112, O01).
update public.people set status = 'left', date_left = current_date where id = test.id('m93_p2');
select test.login('m93_lead'); set role authenticated;
select test.ok((select r ->> 'due' = 'true' and r #> '{teams,0}' @> '{"deputy":true,"welfare":false,"others":0}' from public.team_role_reminder() r), 'M93: ... until a holder leaves the church');
reset role; select test.login('');
update public.people set status = 'active', date_left = null where id = test.id('m93_p2');
update public.unit_memberships set status = 'ended', ended_on = current_date where person_id = test.id('m93_p2');
select test.login('m93_lead'); set role authenticated;
select test.ok((select r ->> 'due' = 'true' from public.team_role_reminder() r), 'M93: ... or leaves the team');
-- A Super-Admin's support view is refused both (it is not on the pre-request's list).
select test.ok(not exists (select 1 from pg_proc where proname = 'gsquad_pre_request' and prosrc like '%team_role_reminder%'), 'M93: a support view cannot ask');
-- The other leaders.
select test.login('m93_dep');
select test.ok((select r #>> '{teams,0,part}' = 'deputy' and r ->> 'due' = 'true' from public.team_role_reminder() r), 'M93: a Deputy sees the same team');
select test.ok((select r ->> 'first' = 'true' from public.team_role_reminder() r), 'M93: ... and the Team Lead closing the note does not close theirs');
select test.login('m93_ph');
select test.ok((select r #>> '{teams,0,part}' = 'purpose_head' and jsonb_array_length(r -> 'teams') = 1 from public.team_role_reminder() r), 'M93: a Purpose Head sees the teams of their purpose');
select test.login('ops');
select test.ok((select r ->> 'first' = 'true' and r ->> 'due' = 'true' and not (r -> 'teams') @> jsonb_build_array(jsonb_build_object('unit_id', test.id('m93_unit'))) from public.team_role_reminder() r),
               'M93: every other leader gets the note once, without teams that are not theirs');
select test.lives('select public.close_team_role_reminder()', 'M93: ... and can close it');
select test.login('m93_none');
select test.ok((select r ->> 'due' = 'false' from public.team_role_reminder() r), 'M93: an account with no role gets nothing');
select test.login('b_ops');
select test.ok((select not (r -> 'teams') @> jsonb_build_array(jsonb_build_object('unit_id', test.id('m93_unit'))) from public.team_role_reminder() r), 'M93: another church sees none of it');
reset role; select test.login('');
-- A note closed while testing, before their church went live, does not count (review 112, O03).
insert into public.team_role_notes (user_id, church_id, last_closed_at) values (test.id('b_ops'), test.id('churchB'), now() - interval '1 year');
select test.login('b_ops'); set role authenticated;
select test.ok((select r ->> 'first' = 'true' from public.team_role_reminder() r), 'M93: a note closed before go-live shows again');
reset role; select test.login('');
-- A role that has ended gives nothing.
update public.role_assignments set is_active = false where user_id = test.id('m93_ph');
select test.login('m93_ph'); set role authenticated;
select test.ok((select r ->> 'due' = 'false' and r -> 'teams' = '[]' from public.team_role_reminder() r), 'M93: an ended role gives nothing');
reset role; select test.login('');
update public.app_users set is_active = false where id = test.id('m93_dep');
select test.login('m93_dep'); set role authenticated;
select test.throws('select public.team_role_reminder()', 'M93: a switched-off account is refused');
select test.throws('select public.close_team_role_reminder()', 'M93: ... for closing too');
reset role; select test.login('');
set role anon;
select test.throws('select public.team_role_reminder()', 'M93: nobody signed out can ask');
select test.throws('select public.close_team_role_reminder()', 'M93: ... or close');
reset role;

-- ---------- migration 94: phone notifications ---------------------------------------------
create function test.m94_ep(n text) returns text language sql as $$ select 'https://fcm.googleapis.com/fcm/send/' || n $$;
create function test.m94_save(n text) returns void language sql as $$ select public.save_push_device(test.m94_ep(n), repeat('A', 87), repeat('B', 22)) $$;
grant execute on function test.m94_ep(text), test.m94_save(text) to authenticated, anon;
select test.login('m93_lead'); set role authenticated;
select test.lives('select test.m94_save(''lead1'')', 'M94: a leader turns notifications on for a device');
select test.ok(public.push_device_on(test.m94_ep('lead1')), 'M94: ... and sees it is on');
select test.throws('select * from public.push_devices', 'M94: nobody reads device addresses, not even their own');
select test.throws('select * from public.push_messages', 'M94: ... nor the messages');
select test.throws('select * from public.push_keys', 'M94: ... nor the signing keys');
select test.throws('select * from public.push_claim()', 'M94: a leader cannot take the queue');
select test.throws('select * from public.push_keys_get()', 'M94: ... nor ask for the keys');
select test.throws('select public.push_finish(gen_random_uuid())', 'M94: ... nor mark messages');
select test.throws('select app.queue_role_pushes()', 'M94: ... nor queue reminders');
select test.throws('select app.leader_has_role_gap(auth.uid())', 'M94: ... nor ask about a leader');
select test.throws(format('select public.save_push_device(%L, repeat(%L, 87), repeat(%L, 22))', u, 'A', 'B'), 'M94: refused address ' || u)
  from unnest(array['https://evil.example/x', 'http://fcm.googleapis.com/x', 'https://fcm.googleapis.com.evil.example/x', 'https://fcm.googleapis.com@evil.example/x', 'https://169.254.169.254/x']) u;
select test.throws('select public.save_push_device(test.m94_ep(''bad''), ''short'', repeat(''B'', 22))', 'M94: a malformed key is refused');
select test.login('ops');
select test.ok(not public.push_device_on(test.m94_ep('lead1')), 'M94: another leader is not told it is on');
select test.lives('select public.remove_push_device(test.m94_ep(''lead1''))', 'M94: ... and turning it off');
select test.throws('select public.queue_test_push(test.m94_ep(''lead1''))', 'M94: ... or testing it');
select test.lives('select test.m94_save(''ops1'')', 'M94: a leader with no team has a device too');
select test.login('m93_lead');
select test.ok(public.push_device_on(test.m94_ep('lead1')), 'M94: ... did nothing to someone else''s device');
select test.lives('select public.queue_test_push(test.m94_ep(''lead1'')) from generate_series(1, 5)', 'M94: five tests an hour');
select test.throws('select public.queue_test_push(test.m94_ep(''lead1''))', 'M94: ... and no more');
select test.lives('select test.m94_save(''lead1'')', 'M94: turning it on again');
select test.throws('select public.queue_test_push(test.m94_ep(''lead1''))', 'M94: ... does not reset the limit');
select test.ok(not public.push_test_sent(test.m94_ep('lead1')), 'M94: a test not sent is not called sent');
select test.ok(test.err('select public.save_push_device(''https://evil.example/x'', repeat(''A'', 87), repeat(''B'', 22))') like 'Notifications from this browser%', 'M94: a refusal is in plain words');
reset role; select test.login('');
delete from public.push_messages;
-- The weekly reminder: only leaders with a gap, once a week.
select test.ok(app.queue_role_pushes() = 1, 'M94: the reminder goes to the leader whose team has a gap');
select test.ok((select bool_and(d.user_id = test.id('m93_lead') and m.kind = 'team_roles') from public.push_messages m join public.push_devices d on d.id = m.device_id), 'M94: ... and to nobody else');
select test.ok(app.queue_role_pushes() = 0, 'M94: ... once in a week');
select test.login('m93_lead'); set role authenticated;
select test.m94_save('lead1');
reset role; select test.login('');
select test.ok(app.queue_role_pushes() = 0, 'M94: ... even after turning it off and on again');
update public.push_messages set device_id = (select id from public.push_devices where endpoint = test.m94_ep('lead1'));
create temp table m94 as select * from public.push_claim(10);
select test.ok((select count(*) = 1 and bool_and(endpoint = test.m94_ep('lead1')) from m94), 'M94: the server takes it');
select test.ok((select count(*) from public.push_claim(10)) = 0, 'M94: ... and a second run does not');
select public.push_finish((select id from m94), 'busy');
select test.ok((select sent_at is null and outcome = 'busy' from public.push_messages), 'M94: a refusal is kept to try again');
update public.push_messages set claimed_at = now() - interval '16 minutes';
select test.ok((select count(*) from public.push_claim(10)) = 1, 'M94: ... a quarter of an hour later');
select public.push_finish((select id from m94));
update public.push_messages set claimed_at = now() - interval '16 minutes';
select test.ok((select count(*) from public.push_claim(10)) = 0, 'M94: a sent message is never sent again');
update public.push_messages set created_at = now() - interval '7 days';
select test.ok(app.queue_role_pushes() = 1, 'M94: the reminder comes again the next week');
select public.push_finish((select id from public.push_messages where sent_at is null), 'gone', true);
select test.ok(not exists (select 1 from public.push_devices where endpoint = test.m94_ep('lead1')), 'M94: a device that has gone is forgotten');
-- Every leader with a role: the same answer as the note in the app (migration 93).
do $m94$
declare r record; same boolean := true; n int := 0;
begin
  for r in select distinct t.name, ra.user_id from public.role_assignments ra join public.app_users u on u.id = ra.user_id and u.is_active
           join test.ids t on t.id = ra.user_id where ra.is_active loop
    perform test.login(r.name);
    n := n + 1;
    if app.leader_has_role_gap(r.user_id) is distinct from
       (select coalesce(bool_or(not ((t ->> 'deputy')::boolean and (t ->> 'welfare')::boolean)), false) from jsonb_array_elements(public.team_role_reminder() -> 'teams') t) then same := false; raise warning 'M94 differs for %', r.name; end if;
  end loop;
  perform test.login('');
  perform test.ok(same and n > 5, 'M94: the reminder and the note agree for every leader');
end $m94$;
-- A shared phone goes to whoever turned it on last, with nothing left from before.
select test.login('m93_lead'); set role authenticated;
select test.m94_save('shared'); select public.queue_test_push(test.m94_ep('shared'));
select test.login('ops');
select test.lives('select test.m94_save(''shared'')', 'M94: another leader turns a shared phone on');
select test.login('m93_lead');
select test.ok(not public.push_device_on(test.m94_ep('shared')), 'M94: ... and it is no longer the first leader''s');
reset role; select test.login('');
select test.ok(not exists (select 1 from public.push_messages m join public.push_devices d on d.id = m.device_id where d.endpoint = test.m94_ep('shared')), 'M94: ... nor is a message queued for them shown');
-- Ten devices each.
select test.login('m93_lead'); set role authenticated;
select test.m94_save('n' || n) from generate_series(1, 12) n;
reset role; select test.login('');
select test.ok((select count(*) from public.push_devices where user_id = test.id('m93_lead')) = 10, 'M94: ten devices at most');
-- A switched-off account.
select app.queue_role_pushes();
update public.app_users set is_active = false where id = test.id('m93_lead');
select test.ok((select count(*) from public.push_claim(100)) = 0, 'M94: a switched-off account gets nothing');
select test.login('m93_lead'); set role authenticated;
select test.throws('select test.m94_save(''off'')', 'M94: ... and turns nothing on');
reset role; select test.login('');
-- The hourly job, with a stand-in for Supabase's pg_net that notes each call.
create schema if not exists net;
create table test.m94_calls (url text);
create function net.http_post(url text, body jsonb, headers jsonb) returns bigint language sql as $$ insert into test.m94_calls values (url) returning 1::bigint $$;
delete from public.push_messages;
insert into public.push_messages (church_id, user_id, device_id, kind, created_at, sent_at)
  select church_id, user_id, id, 'test', now() - interval '31 days', now() from public.push_devices where user_id = test.id('ops') limit 1;
select app.push_hourly('2026-12-29 18:05+00');   -- a Tuesday
select test.ok(not exists (select 1 from public.push_messages) and not exists (select 1 from public.push_devices where user_id = test.id('m93_lead')),
               'M94: old messages and a switched-off leader''s devices are removed');
select test.ok(not exists (select 1 from test.m94_calls), 'M94: ... and nothing is sent when nothing is due');
update public.app_users set is_active = true where id = test.id('m93_lead');
select test.login('m93_lead'); set role authenticated;
select test.m94_save('hour');
reset role; select test.login('');
select app.push_hourly('2026-07-06 16:05+00');   -- Monday 17:05 in London (summer)
select test.ok(not exists (select 1 from public.push_messages), 'M94: nothing before 18:00 on Monday');
select app.push_hourly('2026-07-06 17:05+00');   -- 18:05
select test.ok((select count(*) = 1 from public.push_messages) and (select count(*) = 1 and bool_and(url like '%/functions/v1/send-push') from test.m94_calls), 'M94: Monday 18:00 London time queues it and asks for it to be sent');
select app.push_hourly('2026-07-06 18:05+00');
select test.ok((select count(*) = 1 from public.push_messages), 'M94: ... once');
drop schema net cascade;
-- Keys: the first pair stays.
select test.ok((select public_key = repeat('K', 87) from public.push_keys_get(repeat('K', 87), repeat('P', 43))), 'M94: the server keeps its keys');
select test.ok((select public_key = repeat('K', 87) from public.push_keys_get(repeat('Z', 87), repeat('Z', 43))), 'M94: ... and never replaces them');
set role anon;
select test.throws('select test.m94_save(''anon'')', 'M94: nobody signed out can turn anything on');
select test.throws('select public.push_device_on(''x'')', 'M94: ... or ask');
reset role;

-- ---------- migration 95: the Congress companion ------------------------------------------
-- An event today, owned by a leader with no role over it (r_plain), and one in the other church.
do $$
declare v uuid;
begin
  insert into public.projects (church_id, name, type_id, level, starts_at, ends_at, status, is_event, owner_user_id)
  values (test.id('churchA'), 'M95 Congress', (select id from public.project_types where church_id = test.id('churchA') order by name limit 1), 'church',
          (app.london_today() + time '00:00') at time zone 'Europe/London', (app.london_today() + time '23:59') at time zone 'Europe/London', 'approved', true, test.id('r_plain'))
  returning id into v;
  insert into test.ids values ('m95', v);
end $$;
-- Back in the team after the M93 checks.
update public.unit_memberships set status = 'active', ended_on = null where person_id = test.id('m93_p2') and unit_id = test.id('m93_unit');
create table test.m95_links (who text, token text);
grant all on test.m95_links to authenticated, service_role;
create or replace function test.m95(p text, act text, d jsonb default '{}') returns jsonb language sql as $$
  select public.congress_member((select token from test.m95_links where who = p limit 1), act, d) $$;
grant execute on function test.m95(text, text, jsonb) to service_role, authenticated, anon;

-- Who may run it.
select test.login('ul_a'); set role authenticated;
select test.throws(format('select public.congress_start(%L)', test.id('m95')), 'M95: a Team Lead cannot turn the companion on');
select test.ok(public.congress_page(test.id('m95')) = '{"on": false, "can_run": false}', 'M95: ... and sees it is off');
select test.login('b_ops');
select test.throws(format('select public.congress_start(%L)', test.id('m95')), 'M95: nor can another church');
select test.throws(format('select public.congress_page(%L)', test.id('m95')), 'M95: ... which cannot even look');
select test.login('r_plain');
select test.lives(format('select public.congress_start(%L)', test.id('m95')), 'M95: the event''s owner turns it on');
select test.ok(jsonb_array_length(public.congress_page(test.id('m95')) -> 'cards') = 10, 'M95: ... with the cards to start from');
select test.lives(format('select public.congress_save_card(%L, %L, 30, %L, null, null, %L)', test.id('m95'), 'table', 'Hello', '{"new":"a","serving":"b","leading":"c"}'), 'M95: ... changes a card');
select test.throws(format('select public.congress_save_card(%L, %L, 30, %L, null, null, %L)', test.id('m95'), 'table', 'Hello', '{"new":"a","html":"b"}'), 'M95: ... but not which questions it has');
select test.throws(format('select public.congress_open(%L, true)', test.id('m95')), 'M95: links open only once the privacy notice is confirmed');
select test.lives(format('select public.congress_save(%L, %L, %L)', test.id('m95'), 'Main hall', 'Beyond Measure'), 'M95: ... sets the place');
select test.ok(public.congress_invite(test.id('m95'), test.id('m93_unit')) = 2, 'M95: invites one team');
select test.ok(public.congress_invite(test.id('m95'), test.id('m93_unit')) = 0, 'M95: ... once each');
select public.congress_invite(test.id('m95'), test.id('m89_team'));
select public.congress_invite(test.id('m95'), test.id('A1'));
select test.lives(format('select public.congress_tables(%L, 3)', test.id('m95')), 'M95: gives out tables');
insert into test.m95_links select case person_id when test.id('m93_p1') then 'p1' when test.id('m93_p2') then 'p2' else 'x' || person_id end, token
  from public.congress_make_links(test.id('m95'), (select array_agg(person_id) from public.congress_people(test.id('m95'))));
select test.throws('select * from public.' || t, 'M95: nobody reads ' || t || ' directly')
  from unnest(array['congress_companions','congress_cards','congress_guests','congress_links','congress_steps','congress_huddles','congress_feedback','congress_care']) t;
select test.throws(format('insert into public.congress_steps (church_id, project_id, person_id, step) values (%L, %L, %L, %L)', test.id('churchA'), test.id('m95'), test.id('m93_p1'), 'kyc'), 'M95: ... or writes it');
select test.throws('select test.m95(''p1'', ''see'')', 'M95: a leader cannot use the members'' function');
-- The log names who the link was really for (R06).
reset role; select test.login('');
select test.ok((select max(n) - min(n) <= 1 from (select count(*) n from public.congress_guests where project_id = test.id('m95') group by table_no) q), 'M95: ... evenly');
select test.ok((select count(distinct table_no) = 2 from public.congress_guests where project_id = test.id('m95') and person_id in (test.id('m93_p1'), test.id('m93_p2'))), 'M95: ... with teammates apart');
select test.ok(not exists (select 1 from public.congress_links l join test.m95_links t on encode(l.token_hash, 'hex') = t.token)
               and exists (select 1 from public.congress_links l join test.m95_links t on l.token_hash = sha256(convert_to(t.token, 'UTF8'))), 'M95: only the hash of a link is kept');
set role anon;
select test.throws('select test.m95(''p1'', ''see'')', 'M95: nor can anyone signed out');
select test.throws(format('select public.congress_page(%L)', test.id('m95')), 'M95: ... or see the leader''s page');
reset role;

-- A Team Lead: their own members' links and nobody else's.
select test.login('m93_lead'); set role authenticated;
select test.ok((select count(*) = 2 from public.congress_people(test.id('m95'))), 'M95: a Team Lead sees only their own members');
select test.ok(public.congress_page(test.id('m95')) -> 'cards' = 'null', 'M95: ... and not the set-up');
select test.ok((select count(*) = 1 from public.congress_make_links(test.id('m95'), array[test.id('m93_p1'), test.id('m89_p1')])), 'M95: ... and makes links only for them');
select test.throws(format('select public.congress_make_links(%L, array[%L]::uuid[])', test.id('m95'), test.id('m89_p1')), 'M95: ... never for another team''s member alone');
select test.throws(format('select public.congress_cancel_links(%L, %L)', test.id('m95'), test.id('m89_p1')), 'M95: ... nor cancels theirs');
select test.throws(format('select public.congress_go(%L, %L)', test.id('m95'), 'door'), 'M95: ... nor moves the phones on');
select test.throws(format('select public.congress_results(%L)', test.id('m95')), 'M95: ... nor reads the results');
select test.throws(format('select * from public.congress_care_list(%L)', test.id('m95')), 'M95: ... nor who asked for a pastor');
reset role; select test.login('');

select test.ok((select detail -> 'people' = jsonb_build_array(test.id('m93_p1')) from public.audit_log where action = 'congress_links_made' and actor_id = test.id('m93_lead') order by id desc limit 1), 'M95: the log names whom a link was really made for (R06)');
-- A Team Lead's own draft opens nobody's names, and a team's event only that team's (R03).
do $$
declare v uuid;
begin
  insert into public.projects (church_id, name, type_id, level, unit_id, starts_at, ends_at, status, is_event, owner_user_id)
  values (test.id('churchA'), 'M95 team event', (select id from public.project_types where church_id = test.id('churchA') order by name limit 1), 'unit', test.id('m93_unit'),
          now() + interval '5 days', now() + interval '6 days', 'draft', true, test.id('m93_lead')) returning id into v;
  insert into test.ids values ('m95_team', v);
end $$;
select test.login('m93_lead'); set role authenticated;
select public.congress_start(test.id('m95_team'));
select test.throws(format('select public.congress_invite(%L)', test.id('m95_team')), 'M95: nobody is invited to a draft (R03)');
reset role; select test.login('');
update public.projects set status = 'approved' where id = test.id('m95_team');
select test.login('m93_lead'); set role authenticated;
select test.throws(format('select public.congress_invite(%L)', test.id('m95_team')), 'M95: ... nor the whole church to a team''s event');
select test.ok(public.congress_invite(test.id('m95_team'), test.id('m93_unit')) = 2, 'M95: ... only that team');
reset role; select test.login('');

-- The member's page.
set role service_role;
select test.ok(test.m95('p1', 'see') = '{"state": "invalid"}', 'M95: a link does nothing before the companion is open');
reset role;
select test.login('r_plain'); set role authenticated;
select test.lives(format('select public.congress_open(%L, true, true)', test.id('m95')), 'M95: the owner opens the links');
select test.throws(format('select public.congress_invite(%L)', test.id('m95')), 'M95: ... after which more people need the confirmation again (R13)');
reset role; select test.login('');
set role service_role;
select test.ok((select r ->> 'state' = 'ok' and r ->> 'first_name' = 'Mninetythree' and jsonb_array_length(r -> 'cards') = 2 and r::text not like '%"One"%' and not r ? 'person_id' from test.m95('p1', 'see') r),
               'M95: then shows a first name and only the cards reached');
select test.ok(public.congress_member(repeat('0', 64)) = '{"state": "invalid"}' and public.congress_member('x''; --') = '{"state": "invalid"}' and public.congress_member(null) = '{"state": "invalid"}', 'M95: a made-up link shows nothing');
select test.ok(test.m95('p1', 'coming', '{"coming": true, "part": "new"}') @> '{"coming": true, "part": "new"}', 'M95: they say they are coming');
select test.ok(test.m95('p1', 'coming', '{"coming": true, "part": "boss"}') ->> 'part' = 'new', 'M95: ... with one of the three choices only');
select test.ok(test.m95('p1', 'here') ->> 'here' = 'true', 'M95: ... and that they are here');
select test.ok(test.m95('p1', 'step', '{"step": "gc"}') ->> 'state' = 'ok', 'M95: a next step too early is not an error');
select test.ok(test.m95('p1', 'feedback', '{"rate": 5}') ->> 'feedback_open' = 'false', 'M95: ... nor feedback');
reset role;
select test.ok(not exists (select 1 from public.congress_steps where project_id = test.id('m95')) and not exists (select 1 from public.congress_feedback where project_id = test.id('m95')), 'M95: ... but both wait for their card');
select test.ok(exists (select 1 from public.event_attendance where project_id = test.id('m95') and person_id = test.id('m93_p1')), 'M95: arriving joins the Planner''s attendance');
select test.login('r_plain'); set role authenticated;
select public.congress_go(test.id('m95'), 'step'); select public.congress_go(test.id('m95'), 'pause');
select test.throws(format('select public.congress_go(%L, %L)', test.id('m95'), 'nowhere'), 'M95: the host moves only to a card that exists');
reset role; select test.login('');
set role service_role;
select test.ok((select r ->> 'stage' = 'pause' and r ->> 'reached' = '7' from test.m95('p1', 'see') r), 'M95: phones away keeps the cards reached');
select test.ok(test.m95('p1', 'huddle', jsonb_build_object('team', test.id('m93_unit'), 'attempt', 'A', 'strengthen', 'B')) #>> '{teams,0,attempt}' = 'A', 'M95: a team answers');
select test.ok(jsonb_array_length(test.m95('p1', 'huddle', jsonb_build_object('team', test.id('A1'), 'attempt', 'X', 'strengthen', 'Y')) -> 'teams') = 1, 'M95: ... only for a team they are in');
select test.ok(not test.m95('p1', 'step', '{"step": "gc"}') ? 'step', 'M95: a member shares a next step, which their link never shows (R01)');
select test.ok(test.m95('p1', 'progress', '{"progress": "help"}') ->> 'state' = 'ok', 'M95: ... and says how it goes');
select test.ok(not test.m95('p1', 'care', '{"care": true}')::text like '%care%', 'M95: asking for a pastor is not shown back');
select test.ok(test.m95('p1', 'feedback', jsonb_build_object('rate', 5, 'team', test.id('m93_unit'), 'keep', 'secret')) ->> 'feedback_open' = 'true', 'M95: feedback is sent, and the link doesn''t say who has (R02)');
select test.m95('p1', 'feedback', '{"rate": 1}');
select test.m95('p1', 'care', '{"care": false}');
select test.ok(test.m95('p1', 'drop') = '{"state": "invalid"}', 'M95: an unknown action does nothing');
reset role;
select test.ok((select count(*) = 1 from public.congress_huddles where project_id = test.id('m95')) and (select count(*) = 1 and min(rate) = 5 from public.congress_feedback where project_id = test.id('m95')), 'M95: ... one answer a team, one feedback a member');
select test.ok(not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'congress_feedback' and (column_name in ('person_id', 'guest_id', 'created_by') or data_type like 'timestamp%')), 'M95: feedback has no name or time to trace it by');

-- Next steps: their Team Lead and the Coordinator.
select test.login('m93_lead'); set role authenticated;
select test.ok((select count(*) = 1 and bool_and(step = 'gc' and progress = 'help') from public.congress_steps_list(test.id('m95'))), 'M95: the Team Lead sees the step shared with them');
select test.lives(format('select public.congress_step_followed(%L, true)', (select id from public.congress_steps_list(test.id('m95')))), 'M95: ... and marks it followed up');
select test.ok((select count(*) = 1 from public.congress_huddles_list(test.id('m95'))), 'M95: ... and their own team''s answer');
select test.throws(format('select public.congress_reply(%L, %L, %L, %L)', (select id from public.congress_huddles_list(test.id('m95'))), 'Hi', 'A', 'B'), 'M95: ... which the leadership answers, not they');
select test.login('ul_a');
select test.ok((select count(*) = 0 from public.congress_steps_list(test.id('m95'))) and (select count(*) = 0 from public.congress_huddles_list(test.id('m95'))), 'M95: another Team Lead sees neither');
select test.login('r_plain');
select test.ok((select count(*) = 0 from public.congress_steps_list(test.id('m95'))), 'M95: nor does the event''s owner see who shared a step');
select test.throws(format('select * from public.congress_care_list(%L)', test.id('m95')), 'M95: ... or who asked for a pastor');
select test.ok(public.congress_results(test.id('m95')) @> '{"feedback": null, "closed": false, "shown": false, "keep": null, "rates": null, "here": 1, "steps_shared": 1}', 'M95: results say nothing of feedback while it is open (R02)');
select test.login('ops');
select test.throws(format('select * from public.congress_care_list(%L)', test.id('m95')), 'M95: the Operations Lead does not see who asked for a pastor');
select test.login('rp');
select test.ok((select count(*) = 1 from public.congress_care_list(test.id('m95'))), 'M95: the Resident Pastor does, and a link could not take the request back (R01)');
select test.throws(format('select public.congress_reply(%L, %L, %L, %L)', (select id from public.congress_huddles_list(test.id('m95')) limit 1), 'Thank you', 'Old words', 'B'), 'M95: a reply to words the team has changed is refused (R16)');
select test.lives(format('select public.congress_reply(%L, %L, %L, %L)', (select id from public.congress_huddles_list(test.id('m95')) limit 1), 'Thank you', 'A', 'B'), 'M95: ... and replies to a team');
select test.throws(format('select public.congress_go(%L, %L)', test.id('m95'), 'after'), 'M95: ... but does not run the event');
select test.login('b_coord');
select test.ok((select count(*) = 0 from public.congress_steps_list(test.id('m95'))) and (select count(*) = 0 from public.congress_people(test.id('m95'))), 'M95: another church''s Coordinator sees nothing');
select test.throws(format('select * from public.congress_care_list(%L)', test.id('m95')), 'M95: ... and is refused the pastor list');
reset role; select test.login('');
select test.ok(exists (select 1 from public.audit_log where action = 'read_congress_care' and record_id = test.id('m95')), 'M95: reading the pastor list is logged');
set role service_role;
select test.ok(test.m95('p2', 'huddle', jsonb_build_object('team', test.id('m93_unit'), 'attempt', 'Changed', 'strengthen', 'B')) #>> '{teams,0,attempt}' = 'A', 'M95: an answer the leadership has replied to stays');
select test.ok(test.m95('p2', 'unshare') ->> 'state' = 'ok', 'M95: taking back a step never shared is harmless');
-- Four more, from A1, so there are five in all: one from M93 team, four from A1.
select public.congress_member(l.token, 'feedback', jsonb_build_object('rate', 4, 'team', test.id('A1'), 'ashlie', 'card')) from (select token from test.m95_links where who in (select 'x' || person_id from public.unit_memberships where unit_id = test.id('A1') and status = 'active') limit 4) l;
reset role;
select test.login('r_plain'); set role authenticated;
select public.congress_go(test.id('m95'), 'after');
select test.ok(public.congress_results(test.id('m95')) @> '{"feedback": null, "shown": false}', 'M95: results wait even after the last card');
reset role; select test.login('');
create table test.m95_when as select starts_at, ends_at from public.projects where id = test.id('m95');
update public.projects set starts_at = now() - interval '5 days', ends_at = now() - interval '4 days' where id = test.id('m95');
select test.login('r_plain'); set role authenticated;
select test.ok((select r @> '{"feedback": 5, "shown": true, "keep": ["secret"], "rates": [0,0,0,4,1]}' and jsonb_array_length(r -> 'ashlie') = 1 and r #> '{ashlie,0,team}' = 'null' from public.congress_results(test.id('m95')) r),
               'M95: three days after, they show, with teams under five kept unnamed');
reset role; select test.login('');
-- Moving the event's dates again does not reopen feedback, so nobody can compare before and after.
update public.projects set starts_at = w.starts_at, ends_at = w.ends_at from test.m95_when w where id = test.id('m95');
set role service_role;
select test.ok(test.m95('p2', 'feedback', '{"rate": 1}') ->> 'feedback_open' = 'false', 'M95: feedback stays closed once results have been seen (R02)');
reset role;
select test.ok((select count(*) = 5 from public.congress_feedback where project_id = test.id('m95')), 'M95: ... and adds nothing');
-- Removing words and guests (R07).
select test.login('r_plain'); set role authenticated;
select test.throws(format('select public.congress_remove_words(%L, %L, %L)', test.id('m95'), 'keep', 'secret'), 'M95: the owner cannot remove comments');
select test.throws(format('select public.congress_remove_guest(%L, %L)', test.id('m95'), test.id('m89_p2')), 'M95: ... or a guest''s record');
select test.login('b_coord');
select test.throws(format('select public.congress_remove_guest(%L, %L)', test.id('m95'), test.id('m89_p2')), 'M95: nor another church''s Coordinator');
select test.login('coord');
select test.lives(format('select public.congress_remove_words(%L, %L, %L)', test.id('m95'), 'keep', 'secret'), 'M95: the Coordinator can');
select test.ok(public.congress_results(test.id('m95')) -> 'keep' = '[]', 'M95: ... and it is gone');
select test.lives(format('select public.congress_remove_guest(%L, %L)', test.id('m95'), test.id('m89_p2')), 'M95: ... and a guest who asks');
select test.ok(not exists (select 1 from public.congress_people(test.id('m95')) where person_id = test.id('m89_p2')), 'M95: ... who is then off the list');
reset role; select test.login('');
select test.ok((select removed and coming is null and table_no is null and not exists (select 1 from public.congress_links l where l.guest_id = g.id) from public.congress_guests g where project_id = test.id('m95') and person_id = test.id('m89_p2')), 'M95: ... with their answers and links gone');
select test.login('coord'); set role authenticated;
select test.ok(public.congress_invite(test.id('m95'), test.id('m89_team'), true) = 0, 'M95: ... and not invited again by accident (S04)');
select test.login('rp');
select test.throws(format('select public.congress_remove_guest(%L, %L)', test.id('m95'), test.id('m89_p1')), 'M95: the Resident Pastor removes words, not guests');
select test.login('ops');
select test.ok(not exists (select 1 from public.audit_log where table_name = 'congress_care') and exists (select 1 from public.audit_log where table_name = 'congress_companions'), 'M95: the Operations Lead''s log leaves out pastor requests (R11)');
select test.ok(public.export_person(test.id('m93_p1')) ->> 'congress_steps' like 'left out%', 'M95: ... and their copy of a member''s data leaves out a shared step (R05)');
select test.login('r_plain');
select test.lives(format('select public.congress_cancel_links(%L, %L)', test.id('m95'), test.id('m93_p2')), 'M95: links can be cancelled');
reset role; select test.login('');
set role service_role;
select test.ok(test.m95('p2', 'see') = '{"state": "invalid"}', 'M95: ... and stop at once');
reset role;

-- A member's rights, then clean-up.
select test.login('rp'); set role authenticated;
select test.ok((select r #>> '{congress_steps,0,step}' = 'gc' and jsonb_array_length(r -> 'congress_care') = 1 and jsonb_array_length(r -> 'congress_invitations') = 2 from public.export_person(test.id('m93_p1')) r), 'M95: a member''s copy of their data includes this');
reset role; select test.login('');
-- Clean-up counts from the event's end, so it follows the event if the date moves.
select app.congress_retention();
select test.ok(exists (select 1 from public.congress_guests where project_id = test.id('m95')), 'M95: nothing is removed while the event is recent');
update public.projects set starts_at = now() - interval '47 days', ends_at = now() - interval '46 days' where id = test.id('m95');
set role service_role;
select test.ok(test.m95('p1', 'see') = '{"state": "invalid"}', 'M95: links stop 45 days after the event');
reset role;
select app.congress_retention();
select test.ok(not exists (select 1 from public.congress_guests where project_id = test.id('m95')) and not exists (select 1 from public.congress_links l where not exists (select 1 from public.congress_guests g where g.id = l.guest_id))
               and not exists (select 1 from public.congress_steps where project_id = test.id('m95')) and exists (select 1 from public.congress_huddles where project_id = test.id('m95')),
               'M95: after 45 days guests, links and followed-up steps go; teams'' answers stay');
insert into public.congress_steps (church_id, project_id, person_id, step) values (test.id('churchA'), test.id('m95'), test.id('m93_p1'), 'one');
insert into public.congress_guests (church_id, project_id, person_id) values (test.id('churchA'), test.id('m95'), test.id('m93_p1'));
select app.anonymise(test.id('m93_p1'));
select test.ok(not exists (select 1 from public.congress_guests where person_id = test.id('m93_p1')) and not exists (select 1 from public.congress_steps where person_id = test.id('m93_p1'))
               and not exists (select 1 from public.congress_care where person_id = test.id('m93_p1')), 'M95: anonymising a member removes their part');
update public.projects set starts_at = now() - interval '14 months', ends_at = now() - interval '13 months' where id = test.id('m95');
select app.congress_retention();
select test.ok(not exists (select 1 from public.congress_huddles where project_id = test.id('m95')) and not exists (select 1 from public.congress_feedback where project_id = test.id('m95')), 'M95: after 12 months answers and feedback go too');
select test.ok(not exists (select 1 from unnest(app.support_view_allowed_paths()) p where p like '%congress%'), 'M95: the support view reaches none of it');

-- ---------- report ---------------------------------------------------------------------
select n, case when ok then 'PASS' else 'FAIL' end as result, name, coalesce(detail, '') as detail
from test.results order by n;

do $$
declare f int; t int;
begin
  select count(*) filter (where not ok), count(*) into f, t from test.results;
  raise warning '% of % checks passed', t - f, t;
  if f > 0 then raise exception '% check(s) failed', f; end if;
end $$;
