-- =====================================================================================
-- Migration 59 (Paul, 5 Dec 2026): member, team and time-off rules.
--
--   1. Bulk upload of members is the G-Squad Coordinator's alone (public.import_members).
--      Team Leads and the Operations Lead still add members one at a time.
--   2. Team needs through the year: a unit keeps its usual "slots needed a month" and
--      "target team size", and the Operations Lead or G-Squad Coordinator may add SEASONS
--      (whole months, e.g. December to January) that replace them while they run. Spare
--      capacity and the dashboards' target use the month's own figures.
--   3. A time-off proxy comes from the leader's own team: for a Team Lead or Deputy, a leader
--      who leads, deputises in or serves in one of the teams they lead. Senior leaders (and
--      roles with no team) belong to the Leadership team (migration 58), which every leader
--      is in, so their choice is unchanged (the Resident Pastor's proxy is still senior).
--   4. Adding a member to a team needs only their name, email address and a phone number;
--      everything else can be added later. The TECi route (no team) is unchanged: name and
--      stage, email optional, no phones (security review 13, S04).
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- 1. Bulk upload: G-Squad Coordinator only. Re-created whole from migration 23; the only
--    change is the role check at the top.
-- -------------------------------------------------------------------------------------
create or replace function public.import_members(p_rows jsonb, p_skip_existing boolean default false)
returns jsonb
language plpgsql volatile security invoker set search_path = ''
as $$
declare
  r jsonb;
  i int := 0;
  v_errors jsonb := '[]'::jsonb;
  v_added int := 0;
  v_skipped int := 0;
  v_row int;
  v_id uuid;
begin
  -- Migration 59 (Paul, 5 Dec 2026): bulk upload is the G-Squad Coordinator's alone. Checked
  -- first, before any row is read, so nobody else learns anything about the rows they sent.
  -- (A proxy covering the Coordinator does not gain it: acting is for decisions only.)
  if not app.has_role('gsquad_coordinator') then
    raise exception 'Only the G-Squad Coordinator uploads members in bulk' using errcode = '42501';
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then
    raise exception 'There are no members to import' using errcode = '22023';
  end if;
  if jsonb_array_length(p_rows) > 500 then
    raise exception 'Upload at most 500 members at a time' using errcode = '22023';
  end if;

  for r in select value from jsonb_array_elements(p_rows) loop
    i := i + 1;
    -- SECURITY REVIEW 14 (T03): the spreadsheet row number is worked out here, outside the
    -- exception handler. It used to be cast inside the handler, where an error is not caught:
    -- a "row" of 2.5 or 1e12 aborted the whole call with a bare cast error instead of the row
    -- list. Anything that is not a whole number from 1 to 1,048,576 (Excel's last row) falls
    -- back to the position in the list.
    -- (Nested CASE, because AND does not promise to test the type before the cast.)
    v_row := coalesce(
      case when jsonb_typeof(r) = 'object' and jsonb_typeof(r->'row') = 'number' then
        case when (r->>'row')::numeric between 1 and 1048576
                  and (r->>'row')::numeric = trunc((r->>'row')::numeric)
             then (r->>'row')::numeric::int end
      end, i);
    begin
      if jsonb_typeof(r) <> 'object' or nullif(r->>'unit_id', '') is null then
        raise exception 'Choose the unit they are joining' using errcode = '22023';
      end if;
      v_id := public.create_member(
        r->'person',
        (r->>'unit_id')::uuid,
        nullif(r->>'church_role_id', '')::uuid,
        false,
        nullif(r->>'leadership_stage_id', '')::uuid,
        case when jsonb_typeof(r->'faith') = 'object' then r->'faith' end);
      -- SECURITY REVIEW 14 (T01): people and memberships have no audit trigger, so a bulk upload
      -- of up to 500 people left no trace in audit_log beyond people.created_by (faith writes
      -- were audited by their own trigger). One row per person added: who, when, which record
      -- and which unit; no personal data. Undone with the rest if the upload fails.
      perform app.audit('import_member', 'people', v_id,
                        jsonb_build_object('unit_id', r->>'unit_id', 'row', v_row));
      v_added := v_added + 1;
    exception when others then
      -- "Already recorded" (same email) is skipped when asked; create_member raises it without
      -- saying who, so this tells the caller nothing a single add wouldn't.
      if p_skip_existing and sqlstate = 'P0001' and sqlerrm = 'A member with that email address is already recorded' then
        v_skipped := v_skipped + 1;
      else
        v_errors := v_errors || jsonb_build_object(
          'row', v_row,
          'message', left(sqlerrm, 300));
      end if;
    end;
  end loop;

  if jsonb_array_length(v_errors) > 0 then
    -- Raising undoes every row already added in this call: all or nothing.
    raise exception 'Nothing was imported: % row(s) need fixing', jsonb_array_length(v_errors)
      using errcode = '22023', detail = v_errors::text, hint = 'import_rows';
  end if;
  return jsonb_build_object('added', v_added, 'skipped', v_skipped);
end $$;

-- -------------------------------------------------------------------------------------
-- 4. Adding a member: name, email and phone first. create_member re-created whole from
--    migration 25; the only change is the two checks after the record is read. Bulk upload
--    goes through create_member, so each uploaded row needs them too.
-- -------------------------------------------------------------------------------------
create or replace function public.create_member(
  p_person jsonb,
  p_unit uuid,
  p_church_role uuid default null,
  p_is_team_leader boolean default false,
  p_leadership_stage uuid default null,
  p_faith jsonb default null)
returns uuid
language plpgsql volatile security invoker set search_path = ''
as $$
declare
  -- The id is made here, not returned by INSERT ... RETURNING, which people_read refuses.
  v_id uuid := gen_random_uuid();
  r public.people;
begin
  r := jsonb_populate_record(null::public.people, coalesce(p_person, '{}'::jsonb));
  -- Migration 59 (Paul, 5 Dec 2026): a member joining a team is added with their name, email
  -- address and a phone number first; everything else can be added later. (The TECi route,
  -- with no team, is unchanged: name and stage, email optional, and no phones, which security
  -- review 13, S04 keeps off that route.)
  if p_unit is not null then
    if nullif(btrim(coalesce(r.email, '')), '') is null then
      raise exception 'Give their email address' using errcode = '22023';
    end if;
    if cardinality(app.clean_list(r.phones, false)) = 0 then
      raise exception 'Give their phone number' using errcode = '22023';
    end if;
  end if;
  if p_unit is null then
    if not app.has_any_role(array['teci_coordinator','operations_lead']::public.app_role[]) then
      raise exception 'Choose the unit they are joining' using errcode = '22023';
    end if;
    if r.teci_stage_id is null then
      raise exception 'Choose the TECi stage they have completed' using errcode = '22023';
    end if;
  end if;

  begin
    insert into public.people (id, first_name, other_names, surname, email, area,
        birth_day, birth_month, marital_status, anniversary_day, anniversary_month,
        date_joined, date_left, status, teci_stage_id, teci_verified_at, greatness_community_id,
        newsletter_subscribed, celebration_opt_in, phones, other_emails)
    values (v_id, r.first_name, r.other_names, r.surname,
        -- Same normalisation as the unique index people_email_unique (lower(email)).
        nullif(lower(btrim(r.email)), ''), r.area,
        r.birth_day, r.birth_month, r.marital_status,
        -- An anniversary is kept only for married members (data minimisation).
        case when r.marital_status = 'married' then r.anniversary_day end,
        case when r.marital_status = 'married' then r.anniversary_month end,
        coalesce(r.date_joined, current_date), r.date_left,
        -- left_consistent: a leaving date means "left".
        case when r.date_left is not null then 'left'::public.person_status
             else coalesce(nullif(r.status, 'left'), 'active') end,
        -- people_guard keeps a verification only from the TECi Coordinator, stamped now.
        r.teci_stage_id, r.teci_verified_at, r.greatness_community_id,
        coalesce(r.newsletter_subscribed, true), coalesce(r.celebration_opt_in, false),
        -- Migration 25: up to 3 phone numbers and 2 more email addresses, trimmed (emails in
        -- lower case); empty entries dropped. The table's checks decide what is valid.
        -- SECURITY REVIEW 16 (V05): repeats dropped, and the main email left out of the others.
        app.clean_list(r.phones, false),
        array_remove(app.clean_list(r.other_emails, true), nullif(lower(btrim(r.email)), '')));
  exception when unique_violation then
    raise exception 'A member with that email address is already recorded' using errcode = 'P0001';
  end;

  if p_unit is not null then
    insert into public.unit_memberships (person_id, unit_id, church_role_id, leadership_stage_id)
    values (v_id, p_unit, p_church_role, p_leadership_stage);
  end if;

  -- Faith fields only through the logged function (it checks access and audits the write).
  if p_faith is not null then
    perform public.set_person_faith(v_id,
      (p_faith->>'salvation_date')::date,
      coalesce((p_faith->>'water_baptism')::boolean, false),       (p_faith->>'water_baptism_date')::date,
      coalesce((p_faith->>'holy_spirit_baptism')::boolean, false), (p_faith->>'holy_spirit_baptism_date')::date,
      coalesce((p_faith->>'speaks_in_tongues')::boolean, false),   (p_faith->>'speaks_in_tongues_date')::date);
  end if;
  return v_id;
end $$;

-- -------------------------------------------------------------------------------------
-- 2. Team needs through the year (seasons).
-- -------------------------------------------------------------------------------------
-- A season is whole months: starts_month and ends_month are the first day of their month,
-- and the season covers every month from one to the other, both included.
create table public.unit_need_seasons (
  id               uuid primary key default gen_random_uuid(),
  church_id        uuid not null default app.current_church_id() references public.churches(id) on delete restrict,
  unit_id          uuid not null,
  -- A short name the screens show, e.g. "Christmas" or "Summer holidays".
  label            text not null check (char_length(btrim(label)) between 1 and 60),
  starts_month     date not null check (starts_month = date_trunc('month', starts_month)::date),
  ends_month       date not null check (ends_month = date_trunc('month', ends_month)::date),
  -- Replaces the unit's regular_monthly_need in these months (same limits as the unit form).
  monthly_need     smallint not null check (monthly_need between 0 and 500),
  -- Replaces the unit's target_headcount in these months; empty keeps the usual target.
  target_headcount smallint check (target_headcount between 0 and 500),
  created_by       uuid default auth.uid() references public.app_users(id) on delete set null,
  created_at       timestamptz not null default now(),
  -- At most a year: a need that lasts longer is the team's usual need, kept on the unit.
  check (ends_month >= starts_month and ends_month < (starts_month + interval '12 months')::date),
  foreign key (church_id, unit_id) references public.units (church_id, id) on delete cascade,
  -- One season at a time for a team: overlapping seasons would leave the month's figure unclear.
  -- SECURITY REVIEW 67 (Y03): church first, so a clash can never be with another church's team.
  constraint unit_need_seasons_no_overlap exclude using gist (
    church_id with =, unit_id with =, daterange(starts_month, ends_month, '[]') with &&)
);
comment on table public.unit_need_seasons is
  'Migration 59: months in which a team needs a different number of slots, or a different team size.';
create index unit_need_seasons_unit on public.unit_need_seasons (unit_id, starts_month);

alter table public.unit_need_seasons enable row level security;
-- K01: Supabase grants every right on new tables; grant only what the policies cover.
revoke all on public.unit_need_seasons from public, anon, authenticated;
grant select, insert, update, delete on public.unit_need_seasons to authenticated;
-- Read like units themselves: every signed-in leader of the church (no personal data).
create policy unit_need_seasons_read on public.unit_need_seasons for select to authenticated
  using (church_id = (select app.current_church_id()));
-- Kept by those who keep the units form (units_write, migration 18).
create policy unit_need_seasons_write on public.unit_need_seasons for all to authenticated
  using (church_id = (select app.current_church_id())
         and (select app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])))
  with check (church_id = (select app.current_church_id())
         and (select app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])));
