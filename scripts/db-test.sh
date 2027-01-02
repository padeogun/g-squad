#!/usr/bin/env bash
# -------------------------------------------------------------------------------------
# Rebuilds a throwaway Postgres database and runs the database checks.
#
#   1. supabase/tests/00_supabase_shim.sql  stands in for Supabase's auth schema and API roles
#   2. supabase/migrations/*.sql            every migration, in filename order
#   3. supabase/seed.sql                    TEC's starting reference lists
#   4. supabase/tests/10_access_and_rules.sql  the access and business-rule checks
#
# The last step fails (non-zero exit) if any check fails, so CI goes red.
#
# Usage (needs a superuser connection, because the checks switch roles):
#   DB_ADMIN_URL=postgresql://postgres:postgres@localhost:5432/postgres scripts/db-test.sh
#
# NEVER point this at the Supabase project: it drops and recreates the test database,
# and the shim must not run on Supabase.
# -------------------------------------------------------------------------------------
set -euo pipefail

# Admin connection to a local or CI Postgres server (defaults match the CI service).
ADMIN_URL="${DB_ADMIN_URL:-postgresql://postgres:postgres@localhost:5432/postgres}"
TEST_DB="gsquad_test"

# SECURITY REVIEW FIX J06: the old guard only matched lower-case "supabase.co" in the URL.
# "DB.X.SUPABASE.CO", a raw IP address, a "?host=" parameter, or PGHOST/PGHOSTADDR in the
# environment all got past it. Now the host must be named in the URL and be on an allow-list.

# libpq reads these from the environment and they can redirect the connection; ignore them.
unset PGHOST PGHOSTADDR PGSERVICE PGSERVICEFILE

refuse() { echo "Refusing to run: $1 Use a local or CI Postgres." >&2; exit 1; }

# Host names are case-insensitive, so compare in lower case.
url_lc="$(printf '%s' "$ADMIN_URL" | tr '[:upper:]' '[:lower:]')"
case "$url_lc" in
  postgres://*|postgresql://*) ;;
  *) refuse "DB_ADMIN_URL must be a postgresql:// URL." ;;
esac
case "$url_lc" in
  *supabase.co*|*supabase.com*) refuse "DB_ADMIN_URL points at Supabase." ;;
esac
# Connection parameters in the query string can override the host (host=, hostaddr=, service=).
case "$url_lc" in
  *\?*host*|*\?*service*) refuse "DB_ADMIN_URL must not set host or service in its parameters." ;;
esac

