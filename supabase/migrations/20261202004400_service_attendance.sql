-- =====================================================================================
-- Migration 44: the weekly service attendance report (Paul's request of 2 Dec 2026).
--
-- Replaces the Microsoft Form "Combined Service Attendance v1.0". One report per service date,
-- in six sections, each filled by its own team:
--   Service Experience  adults (men, women), infants, cars
--   Junior Church       children (boys, girls), teachers (men, women)
--   Teenz Nation        teens (boys, girls), teachers (men, women)
--   Communications      viewers on each channel that was live: YouTube Live, Instagram Live,
--                       and one other channel named in words (a channel left blank was not live)
--   Assimilation        guests (men, women)
--   New Believers       converts (men, women)
--
-- Paul's decisions:
--   * Each team fills its own section: the Team Lead or Deputy of the team linked to the section
--     (reference form "Service report sections"); the Operations Lead or G-Squad Coordinator can
--     fill or correct any section.
--   * Every leader reads every figure. They are counts only, never names.
--   * The "Online Channel" question becomes "which channels were live", shown by which channel
--     has a viewer count.
--   * Past Microsoft Forms reports are imported later (not in this migration).
-- Other rules:
--   * A section's figures are all required, whole numbers from 0 to 100,000.
--   * A service date is not in the future and not before 2020.
--   * A team may enter or correct its section until 7 days after the service; after that only
--     the Operations Lead or Coordinator, and every correction is logged in the audit log.
-- =====================================================================================

create type public.service_section as enum (
  'service_experience', 'junior_church', 'teenz_nation', 'communications', 'assimilation', 'new_believers'
);

-- ---------- which team fills each section (a fixed list of six, per church) ------------------
create table public.service_report_sections (
  id         uuid primary key default gen_random_uuid(),
  church_id  uuid not null default app.current_church_id() references public.churches(id) on delete cascade,
  section    public.service_section not null,
  name       text not null check (char_length(name) between 1 and 100),
  unit_id    uuid,
  sort_order int not null,
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (church_id, section),
  unique (church_id, id),
  foreign key (church_id, unit_id) references public.units(church_id, id) on delete set null (unit_id)
);
comment on table public.service_report_sections is
  'The six sections of the weekly service attendance report and the team that fills each (migration 44). Fixed list: only the team and on/off change.';

create or replace function app.service_report_defaults() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.service_report_sections (church_id, section, name, sort_order) values
    (new.id, 'service_experience', 'Service Experience', 1),
    (new.id, 'junior_church', 'Junior Church', 2),
    (new.id, 'teenz_nation', 'Teenz Nation', 3),
    (new.id, 'communications', 'Communications', 4),
    (new.id, 'assimilation', 'Assimilation', 5),
    (new.id, 'new_believers', 'New Believers', 6)
  on conflict (church_id, section) do nothing;
  return null;
end $$;
revoke all on function app.service_report_defaults() from public, anon, authenticated;
grant execute on function app.service_report_defaults() to service_role;
create trigger churches_service_report_defaults after insert on public.churches
  for each row execute function app.service_report_defaults();
-- Churches that already exist.
insert into public.service_report_sections (church_id, section, name, sort_order)
select c.id, s.section::public.service_section, s.name, s.sort_order
from public.churches c
cross join (values ('service_experience', 'Service Experience', 1), ('junior_church', 'Junior Church', 2),
                   ('teenz_nation', 'Teenz Nation', 3), ('communications', 'Communications', 4),
                   ('assimilation', 'Assimilation', 5), ('new_believers', 'New Believers', 6)) as s(section, name, sort_order)
on conflict (church_id, section) do nothing;

-- The six rows are the app's: people may link a team and switch a section off, nothing else.
create or replace function app.service_report_section_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return coalesce(new, old); end if;
  if tg_op <> 'UPDATE' then
    raise exception 'The report''s six sections are fixed: link a team or switch one off instead' using errcode = '42501';
  end if;
  if (to_jsonb(new) - array['unit_id','is_active','updated_at']) <> (to_jsonb(old) - array['unit_id','is_active','updated_at']) then
    raise exception 'Only a section''s team and on/off can change' using errcode = '42501';
  end if;
  new.updated_at := now();
  return new;
end $$;
revoke all on function app.service_report_section_guard() from public, anon, authenticated;
grant execute on function app.service_report_section_guard() to service_role;
create trigger service_report_section_guard before insert or update or delete on public.service_report_sections
  for each row execute function app.service_report_section_guard();

alter table public.service_report_sections enable row level security;
create policy service_report_sections_read on public.service_report_sections for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy service_report_sections_write on public.service_report_sections for all to authenticated
  using (church_id = (select app.current_church_id()) and app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]))
  with check (church_id = (select app.current_church_id()) and app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]));

-- Does the signed-in leader fill this section (Team Lead or Deputy of its linked team)?
create or replace function app.fills_service_section(p_section public.service_section) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.service_report_sections s
    where s.church_id = app.current_church_id() and s.section = p_section and s.is_active
      and s.unit_id is not null and (app.is_unit_lead_of(s.unit_id) or app.is_unit_deputy_of(s.unit_id))
  )
$$;
revoke all on function app.fills_service_section(public.service_section) from public, anon;
grant execute on function app.fills_service_section(public.service_section) to authenticated, service_role;

