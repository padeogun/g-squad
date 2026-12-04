-- =====================================================================================
-- Migration 57 (Paul, 4 Dec 2026): Sunday operations, order-of-service templates, feedback.
--
--   1. "Units and roles this Sunday needs": each unit's Team Lead or Deputy adds, changes and
--      removes their OWN unit's needs on a Sunday service. The Operations Lead still builds the
--      service grid itself and may still adjust any unit's needs (demand_write is unchanged).
--   2. "Led by" a member: a segment can name a G-Squad member (led_by_person_id, which already
--      existed). Everyone who reads the grid sees that leader's name through a narrow lookup
--      that only returns names of people leading a segment, and never an anonymised person,
--      so names are not copied into the grid where an erasure could not reach them.
--   3. Service timing: the Operations Lead records each Sunday's actual start and end, as part
--      of the service report. Every leader reads it (times only, no names); the page works out
--      the overall service time week on week.
--   4. Order-of-service templates: the Operations Lead or G-Squad Coordinator saves a grid or run
--      of show as a named template and manages templates; anyone who builds a grid or run of
--      show may start from one (the segments they add are still checked by service_segments'
--      own rules). Templates never hold a person: only units and plain text.
--   5. App feedback: the Operations Lead or Coordinator marks feedback done with a short note of
--      the fix (or open again). Who and when are recorded by the database, not sent by the app.
-- =====================================================================================

-- ---------- 1. Units fill their own Sunday needs ------------------------------------------------
-- Is the signed-in leader the Team Lead or Deputy of this unit (active account and role)?
-- (app.is_unit_deputy_of already exists for service attendance; both are used here.)
create policy demand_write_own_unit on public.team_demand for all to authenticated
  using (church_id = (select app.current_church_id())
         and (app.is_unit_lead_of(unit_id) or app.is_unit_deputy_of(unit_id))
         and exists (select 1 from public.projects p where p.id = project_id and p.is_sunday_service))
  with check (church_id = (select app.current_church_id())
              and (app.is_unit_lead_of(unit_id) or app.is_unit_deputy_of(unit_id))
              and exists (select 1 from public.projects p where p.id = project_id and p.is_sunday_service));

-- SECURITY REVIEW 61 (X02, X03): a Team Lead or Deputy (who does not manage the project) may only
-- add, change the number or role of, or remove their unit's needs for a Sunday still to come;
-- never the hours each person gives (they feed the monthly limit), never move a need to another
-- project, unit or day, and never remove places people are already booked into.
create or replace function app.unit_demand_limits() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  r record := case when tg_op = 'DELETE' then old else new end;
begin
  if app.is_system() or app.can_manage_project(r.project_id) then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if r.on_date < app.london_today()
     or exists (select 1 from public.projects p where p.id = r.project_id and p.status in ('done', 'cancelled')) then
    raise exception 'That Sunday has passed: ask the Operations Lead to change its needs' using errcode = '42501';
  end if;
  if tg_op = 'UPDATE' and (new.project_id <> old.project_id or new.unit_id <> old.unit_id or new.on_date <> old.on_date
                           or new.hours is distinct from old.hours or new.church_id <> old.church_id) then
    raise exception 'Only the number of people or the role can change; the Operations Lead changes the rest' using errcode = '42501';
  end if;
  if tg_op = 'INSERT' and new.hours is not null then
    raise exception 'The hours each person gives are set by the Operations Lead' using errcode = '42501';
  end if;
  -- Removing it must leave at least as many places that day as people already booked.
  if tg_op = 'DELETE' and (select count(*) from public.assignments a
                           where a.project_id = old.project_id and a.unit_id = old.unit_id
                             and a.serve_date = old.on_date and a.status = 'planned')
                          > (select coalesce(sum(d.slots_needed), 0) from public.team_demand d
                             where d.project_id = old.project_id and d.unit_id = old.unit_id
                               and d.on_date = old.on_date and d.id <> old.id) then
    raise exception 'People are already booked for this; take them off the rota first' using errcode = '23514';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
revoke all on function app.unit_demand_limits() from public, anon, authenticated;
create trigger z_unit_demand_limits before insert or update or delete on public.team_demand
  for each row execute function app.unit_demand_limits();

-- ---------- 2. A member's name for the segments they lead ---------------------------------------
-- Returns the name only when the person leads at least one segment in the caller's church and
-- has not been anonymised. Segments are readable by every leader of the church (segments_read),
-- so this shows nothing beyond what the printed grid shows.
create or replace function app.segment_leader_name(p_person uuid) returns text
language sql stable security definer set search_path = ''
as $$
  select btrim(p.first_name || ' ' || coalesce(p.surname, ''))
  from public.people p
  where p.id = p_person
    and p.church_id = app.current_church_id()
    and p.anonymised_at is null
    and exists (select 1 from public.service_segments s
                where s.led_by_person_id = p.id and s.church_id = p.church_id)
