-- -------------------------------------------------------------------------------------
-- Migration 73 (Paul, 18 Dec 2026): a Super-Admin for troubleshooting.
--
-- Paul chose "View as any leader, read-only": a Super-Admin picks one of the church's leaders
-- and sees the app exactly as that leader does (menus, lists, dashboards, "No roles" and all),
-- to find a fault. It can change nothing, approve nothing, give no role, and never sees
-- restricted content.
--
-- How it works (why this design):
--   * Super-Admins live in their own table (support_admins), NOT in app_users, so on their own
--     they are nobody to every access rule in the app: no church, no roles, no rows. The host
--     adds one by SQL (README); nothing in the app can grant it.
--   * To view as a leader, the Super-Admin starts a support session (support_view_start). That
--     needs two-step sign-in (JWT aal2) and writes an audit row the Resident Pastor can read.
--   * The app then sends the session id in an "x-support-session" header on its database
--     requests. PostgREST runs public.gsquad_pre_request() before every request (the
--     pgrst.db_pre_request setting, below). When the header is present and the session is
--     live and belongs to the caller, it:
--       1. makes the whole transaction READ ONLY (transaction_read_only): Postgres itself then
--          refuses every insert, update and delete, in tables and inside every function, so no
--          approval, role grant or edit can happen, whatever a screen or a function tries;
--       2. allows only table reads and a fixed list of read-only functions that return no
--          restricted content (allow list below; SECURITY REVIEW 90 G02/G03: deny by default,
--          so GraphQL, a new function, or an oddly spelt path is refused, not let through);
--       3. sets the request's user id (the JWT "sub" claim) to the leader being viewed, so
--          every existing access rule answers exactly as it does for that leader;
--       4. sets gsquad.support_view, which the restrictive policies below use to hide
--          restricted tables even where that leader could read them.
--     Every other claim stays the Super-Admin's own, except the two-step level, which becomes
--     aal1 (SECURITY REVIEW 90 G01: otherwise the Super-Admin's two-step sign-in would switch
--     on the viewed leader's network roles, which need aal2).
--   * Restricted in support view (Paul's rule: "cannot view restricted data content"): faith
--     fields, pastoral notes, one-to-ones and their walk/answers, discipleship pathway,
--     time off (reasons), safeguarding, sign-in email requests, KYC invitations, newsletter
--     recipients and votes, deletion requests, the audit log, and members' contact and personal
--     details (email, phones, birthday, anniversary, marital status). Member lists come from
--     support_people(), which returns the same rows the leader sees with those fields blank.
--   * Storage files and Edge Functions don't run the pre-request, so there the Super-Admin acts
--     as themselves: nobody, refused.
--   * Sessions last at most an hour and end on "End view" or sign-out.
-- -------------------------------------------------------------------------------------

-- 1. Who is a Super-Admin --------------------------------------------------------------
create table public.support_admins (
  user_id       uuid primary key references auth.users(id) on delete cascade,
  church_id     uuid not null references public.churches(id) on delete restrict,
  display_name  text not null check (length(display_name) between 1 and 200),
  is_active     boolean not null default true,
  created_at    timestamptz not null default now()
);
comment on table public.support_admins is
  'Migration 73: troubleshooting sign-ins (view as a leader, read-only). Added by the host in SQL only; never also an app_users account.';
alter table public.support_admins enable row level security;
-- A Super-Admin reads their own row (to know they are one); nobody else reads or writes it
-- through the API. The host uses the service role or SQL.
create policy support_admins_self on public.support_admins for select to authenticated
  using (user_id = (select auth.uid()));
revoke all on public.support_admins from anon, authenticated;
grant select on public.support_admins to authenticated;

-- One login is never both a leader and a Super-Admin (it would mix two kinds of access).
create or replace function app.support_admin_not_leader() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_table_name = 'support_admins' then
    if exists (select 1 from public.app_users u where u.id = new.user_id) then
      raise exception 'This sign-in is a G-Squad leader; a Super-Admin needs its own sign-in' using errcode = '42501';
    end if;
  elsif exists (select 1 from public.support_admins s where s.user_id = new.id) then
    raise exception 'This sign-in is a Super-Admin; a leader needs their own sign-in' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app.support_admin_not_leader() from public, anon, authenticated;
create trigger support_admins_not_leader before insert or update on public.support_admins
  for each row execute function app.support_admin_not_leader();
create trigger app_users_not_support_admin before insert or update of id on public.app_users
  for each row execute function app.support_admin_not_leader();

-- 2. Support sessions ------------------------------------------------------------------
create table public.support_sessions (
  id              uuid primary key default gen_random_uuid(),
  admin_user_id   uuid not null references public.support_admins(user_id) on delete cascade,
  church_id       uuid not null references public.churches(id) on delete restrict,
  target_user_id  uuid not null references public.app_users(id) on delete cascade,
  started_at      timestamptz not null default now(),
  expires_at      timestamptz not null default now() + interval '1 hour',
  ended_at        timestamptz,
  check (expires_at > started_at and expires_at <= started_at + interval '1 hour')
);
comment on table public.support_sessions is
  'Migration 73: one row per "view as a leader". Written only by support_view_start/end; read by the pre-request.';
alter table public.support_sessions enable row level security;
-- No policies: nobody reads or writes it through the API; the functions below do.
revoke all on public.support_sessions from anon, authenticated;

-- Is this request a support view? (set only by the pre-request, for this transaction)
create or replace function app.in_support_view() returns boolean
language sql stable set search_path = ''
as $$
  select coalesce(nullif(current_setting('gsquad.support_view', true), ''), '') <> ''
$$;
revoke all on function app.in_support_view() from public, anon;
grant execute on function app.in_support_view() to authenticated, service_role;

-- The signed-in caller's active Super-Admin row, if any (never inside a support view: there
-- auth.uid() is the leader being viewed).
create or replace function app.my_support_church() returns uuid
language sql stable security definer set search_path = ''
as $$
  select s.church_id from public.support_admins s
  where s.user_id = (select auth.uid()) and s.is_active and not app.in_support_view()
$$;
revoke all on function app.my_support_church() from public, anon;
grant execute on function app.my_support_church() to authenticated;

-- Two-step sign-in on this request's token (Supabase puts "aal" in the JWT).
create or replace function app.request_is_aal2() returns boolean
language sql stable set search_path = ''
as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'aal', '') = 'aal2'
$$;
revoke all on function app.request_is_aal2() from public, anon;
grant execute on function app.request_is_aal2() to authenticated;

