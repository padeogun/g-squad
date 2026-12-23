-- -------------------------------------------------------------------------------------
-- Migration 78 (Paul, 23 Dec 2026): every leader on the Church Dashboard sees the Four focus
-- areas card. Paul: "Everyone should see the 4 focus cards".
--
-- The dashboard now opens on Health & focus, but Team Leads and Deputy Team Leads were refused
-- the card's figures (migration 33 gave them only to the readers of the monthly report).
-- focus_areas_summary now asks app.is_dashboard_reader(), the same question church_dashboard()
-- asks, so the two can't drift apart. Team Leads and Deputies may ask only for this quarter and
-- last, the two the card offers. Everything else in the function is as migration 34 left
-- it: whole-church counts for a quarter, no names, no member or team breakdown. Roles without
-- the Church Dashboard (newsletter editors, Finance, the TECi Coordinator) are still refused,
-- and the quarterly Maturity report keeps its narrower readers.
-- -------------------------------------------------------------------------------------

create or replace function public.focus_areas_summary(p_quarter date default null)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_q date := date_trunc('quarter', coalesce(p_quarter, (now() at time zone 'Europe/London')::date))::date;
  v_end date := (v_q + interval '3 months')::date;
  v_areas jsonb;
  v_outcomes jsonb;
  v_gsquad jsonb;
