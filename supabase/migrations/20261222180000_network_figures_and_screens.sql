-- -------------------------------------------------------------------------------------
-- Migration 74: network figures packs, the network leaders list, and what the network
-- screens need (Paul, 22 Dec 2026: "Build in the network components and screens").
--
-- Decisions:
--   * Each church's Resident Pastor (or the interim, migration 68) submits a monthly G-Squad
--     figures pack to the network. The DATABASE works the figures out from the church's own
--     records at the moment of submitting: the browser sends only the month, so a pack cannot
--     be typed in or altered (design review: "pack tampering"). A pack never changes; sending
--     again makes a new version, and the network sees the latest.
--   * Counts only, no names. The network reads packs through network_figures(), which hides
--     any count from 1 to (small-number threshold - 1) as "fewer than N" (design review:
--     small numbers). Raw packs are read only by the church's own senior leaders.
--   * "Active" G-Squad member = served at least once in the last 3 months (Paul, 22 Dec 2026),
--     a network setting the Network Admin or Network Pastor can change later; so is the
--     small-number threshold (5). A pack records the settings it was worked out with.
--   * The four focus areas (Discipleship & Maturity, Assimilation, Pastoral care, Soul winning)
--     each have their counts in the pack.
--   * Leaders list for the network: names and roles only (Paul, 9 Dec 2026), never contact
--     details.
--   * my_network_status(): a sign-in finds out whether it is a network sign-in, so the app can
--     take it to the network screens and ask for the two-step code (network rights need aal2).
--   * The go-live reset also empties figures packs (they were made from test data).
-- -------------------------------------------------------------------------------------

-- 1. Network settings --------------------------------------------------------------------
create table public.network_settings (
  network_id              uuid primary key references public.networks(id) on delete cascade,
  -- "Active": served at least once in this many months before the month's end.
  active_window_months    smallint not null default 3 check (active_window_months between 1 and 12),
  -- Counts from 1 to this minus 1 are hidden from the network.
  small_number_threshold  smallint not null default 5 check (small_number_threshold between 3 and 10),
  updated_by              uuid,
  updated_at              timestamptz not null default now()
);
comment on table public.network_settings is
  'Migration 74: definitions shared by every church in a network (active window, small-number threshold).';
alter table public.network_settings enable row level security;
revoke all on table public.network_settings from public, anon, authenticated;
grant select on table public.network_settings to authenticated;
-- Network leaders read their network's settings; a church's senior leaders read them too, so
-- the figures page can say how "active" is counted.
create policy network_settings_read on public.network_settings for select to authenticated
  using ((network_id = (select app.current_network_id()) and (select app.is_network_leader()))
         or network_id = (select c.network_id from public.churches c where c.id = (select app.current_church_id())));
insert into public.network_settings (network_id) select id from public.networks on conflict do nothing;

-- Settings for a network (defaults when no row yet).
create or replace function app.network_settings_of(p_network uuid)
returns table (active_window_months smallint, small_number_threshold smallint)
language sql stable security definer set search_path = ''
as $$
  select coalesce(s.active_window_months, 3::smallint), coalesce(s.small_number_threshold, 5::smallint)
  from (select 1) x left join public.network_settings s on s.network_id = p_network
$$;
revoke all on function app.network_settings_of(uuid) from public, anon, authenticated;