-- 3. What the Super-Admin's start page calls ---------------------------------------------
-- Am I a Super-Admin, and have I done two-step sign-in? (no rows for everyone else)
create or replace function public.my_support_admin()
returns table (display_name text, church_name text, two_step boolean)
language sql stable security definer set search_path = ''
as $$
  select s.display_name, c.name, app.request_is_aal2()
  from public.support_admins s
  join public.churches c on c.id = s.church_id
  where s.user_id = (select auth.uid()) and s.is_active and not app.in_support_view()
$$;
revoke all on function public.my_support_admin() from public, anon;
grant execute on function public.my_support_admin() to authenticated;

-- The leaders a Super-Admin may view as: active accounts of their church, names and roles only.
create or replace function public.support_view_targets()
returns table (user_id uuid, display_name text, roles text[])
language plpgsql stable security definer set search_path = ''
as $fn$
declare
  v_church uuid := app.my_support_church();
begin
  if v_church is null then
    raise exception 'Only a Super-Admin can do this' using errcode = '42501';
  end if;
  if not app.request_is_aal2() then
    raise exception 'Finish two-step sign-in first' using errcode = '42501';
  end if;
  return query
  select u.id, u.display_name,
         coalesce(array_agg(distinct ra.role::text order by ra.role::text) filter (where ra.role is not null), '{}')
  from public.app_users u
  left join public.role_assignments ra on ra.user_id = u.id and ra.is_active
  where u.church_id = v_church and u.is_active
  group by u.id, u.display_name
  order by u.display_name;
end $fn$;
revoke all on function public.support_view_targets() from public, anon;
grant execute on function public.support_view_targets() to authenticated;

-- Start viewing as a leader: ends any open session of this Super-Admin, opens a one-hour one,
-- and records it in the church's audit log (the Resident Pastor reads it).
create or replace function public.support_view_start(p_target uuid)
returns table (session_id uuid, expires_at timestamptz, display_name text)
language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  v_admin uuid := (select auth.uid());
  v_church uuid := app.my_support_church();
  v_name text;
  v_session public.support_sessions;