$$;
revoke all on function app.segment_leader_name(uuid) from public, anon;

-- SECURITY REVIEW 61 (X01): naming a member as a segment's leader needs read access to that
-- member (and an active, not anonymised record), so the name lookup above can never be used to
-- learn the name of someone the writer could not already see.
create or replace function app.segment_leader_check() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() or new.led_by_person_id is null
     or (tg_op = 'UPDATE' and new.led_by_person_id is not distinct from old.led_by_person_id) then
    return new;
  end if;
  if not app.can_read_person(new.led_by_person_id)
     or not exists (select 1 from public.people p where p.id = new.led_by_person_id
                    and p.status = 'active' and p.anonymised_at is null) then
    raise exception 'Choose an active member you can see' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app.segment_leader_check() from public, anon, authenticated;
create trigger z_segment_leader_check before insert or update on public.service_segments
  for each row execute function app.segment_leader_check();
grant execute on function app.segment_leader_name(uuid) to authenticated;

-- One grid's member leaders. Security invoker: service_segments' own row-level security applies.
create or replace function public.grid_segment_leaders(p_grid uuid)
returns table (segment_id uuid, person_id uuid, name text)
language sql stable security invoker set search_path = ''
as $$
  select s.id, s.led_by_person_id, app.segment_leader_name(s.led_by_person_id)
  from public.service_segments s
  where s.grid_id = p_grid and s.led_by_person_id is not null
$$;
revoke all on function public.grid_segment_leaders(uuid) from public, anon;
grant execute on function public.grid_segment_leaders(uuid) to authenticated;

-- ---------- 3. Actual service times ----------------------------------------------------------------
create table public.service_timings (
  id            uuid primary key default gen_random_uuid(),
  church_id     uuid not null default app.current_church_id() references public.churches(id) on delete cascade,
  -- SECURITY REVIEW 61 (X04): a Sunday service's times, so Sundays only.
  service_date  date not null check (service_date >= date '2020-01-01' and extract(isodow from service_date) = 7),
  actual_start  time not null,
  actual_end    time not null,
  recorded_by   uuid,
  recorded_at   timestamptz not null default now(),
  unique (church_id, service_date),
  -- A Sunday service starts and ends on the same day; 15 minutes to 8 hours.
  check (actual_end > actual_start and actual_end - actual_start between interval '15 minutes' and interval '8 hours')
);
alter table public.service_timings enable row level security;
create policy timings_read on public.service_timings for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy timings_write on public.service_timings for all to authenticated
  using (church_id = (select app.current_church_id()) and (select app.has_role('operations_lead')))
  with check (church_id = (select app.current_church_id()) and (select app.has_role('operations_lead')));
grant select, insert, update, delete on public.service_timings to authenticated;

-- Who recorded it and when come from the database, whatever the app sends; no future Sundays.
create or replace function app.service_timings_stamp() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.service_date > app.london_today() then
    raise exception 'Service times can only be recorded once the service has happened' using errcode = '23514';
  end if;
  if tg_op = 'UPDATE' and (new.church_id <> old.church_id or new.service_date <> old.service_date) then
    raise exception 'Record the times on the right Sunday instead' using errcode = '23514';
  end if;
  new.recorded_by := auth.uid();
  new.recorded_at := now();
  return new;
end $$;
revoke all on function app.service_timings_stamp() from public, anon, authenticated;
create trigger service_timings_stamp before insert or update on public.service_timings
  for each row execute function app.service_timings_stamp();
create trigger service_timings_audit after insert or update or delete on public.service_timings
  for each row execute function app.audit_row_change();

-- ---------- 4. Order-of-service templates ----------------------------------------------------------
create table public.service_templates (
  id          uuid primary key default gen_random_uuid(),
  church_id   uuid not null default app.current_church_id() references public.churches(id) on delete cascade,
  name        text not null check (char_length(btrim(name)) between 1 and 100),
  created_by  uuid,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (church_id, id),
  unique (church_id, name)
);
create table public.service_template_segments (
  id                uuid primary key default gen_random_uuid(),
  church_id         uuid not null,
  template_id       uuid not null,
  position          smallint not null check (position between 1 and 200),
  title             text not null check (length(title) between 1 and 200),
  sub_points        text[] not null default '{}'
                    check (cardinality(sub_points) <= 20 and length(array_to_string(sub_points, '|')) <= 4000),
  starts_at         time not null,
  duration_minutes  smallint not null check (duration_minutes between 1 and 600),
  led_by_unit_id    uuid,
  led_by_text       text check (length(led_by_text) <= 200),
  foreign key (church_id, template_id)    references public.service_templates(church_id, id) on delete cascade,
  foreign key (church_id, led_by_unit_id) references public.units(church_id, id) on delete restrict,
  unique (template_id, position)
);
alter table public.service_templates enable row level security;
alter table public.service_template_segments enable row level security;
create policy templates_read on public.service_templates for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy templates_write on public.service_templates for all to authenticated
  using (church_id = (select app.current_church_id())
         and (select app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])))
  with check (church_id = (select app.current_church_id())
              and (select app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])));