-- Network Admin or Network Pastor changes them. Logged.
create or replace function public.set_network_settings(p_active_window_months int, p_small_number_threshold int)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare v_net uuid := app.current_network_id();
begin
  -- Review 94: the Network Admin sees no church figures (migration 65), so only the Network
  -- Pastor sets how they are counted and hidden.
  if not app.has_network_role('network_pastor') then
    raise exception 'Only the Network Pastor changes the network''s definitions' using errcode = '42501';
  end if;
  if p_active_window_months is null or p_active_window_months not between 1 and 12 then
    raise exception 'The active window is 1 to 12 months' using errcode = '22023';
  end if;
  if p_small_number_threshold is null or p_small_number_threshold not between 3 and 10 then
    raise exception 'The small-number threshold is 3 to 10' using errcode = '22023';
  end if;
  insert into public.network_settings (network_id, active_window_months, small_number_threshold, updated_by, updated_at)
  values (v_net, p_active_window_months, p_small_number_threshold, (select auth.uid()), now())
  on conflict (network_id) do update
    set active_window_months = excluded.active_window_months,
        small_number_threshold = excluded.small_number_threshold,
        updated_by = excluded.updated_by, updated_at = now();
  perform app.network_audit(v_net, 'network_settings', 'network_settings', v_net,
    jsonb_build_object('active_window_months', p_active_window_months, 'small_number_threshold', p_small_number_threshold));
end $$;
revoke all on function public.set_network_settings(int, int) from public, anon;
grant execute on function public.set_network_settings(int, int) to authenticated;

-- 2. Figures packs -----------------------------------------------------------------------
create table public.figures_packs (
  id            uuid primary key default gen_random_uuid(),
  church_id     uuid not null references public.churches(id) on delete cascade,
  network_id    uuid not null references public.networks(id) on delete restrict,
  period        date not null check (extract(day from period) = 1),   -- first day of the month
  version       smallint not null check (version between 1 and 100),
  figures       jsonb not null,
  -- The definitions used, so a pack can be read later even if the settings change.
  active_window_months smallint not null,
  -- Review 94 F3: the hiding threshold when sent; lowering the setting later never reveals
  -- small numbers in packs already sent (the network uses the larger of the two).
  small_number_threshold smallint not null default 5 check (small_number_threshold between 3 and 10),
  checksum      text not null,                                        -- md5 of the figures and their context
  submitted_by  uuid not null,
  submitted_at  timestamptz not null default now(),
  unique (church_id, period, version)
);
comment on table public.figures_packs is
  'Migration 74: monthly G-Squad figures sent to the network. Worked out by the database; never changed (a new version instead).';
create index figures_packs_network_period on public.figures_packs (network_id, period);
alter table public.figures_packs enable row level security;
revoke all on table public.figures_packs from public, anon, authenticated;
grant select on table public.figures_packs to authenticated;
-- The church's own senior leaders read its packs whole. The network reads them only through
-- network_figures(), with small numbers hidden.
create policy figures_packs_church_read on public.figures_packs for select to authenticated
  using (church_id = (select app.current_church_id())
         and (select app.has_any_role(array['resident_pastor','operations_lead','gsquad_coordinator']::public.app_role[])));

-- A pack never changes; only the system (the go-live reset, a church being deleted) removes one.
create or replace function app.figures_pack_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    raise exception 'A figures pack is never changed; send the month again for a new version' using errcode = '42501';
  end if;
  if tg_op = 'DELETE' and not app.is_system() then
    raise exception 'A figures pack is not deleted' using errcode = '42501';
  end if;
  return coalesce(new, old);
end $$;
revoke all on function app.figures_pack_guard() from public, anon, authenticated;
create trigger figures_packs_guard before update or delete on public.figures_packs
  for each row execute function app.figures_pack_guard();

