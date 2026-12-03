-- -------------------------------------------------------------------------------------
-- Migration 48: hardening for the migration-46 tables and function (security review 51).
--
-- K01 (High)  Supabase gives `authenticated` every right on new public tables. Row-level
--             security does not cover TRUNCATE, and no UPDATE/DELETE was ever intended, so
--             any signed-in leader could wipe kyc_invitations or app_feedback. Take all
--             rights back and give only what the screens use (read and add).
-- K07 (Low)   A new invitation must start as 'pending', unsent and without an error, so
--             its history can be trusted (only the Edge Function, as the service role,
--             moves it on).
-- K08 (Low)   person_id now links through (church_id, person_id), like project_id, so an
--             invitation cannot point at a person in another church.
-- K02 (Med.)  kyc_duplicate_check read people.mobile_number, which does not exist
--             (people have phones text[]), so every call failed. Re-created to match on
--             phones, skip anonymised people and people who have left the church's records.
-- K13 (Info)  The check refuses more than 50 contacts per call; execute is taken back from
--             public and anon before it is given to signed-in users.
-- -------------------------------------------------------------------------------------

-- K01: rights.
revoke all on table public.kyc_invitations from public, anon, authenticated;
revoke all on table public.app_feedback    from public, anon, authenticated;
grant select, insert on table public.kyc_invitations to authenticated;
grant select, insert on table public.app_feedback    to authenticated;

-- K07: the insert rule also fixes the starting state.
drop policy if exists "kyc_invitations_insert" on public.kyc_invitations;
create policy "kyc_invitations_insert" on public.kyc_invitations
  for insert with check (
    church_id = app.current_church_id()
    and app.has_any_role(array['teci_coordinator','operations_lead']::public.app_role[])
    and created_by = auth.uid()
    and status = 'pending'
    and sent_at is null
    and error_detail is null
  );

-- K08: same-church link to the person. On delete only person_id is cleared (church_id stays).
alter table public.kyc_invitations drop constraint if exists kyc_invitations_person_id_fkey;
alter table public.kyc_invitations
  add constraint kyc_invitations_church_id_person_id_fkey
  foreign key (church_id, person_id) references public.people (church_id, id)
  on delete set null (person_id);

-- K02 and K13: the duplicate check.
create or replace function public.kyc_duplicate_check(p_contacts jsonb)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = ''
as $$
declare
  v_church_id uuid := app.current_church_id();
  results     jsonb := '[]'::jsonb;
  c           record;
  p           record;
begin
  -- Only those who may send invitations may look contacts up.
  if not app.has_any_role(array['teci_coordinator','operations_lead']::public.app_role[]) then
    raise exception 'permission denied' using errcode = '42501';
  end if;
  -- A list of {email?, phone?} objects, at most 50 (one invite batch).
  if p_contacts is null or jsonb_typeof(p_contacts) <> 'array' then
    raise exception 'Give the contacts as a list' using errcode = '22023';
  end if;
  if jsonb_array_length(p_contacts) > 50 then
    raise exception 'Check at most 50 contacts at a time' using errcode = '22023';
  end if;

  for c in
    select nullif(trim(x.email), '') as email, nullif(trim(x.phone), '') as phone
    from jsonb_to_recordset(p_contacts) as x(email text, phone text)
  loop
    for p in
      select per.id, per.first_name, per.surname, ts.stage_no,
             exists (select 1 from public.assignments a
                     where a.church_id = per.church_id and a.person_id = per.id
                       and a.status not in ('cancelled', 'no_show')) as serving
      from public.people per
      left join public.teci_stages ts on ts.church_id = per.church_id and ts.id = per.teci_stage_id
      where per.church_id = v_church_id
        and per.anonymised_at is null
        and ((c.email is not null and lower(per.email) = lower(c.email))
             or (c.phone is not null and c.phone = any (per.phones)))
    loop
      results := results || jsonb_build_object(
        'match_email', c.email,
        'match_phone', c.phone,
        'person_id', p.id,
        'name', p.first_name || ' ' || p.surname,
        'teci_stage_no', p.stage_no,
        'has_active_assignment', p.serving
      );
    end loop;
  end loop;
  return results;
end;
$$;

revoke all on function public.kyc_duplicate_check(jsonb) from public, anon;
grant execute on function public.kyc_duplicate_check(jsonb) to authenticated;
