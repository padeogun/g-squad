-- =====================================================================================
-- Migration 83: the bulk attendance upload works again (24 Dec 2026).
--
-- import_service_attendance (migration 45) looped over jsonb_to_array(), which is not a
-- Postgres function. PL/pgSQL only checks names when a function runs, so the migration
-- applied cleanly but every press of Import failed. It now loops over
-- jsonb_array_elements(), and skips rows whose figures haven't changed, as migration 45 said
-- it would. Nothing else changes: same roles, limits, guard trigger and
-- audit, still security invoker so row-level security applies to every row.
--
-- restore_service_attendance has the same fault but was closed to everyone in migration 53
-- (restores go through an approved request), so it is left alone.
-- =====================================================================================

create or replace function public.import_service_attendance(p_rows jsonb)
  returns int
  language plpgsql
  set search_path = ''
as $$
declare
  v_church_id uuid := app.current_church_id();
  v_count     int  := 0;
  v_row       jsonb;
begin
  -- Only senior roles may bulk-import past records (the trigger enforces this per-row too).
  if not app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Operations Lead or G-Squad Coordinator can bulk-import attendance data'
      using errcode = '42501';
  end if;

  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'p_rows must be a JSON array' using errcode = '22023';
  end if;

  if jsonb_array_length(p_rows) > 5000 then
    raise exception 'Too many rows: upload at most 5,000 at a time'
      using errcode = '22023';
  end if;

  for v_row in select e.value from jsonb_array_elements(p_rows) as e(value) loop
    insert into public.service_attendance as a (
      church_id, service_date, section,
      males, females, infants, cars,
      male_teachers, female_teachers,
      youtube_viewers, instagram_viewers, other_channel, other_viewers
    ) values (
      v_church_id,
      (v_row->>'service_date')::date,
      (v_row->>'section')::public.service_section,
      (v_row->>'males')::int,
      (v_row->>'females')::int,
      (v_row->>'infants')::int,
      (v_row->>'cars')::int,
      (v_row->>'male_teachers')::int,
      (v_row->>'female_teachers')::int,
      (v_row->>'youtube_viewers')::int,
      (v_row->>'instagram_viewers')::int,
      v_row->>'other_channel',
      (v_row->>'other_viewers')::int
    )
    on conflict (church_id, service_date, section) do update set
      males             = excluded.males,
      females           = excluded.females,
      infants           = excluded.infants,
      cars              = excluded.cars,
      male_teachers     = excluded.male_teachers,
      female_teachers   = excluded.female_teachers,
      youtube_viewers   = excluded.youtube_viewers,
      instagram_viewers = excluded.instagram_viewers,
      other_channel     = excluded.other_channel,
      other_viewers     = excluded.other_viewers
    -- SECURITY REVIEW 103 F2: a row that hasn't changed is left alone, so uploading the same
    -- file again is quick and doesn't fill the audit log with corrections that changed nothing.
    where (a.males, a.females, a.infants, a.cars, a.male_teachers, a.female_teachers,
           a.youtube_viewers, a.instagram_viewers, a.other_channel, a.other_viewers)
      is distinct from
          (excluded.males, excluded.females, excluded.infants, excluded.cars, excluded.male_teachers, excluded.female_teachers,
           excluded.youtube_viewers, excluded.instagram_viewers, excluded.other_channel, excluded.other_viewers);
      -- updated_by / updated_at are set by the trigger
    v_count := v_count + 1;
  end loop;

  return v_count;
end $$;

-- "create or replace" keeps the existing rights; stated again so this file stands on its own.
revoke all on function public.import_service_attendance(jsonb) from public, anon;
grant  execute on function public.import_service_attendance(jsonb) to authenticated;
