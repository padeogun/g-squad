-- =====================================================================================
-- Migration 88: no inactive members or automatic check-ins before the app is in use
--
-- Paul (27 Dec 2026): "I paused a member, but the dashboard shows 1 more person as inactive,
-- this is not true" and "There shouldn't also be check in data yet as the app has not gone live".
--
-- Why it happened: "inactive" means joined over 90 days ago with no serving recorded in the last
-- 12 weeks. Before the hand-over no rota has been kept here, so everyone with an older joining
-- date looked inactive, and the nightly job raised check-ins about members on the same empty record.
--   1. A new value, "unmeasured": no serving recorded, but the rota has not yet been kept here for
--      the full inactive_after_weeks since the hand-over. It says nothing about the member.
--   2. Both dashboards count it apart from "inactive".
--   3. The nightly job raises nothing for a church between its go-live reset and its hand-over.
--   4. Check-ins that job already raised in that window are deleted. Any raised by a person stay.
--      Members who pass their first 90 days before the hand-over get no check-in for it later.
-- A church that has not run its go-live reset (sample data, tests) works as before.
-- =====================================================================================

-- 1. Engagement (from migration 6; only the "unmeasured" branch is new) ------------------
create or replace view public.v_engagement with (security_invoker = true) as
select p.id as person_id,
       p.church_id,
       case
         when p.status = 'left'   then 'left'
         when p.status = 'paused' then 'paused'
         when p.date_joined > current_date - s.new_volunteer_days then 'new'
         when (select count(*) from public.assignments a
               where a.person_id = p.id and a.status = 'served'
                 and a.serve_date > current_date - (s.active_window_weeks * 7)) >= s.active_min_serves then 'active'
         when not exists (select 1 from public.assignments a
                          where a.person_id = p.id and a.status = 'served'
                            and a.serve_date > current_date - (s.inactive_after_weeks * 7))
           then case when s.went_live_at is not null
                      and (s.handed_over_at is null
                           or s.handed_over_at > now() - make_interval(weeks => s.inactive_after_weeks::int))
                     then 'unmeasured' else 'inactive' end
         else 'occasional'
       end as engagement,
       (select max(a.serve_date) from public.assignments a
        where a.person_id = p.id and a.status = 'served') as last_served
from public.people p
join public.church_settings s on s.church_id = p.church_id;

-- 2. Dashboards: re-created whole; only the "unmeasured" count is new ---------------------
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
        'paused',     (select count(*) from ppl where eng = 'paused'),
        -- Migration 88: not judged yet, as the rota has not been kept here long enough.
        'unmeasured', (select count(*) from ppl where eng = 'unmeasured')),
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
                 'target', app.unit_target_headcount(u.id, v_today),   -- migration 60: this month's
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
    -- Migration 60: this month's target (its own value, else the usual).
    'target', app.unit_target_headcount(p_unit, v_today),
    'engagement', jsonb_build_object(
        'active',     (select count(*) from team where eng = 'active'),
        'occasional', (select count(*) from team where eng = 'occasional'),
        'new',        (select count(*) from team where eng = 'new'),
        'inactive',   (select count(*) from team where eng = 'inactive'),
        'paused',     (select count(*) from team where eng = 'paused'),
        -- Migration 88: not judged yet, as the rota has not been kept here long enough.
        'unmeasured', (select count(*) from team where eng = 'unmeasured')),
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

-- 3. The nightly check-ins (from migration 58; only the set-up window test is new) ---------
CREATE OR REPLACE FUNCTION app.raise_automatic_flags()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_count int := 0; v_rows int;
begin
  -- Inactive volunteers.
  insert into public.checkin_flags (church_id, person_id, source, raised_by)
  select e.church_id, e.person_id, 'inactive', null
  from public.v_engagement e where e.engagement = 'inactive'
    and not app.in_setup_window(e.church_id)   -- Migration 88: none before the hand-over
  on conflict do nothing;
  get diagnostics v_rows = row_count; v_count := v_count + v_rows;

  -- New volunteers reaching 90 days (or the church's setting), flagged once.
  insert into public.checkin_flags (church_id, person_id, source, raised_by)
  select p.church_id, p.id, 'new_90_days', null
  from public.people p join public.church_settings s on s.church_id = p.church_id
  where p.status = 'active' and not app.in_setup_window(p.church_id)   -- Migration 88
    and p.date_joined between current_date - (s.new_volunteer_days + 6) and current_date - s.new_volunteer_days
    and not exists (select 1 from public.checkin_flags f where f.person_id = p.id and f.source = 'new_90_days')
  on conflict do nothing;
  get diagnostics v_rows = row_count; v_count := v_count + v_rows;

  -- Serving in more units than the church allows.
  insert into public.checkin_flags (church_id, person_id, source, raised_by)
  select p.church_id, p.id, 'many_units', null
  from public.people p join public.church_settings s on s.church_id = p.church_id
  where p.status = 'active' and not app.in_setup_window(p.church_id)   -- Migration 88
    and (select count(*) from public.unit_memberships m where m.person_id = p.id and m.status = 'active'
           and not app.is_leadership_unit(m.unit_id)) > s.units_before_approval   -- Migration 58
  on conflict do nothing;
  get diagnostics v_rows = row_count; v_count := v_count + v_rows;

  -- Over their limit in each of the last two full months.
  insert into public.checkin_flags (church_id, person_id, source, raised_by)
  select p.church_id, p.id, 'over_limit_two_months', null
  from public.people p
  where p.status = 'active' and not app.in_setup_window(p.church_id)   -- Migration 88
    and app.hours_in_month(p.id, (date_trunc('month', current_date) - interval '1 month')::date) > app.hours_limit(p.id)
    and app.hours_in_month(p.id, (date_trunc('month', current_date) - interval '2 months')::date) > app.hours_limit(p.id)
  on conflict do nothing;
  get diagnostics v_rows = row_count; v_count := v_count + v_rows;

  -- Migration 30 (decision of 25 Oct 2026): leaders holding more leadership at once than the
  -- church allows (Team Lead or Deputy roles, plus live projects they own), when their account
  -- is linked to their G-Squad record. A flag only: their serving limit is unchanged.
  -- SECURITY REVIEW 20 (F02): only on a current G-Squad member (not left, paused or
  -- anonymised), and not again within 90 days of the last such check-in being closed. Before,
  -- a flag closed by the Pastoral Lead ("we have talked") was raised again the next night for
  -- as long as the leader held the same roles, and a flag could be raised on an anonymised record.
  insert into public.checkin_flags (church_id, person_id, source, raised_by)
  select l.church_id, l.person_id, 'leader_load', null
  from app.leader_loads(null) l
  join public.people p on p.id = l.person_id and p.church_id = l.church_id
  where l.over and not app.in_setup_window(l.church_id) and p.status = 'active' and p.anonymised_at is null
    and not exists (select 1 from public.checkin_flags f
                    where f.person_id = l.person_id and f.source = 'leader_load'
                      and (f.status = 'open' or f.closed_at > now() - interval '90 days'))
  on conflict do nothing;
  get diagnostics v_rows = row_count; v_count := v_count + v_rows;

  return v_count;
end $function$;

-- 4. Clear what the job raised during the set-up window -----------------------------------
delete from public.checkin_flags f
where f.raised_by is null and f.source <> 'manual' and f.status = 'open' and app.in_setup_window(f.church_id);