create trigger unit_need_seasons_audit after insert or update or delete on public.unit_need_seasons
  for each row execute function app.audit_row_change();

-- The Leadership team is not a serving team (migration 58): it has no slots, so no seasons.
-- The creator is stamped by the database, never sent by the screen.
create or replace function app.unit_need_seasons_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_leadership_unit(new.unit_id) then
    raise exception 'The Leadership team has no slots to plan' using errcode = '22023';
  end if;
  if tg_op = 'INSERT' then
    new.created_by := (select auth.uid());
    new.created_at := now();
  else
    new.created_by := old.created_by;
    new.created_at := old.created_at;
    new.church_id := old.church_id;
  end if;
  new.label := btrim(new.label);
  return new;
end $$;
revoke all on function app.unit_need_seasons_guard() from public, anon, authenticated;
create trigger unit_need_seasons_guard before insert or update on public.unit_need_seasons
  for each row execute function app.unit_need_seasons_guard();

-- A team's slots needed in the month holding p_month: the season's figure, else the usual.
create or replace function app.unit_monthly_need(p_unit uuid, p_month date) returns smallint
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select s.monthly_need from public.unit_need_seasons s
      where s.unit_id = p_unit and date_trunc('month', p_month)::date between s.starts_month and s.ends_month),
    (select u.regular_monthly_need from public.units u where u.id = p_unit))