create policy template_segments_read on public.service_template_segments for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy template_segments_write on public.service_template_segments for all to authenticated
  using (church_id = (select app.current_church_id())
         and (select app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])))
  with check (church_id = (select app.current_church_id())
              and (select app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])));
grant select, insert, update, delete on public.service_templates, public.service_template_segments to authenticated;
create trigger service_templates_touch before update on public.service_templates
  for each row execute function app.touch_updated_at();
create trigger service_templates_audit after insert or update or delete on public.service_templates
  for each row execute function app.audit_row_change();
-- SECURITY REVIEW 61 (X06): template segments are audited too, and names are unique whatever the case.
create trigger service_template_segments_audit after insert or update or delete on public.service_template_segments
  for each row execute function app.audit_row_change();
create unique index service_templates_name_ci on public.service_templates (church_id, lower(btrim(name)));

-- Save a grid or run of show as a template in one step (all segments or none). A segment led by
-- a member keeps their unit, or else "[name to add]", never the person.
create or replace function public.save_grid_as_template(p_grid uuid, p_name text) returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_id uuid;
begin
  if not app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Operations Lead or G-Squad Coordinator saves templates' using errcode = '42501';
  end if;
  if not exists (select 1 from public.service_grids g where g.id = p_grid and g.church_id = v_church) then
    raise exception 'That service grid was not found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from public.service_segments s where s.grid_id = p_grid) then
    raise exception 'This order of service has no segments to save' using errcode = '23514';
  end if;
  insert into public.service_templates (church_id, name, created_by)
  values (v_church, btrim(p_name), auth.uid()) returning id into v_id;
  insert into public.service_template_segments
    (church_id, template_id, position, title, sub_points, starts_at, duration_minutes, led_by_unit_id, led_by_text)
  select v_church, v_id, row_number() over (order by s.position)::smallint, s.title, s.sub_points, s.starts_at,
         s.duration_minutes, s.led_by_unit_id,
         case when s.led_by_text is not null then s.led_by_text
              when s.led_by_unit_id is null then '[name to add]' end
  from public.service_segments s where s.grid_id = p_grid;
  return v_id;
exception when unique_violation then
  raise exception 'There is already a template called "%"', btrim(p_name) using errcode = '23514';
end $$;
revoke all on function public.save_grid_as_template(uuid, text) from public, anon;
grant execute on function public.save_grid_as_template(uuid, text) to authenticated;

-- ---------- 5. Feedback marked done ----------------------------------------------------------------
alter table public.app_feedback
  add column status   text not null default 'open' check (status in ('open', 'done')),
  add column fix_note text check (fix_note is null or char_length(btrim(fix_note)) between 1 and 1000),
  add column done_at  timestamptz,
  add column done_by  uuid;

create policy app_feedback_update on public.app_feedback for update to authenticated
  using (church_id = app.current_church_id()
         and app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]))
  with check (church_id = app.current_church_id()
              and app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]));
grant update (status, fix_note) on public.app_feedback to authenticated;

-- Only the status and the fix note change; who and when are set here.
create or replace function app.app_feedback_done() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- A system change (retention job, SQL editor) is not a leader's edit.
  if app.is_system() then return new; end if;
  if (to_jsonb(new) - array['status','fix_note','done_at','done_by']) <> (to_jsonb(old) - array['status','fix_note','done_at','done_by']) then
    raise exception 'Only the status and the note of the fix can change' using errcode = '42501';
  end if;
  if new.status = 'done' and old.status <> 'done' then
    new.done_at := now();
    new.done_by := auth.uid();
  elsif new.status = 'open' then
    -- SECURITY REVIEW 61 (X07): opened again, so the old note of the fix goes too.
    new.done_at := null;
    new.done_by := null;
    new.fix_note := null;
  else
    new.done_at := old.done_at;
    new.done_by := old.done_by;
  end if;
  return new;
end $$;
revoke all on function app.app_feedback_done() from public, anon, authenticated;
create trigger app_feedback_done before update on public.app_feedback
  for each row execute function app.app_feedback_done();