# Host part: drop the scheme, then the path and parameters, then any user:password@.
hostport="${url_lc#*://}"
hostport="${hostport%%[/?]*}"
hostport="${hostport##*@}"
if [[ "$hostport" == \[* ]]; then
  db_host="${hostport%%]*}]"   # IPv6 literal, e.g. [::1]:5432
else
  db_host="${hostport%%:*}"
fi

# Local hosts only. For another throwaway server (say a docker-compose service called "db"),
# list it explicitly: DB_TEST_ALLOWED_HOSTS="db" scripts/db-test.sh
allowed=" localhost 127.0.0.1 [::1] ${DB_TEST_ALLOWED_HOSTS:-} "
if [[ -z "$db_host" || "$allowed" != *" $db_host "* ]]; then
  refuse "DB_ADMIN_URL host '${db_host}' is not a local test server."
fi

# Same server, test database instead of the admin one (drops any trailing /dbname?params).
TEST_URL="$(printf '%s' "$ADMIN_URL" | sed -E 's#/[^/?]*(\?.*)?$##')/${TEST_DB}"

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root/supabase"

# SECURITY REVIEW FIX J06 (second check): a tunnel can make a hosted database look local.
# Supabase databases always have the supabase_admin role; plain Postgres (and the test shim)
# never does. This only reads the role list before anything is dropped.
# (A failed connection is reported as such, not mistaken for a Supabase server.)
admin_roles="$(psql "$ADMIN_URL" -v ON_ERROR_STOP=1 -At -c "select count(*) from pg_roles where rolname = 'supabase_admin'")" \
  || { echo "Cannot connect to the test Postgres at DB_ADMIN_URL. Is it running?" >&2; exit 1; }
if [[ "$admin_roles" != "0" ]]; then
  refuse "this server has the supabase_admin role, so it looks like a Supabase database."
fi

# Fresh database each run, so results never depend on a previous run.
psql "$ADMIN_URL" -v ON_ERROR_STOP=1 -q -c "drop database if exists ${TEST_DB}"
psql "$ADMIN_URL" -v ON_ERROR_STOP=1 -q -c "create database ${TEST_DB}"

# Runs one SQL file and stops at the first error.
run() { psql "$TEST_URL" -v ON_ERROR_STOP=1 -q -f "$1"; }

run tests/00_supabase_shim.sql
for f in migrations/*.sql; do
  echo "== $f"
  run "$f"
done
echo "== seed"
run seed.sql

echo "== checks"
# Results go to a file so a failure keeps its exit code; only failing rows are printed.
# The "N of N checks passed" summary is a warning, so it appears on stderr.
out="$(mktemp)"
status=0
psql "$TEST_URL" -v ON_ERROR_STOP=1 -q -t -f tests/10_access_and_rules.sql > "$out" || status=$?
# The result column is padded ("FAIL  "), so allow spaces before the bar.
grep -E '\| FAIL +\|' "$out" || true
rm -f "$out"
[[ "$status" == "0" ]] || exit "$status"

# Sample data (run by hand on Supabase from the "Sample data" workflow): check it loads,
# gives the tester the leader roles, can be removed and loaded again, on a clean database of
# its own so the checks above never see it. It reuses ADMIN_URL, which passed the J06 guard
# above (local host, no supabase_admin role), so this too can only reach a local server.
# SECURITY REVIEW 21: the SQL is built by the same scripts/sample-data-prepare.sh the workflow
# uses, and the checks cover the review's fixes (K02 Resident Pastor opt-in, K03 live church
# refused, K05 audit rows, K07 roles taken back, K08 other people's serving kept).
echo "== sample data"
SAMPLE_DB="gsquad_sample_check"
SAMPLE_URL="$(printf '%s' "$ADMIN_URL" | sed -E 's#/[^/?]*(\?.*)?$##')/${SAMPLE_DB}"
psql "$ADMIN_URL" -v ON_ERROR_STOP=1 -q -c "drop database if exists ${SAMPLE_DB}" -c "create database ${SAMPLE_DB}"
srun() { psql "$SAMPLE_URL" -v ON_ERROR_STOP=1 -q -f "$1" > /dev/null; }
sq() { psql "$SAMPLE_URL" -v ON_ERROR_STOP=1 -At -c "$1"; }
srun tests/00_supabase_shim.sql
for f in migrations/*.sql; do srun "$f"; done
srun seed.sql
# A leader account, as the app's invite would make it.
sq "
  insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000aa01', 'tester@example.org');
  insert into public.app_users (id, church_id, display_name)
  select '00000000-0000-0000-0000-00000000aa01', id, 'Tester' from public.churches where slug = 'tec-manchester';" > /dev/null
work="$(mktemp -d)"
prep() { OUT="$work/$1.sql" RUN_BY=db-test RUN_ID=21 bash "$repo_root/scripts/sample-data-prepare.sh"; }
ACTION=load TESTER_EMAIL=' Tester@Example.org ' prep load
ACTION=load TESTER_EMAIL='Tester@Example.org' GIVE_RESIDENT_PASTOR=true prep load_rp
ACTION=load TESTER_EMAIL='second@example.org' ROLE_SET=team_lead prep load_tl
# 13 Nov 2026: a test sign-in for every role.
for rs in purpose_head gsquad_coordinator operations_lead teci_coordinator deputy_team_lead pastoral_lead safeguarding_lead newsletter_editor finance; do
  ACTION=load TESTER_EMAIL='third@example.org' ROLE_SET="$rs" prep "load_$rs"
done
# Migration 42: the Resident Pastor's own sign-in (box ticked), checked on its own below.
ACTION=load TESTER_EMAIL='third@example.org' ROLE_SET=resident_pastor GIVE_RESIDENT_PASTOR=true prep load_resident_pastor
# SECURITY REVIEW 41 C06: "all" no longer gives the Resident Pastor, so the K02 box is checked
# here: the script refuses the choice without it, and the SQL itself gives nothing without it.
if (ACTION=load TESTER_EMAIL='third@example.org' ROLE_SET=resident_pastor prep load_rp_refused) 2> /dev/null; then
  echo "K02: the Resident Pastor role set was prepared without the box"; exit 1
fi
sed "s/v_give_rp boolean := 'yes'/v_give_rp boolean := 'no'/" "$work/load_resident_pastor.sql" > "$work/load_resident_pastor_nobox.sql"
grep -q "v_give_rp boolean := 'no'" "$work/load_resident_pastor_nobox.sql" || { echo "K02: could not build the no-box check"; exit 1; }
ACTION=remove prep remove
problems=()
expect() { [[ "$2" == "$3" ]] || problems+=("$1: expected $3, got $2"); }

srun "$work/load.sql"
srun "$work/load.sql"   # a second run changes nothing
expect "people loaded" "$(sq "select count(*) from public.people where email like '%@g-squad.example'")" 30
# (In the order the role type lists them.)
expect "tester roles without the Resident Pastor box" "$(sq "select string_agg(role::text, ',' order by role) from public.role_assignments where is_active")" \
  "purpose_head,gsquad_coordinator,teci_coordinator,unit_lead,pastoral_lead,safeguarding_lead,newsletter_editor,finance"
expect "no duplicate roles after a re-run" "$(sq "select count(*) from public.role_assignments")" 8
# Migration 42: "all" gives the Coordinator, so the Resident Pastor box can't add that role too.
srun "$work/load_rp.sql"
expect "Resident Pastor never alongside the Coordinator" "$(sq "select count(*) from public.role_assignments where role = 'resident_pastor' and is_active")" 0
expect "every grant is audited with the GitHub user" \
  "$(sq "select count(*) from public.audit_log where action = 'sample_data_grant' and detail->>'github_user' = 'db-test' and detail->>'github_run' = '21'")" 8
# One role only (a sign-in per role): a second leader gets Team Lead and nothing else, of the
# first sample team that has no Team Lead yet (the first tester leads Ushers).
sq "
  insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000aa02', 'second@example.org');
  insert into public.app_users (id, church_id, display_name)
  select '00000000-0000-0000-0000-00000000aa02', id, 'Second' from public.churches where slug = 'tec-manchester';" > /dev/null
srun "$work/load_tl.sql"
expect "Team Lead only" "$(sq "select string_agg(r.role::text || ':' || u.name, ',') from public.role_assignments r join public.units u on u.id = r.unit_id where r.user_id = '00000000-0000-0000-0000-00000000aa02' and r.is_active")" \
  "unit_lead:Hospitality"
expect "and no other role" "$(sq "select count(*) from public.role_assignments where user_id = '00000000-0000-0000-0000-00000000aa02'")" 1

# 13 Nov 2026: each single-role choice gives exactly its role (the two functions bring the
# Purpose Head role they need); the roles are switched off between choices so each is seen alone.
sq "
  insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000aa03', 'third@example.org');
  insert into public.app_users (id, church_id, display_name)
  select '00000000-0000-0000-0000-00000000aa03', id, 'Third' from public.churches where slug = 'tec-manchester';" > /dev/null
# Migration 56: one Coordinator at a time. While the first tester holds it, it is skipped (not an error).
srun "$work/load_gsquad_coordinator.sql"
expect "Coordinator skipped while someone else holds it" "$(sq "select coalesce(string_agg(role::text, ',' order by role), '') from public.role_assignments where user_id = '00000000-0000-0000-0000-00000000aa03' and is_active")" "purpose_head"
sq "update public.role_assignments set is_active = false where user_id = '00000000-0000-0000-0000-00000000aa03';
    update public.role_assignments set is_active = false where user_id = '00000000-0000-0000-0000-00000000aa01' and role = 'gsquad_coordinator';" > /dev/null
third_roles() { sq "select coalesce(string_agg(role::text, ',' order by role), '') from public.role_assignments where user_id = '00000000-0000-0000-0000-00000000aa03' and is_active"; }
for pair in purpose_head:purpose_head gsquad_coordinator:purpose_head,gsquad_coordinator operations_lead:purpose_head,operations_lead \
            teci_coordinator:teci_coordinator deputy_team_lead:deputy_unit_lead pastoral_lead:pastoral_lead safeguarding_lead:safeguarding_lead \
            newsletter_editor:newsletter_editor finance:finance resident_pastor:resident_pastor; do
  srun "$work/load_${pair%%:*}.sql"
  expect "role set ${pair%%:*}" "$(third_roles)" "${pair#*:}"
  # Functions first, so the Purpose Head role is free to go (the database's own rule).
  sq "update public.role_assignments set is_active = false where user_id = '00000000-0000-0000-0000-00000000aa03' and role in ('gsquad_coordinator', 'operations_lead');
      update public.role_assignments set is_active = false where user_id = '00000000-0000-0000-0000-00000000aa03';" > /dev/null
done
# SECURITY REVIEW 41 C06 (K02): the Resident Pastor role only with the box ticked.
srun "$work/load_resident_pastor_nobox.sql"
expect "Resident Pastor not given without the box" "$(third_roles)" ""
# The Deputy's team is one the sign-in does not lead (the first tester leads Ushers, not this one).
expect "deputy team" "$(sq "select u.name from public.role_assignments r join public.units u on u.id = r.unit_id where r.user_id = '00000000-0000-0000-0000-00000000aa03' and r.role = 'deputy_unit_lead'")" "Ushers"
# SECURITY REVIEW 24 (A02): Team Lead after Deputy goes to another team, never the same one.
ACTION=load TESTER_EMAIL='third@example.org' ROLE_SET=team_lead prep load_third_tl
srun "$work/load_deputy_team_lead.sql"
srun "$work/load_third_tl.sql"
expect "never Deputy and Team Lead of one team" "$(sq "select count(*) from (select unit_id from public.role_assignments where user_id = '00000000-0000-0000-0000-00000000aa03' and is_active and unit_id is not null group by unit_id having count(*) > 1) x")" 0
srun "$work/load_gsquad_coordinator.sql"   # left switched on, so removal has a function and its Purpose Head to take back

# The wider sample (13 Nov 2026): every area a tester needs has rows, nobody is over their
# monthly hours, and the two serving approvals wait for the G-Squad Coordinator.
expect "sample areas filled" "$(sq "select (select count(*) from public.person_faith) > 0 and (select count(*) from public.pastoral_notes) = 2
  and (select count(*) from public.event_plans) = 4 and (select count(*) from public.event_safeguarding) = 2
  and (select count(*) from public.project_inputs) >= 3 and (select count(*) from public.newsletter_issues) = 1
  and (select count(*) from public.one_to_one_walk) = 5 and (select count(*) from public.one_to_one_prompts) = 2
  and (select count(*) from public.greatness_communities) = 3 and (select count(*) from public.checkin_flags) >= 3
  and (select count(*) from public.projects where status = 'done') = 9")" t
expect "nobody over their monthly hours" "$(sq "select count(*) from (select sum(a.hours) h, min(coalesce(least(p.available_hours_month, 9), 9)) lim
  from public.assignments a join public.people p on p.id = a.person_id where a.status in ('planned', 'served')
  group by a.person_id, date_trunc('month', a.serve_date)) x where h > lim")" 0
# SECURITY REVIEW 24: A03 past Sundays are approved, A04 one input is received, A05 both waiting
# requests have their request row.
expect "grids by status" "$(sq "select string_agg(s || '=' || n, ',' order by s) from (select status::text s, count(*) n from public.service_grids group by 1) x")" "approved=8,draft=5,finalised=1"
# Migration 33: the four focus areas in the sample (aims, a rated finished event with counts,
# team conversations this quarter and last, growth steps on one-to-ones).
expect "focus areas in the sample" "$(sq "select (select count(*) from public.project_focus) = 12
  and (select count(*) from public.project_focus where is_primary) = 6
  and (select count(*) from public.project_focus_review) = 2 and (select count(*) from public.project_outcomes) = 3
  and (select count(*) from public.unit_focus_reflections) > 0
  and (select count(*) from public.one_to_ones where growth_area is not null) > 0")" t
# Migration 34: settling-in steps, pairings and courses in the sample.
expect "settling in, mentors and courses in the sample" "$(sq "select (select count(*) from public.assimilation_steps) = 5
  and (select count(*) from public.member_mentors where ended_on is null) = 3
  and (select count(*) from public.course_completions) > 30")" t
# Migration 35: leadership stage history with moves this quarter and last, and pathway stages.
# Migration 36: attendance at the prayer breakfast and the Bible study, and committee seats.
# The Bible study starts with the quarter, so until its first Wednesday has surely passed (a week in)
# only the ten at the prayer breakfast can be counted on.
expect "attendance and committees in the sample" "$(sq "select (select count(*) from public.event_attendance)
      >= case when current_date - date_trunc('quarter', current_date)::date >= 7 then 14 else 10 end
  and (select count(*) from public.project_committee_members) = 8")" t
# Migration 37: programmes, two goal-based projects with milestones, a special Sunday, a report.
# (Outcomes above include the two linked activities; committees the goal project and Sunday.)
expect "programmes and goal-based projects in the sample" "$(sq "select (select count(*) from public.unit_programmes) = 6
  and (select count(*) from public.projects where is_goal) = 2 and (select count(*) from public.project_milestones) = 5
  and (select count(*) from public.projects where is_special_sunday) = 1
  and (select count(*) from public.programme_reports where status = 'submitted') = 1")" t
# Migration 39: loading sample data tells the Resident Pastor nothing.
# (The script's own switching-off of roles between choices does write 'ended' notices; it is not sample data.)
expect "no appointment notices from sample data" "$(sq "select count(*) from public.leadership_notices where change = 'appointed'")" 0
# Migration 38: eight church goals (two years), two team goals, every sample event and goal-based
# project serving a goal, one quarter's progress. The goals are for this year and next, so in January
# the sample events that finished last year rightly serve none.
expect "goals in the sample" "$(sq "select (select count(*) from public.goals where unit_id is null) = 8
  and (select count(*) from public.goals where unit_id is not null) = 2 and (select count(*) from public.goal_supports) = 2
  and not exists (select 1 from public.projects p where (p.is_goal or (p.is_event and not p.is_sunday_service))
                  and extract(year from p.starts_at at time zone 'Europe/London') >= extract(year from current_date)
                  and not exists (select 1 from public.project_goals pg where pg.project_id = p.id))
  and (select count(*) from public.goal_progress) = 1")" t
expect "stage history and pathway in the sample" "$(sq "select (select count(*) from public.leadership_stage_changes where from_stage_id is not null) = 2
  and (select count(*) from public.leadership_stage_changes where from_stage_id is null) >= 7
  and (select count(distinct person_id) from public.person_pathway) = 28")" t
expect "one input received" "$(sq "select count(*) from public.project_inputs where status = 'received' and received_at is not null")" 1
expect "approval requests logged" "$(sq "select count(*) from public.audit_log where action = 'serving_approval_requested'")" 2
expect "serving approvals waiting" "$(sq "select (select count(*) from public.unit_memberships where status = 'pending_approval') || ',' || (select count(*) from public.assignments where status = 'pending_approval')")" "1,1"
# 4 Dec 2026 (section 25a): the areas from migrations 43-58. Eight Sundays x six sections of
# figures, eight service times, three report sections linked to sample teams, a template with
# four parts, a KYC session with three invitations (none pending), three pieces of feedback, a
# member deletion request (only when a Team Lead other than the projects' owner has signed in,
# so none here; tried below) and two newsletter helpers. Church-wide rows each have an audit row.
expect "newer areas in the sample" "$(sq "select (select count(*) from public.service_attendance) = 48
  and (select count(*) from public.service_timings) = 8
  and (select count(*) from public.service_report_sections where unit_id is not null) = 3
  and (select count(*) from public.service_template_segments) = 4
  and (select count(*) from public.kyc_invitations) = 3 and not exists (select 1 from public.kyc_invitations where status = 'pending')
  and (select count(*) from public.app_feedback) = 3
  and (select count(*) from public.deletion_requests) = 0
  and (select count(*) from public.newsletter_team) = 2
  and (select count(*) from public.audit_log where action = 'sample_data_row') = 60
  and (select count(*) from public.audit_log where action = 'sample_data_link') = 3")" t

# Migration 63: nine sample resources (links to example.org only, no stored files), each with a
# published version, and one SOP change waiting for the Leadership.
expect "sample resources" "$(sq "select (select count(*) from public.resources where is_sample) || ',' ||
  (select count(*) from public.resource_versions where status = 'published') || ',' ||
  (select count(*) from public.resource_versions where status = 'submitted') || ',' ||
  (select count(*) from public.resource_versions where link_url not like 'https://example.org/%' or file_path is not null)")" "9,9,1,0"

# Someone not in the sample (as a tester would type in), serving in a sample role. A run of show
# of theirs also names a sample person as leading a part (kept as text when the person goes).
sq "
  insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at)
  select church_id, id, 'Typed-in second event', 'A tester event', 'church', 'draft', now() + interval '20 days', now() + interval '20 days 2 hours'
  from public.app_users where id = '00000000-0000-0000-0000-00000000aa01';
  insert into public.service_grids (church_id, project_id, service_date)
  select church_id, id, (now() + interval '20 days')::date from public.projects where name = 'Typed-in second event';
  insert into public.service_segments (church_id, grid_id, position, title, starts_at, duration_minutes, led_by_person_id)
  select g.church_id, g.id, 1, 'Opening', '10:00', 10, (select id from public.people where email = 'ife.balogun@g-squad.example')
  from public.service_grids g join public.projects p on p.id = g.project_id where p.name = 'Typed-in second event';" > /dev/null
sq "
  insert into public.people (church_id, first_name, surname, email)
  select id, 'Kept', 'Person', 'kept@example.org' from public.churches where slug = 'tec-manchester';
  insert into public.projects (church_id, owner_user_id, name, description, level, status, starts_at, ends_at)
  select church_id, '00000000-0000-0000-0000-00000000aa01', 'Typed-in event', 'A tester event', 'church', 'approved',
         now() + interval '10 days', now() + interval '10 days 2 hours'
  from public.app_users where id = '00000000-0000-0000-0000-00000000aa01';
  insert into public.assignments (church_id, project_id, person_id, unit_id, church_role_id, serve_date)
  select p.church_id, pr.id, p.id, r.unit_id, r.id, (now() + interval '10 days')::date
  from public.people p, public.projects pr, public.church_roles r
  where p.email = 'kept@example.org' and pr.name = 'Typed-in event' and r.description = 'Sample data' limit 1;" > /dev/null

# SECURITY REVIEW 25 (S06): a tester's own focus aim on their event, a sample team note a tester
# rewrote, and a note a tester typed beside it. Removal keeps all three (it cannot tell them
# from real ones) and counts the notes; loading again must not trip over the kept notes.
sq "
  insert into public.project_focus (church_id, project_id, area, is_primary, intended_outcome)
  select church_id, id, 'soul_winning', true, 'A tester aim' from public.projects where name = 'Typed-in second event';
  with n as (select id, unit_id, quarter_start from public.unit_focus_reflections
             where quarter_start = date_trunc('quarter', current_date)::date order by unit_id, area limit 1)
  update public.unit_focus_reflections r set went_well = 'A tester rewrote this', next_step = 'And this'
  from n where r.id = n.id;
  insert into public.unit_focus_reflections (church_id, unit_id, quarter_start, area, went_well)
  select r.church_id, r.unit_id, r.quarter_start, a.area, 'A tester typed this'
  from public.unit_focus_reflections r
  cross join lateral (select x.area from unnest(enum_range(null::public.focus_area)) x(area)
                      where not exists (select 1 from public.unit_focus_reflections o
                                        where o.unit_id = r.unit_id and o.quarter_start = r.quarter_start and o.area = x.area)
                      limit 1) a
  where r.went_well = 'A tester rewrote this';" > /dev/null

# SECURITY REVIEW 31 (H02): a tester's draft team goal linked to a sample church goal must not
# block removal; it is kept (unlinked) and counted.
sq "
  insert into public.goals (church_id, unit_id, goal_year, statement, focus_area)
  select u.church_id, u.id, g.goal_year, 'A tester''s team goal', 'discipleship'
  from public.units u, public.goals g where g.statement like '%(sample)' and g.unit_id is null and g.focus_area = 'discipleship'
  order by g.goal_year limit 1;
  insert into public.goal_supports (church_id, team_goal_id, church_goal_id)
  select t.church_id, t.id, c.id from public.goals t, public.goals c
  where t.statement = 'A tester''s team goal' and c.statement like '%(sample)' and c.unit_id is null
    and c.focus_area = 'discipleship' and c.goal_year = t.goal_year;" > /dev/null
# 4 Dec 2026: a tester's KYC invitation from the sample session (it used to stop removal: an
# invitation protects its project), a sample figure a tester corrected in the app (kept), and a
# figure typed in for another Sunday (kept), and a report section a tester re-linked (kept).
sq "
  insert into public.kyc_invitations (church_id, project_id, invitee_name, invitee_email, channels, created_by)
  select church_id, id, 'Typed In', 'typed.in@example.org', array['email'], '00000000-0000-0000-0000-00000000aa01'
  from public.projects where name = 'Know Your Church' and description like 'Sample data%';
  update public.service_attendance set males = males + 1, updated_by = '00000000-0000-0000-0000-00000000aa01'
  where id = (select id from public.service_attendance where section = 'service_experience' order by service_date limit 1);
  insert into public.service_attendance (church_id, service_date, section, males, females)
  select id, date '2025-01-05', 'assimilation', 1, 1 from public.churches where slug = 'tec-manchester';
  update public.service_report_sections set unit_id = (select id from public.units where name = 'Hospitality')
  where section = 'new_believers';" > /dev/null
# SECURITY REVIEW 65 (W01): the sample deletion request as the load makes it when another Team
# Lead has signed in, then approved (the person is anonymised, so their email no longer marks
# them). Removal still takes the request and that person. A forged marker (with an actor) and
# a marker from another source (W03) are ignored: that feedback is kept.
sq "
  with r as (
    insert into public.deletion_requests (church_id, kind, person_id, subject_name, reason, requested_by, status)
    select church_id, 'member', id, 'Ade Martins', 'Moved away (sample)', '00000000-0000-0000-0000-00000000aa02', 'pending'
    from public.people where email = 'ade.martins@g-squad.example' returning id, person_id, church_id)
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  select church_id, null, 'sample_data_row', 'deletion_requests', id,
         jsonb_build_object('source', 'supabase/sample-data.sql', 'person_id', person_id) from r;
  select app.anonymise(person_id) from public.deletion_requests where reason = 'Moved away (sample)';
  update public.deletion_requests set status = 'applied', applied_at = now() where reason = 'Moved away (sample)';
  with f as (
    insert into public.app_feedback (church_id, submitted_by, category, body)
    values ((select id from public.churches where slug = 'tec-manchester'), '00000000-0000-0000-0000-00000000aa01', 'other', 'Real feedback, kept (sample)'),
           ((select id from public.churches where slug = 'tec-manchester'), '00000000-0000-0000-0000-00000000aa01', 'other', 'Real feedback two, kept')
    returning id, church_id, body)
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  select church_id, case when body like 'Real feedback,%' then '00000000-0000-0000-0000-00000000aa01'::uuid end,
         'sample_data_row', 'app_feedback', id,
         jsonb_build_object('source', case when body like 'Real feedback,%' then 'supabase/sample-data.sql' else 'elsewhere' end) from f;" > /dev/null
# SECURITY REVIEW 72 (AB03): a leader's own resource whose title happens to end "(sample)" is kept.
sq "
  insert into public.resources (church_id, shelf, kind, title, category_id)
  select c.church_id, 'grow', 'book', 'A real book (sample)', c.id from public.resource_categories c
  join public.churches ch on ch.id = c.church_id where ch.slug = 'tec-manchester' order by c.position limit 1;" > /dev/null
notices_before_remove=$(sq "select count(*) from public.leadership_notices")
srun "$work/remove.sql"
expect "sample resources left" "$(sq "select count(*) from public.resources where is_sample")" 0
expect "a leader's resource titled (sample) kept" "$(sq "select count(*) from public.resources where title = 'A real book (sample)'")" 1
expect "sample people left" "$(sq "select count(*) from public.people where email like '%@g-squad.example'")" 0
expect "sample projects left" "$(sq "select count(*) from public.projects where description like 'Sample data%'")" 0
expect "sample rota roles left" "$(sq "select count(*) from public.church_roles where description like 'Sample data%'")" 0
expect "test roles left switched on" "$(sq "select count(*) from public.role_assignments where is_active")" 0
expect "sample newsletter issue, communities and questions left" "$(sq "select (select count(*) from public.newsletter_issues) + (select count(*) from public.greatness_communities) + (select count(*) from public.one_to_one_prompts)")" 0
expect "sample faith rows, notes and flags left" "$(sq "select (select count(*) from public.person_faith) + (select count(*) from public.pastoral_notes) + (select count(*) from public.checkin_flags)")" 0
expect "a tester's run of show keeps the leader's name as text" "$(sq "select led_by_text from public.service_segments s join public.service_grids g on g.id = s.grid_id join public.projects p on p.id = g.project_id where p.name = 'Typed-in second event'")" "Ife Balogun"
expect "sample settling in, mentors and courses left" "$(sq "select (select count(*) from public.assimilation_steps)
  + (select count(*) from public.member_mentors) + (select count(*) from public.course_completions)")" 0
expect "sample focus areas and team notes left" "$(sq "select (select count(*) from public.project_focus where intended_outcome <> 'A tester aim')
  + (select count(*) from public.project_focus_review) + (select count(*) from public.project_outcomes)
  + (select count(*) from public.unit_focus_reflections where went_well like '%(sample)' or next_step like '%(sample)')")" 0
# Migration 37: sample programmes, reports and milestones go too.
expect "sample programmes, reports, milestones and goals left" "$(sq "select (select count(*) from public.unit_programmes)
  + (select count(*) from public.programme_reports) + (select count(*) from public.project_milestones)
  + (select count(*) from public.goals where statement like '%(sample)') + (select count(*) from public.project_goals)")" 0
expect "no notices from removing sample data" "$(sq "select count(*) from public.leadership_notices")" "$notices_before_remove"
expect "newer sample areas gone, tester's figures and links kept" "$(sq "select (select count(*) from public.kyc_invitations)
  || ',' || (select count(*) from public.app_feedback) || ',' || (select count(*) from public.deletion_requests)
  || ',' || (select count(*) from public.newsletter_team) || ',' || (select count(*) from public.service_templates)
  || ',' || (select count(*) from public.service_timings) || ',' || (select count(*) from public.service_attendance)
  || ',' || (select string_agg(s.section::text || ':' || coalesce(u.name, '-'), ' ' order by s.sort_order)
             from public.service_report_sections s left join public.units u on u.id = s.unit_id)")" \
  "0,2,0,0,0,0,2,service_experience:- junior_church:- teenz_nation:- communications:- assimilation:- new_believers:Hospitality"
expect "approved sample deletion: anonymised person gone" "$(sq "select count(*) from public.people where anonymised_at is not null")" 0
expect "a tester's team goal kept, unlinked" "$(sq "select count(*) from public.goals g where g.statement = 'A tester''s team goal'
  and not exists (select 1 from public.goal_supports s where s.team_goal_id = g.id)")" 1
# SECURITY REVIEW 25 (S06): nothing else is removed, and the team notes left are counted.
expect "a tester's aim and team notes kept" "$(sq "select (select count(*) from public.project_focus where intended_outcome = 'A tester aim')
  || ',' || (select count(*) from public.unit_focus_reflections where went_well like 'A tester%')")" "1,2"
# Migration 42: 12 (was 14): the first tester no longer gets Operations Lead or Resident Pastor.
# (11, not 12: migration 56 means the first tester's Coordinator role was ended earlier in this script.)
expect "role removals audited" "$(sq "select count(*) from public.audit_log where action = 'sample_data_revoke' and detail->>'github_user' = 'db-test'")" 12
expect "other people's serving kept" "$(sq "select count(*) from public.assignments a join public.people p on p.id = a.person_id where p.email = 'kept@example.org' and a.church_role_id is null")" 1

srun "$work/load.sql"   # and it loads again after removal
expect "people reloaded" "$(sq "select count(*) from public.people where email like '%@g-squad.example'")" 30
expect "a tester's rewritten team note kept on reload" "$(sq "select count(*) from public.unit_focus_reflections where went_well = 'A tester rewrote this'")" 1
# 5 Dec 2026: a Sunday has one grid, and a tester's own Sunday (next Sunday, and six weeks ago)
# stopped the whole load on the test site. The load now skips Sundays that already have a grid.
srun "$work/remove.sql"
sq "
  insert into public.projects (church_id, owner_user_id, name, description, level, is_sunday_service, status, starts_at, ends_at)
  select church_id, id, 'Typed-in Sunday ' || d, 'A tester Sunday', 'church', true, 'draft',
         (d + time '10:00') at time zone 'Europe/London', (d + time '12:00') at time zone 'Europe/London'
  from public.app_users, (select current_date + (7 - extract(isodow from current_date)::int) + w as d from (values (0), (-42)) v(w)) x
  where id = '00000000-0000-0000-0000-00000000aa01';
  insert into public.service_grids (church_id, project_id, service_date)
  select church_id, id, (starts_at at time zone 'Europe/London')::date from public.projects where name like 'Typed-in Sunday %';" > /dev/null
srun "$work/load.sql"
expect "load skips Sundays a tester already started" "$(sq "select (select count(*) from public.people where email like '%@g-squad.example')
  || ',' || (select count(*) from public.service_grids g join public.projects p on p.id = g.project_id where p.description = 'Sample data' and g.is_sunday)
  || ',' || (select count(*) from public.service_grids g join public.projects p on p.id = g.project_id where p.name like 'Typed-in Sunday %')
  || ',' || (select count(*) from public.service_attendance a join public.service_grids g on g.service_date = a.service_date and g.is_sunday
             join public.projects p on p.id = g.project_id where p.name like 'Typed-in Sunday %')")" "30,12,2,0"
# SECURITY REVIEW 66 (V02): nothing of the sample lands on a tester's Sunday, and nobody passes
# their monthly hours when Sundays are skipped.
expect "tester Sundays untouched, hours kept" "$(sq "select (select count(*) from public.service_segments s join public.service_grids g on g.id = s.grid_id
             join public.projects p on p.id = g.project_id where p.name like 'Typed-in Sunday %')
  + (select count(*) from public.assignments a join public.projects p on p.id = a.project_id where p.name like 'Typed-in Sunday %')
  + (select count(*) from (select sum(a.hours) h, min(coalesce(least(p.available_hours_month, 9), 9)) lim
       from public.assignments a join public.people p on p.id = a.person_id where a.status in ('planned', 'served')
       group by a.person_id, date_trunc('month', a.serve_date)) x where h > lim)")" 0
# Migration 59 (5 Dec 2026): the in-app buttons. The data-controls Edge Function calls
# public.run_data_action with the service key, naming the signed-in caller; these checks call
# it the same way (role service_role, no user), and also try it as a signed-in leader.
coord=$(sq "select user_id from public.role_assignments where role = 'gsquad_coordinator' and is_active limit 1")
other=$(sq "select u.id from public.app_users u where u.id <> '$coord' order by u.id limit 1")
[[ -n "$coord" && -n "$other" ]] || problems+=("data controls: no Coordinator or second leader to test with")
# As the Edge Function: role service_role, no signed-in user. Prints the result or the error.
svc() { psql "$SAMPLE_URL" -At -c "set role service_role; select public.run_data_action('$1', '$2', '$3')" 2>&1; }
# As a signed-in leader calling the API directly.
as_user() { psql "$SAMPLE_URL" -At -c "set role authenticated; select set_config('request.jwt.claims', '{\"sub\":\"$1\",\"role\":\"authenticated\"}', false); $2" 2>&1; }
active_roles() { sq "select count(*) from public.role_assignments where is_active"; }
case "$(as_user "$coord" "select public.run_data_action('$coord', 'remove_sample', 'REMOVE SAMPLE DATA')")" in
  *"permission denied"*) ;; *) problems+=("data controls: a signed-in leader could call run_data_action directly") ;;
esac
case "$(as_user "$other" "select sample_people from public.data_controls_status()")" in
  *"Only the G-Squad Coordinator"*) ;; *) problems+=("data controls: status shown to someone who is not the Coordinator") ;;
esac
expect "status for the Coordinator" "$(as_user "$coord" "select sample_people || ',' || coalesce(went_live_at::text, 'not live') from public.data_controls_status()" | tail -1)" "30,not live"
case "$(svc "$other" remove_sample 'REMOVE SAMPLE DATA')" in
  *"Only the G-Squad Coordinator"*) ;; *) problems+=("data controls: someone who is not the Coordinator removed sample data") ;;
esac
case "$(svc "$coord" remove_sample 'remove it')" in
  *"Type REMOVE SAMPLE DATA"*) ;; *) problems+=("data controls: removed without the typed phrase") ;;
esac
case "$(svc "$coord" drop_everything 'x')" in
  *"Unknown action"*) ;; *) problems+=("data controls: an unknown action was not refused") ;;
esac
roles_before=$(active_roles)
svc "$coord" remove_sample ' remove sample data ' > /dev/null
expect "button removes the sample" "$(sq "select count(*) from public.people where email like '%@g-squad.example'")" 0
expect "button leaves every role alone" "$(active_roles)" "$roles_before"
expect "button removal audited with who pressed it" "$(sq "select count(*) from public.audit_log where action = 'data_control_remove_sample' and actor_id = '$coord'")" 1
svc "$coord" load_sample 'LOAD SAMPLE DATA' > /dev/null
expect "button loads the sample" "$(sq "select count(*) from public.people where email like '%@g-squad.example'")" 30
svc "$coord" load_sample 'LOAD SAMPLE DATA' > /dev/null   # a second press changes nothing
expect "second press loads nothing more" "$(sq "select count(*) from public.people where email like '%@g-squad.example'")" 30
# K03: once sending to members is on, loading is refused.
sq "update public.church_settings set newsletter_live = true" > /dev/null
if psql "$SAMPLE_URL" -v ON_ERROR_STOP=1 -q -f "$work/load.sql" > /dev/null 2>&1; then
  problems+=("loading into a live church was not refused")
fi
# Migration 59: the go-live reset. A leader linked to a member record keeps it and their team
# place; every other member and everything recorded goes; set-up and roles stay; the church
# is marked live for good, and sample data is refused from then on, whoever asks.
sq "update public.app_users set person_id = (select id from public.people where email = 'kept@example.org') where id = '$coord'" > /dev/null
sq "insert into public.unit_memberships (church_id, unit_id, person_id)
    select p.church_id, (select id from public.units where name = 'Missions'), p.id from public.people p where p.email = 'kept@example.org'
    on conflict do nothing" > /dev/null
setup_sig() { sq "select (select count(*) from public.units) || ',' || (select count(*) from public.purposes)
  || ',' || (select count(*) from public.church_roles where description not like 'Sample data%')
  || ',' || (select count(*) from public.app_users)
  || ',' || (select count(*) from public.service_report_sections) || ',' || (select count(*) from public.teci_stages)"; }
setup_before=$(setup_sig)
# SECURITY REVIEW 67 (X02): roles a test load gave are taken back, except the Coordinator's own.
roles_kept=$(sq "select count(*) from public.role_assignments ra where ra.is_active and (ra.user_id = '$coord'
  or not exists (select 1 from public.audit_log l where l.action = 'sample_data_grant' and l.record_id = ra.id))")
# SECURITY REVIEW 67 (X06): a tester's sent Greatness Brief (its items are guarded) does not stop the reset.
sq "insert into public.newsletter_issues (church_id, project_id, issue_month) select church_id, id, date '2026-01-01' from public.projects where name = 'Typed-in event';
    insert into public.newsletter_items (church_id, issue_id, kind, body)
    select church_id, id, (enum_range(null::public.newsletter_item_kind))[1], 'A tester item' from public.newsletter_issues where issue_month = date '2026-01-01';
    update public.newsletter_issues set status = 'approved' where issue_month = date '2026-01-01';
    update public.newsletter_issues set status = 'sent', sent_at = now() where issue_month = date '2026-01-01';
    update public.kyc_settings set test_phones = array['07700900123']" > /dev/null
# SECURITY REVIEW 67 (X01): never while sending to members is on (set by the K03 check above).
case "$(svc "$coord" go_live_reset 'RESET ALL DATA FOR GO-LIVE')" in
  *"Sending to members is switched on"*) ;; *) problems+=("go-live: reset ran while sending to members was on") ;;
esac
sq "update public.church_settings set newsletter_live = false" > /dev/null
case "$(as_user "$coord" "update public.church_settings set went_live_at = now() returning 1")" in
  *"Only the go-live reset"*|*"permission denied"*|"") ;; *) problems+=("go-live: a leader marked the church live by hand") ;;
esac
case "$(svc "$coord" go_live_reset 'RESET')" in
  *"Type RESET ALL DATA FOR GO-LIVE"*) ;; *) problems+=("go-live: reset without the typed phrase") ;;
esac
case "$(svc "$other" go_live_reset 'RESET ALL DATA FOR GO-LIVE')" in
  *"Only the G-Squad Coordinator"*) ;; *) problems+=("go-live: reset by someone who is not the Coordinator") ;;
esac
svc "$coord" go_live_reset 'RESET ALL DATA FOR GO-LIVE' > /dev/null
expect "go-live: only leaders' own records left" "$(sq "select string_agg(email, ',') from public.people")" "kept@example.org"
expect "go-live: the leader keeps their team place" "$(sq "select count(*) from public.unit_memberships m join public.units u on u.id = m.unit_id where u.name = 'Missions'")" 1
expect "go-live: set-up and sign-ins kept" "$(setup_sig)" "$setup_before"
expect "go-live: leaders' roles kept, test-load roles taken back" "$(active_roles)" "$roles_kept"
expect "go-live: the Coordinator keeps their role" "$(sq "select count(*) from public.role_assignments where user_id = '$coord' and role = 'gsquad_coordinator' and is_active")" 1
expect "go-live: testers' phones cleared" "$(sq "select coalesce(sum(cardinality(test_phones)), 0) from public.kyc_settings")" 0
expect "go-live: everything recorded is gone" "$(sq "select (select count(*) from public.projects) + (select count(*) from public.service_grids)
  + (select count(*) from public.assignments) + (select count(*) from public.one_to_ones) + (select count(*) from public.pastoral_notes)
  + (select count(*) from public.person_faith) + (select count(*) from public.service_attendance) + (select count(*) from public.service_timings)
  + (select count(*) from public.goals) + (select count(*) from public.goal_plan_items) + (select count(*) from public.newsletter_issues) + (select count(*) from public.app_feedback)
  + (select count(*) from public.unit_focus_reflections) + (select count(*) from public.kyc_invitations) + (select count(*) from public.absences)
  + (select count(*) from public.leader_notices) + (select count(*) from public.deletion_requests)")" 0
expect "go-live: marked live and audited" "$(sq "select (select count(*) from public.church_settings where went_live_at is not null)
  || ',' || (select count(*) from public.audit_log where action = 'data_control_go_live_reset' and actor_id = '$coord')")" "1,1"
case "$(svc "$coord" load_sample 'LOAD SAMPLE DATA')" in
  *"gone live"*) ;; *) problems+=("go-live: the button loaded sample data after go-live") ;;
esac
case "$(svc "$coord" go_live_reset 'RESET ALL DATA FOR GO-LIVE')" in
  *"gone live"*) ;; *) problems+=("go-live: the reset ran a second time") ;;
esac
case "$(psql "$SAMPLE_URL" -v ON_ERROR_STOP=1 -q -f "$work/load.sql" 2>&1)" in
  *"gone live"*) ;; *) problems+=("go-live: the workflow's load was not refused after go-live") ;;
esac
case "$(psql "$SAMPLE_URL" -v ON_ERROR_STOP=1 -q -f "$work/remove.sql" 2>&1)" in
  *"gone live"*) ;; *) problems+=("go-live: the workflow's removal was not refused after go-live") ;;
esac
case "$(psql "$SAMPLE_URL" -At -c "update public.church_settings set went_live_at = null" 2>&1)" in
  *"cannot be changed"*) ;; *) problems+=("go-live: the live date could be cleared") ;;
esac
rm -rf "$work"
psql "$ADMIN_URL" -q -c "drop database if exists ${SAMPLE_DB}"
if (( ${#problems[@]} )); then
  printf 'Sample data check failed: %s\n' "${problems[@]}" >&2
  exit 1
fi
echo "Sample data loads, gives the roles asked for, removes cleanly and takes the roles back; the in-app buttons and the go-live reset work"