$$;
-- A team's target size in the month holding p_month: the season's, else the usual (may be empty).
create or replace function app.unit_target_headcount(p_unit uuid, p_month date) returns smallint
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select s.target_headcount from public.unit_need_seasons s
      where s.unit_id = p_unit and date_trunc('month', p_month)::date between s.starts_month and s.ends_month),
    (select u.target_headcount from public.units u where u.id = p_unit))
$$;
-- Both read only what every leader may read already (units and seasons); used inside the
-- dashboard and capacity functions, so not offered to callers directly.
revoke all on function app.unit_monthly_need(uuid, date), app.unit_target_headcount(uuid, date) from public, anon, authenticated;

-- Spare capacity, re-created whole from migration 58: the month's own need.
CREATE OR REPLACE FUNCTION app.unit_capacity(p_unit uuid, p_month date, p_exclude_project uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with bounds as (
    select date_trunc('month', p_month)::date as m_start,
           (date_trunc('month', p_month) + interval '1 month - 1 day')::date as m_end
  ),
  members as (
    select m.person_id
    from public.unit_memberships m
    join public.people p on p.id = m.person_id
    cross join bounds b
    where m.unit_id = p_unit and m.status = 'active' and p.status = 'active'
      and m.joined_on <= b.m_end
  ),
  offers as (
    select mb.person_id,
           app.personal_limit(mb.person_id)::numeric
             / greatest(1, (select count(*) from public.unit_memberships x
                            where x.person_id = mb.person_id and x.status = 'active'
                              and not app.is_leadership_unit(x.unit_id)))   -- Review 62 (Z03)
             * (1 - coalesce((
                  select sum(least(h.ends_on, b.m_end) - greatest(h.starts_on, b.m_start) + 1)
                  from public.holidays h
                  where h.person_id = mb.person_id and h.starts_on <= b.m_end and h.ends_on >= b.m_start
                ), 0)::numeric / (b.m_end - b.m_start + 1)) as offer
    from members mb, bounds b
  ),
  demand as (
    select coalesce(sum(d.slots_needed), 0) as slots
    from public.team_demand d
    join public.projects pr on pr.id = d.project_id, bounds b
    where d.unit_id = p_unit
      and d.on_date between b.m_start and b.m_end
      and pr.status in ('submitted', 'approved', 'in_progress')
      and (p_exclude_project is null or pr.id <> p_exclude_project)
  )
  select round(coalesce((select sum(offer) from offers), 0)
               -- Migration 59: the month's own need (a season's, when one covers this month).
               - app.unit_monthly_need(p_unit, p_month)
               - (select slots from demand), 1)