begin
  if v_church is null then
    raise exception 'Only a Super-Admin can do this' using errcode = '42501';
  end if;
  if not app.request_is_aal2() then
    raise exception 'Finish two-step sign-in first' using errcode = '42501';
  end if;
  select u.display_name into v_name from public.app_users u
  where u.id = p_target and u.church_id = v_church and u.is_active;
  if v_name is null then
    raise exception 'Choose an active leader of your church' using errcode = '22023';
  end if;
  update public.support_sessions s set ended_at = now()
  where s.admin_user_id = v_admin and s.ended_at is null;
  insert into public.support_sessions (admin_user_id, church_id, target_user_id)
  values (v_admin, v_church, p_target)
  returning * into v_session;
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, v_admin, 'support_view_started', 'app_users', p_target,
          jsonb_build_object('super_admin', (select s.display_name from public.support_admins s where s.user_id = v_admin),
                             'viewed_as', v_name, 'session', v_session.id));
  return query select v_session.id, v_session.expires_at, v_name;
end $fn$;
revoke all on function public.support_view_start(uuid) from public, anon;
grant execute on function public.support_view_start(uuid) to authenticated;

-- End a view (called without the header, as the Super-Admin).
create or replace function public.support_view_end(p_session uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $fn$
begin
  if app.my_support_church() is null then
    raise exception 'Only a Super-Admin can do this' using errcode = '42501';
  end if;
  update public.support_sessions s set ended_at = now()
  where s.id = p_session and s.admin_user_id = (select auth.uid()) and s.ended_at is null;
  -- SECURITY REVIEW 90 G08: the end is recorded too, beside the start.
  if found then
    insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
    select s.church_id, s.admin_user_id, 'support_view_ended', 'app_users', s.target_user_id, jsonb_build_object('session', s.id)
    from public.support_sessions s where s.id = p_session;
  end if;
end $fn$;
revoke all on function public.support_view_end(uuid) from public, anon;
grant execute on function public.support_view_end(uuid) to authenticated;

-- 4. The pre-request -------------------------------------------------------------------
-- SECURITY REVIEW 90 G02/G03: the functions a support view may call. Everything else under
-- /rpc/ is refused (including /rpc/graphql, new functions, and any other spelling of a name),
-- so a restricted function can't slip through by being forgotten. Each one here is read-only
-- and returns no restricted content: counts, names, dates and statuses only. Left out on
-- purpose: faith, pastoral, one-to-one walk, pathway, leader contacts, safeguarding, time off
-- (reasons), member export, KYC duplicate check (contact lookup), newsletter content and
-- member search (birthdays, emails), person_engagement (faith detail), and every function
-- that changes something (the transaction is read-only anyway).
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
    '/rpc/volunteer_shortfalls'
  ]
$$;
revoke all on function app.support_view_allowed_paths() from public, anon;
grant execute on function app.support_view_allowed_paths() to authenticated;

create or replace function public.gsquad_pre_request() returns void
language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  v_raw text;
  v_session uuid;
  v_claims jsonb;
  v_caller uuid;
  v_target uuid;
  v_path text;
begin
  -- Ordinary requests: nothing to do. (Any request header named so starts the checks.)
  v_raw := nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-support-session';
  if v_raw is null then
    return;
  end if;
  -- From here on, refuse rather than fall back: a request that asked for a support view must
  -- never run as anything else.
  if v_raw !~ '^[0-9a-fA-F-]{36}$' then
    raise exception 'This support view has ended' using errcode = '42501';
  end if;
  v_session := v_raw::uuid;
  v_claims := nullif(current_setting('request.jwt.claims', true), '')::jsonb;
  v_caller := nullif(v_claims ->> 'sub', '')::uuid;
  if v_caller is null or coalesce(current_setting('role', true), '') <> 'authenticated' then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  if coalesce(v_claims ->> 'aal', '') <> 'aal2' then
    raise exception 'Finish two-step sign-in first' using errcode = '42501';
  end if;
  select s.target_user_id into v_target
  from public.support_sessions s
  join public.support_admins a on a.user_id = s.admin_user_id and a.is_active and a.church_id = s.church_id
  join public.app_users u on u.id = s.target_user_id and u.church_id = s.church_id and u.is_active
  where s.id = v_session and s.admin_user_id = v_caller and s.ended_at is null and s.expires_at > now();
  if v_target is null then
    raise exception 'This support view has ended' using errcode = '42501';
  end if;
  -- 2. Table reads (RLS and the restrictive policies decide), or an allowed function only.
  v_path := coalesce(current_setting('request.path', true), '');
  if v_path = '' or v_path like '/rpc/%' and not (v_path = any (app.support_view_allowed_paths())) then
    raise exception 'Hidden in support view: restricted content' using errcode = '42501';
  end if;
  -- 1. Read only, for the whole request (Postgres refuses any write from here on).
  perform set_config('transaction_read_only', 'on', true);
  -- 4. Marks the request as a support view (restrictive policies, my_support_* helpers).
  perform set_config('gsquad.support_view', v_caller::text, true);
  -- 3. Every access rule now answers for the leader being viewed.
  -- G01: and the two-step level drops to aal1, so the viewed leader's network roles stay off.
  perform set_config('request.jwt.claims', (v_claims || jsonb_build_object('sub', v_target::text, 'aal', 'aal1'))::text, true);
  perform set_config('request.jwt.claim.sub', v_target::text, true);
  perform set_config('request.jwt.claim.aal', 'aal1', true);
