-- =====================================================================================
-- Migration 45: bulk import and backup/restore for service attendance
-- (Paul's request of 3 Dec 2026, continuation of migration 44).
--
-- Two new RPCs, both restricted to the Operations Lead and G-Squad Coordinator.
-- The trigger from migration 44 still fires on every row: future dates are blocked for
-- everyone, the 7-day restriction is bypassed for senior roles (which these callers are),
-- and every correction is audited. No security definer needed.
--
--   import_service_attendance(p_rows):
--     Bulk upsert of past attendance records from a spreadsheet.
--     ON CONFLICT (church_id, service_date, section) DO UPDATE: idempotent, uploading the
--     same file twice logs corrections for changed figures and skips unchanged ones.
--     Returns the number of rows processed.
--
--   restore_service_attendance(p_rows):
--     Full restore from a backup JSON file. Deletes all current records for this church,
--     then re-inserts every row in the backup. Returns the number of rows inserted.
--     Intended for a "restore to a backed-up period" operation. The deletes and inserts
--     are audited by the guard from migration 44.
-- =====================================================================================

-- ---------- bulk upsert (import from spreadsheet) ------------------------------------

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

  foreach v_row in array jsonb_to_array(p_rows) loop
    insert into public.service_attendance (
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
      other_viewers     = excluded.other_viewers;
      -- updated_by / updated_at are set by the trigger
    v_count := v_count + 1;
  end loop;

  return v_count;
end $$;

revoke all on function public.import_service_attendance(jsonb) from public, anon;
grant  execute on function public.import_service_attendance(jsonb) to authenticated;

-- ---------- full restore from backup -------------------------------------------------

create or replace function public.restore_service_attendance(p_rows jsonb)
  returns int
  language plpgsql
  set search_path = ''
as $$
declare
  v_church_id uuid := app.current_church_id();
  v_count     int  := 0;
  v_row       jsonb;
begin
  if not app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Operations Lead or G-Squad Coordinator can restore attendance data'
      using errcode = '42501';
  end if;

  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'p_rows must be a JSON array' using errcode = '22023';
  end if;

  if jsonb_array_length(p_rows) > 10000 then
    raise exception 'Backup file is too large: more than 10,000 rows'
      using errcode = '22023';
  end if;

  -- Delete every current record for this church. RLS allows this for the senior roles above.
  -- The guard from migration 44 logs service_attendance_deleted for each row removed.
  delete from public.service_attendance where church_id = v_church_id;

  -- Re-insert from backup. The guard still runs: future dates are refused, the 7-day window
  -- is bypassed for the Operations Lead / Coordinator, corrections are logged.
  foreach v_row in array jsonb_to_array(p_rows) loop
    insert into public.service_attendance (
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
    );
    v_count := v_count + 1;
  end loop;

  return v_count;
end $$;

revoke all on function public.restore_service_attendance(jsonb) from public, anon;
grant  execute on function public.restore_service_attendance(jsonb) to authenticated;