$function$;

-- SECURITY REVIEW 67 (Y02): unit_capacity answered for any unit id, another church's included
-- (built from members' holiday days and now seasons). Only definer functions call it
-- (capacity_calendar, volunteer_shortfalls, app.project_shortfall), so callers lose EXECUTE.
revoke all on function app.unit_capacity(uuid, date, uuid) from public, anon, authenticated;

-- Dashboards, re-created whole from migrations 28 and 58: this month's target.
CREATE OR REPLACE FUNCTION public.unit_dashboard(p_unit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_church uuid := app.current_church_id();
  v_today date := (now() at time zone 'Europe/London')::date;
  v_q date := date_trunc('quarter', v_today)::date;
  v jsonb;
begin
  if not exists (select 1 from public.units u where u.id = p_unit and u.church_id = v_church)
     or not app.can_view_unit(p_unit) then
    raise exception 'Not allowed to view this unit' using errcode = '42501';
  end if;

  with team as (   -- live members of this unit who are current G-Squad members
    select m.person_id, m.leadership_stage_id, p.status, app.engagement_of(p.id) as eng
    from public.unit_memberships m
    join public.people p on p.id = m.person_id
    where m.unit_id = p_unit and m.status <> 'ended' and p.status <> 'left' and p.anonymised_at is null
  )
  select jsonb_build_object(
    'as_of', v_today,
    'headcount', (select count(*) from team),
    -- Migration 59: this month's target (a season's, when one covers this month).
    'target', app.unit_target_headcount(p_unit, v_today),
    'engagement', jsonb_build_object(
        'active',     (select count(*) from team where eng = 'active'),
        'occasional', (select count(*) from team where eng = 'occasional'),
        'new',        (select count(*) from team where eng = 'new'),
        'inactive',   (select count(*) from team where eng = 'inactive'),
        'paused',     (select count(*) from team where eng = 'paused')),
    'open_8_weeks', app.unit_open_slots(p_unit, v_today, v_today + 56),
    'one_to_ones_quarter', app.one_to_ones_seen(p_unit, v_q),
    'one_to_ones_visible', app.one_to_ones_seen(p_unit, v_q) is not null,
    'checkins_open', (select count(*) from public.checkin_flags f join team t on t.person_id = f.person_id where f.status = 'open'),
    -- Leadership pipeline: how many are at each stage (counts, in the stages' own order).
    'pipeline', coalesce((
        select jsonb_agg(jsonb_build_object('stage', ls.name, 'count',
                 (select count(*) from team t where t.leadership_stage_id = ls.id)) order by ls.sort_order)
        from public.leadership_stages ls where ls.church_id = v_church), '[]'::jsonb),
    -- Per-member serving figures. Names are not included: the screen joins them from people,
    -- which row-level security already limits to what the caller may see.
    'members', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'person_id', t.person_id,
                 'engagement', t.eng,
                 'slots_this_month', app.slots_in_month(t.person_id, v_today),
                 'slot_limit', app.personal_limit(t.person_id),
                 -- Migration 28: the limit is now counted in hours across all serving.
                 'hours_this_month', app.hours_in_month(t.person_id, v_today),
                 'hours_limit', app.hours_limit(t.person_id),
                 'holiday_from', h.starts_on, 'holiday_to', h.ends_on,
                 'last_one_to_one', (select max(o.held_on) from public.one_to_ones o
                                     where o.person_id = t.person_id and o.unit_id = p_unit
                                       and app.can_read_one_to_one(o.unit_id, o.lead_user_id))))
        from team t
        left join lateral (   -- current or next holiday
          select hh.starts_on, hh.ends_on from public.holidays hh
          where hh.person_id = t.person_id and hh.ends_on >= v_today
          order by hh.starts_on limit 1) h on true), '[]'::jsonb)
  ) into v;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION public.church_dashboard()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_church uuid := app.current_church_id();
  v_today date := (now() at time zone 'Europe/London')::date;
  v_q date := date_trunc('quarter', v_today)::date;
  v jsonb;