-- The figures for one church and month, from its own records. Counts only.
create or replace function app.compute_figures(p_church uuid, p_period date, p_window_months int)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with b as (
    select p_period as m_start,
           (p_period + interval '1 month')::date as m_next,
           (p_period + interval '1 month')::date - make_interval(months => p_window_months) as w_start
  )
  select jsonb_build_object(
    -- G-Squad
    'members_total', (select count(*) from public.people p, b
                      where p.church_id = p_church and p.date_joined < b.m_next
                        and (p.date_left is null or p.date_left >= b.m_next) and p.status <> 'left'),
    'members_joined', (select count(*) from public.people p, b
                       where p.church_id = p_church and p.date_joined >= b.m_start and p.date_joined < b.m_next),
    'members_left', (select count(*) from public.people p, b
                     where p.church_id = p_church and p.date_left >= b.m_start and p.date_left < b.m_next),
    'members_active', (select count(distinct a.person_id) from public.assignments a, b
                       where a.church_id = p_church and a.status = 'served'
                         and a.serve_date >= b.w_start and a.serve_date < b.m_next),
    'serves', (select count(*) from public.assignments a, b
               where a.church_id = p_church and a.status = 'served'
                 and a.serve_date >= b.m_start and a.serve_date < b.m_next),
    'leaders', (select count(distinct u.id) from public.app_users u
                join public.role_assignments r on r.user_id = u.id and r.church_id = u.church_id and r.is_active
                where u.church_id = p_church and u.is_active),
    'teams', (select count(*) from public.units u
              where u.church_id = p_church and u.is_active and not u.is_leadership),
    -- Discipleship & Maturity
    'courses_completed', (select count(*) from public.course_completions c, b
                          where c.church_id = p_church and c.completed_on >= b.m_start and c.completed_on < b.m_next),
    -- Assimilation
    'assimilation_steps', (select count(*) from public.assimilation_steps s, b
                           where s.church_id = p_church and s.done_on >= b.m_start and s.done_on < b.m_next),
    'first_time_guests', (select coalesce(sum(o.first_time_guests), 0) from public.project_outcomes o
                          join public.projects pr on pr.id = o.project_id, b
                          where o.church_id = p_church
                            and (pr.ends_at at time zone 'Europe/London')::date >= b.m_start
                            and (pr.ends_at at time zone 'Europe/London')::date < b.m_next),
    -- Pastoral care
    'one_to_ones', (select count(*) from public.one_to_ones o, b
                    where o.church_id = p_church and o.held_on >= b.m_start and o.held_on < b.m_next),
    'checkins_raised', (select count(*) from public.checkin_flags f, b
                        where f.church_id = p_church
                          and (f.raised_at at time zone 'Europe/London')::date >= b.m_start
                          and (f.raised_at at time zone 'Europe/London')::date < b.m_next),
    -- Soul winning
    'decisions_for_christ', (select coalesce(sum(o.decisions_for_christ), 0) from public.project_outcomes o
                             join public.projects pr on pr.id = o.project_id, b
                             where o.church_id = p_church
                               and (pr.ends_at at time zone 'Europe/London')::date >= b.m_start
                               and (pr.ends_at at time zone 'Europe/London')::date < b.m_next)
  )
  from b
$$;
revoke all on function app.compute_figures(uuid, date, int) from public, anon, authenticated;

-- Who sends the church's pack: the Resident Pastor, or the interim while there is none.
create or replace function app.can_send_figures() returns boolean
language sql stable security definer set search_path = ''
as $$ select app.has_role('resident_pastor') or app.is_interim_resident_pastor() $$;
revoke all on function app.can_send_figures() from public, anon, authenticated;

-- A month the pack may be for: a finished month, at most 24 months back.
create or replace function app.figures_month(p_month date) returns date
language plpgsql stable security definer set search_path = ''
as $$
declare v date := date_trunc('month', p_month)::date;
begin
  if p_month is null or v >= date_trunc('month', app.london_today())::date then
    raise exception 'Choose a month that has finished' using errcode = '22023';
  end if;
  if v < (date_trunc('month', app.london_today()) - interval '24 months')::date then
    raise exception 'Choose a month in the last two years' using errcode = '22023';
  end if;
  return v;
end $$;
revoke all on function app.figures_month(date) from public, anon, authenticated;

-- The figures the pack WOULD hold, for the sender to check before sending.
create or replace function public.figures_pack_preview(p_month date)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_month date;
  v_net uuid;
  s record;
begin
  if v_church is null or not app.can_send_figures() then
    raise exception 'Only the Resident Pastor (or the interim) sends the church''s figures' using errcode = '42501';
  end if;
  v_month := app.figures_month(p_month);
  select network_id into v_net from public.churches where id = v_church;
  select * into s from app.network_settings_of(v_net);
  return jsonb_build_object('period', v_month, 'active_window_months', s.active_window_months,
                            'figures', app.compute_figures(v_church, v_month, s.active_window_months));