-- ---------- the figures: one row per service date and section ---------------------------------
create table public.service_attendance (
  id                uuid primary key default gen_random_uuid(),
  church_id         uuid not null default app.current_church_id() references public.churches(id) on delete cascade,
  service_date      date not null,
  section           public.service_section not null,
  males             int,
  females           int,
  infants           int,
  cars              int,
  male_teachers     int,
  female_teachers   int,
  youtube_viewers   int,
  instagram_viewers int,
  other_channel     text check (other_channel is null or char_length(btrim(other_channel)) between 1 and 60),
  other_viewers     int,
  entered_by        uuid,
  entered_at        timestamptz not null default now(),
  updated_by        uuid,
  updated_at        timestamptz not null default now(),
  unique (church_id, service_date, section),
  check (service_date >= date '2020-01-01'),
  check (greatest(males, females, infants, cars, male_teachers, female_teachers, youtube_viewers, instagram_viewers, other_viewers) <= 100000
         and least(males, females, infants, cars, male_teachers, female_teachers, youtube_viewers, instagram_viewers, other_viewers) >= 0),
  -- Each section has exactly its own figures, all filled in; the rest stay empty.
  check (case section
    when 'service_experience' then num_nonnulls(males, females, infants, cars) = 4
      and num_nulls(male_teachers, female_teachers, youtube_viewers, instagram_viewers, other_channel, other_viewers) = 6
    when 'junior_church' then num_nonnulls(males, females, male_teachers, female_teachers) = 4
      and num_nulls(infants, cars, youtube_viewers, instagram_viewers, other_channel, other_viewers) = 6
    when 'teenz_nation' then num_nonnulls(males, females, male_teachers, female_teachers) = 4
      and num_nulls(infants, cars, youtube_viewers, instagram_viewers, other_channel, other_viewers) = 6
    when 'communications' then num_nulls(males, females, infants, cars, male_teachers, female_teachers) = 6
      and (other_channel is null) = (other_viewers is null)
    else num_nonnulls(males, females) = 2
      and num_nulls(infants, cars, male_teachers, female_teachers, youtube_viewers, instagram_viewers, other_channel, other_viewers) = 8
  end)
);
create index service_attendance_date on public.service_attendance (church_id, service_date desc);
comment on table public.service_attendance is
  'Weekly service attendance, one row per service date and section (migration 44). Counts only, never names.';

create or replace function app.service_attendance_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_today date := (now() at time zone 'Europe/London')::date;
  v_senior boolean := app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]);
begin
  if app.is_system() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    -- Row-level security already limits deleting to the Operations Lead and Coordinator.
    -- SECURITY REVIEW 44 O02: a delete is the biggest correction of all, so it is logged too,
    -- with the figures removed (counts only).
    perform app.audit('service_attendance_deleted', 'service_attendance', old.id,
      jsonb_build_object('service_date', old.service_date, 'section', old.section,
        'before', to_jsonb(old) - array['id','church_id','service_date','section','entered_by','entered_at','updated_by','updated_at']));
    return old;
  end if;
  if new.service_date > v_today then
    raise exception 'A service date cannot be in the future' using errcode = '23514';
  end if;
  if tg_op = 'UPDATE' and (new.service_date <> old.service_date or new.section <> old.section or new.church_id <> old.church_id) then
    raise exception 'Enter figures for another date or section separately' using errcode = '42501';
  end if;
  -- Teams have a week to enter or correct their section; after that, the Operations Lead or
  -- Coordinator corrects it.
  if not v_senior and v_today - new.service_date > 7 then
    raise exception 'A week has passed since this service: ask the Operations Lead or Coordinator to change it' using errcode = '42501';
  end if;
  if tg_op = 'INSERT' then
    new.entered_by := (select auth.uid());
    new.entered_at := now();
  else
    new.entered_by := old.entered_by;
    new.entered_at := old.entered_at;
    -- Every correction is logged: what the figures were before.
    perform app.audit('service_attendance_corrected', 'service_attendance', old.id,
      jsonb_build_object('service_date', old.service_date, 'section', old.section,
        'before', to_jsonb(old) - array['id','church_id','service_date','section','entered_by','entered_at','updated_by','updated_at']));
  end if;
  new.other_channel := nullif(btrim(new.other_channel), '');
  new.updated_by := (select auth.uid());
  new.updated_at := now();
  return new;
end $$;
revoke all on function app.service_attendance_guard() from public, anon, authenticated;
grant execute on function app.service_attendance_guard() to service_role;
create trigger service_attendance_guard before insert or update or delete on public.service_attendance
  for each row execute function app.service_attendance_guard();

alter table public.service_attendance enable row level security;
-- Every leader reads every figure (Paul's decision).
create policy service_attendance_read on public.service_attendance for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy service_attendance_insert on public.service_attendance for insert to authenticated
  with check (church_id = (select app.current_church_id())
              and (app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]) or app.fills_service_section(section)));
create policy service_attendance_update on public.service_attendance for update to authenticated
  using (church_id = (select app.current_church_id())
         and (app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]) or app.fills_service_section(section)))
  with check (church_id = (select app.current_church_id())
              and (app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]) or app.fills_service_section(section)));
create policy service_attendance_delete on public.service_attendance for delete to authenticated
  using (church_id = (select app.current_church_id())
         and app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]));

-- SECURITY REVIEW 44 O01: the platform's default privileges give new tables every right,
-- TRUNCATE, REFERENCES and TRIGGER included, and TRUNCATE skips row-level security and the
-- guards: any signed-in leader could have emptied every church's figures and sections. Take
-- everything away first, then grant only what the policies expect (as migrations 36 to 39 do).
revoke all on public.service_attendance, public.service_report_sections from public, anon, authenticated;
grant select, insert, update, delete on public.service_attendance to authenticated;
grant select, update on public.service_report_sections to authenticated;