begin
  -- The leadership group and the roles that plan across the church (app.is_dashboard_reader).
  if v_church is null or not app.is_dashboard_reader() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;

  with ppl as (   -- current G-Squad members (not left, not anonymised)
    select p.id, p.status, app.engagement_of(p.id) as eng
    from public.people p
    where p.church_id = v_church and p.status <> 'left' and p.anonymised_at is null
  ),
  live as (       -- their live memberships in active units
    select m.person_id, m.unit_id
    from public.unit_memberships m
    join ppl on ppl.id = m.person_id
    join public.units u on u.id = m.unit_id and u.is_active and not u.is_leadership   -- Migration 58: serving teams only
    where m.status <> 'ended'
  ),
  next_grid as (
    select g.id, g.service_date, g.status, g.version, g.project_id
    from public.service_grids g
    where g.church_id = v_church and g.is_sunday and g.service_date >= v_today
    order by g.service_date limit 1
  )
  select jsonb_build_object(
    'as_of', v_today,
    'volunteers', (select count(*) from ppl),
    'team_places', (select count(*) from live),
    'multi_unit', (select count(*) from (select person_id from live group by person_id having count(*) >= 2) x),
    'units', (select count(*) from public.units u where u.church_id = v_church and u.is_active and not u.is_leadership),
    'purposes', (select count(*) from public.purposes pu where pu.church_id = v_church),
    'engagement', jsonb_build_object(
        'active',     (select count(*) from ppl where eng = 'active'),
        'occasional', (select count(*) from ppl where eng = 'occasional'),
        'new',        (select count(*) from ppl where eng = 'new'),
        'inactive',   (select count(*) from ppl where eng = 'inactive'),
        'paused',     (select count(*) from ppl where eng = 'paused')),
    'over_limit', (select count(*) from ppl where ppl.status = 'active'
                   and app.hours_in_month(ppl.id, v_today) > app.hours_limit(ppl.id)),   -- migration 28: by hours
    -- SECURITY REVIEW 12 (R03): current members only, like every other figure here.
    'checkins_open', (select count(*) from public.checkin_flags f join ppl on ppl.id = f.person_id where f.status = 'open'),
    'inputs_outstanding', (select count(*) from public.project_inputs i where i.church_id = v_church and i.status <> 'received'),
    'inputs_overdue', (select count(*) from public.project_inputs i
                       where i.church_id = v_church and i.status <> 'received' and i.due_on < v_today),
    'units_table', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'unit_id', u.id, 'name', u.name, 'purpose', pu.name,
                 'headcount', (select count(*) from live where live.unit_id = u.id),
                 'target', app.unit_target_headcount(u.id, v_today),   -- migration 59: this month's
                 'active', (select count(*) from live join ppl on ppl.id = live.person_id
                            where live.unit_id = u.id and ppl.eng = 'active'),
                 'open_8_weeks', app.unit_open_slots(u.id, v_today, v_today + 56),
                 'one_to_ones_quarter', app.one_to_ones_seen(u.id, v_q))
               order by u.name)
        from public.units u left join public.purposes pu on pu.id = u.purpose_id
        where u.church_id = v_church and u.is_active and not u.is_leadership), '[]'::jsonb),
    'next_sunday', (select jsonb_build_object(
                      'grid_id', ng.id, 'service_date', ng.service_date, 'status', ng.status, 'version', ng.version,
                      'units_needed', (select count(distinct td.unit_id) from public.team_demand td where td.project_id = ng.project_id),
                      'open_slots', (select coalesce(sum(app.unit_open_slots(x.unit_id, ng.service_date, ng.service_date)), 0)
                                     from (select distinct td.unit_id from public.team_demand td where td.project_id = ng.project_id) x))
                    from next_grid ng)
  ) into v;
  return v;