end $$;
revoke all on function public.figures_pack_preview(date) from public, anon;
grant execute on function public.figures_pack_preview(date) to authenticated;

-- Send the month's pack to the network. The database works the figures out now.
create or replace function public.submit_figures_pack(p_month date)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_month date;
  v_net uuid;
  v_version smallint;
  v_fig jsonb;
  v_id uuid;
  s record;
begin
  if v_church is null or not app.can_send_figures() then
    raise exception 'Only the Resident Pastor (or the interim) sends the church''s figures' using errcode = '42501';
  end if;
  v_month := app.figures_month(p_month);
  select network_id into v_net from public.churches where id = v_church;
  select * into s from app.network_settings_of(v_net);
  -- One sender at a time per church and month, so two presses never clash on the version.
  perform pg_advisory_xact_lock(hashtext('figures:' || v_church::text || v_month::text));
  select coalesce(max(version), 0) + 1 into v_version from public.figures_packs
   where church_id = v_church and period = v_month;
  if v_version > 100 then
    raise exception 'This month has been sent too many times' using errcode = '22023';
  end if;
  v_fig := app.compute_figures(v_church, v_month, s.active_window_months);
  -- Review 94 F5: the checksum covers every column that was sent. Immutability itself rests on
  -- the guard trigger and the revoked write rights; the checksum makes any change visible.
  insert into public.figures_packs (church_id, network_id, period, version, figures, active_window_months,
                                    small_number_threshold, checksum, submitted_by)
  values (v_church, v_net, v_month, v_version, v_fig, s.active_window_months, s.small_number_threshold,
          md5(concat_ws('|', v_church, v_net, v_month, v_version, v_fig::text, s.active_window_months,
                        s.small_number_threshold, (select auth.uid()))),
          (select auth.uid()))
  returning id into v_id;
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, (select auth.uid()), 'figures_pack_sent', 'figures_packs', v_id,
          jsonb_build_object('period', v_month, 'version', v_version,
                             'interim_resident_pastor', app.is_interim_resident_pastor()));
  perform app.network_audit(v_net, 'figures_pack_received', 'figures_packs', v_id,
    jsonb_build_object('church', v_church, 'period', v_month, 'version', v_version));
  return v_id;
end $$;
revoke all on function public.submit_figures_pack(date) from public, anon;
grant execute on function public.submit_figures_pack(date) to authenticated;

-- What the network reads: the latest version of each church's pack per month, small numbers
-- hidden (null, with the threshold given so the screen can say "fewer than N").
create or replace function public.network_figures(p_from date, p_to date)
returns table (church_id uuid, church_name text, period date, version smallint, submitted_at timestamptz,
               submitted_by_name text, active_window_months smallint, small_number_threshold smallint, figures jsonb,
               church_is_live boolean)