begin
  -- Migration 78: everyone who reads the Church Dashboard, Team Leads and Deputies included.
  if v_church is null or not app.is_dashboard_reader() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  -- SECURITY REVIEW 99 (V02): the counts include baptisms, so the leaders added here read only
  -- what the card shows (this quarter and last), not one past quarter after another. The
  -- monthly report's readers keep the whole history, as before.
  if v_q not in (date_trunc('quarter', (now() at time zone 'Europe/London')::date)::date,
                 (date_trunc('quarter', (now() at time zone 'Europe/London')::date) - interval '3 months')::date)
     and not app.has_any_role(array['gsquad_coordinator','resident_pastor','purpose_head',
                                    'operations_lead','pastoral_lead']::public.app_role[]) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;

  -- Events in the quarter (by their London start date), not cancelled.
  with ev as (
    select p.id from public.projects p
    where p.church_id = v_church and p.is_event and not p.is_sunday_service and p.status <> 'cancelled'
      and (p.starts_at at time zone 'Europe/London')::date >= v_q
      and (p.starts_at at time zone 'Europe/London')::date < v_end
  )
  select jsonb_agg(jsonb_build_object(
           'area', a.area,
           'events_aimed', (select count(*) from public.project_focus f join ev on ev.id = f.project_id where f.area = a.area),
           'events_primary', (select count(*) from public.project_focus f join ev on ev.id = f.project_id where f.area = a.area and f.is_primary),
           'events_rated', (select count(*) from public.project_focus_review r join ev on ev.id = r.project_id where r.area = a.area),
           'rating_counts', (select jsonb_agg((select count(*) from public.project_focus_review r join ev on ev.id = r.project_id
                                               where r.area = a.area and r.rating = lvl) order by lvl)
                             from generate_series(0, 4) lvl),
           'members_growing', (select count(*) from public.one_to_ones o
                               where o.church_id = v_church and o.quarter_start = v_q and o.growth_area = a.area),
           'teams_talked', (select count(distinct u.unit_id) from public.unit_focus_reflections u
                            where u.church_id = v_church and u.quarter_start = v_q and u.area = a.area)
         ) order by a.area)
    into v_areas
  from unnest(enum_range(null::public.focus_area)) as a(area);

  select jsonb_build_object(
           'events', count(*),
           'first_time_guests', coalesce(sum(o.first_time_guests), 0),
           'decisions_for_christ', coalesce(sum(o.decisions_for_christ), 0),
           'guests_contacted_48h', coalesce(sum(o.guests_contacted_48h), 0),
           'connected_to_community', coalesce(sum(o.connected_to_community), 0),
           'next_step_signups', coalesce(sum(o.next_step_signups), 0),
           'care_followups', coalesce(sum(o.care_followups), 0))
    into v_outcomes
  from public.project_outcomes o join public.projects p on p.id = o.project_id
  where o.church_id = v_church and p.status <> 'cancelled'
    and (p.starts_at at time zone 'Europe/London')::date >= v_q
    and (p.starts_at at time zone 'Europe/London')::date < v_end;

  -- The G-Squad itself, from what the app already holds.
  select jsonb_build_object(
           'members', (select count(*) from public.people p
                       where p.church_id = v_church and p.status = 'active' and p.anonymised_at is null),
           'in_community', (select count(*) from public.people p
                            where p.church_id = v_church and p.status = 'active' and p.anonymised_at is null
                              and p.greatness_community_id is not null),
           'one_to_ones', (select count(distinct o.person_id) from public.one_to_ones o
                           where o.church_id = v_church and o.quarter_start = v_q),
           'steps_done', (select count(*) from public.one_to_ones o
                          where o.church_id = v_church and o.quarter_start = v_q and o.last_step = 'done'),
           'steps_followed_up', (select count(*) from public.one_to_ones o
                                 where o.church_id = v_church and o.quarter_start = v_q and o.last_step is not null),
           'open_checkins', (select count(*) from public.checkin_flags f where f.church_id = v_church and f.status = 'open'),
           'celebrations_opted_in', (select count(*) from public.people p
                                     where p.church_id = v_church and p.status = 'active' and p.celebration_opt_in),
           'recognitions', (select count(*) from public.recognitions r
                            where r.church_id = v_church and r.recognised_on >= v_q and r.recognised_on < v_end),
           'in_teci', (select count(*) from public.people p
                       where p.church_id = v_church and p.status = 'active' and p.teci_stage_id is not null),
           -- Migration 34: settling in, courses and mentoring (counts only).
           'new_members', (select count(*) from public.people p
                           where p.church_id = v_church and p.anonymised_at is null
                             and p.date_joined >= v_q and p.date_joined < v_end),
           'new_with_buddy', (select count(*) from public.people p
                              where p.church_id = v_church and p.anonymised_at is null
                                and p.date_joined >= v_q and p.date_joined < v_end
                                and exists (select 1 from public.member_mentors mm
                                            where mm.person_id = p.id and mm.kind = 'buddy')),
           'day_30_held', (select count(*) from public.assimilation_steps s
                           where s.church_id = v_church and s.step = 'day_30_conversation'
                             and s.done_on >= v_q and s.done_on < v_end),
           'day_90_held', (select count(*) from public.assimilation_steps s
                           where s.church_id = v_church and s.step = 'day_90_conversation'
                             and s.done_on >= v_q and s.done_on < v_end),
           'discipleship_courses', (select count(*) from public.course_completions c
                                    join public.course_types t on t.id = c.course_type_id
                                    where c.church_id = v_church and t.kind = 'discipleship'
                                      and c.completed_on >= v_q and c.completed_on < v_end),
           'leadership_courses', (select count(*) from public.course_completions c
                                  join public.course_types t on t.id = c.course_type_id
                                  where c.church_id = v_church and t.kind = 'leadership'
                                    and c.completed_on >= v_q and c.completed_on < v_end),
           'apprentices', (select count(*) from public.member_mentors mm
                           where mm.church_id = v_church and mm.kind = 'apprentice' and mm.ended_on is null),
           'discipling', (select count(*) from public.member_mentors mm
                          where mm.church_id = v_church and mm.kind = 'discipleship' and mm.ended_on is null),
           'water_baptisms', (select count(*) from public.person_faith f
                              where f.church_id = v_church and f.water_baptism_date >= v_q and f.water_baptism_date < v_end),
           'spirit_baptisms', (select count(*) from public.person_faith f
                               where f.church_id = v_church and f.holy_spirit_baptism_date >= v_q
                                 and f.holy_spirit_baptism_date < v_end))
    into v_gsquad;

  return jsonb_build_object('quarter_start', v_q, 'quarter_end', (v_end - 1),
                            'areas', v_areas, 'outcomes', v_outcomes, 'gsquad', v_gsquad);
end $$;
revoke all on function public.focus_areas_summary(date) from public, anon;
grant execute on function public.focus_areas_summary(date) to authenticated, service_role;