end $function$;


-- -------------------------------------------------------------------------------------
-- 3. Time-off proxy from the leader's own team.
-- -------------------------------------------------------------------------------------
-- The teams whose leaders, deputies and members may cover p_user: the units they lead or
-- deputise in. Empty (null) for a senior leader or a role with no team: their team is the
-- Leadership team, which every leader is in (migration 58), so any leader with a role.
create or replace function app.proxy_team_units(p_user uuid) returns uuid[]
language sql stable security definer set search_path = ''
as $$
  select case
    when exists (select 1 from public.role_assignments ra where ra.user_id = p_user and ra.is_active
                   and ra.role in ('resident_pastor','purpose_head','operations_lead','gsquad_coordinator','pastoral_lead'))
      then null
    else (select array_agg(distinct ra.unit_id) from public.role_assignments ra
           where ra.user_id = p_user and ra.is_active and ra.unit_id is not null
             and ra.role in ('unit_lead','deputy_unit_lead'))
  end
$$;
-- Is p_proxy from one of these teams? They lead or deputise in one, or their own member record
-- (the login's linked member, migration 52) serves in one now.
create or replace function app.is_from_team(p_units uuid[], p_proxy uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_units is null
    or exists (select 1 from public.role_assignments ra
                where ra.user_id = p_proxy and ra.is_active and ra.unit_id = any (p_units)
                  and ra.role in ('unit_lead','deputy_unit_lead'))
    -- SECURITY REVIEW 67 (Y05): an active member of an active team only.
    or exists (select 1 from public.app_users u
                 join public.unit_memberships m on m.person_id = u.person_id and m.status = 'active'
                 join public.people pp on pp.id = u.person_id and pp.status = 'active' and pp.anonymised_at is null
                 join public.units un on un.id = m.unit_id and un.is_active
                where u.id = p_proxy and m.unit_id = any (p_units))
$$;
revoke all on function app.proxy_team_units(uuid), app.is_from_team(uuid[], uuid) from public, anon, authenticated;

-- request_absence, re-created whole from migration 50; the only change is the team check
-- after P08.
create or replace function public.request_absence(p_starts date, p_ends date, p_proxy uuid)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_me uuid := (select auth.uid());
  r record;
  v_id uuid;
begin
  if not exists (select 1 from public.app_users where id = v_me and church_id = v_church and is_active) then
    raise exception 'Sign in as a leader to book time off' using errcode = '42501';
  end if;
  if p_starts is null or p_ends is null or p_ends < p_starts then
    raise exception 'Give a first and last day, the last on or after the first' using errcode = '22023';
  end if;
  if p_starts < app.london_today() then
    raise exception 'Time off cannot start in the past' using errcode = '22023';
  end if;
  if p_ends - p_starts > 90 then
    raise exception 'Book at most 91 days at a time' using errcode = '22023';
  end if;
  if p_proxy is null or p_proxy = v_me
     or not exists (select 1 from public.app_users where id = p_proxy and church_id = v_church and is_active) then
    raise exception 'Choose another leader as your proxy' using errcode = '22023';
  end if;
  select * into r from app.absence_route(v_me);
  if r.approver_role is null then
    raise exception 'Only leaders with a role book time off here' using errcode = '42501';
  end if;
  -- P08: the proxy must be a leader with a role; for the Resident Pastor, a senior one.
  if not exists (select 1 from public.role_assignments ra where ra.user_id = p_proxy and ra.is_active
                 and (r.approver_role <> 'none'
                      or ra.role in ('purpose_head','operations_lead','gsquad_coordinator','pastoral_lead'))) then
    raise exception '%', case when r.approver_role = 'none'
      then 'Choose a Purpose Head, the Operations Lead, the G-Squad Coordinator or the Pastoral Lead as proxy'
      else 'Choose a leader who holds a role as your proxy' end using errcode = '22023';
  end if;
  -- Migration 59 (Paul, 5 Dec 2026): the proxy comes from the leader's own team. For a Team
  -- Lead or Deputy, someone who leads, deputises in or serves in a team they lead; for senior
  -- leaders and roles with no team, the Leadership team (any leader with a role, above).
  if not app.is_from_team(app.proxy_team_units(v_me), p_proxy) then
    raise exception 'Choose someone from your own team as your proxy (your Deputy, your Team Lead, or a team member who signs in as a leader)'
      using errcode = '22023';
  end if;
  begin
    insert into public.absences (church_id, user_id, starts_on, ends_on, proxy_user_id, status,
                                 approver_role, approver_purpose_ids, approver_unit_ids, decided_by, decided_at, handed_roles)
    values (v_church, v_me, p_starts, p_ends, p_proxy,
            case when r.approver_role = 'none' then 'approved' else 'pending' end,
            r.approver_role, r.purpose_ids, r.unit_ids,
            case when r.approver_role = 'none' then v_me end,
            case when r.approver_role = 'none' then now() end,
            case when r.approver_role = 'none' then app.absence_snapshot(v_me) else '[]'::jsonb end)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'You already have time off booked for some of these days' using errcode = '23P01';
  end;
  if r.approver_role = 'none' then perform app.absence_holiday(v_id); end if;
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, v_me, 'absence_requested', 'absences', v_id,
          jsonb_build_object('starts_on', p_starts, 'ends_on', p_ends, 'route', r.approver_role, 'proxy', p_proxy,
                             'holiday', (select holiday_id from public.absences where id = v_id)));
  return v_id;
end $$;

-- The proxy choices, re-created whole from migration 51: only the caller's own team, and a
-- Deputy's Team Lead suggested first (the column keeps its name for the screen).
create or replace function public.absence_proxy_options()
returns table (user_id uuid, display_name text, is_my_deputy boolean)
language sql stable security definer set search_path = ''
as $$
  select u.id, u.display_name,
    exists (select 1 from public.role_assignments mine join public.role_assignments dep
              on dep.unit_id = mine.unit_id and dep.role = 'deputy_unit_lead' and dep.is_active
            where mine.user_id = (select auth.uid()) and mine.role = 'unit_lead' and mine.is_active and dep.user_id = u.id)
    -- Migration 59: for a Deputy Team Lead, their own Team Lead is suggested first.
    or exists (select 1 from public.role_assignments mine join public.role_assignments tl
                 on tl.unit_id = mine.unit_id and tl.role = 'unit_lead' and tl.is_active
               where mine.user_id = (select auth.uid()) and mine.role = 'deputy_unit_lead' and mine.is_active
                 and tl.user_id = u.id
                 and not exists (select 1 from public.role_assignments x where x.user_id = (select auth.uid())
                                   and x.is_active and x.role = 'unit_lead'))
    -- Migration 51: for the Resident Pastor, the Operations Lead (Deputy Resident Pastor).
    or (app.has_role('resident_pastor')
        and exists (select 1 from public.role_assignments ra where ra.user_id = u.id and ra.is_active and ra.role = 'operations_lead'))
  from public.app_users u
  where u.church_id = app.current_church_id() and u.is_active and u.id <> (select auth.uid())
    and exists (select 1 from public.role_assignments ra where ra.user_id = u.id and ra.is_active)
    and exists (select 1 from public.app_users me where me.id = (select auth.uid()) and me.is_active)
    -- Migration 59: only people from the caller's own team (request_absence checks again).
    and app.is_from_team(app.proxy_team_units((select auth.uid())), u.id)
  order by 3 desc, 2
$$;

-- Who decides time off, re-created whole from migration 51: P02 (nobody decides time off naming
-- them as proxy) now has one exception, a Team Lead deciding their own Deputy's time off.
create or replace function app.can_decide_absence(p_id uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  -- P02: never one's own, never time off naming the caller as proxy, and a proxy's acting
  -- rights do not decide time off. P10: not after it has ended.
  select coalesce((
    select a.user_id <> (select auth.uid())
       -- Migration 59: a Deputy's proxy now comes from their own team, which is usually their
       -- Team Lead, who also decides their time off. That one case is allowed: the Team Lead
       -- gains nothing by covering (a Deputy's decisions are a part of their own).
       -- SECURITY REVIEW 67 (Y04): only the Deputy's own Team Lead, not any other decider.
       and (a.proxy_user_id is distinct from (select auth.uid())
            or (a.approver_role = 'unit_lead' and exists (select 1 from unnest(a.approver_unit_ids) u where app.is_unit_lead_of(u))))
       and a.status = 'pending' and a.ends_on >= app.london_today() and (
         app.has_role('resident_pastor')
      -- Migration 51: the Operations Lead is the Deputy Resident Pastor, and decides what would
      -- go to the Resident Pastor while the Resident Pastor is away.
      -- Q09: never for another Operations Lead's time off.
      or (a.approver_role = 'resident_pastor' and app.has_role('operations_lead') and app.resident_pastor_away()
          and not exists (select 1 from public.role_assignments x where x.user_id = a.user_id and x.is_active and x.role = 'operations_lead'))
      or (a.approver_role = 'gsquad_coordinator' and app.has_role('gsquad_coordinator'))
      or (a.approver_role = 'purpose_head' and exists (select 1 from unnest(a.approver_purpose_ids) p where app.is_purpose_head_of(p)))
      or (a.approver_role = 'unit_lead' and exists (select 1 from unnest(a.approver_unit_ids) u where app.is_unit_lead_of(u)))
    )
    from public.absences a where a.id = p_id and a.church_id = app.current_church_id()), false)
$$;