language sql stable security definer set search_path = ''
as $$
  with s as (select * from app.network_settings_of(app.current_network_id())),
  latest as (
    select distinct on (f.church_id, f.period) f.*
    from public.figures_packs f
    -- Review 94 F1: the Network Pastor and portfolio holders read figures; the Network Admin
    -- (set-up only, migration 65) does not, unless they also hold one of those roles.
    where (app.has_network_role('network_pastor') or app.has_network_role('network_portfolio'))
      and f.network_id = app.current_network_id()
      and f.period between date_trunc('month', p_from)::date and date_trunc('month', p_to)::date
      and p_to - p_from <= 800                                -- at most about two years at once
    order by f.church_id, f.period, f.version desc)
  , t as (
    -- The threshold for each pack: the larger of the one it was sent with and today's.
    select l.*, greatest(l.small_number_threshold, s.small_number_threshold)::smallint as thr,
           -- Review 94 F2: joined and left are hidden together when either is small, so the
           -- month-on-month change in the total can't be used to work out the hidden one.
           (coalesce((l.figures->>'members_joined')::numeric, 0) between 1 and greatest(l.small_number_threshold, s.small_number_threshold) - 1
            or coalesce((l.figures->>'members_left')::numeric, 0) between 1 and greatest(l.small_number_threshold, s.small_number_threshold) - 1) as pair_small
    from latest l cross join s)
  select l.church_id, c.name, l.period, l.version, l.submitted_at,
         coalesce(u.display_name, nu.display_name), l.active_window_months, l.thr,
         (select jsonb_object_agg(k.key,
                   case when jsonb_typeof(k.value) = 'number' and (k.value)::numeric between 1 and l.thr - 1 then 'null'::jsonb
                        when l.pair_small and k.key in ('members_joined', 'members_left') then 'null'::jsonb
                        else k.value end)
          from jsonb_each(l.figures) k),
         -- Review 94 F6: packs from a church still on sample data are marked, never passed off as real.
         cs.went_live_at is not null
  from t l
  join public.churches c on c.id = l.church_id
  left join public.church_settings cs on cs.church_id = l.church_id
  left join public.app_users u on u.id = l.submitted_by
  left join public.network_users nu on nu.id = l.submitted_by
  order by c.name, l.period
$$;
revoke all on function public.network_figures(date, date) from public, anon;
grant execute on function public.network_figures(date, date) to authenticated;

-- 3. Leaders list for the network: names and roles only --------------------------------
create or replace function public.network_church_leaders()
returns table (church_id uuid, church_name text, user_id uuid, display_name text, role public.app_role,
               team_name text, purpose_name text)
language sql stable security definer set search_path = ''
as $$
  select c.id, c.name, u.id, u.display_name, r.role, un.name, pu.name
  from public.churches c
  join public.app_users u on u.church_id = c.id and u.is_active
  join public.role_assignments r on r.user_id = u.id and r.church_id = c.id and r.is_active
  left join public.units un on un.id = r.unit_id
  left join public.purposes pu on pu.id = r.purpose_id
  where app.is_network_leader() and c.network_id = app.current_network_id()
  order by c.name, u.display_name, r.role
$$;
revoke all on function public.network_church_leaders() from public, anon;
grant execute on function public.network_church_leaders() to authenticated;

-- 4. Is this a network sign-in? ---------------------------------------------------------
-- Answers for the caller only, before the two-step code (so the app knows to ask for it).
-- It gives the caller's own name and roles, nothing about anyone else.
create or replace function public.my_network_status()
returns table (is_network_user boolean, display_name text, network_name text, roles public.network_role[],
               has_two_step boolean, has_church_account boolean)
language sql stable security definer set search_path = ''
as $$
  select nu.id is not null,
         nu.display_name,
         n.name,
         coalesce((select array_agg(distinct r.role order by r.role) from public.network_role_assignments r
                   where r.user_id = nu.id and r.network_id = nu.network_id and r.is_active), '{}'),
         app.session_aal() = 'aal2',
         exists (select 1 from public.app_users u where u.id = (select auth.uid()) and u.is_active)
  from (select 1) x
  left join public.network_users nu on nu.id = (select auth.uid()) and nu.is_active
  left join public.networks n on n.id = nu.network_id
$$;
revoke all on function public.my_network_status() from public, anon;
grant execute on function public.my_network_status() to authenticated;

-- 5. Go-live reset: also empty figures packs (made from test data) ----------------------
-- Re-created whole from migration 59; the only change is 'figures_packs' at the start of the list.
create or replace function app.go_live_reset(p_church uuid, p_actor uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $fn$
declare
  -- Activity tables emptied for this church, in an order the "restrict" links allow
  -- (invitations and issues before projects; goal links before goals). Rows in tables not
  -- named here that hang off these go with them ("on delete cascade").
  v_tables text[] := array[
    -- Migration 74: figures packs sent to the network from test data.
    'figures_packs',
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