end $fn$;
revoke all on function public.gsquad_pre_request() from public;
-- SECURITY REVIEW 90 G07: PostgREST runs it as the request's role, signed out too; without a
-- support header it returns at once, and with one a signed-out caller is refused.
grant execute on function public.gsquad_pre_request() to anon, authenticated;
comment on function public.gsquad_pre_request() is
  'Migration 73: PostgREST pre-request. Turns a request carrying a live x-support-session into a read-only view as that leader.';

-- PostgREST runs it before every API request (Supabase: role "authenticator"). Skipped where
-- the role does not exist (the local test database has no PostgREST).
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'authenticator') then
    execute 'alter role authenticator set pgrst.db_pre_request = ''public.gsquad_pre_request''';
    perform pg_notify('pgrst', 'reload config');
  end if;
end $$;

-- 5. Restricted tables are hidden in a support view ----------------------------------------
-- Restrictive: they narrow whatever the leader's own policies allow. Writes are already
-- impossible (read-only transaction), so reading is all there is to hide.
do $$
declare
  t text;
begin
  foreach t in array array[
    'people', 'person_faith', 'pastoral_notes', 'one_to_ones', 'one_to_one_answers', 'one_to_one_walk',
    'person_pathway', 'event_safeguarding', 'absences', 'absence_emails', 'signin_email_requests',
    'kyc_invitations', 'email_link_tokens', 'newsletter_deliveries', 'newsletter_poll_votes',
    'newsletter_rsvps', 'deletion_requests', 'audit_log', 'support_admins',
    -- SECURITY REVIEW 90 G04: discipleship and care records, newsletter content and reactions,
    -- KYC test phones, feedback text, and the network's own tables (G01).
    'event_attendance', 'course_completions', 'assimilation_steps', 'member_mentors',
    'leadership_stage_changes', 'checkin_flags', 'newsletter_snapshots', 'newsletter_reactions',
    'kyc_settings', 'app_feedback', 'network_users', 'network_role_assignments', 'network_audit_log',
    'first_pastor_requests'
  ] loop
    execute format(
      'create policy support_view_hidden on public.%I as restrictive for select to authenticated using (not app.in_support_view())', t);
  end loop;
end $$;

-- 6. Members, with contact and personal details left blank ---------------------------------
-- The same rows the viewed leader's own rule (people_read) returns, for the member lists.
create or replace function public.support_people()
returns table (id uuid, first_name text, other_names text, surname text, date_joined date, date_left date,
               status public.person_status, birth_day smallint, birth_month smallint, email text, area text,
               marital_status public.marital_status, anniversary_day smallint, anniversary_month smallint,
               teci_stage_id uuid, teci_verified_at timestamptz, greatness_community_id uuid,
               newsletter_subscribed boolean, celebration_opt_in boolean, anonymised_at timestamptz,
               phones text[], other_emails text[])
language plpgsql stable security definer set search_path = ''
as $fn$
begin
  if not app.in_support_view() then
    raise exception 'Only in a support view' using errcode = '42501';
  end if;
  return query
  select p.id, p.first_name, p.other_names, p.surname, p.date_joined, p.date_left, p.status,
         null::smallint, null::smallint, null::text, null::text,   -- area too (G04: location)
         null::public.marital_status, null::smallint, null::smallint,
         p.teci_stage_id, p.teci_verified_at, p.greatness_community_id,
         p.newsletter_subscribed, p.celebration_opt_in, p.anonymised_at,
         null::text[], null::text[]
  from public.people p
  where p.church_id = app.current_church_id() and app.can_read_person(p.id);
end $fn$;
revoke all on function public.support_people() from public, anon;
grant execute on function public.support_people() to authenticated;
