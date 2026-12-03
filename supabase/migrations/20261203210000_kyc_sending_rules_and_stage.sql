-- -------------------------------------------------------------------------------------
-- Migration 49: KYC invitation sending rules, the go-live switch, recording TECi Stage 1
-- after a Know Your Church session, and feedback limits (Paul, 3 Dec 2026; review 51).
--
-- 1. One resend (K04). Each invitation may be sent at most twice: the first send and one
--    resend. A resend sends only the channels that failed (channels_sent remembers what
--    went), so nobody gets the same email or WhatsApp twice. The Edge Function claims the
--    row in one step (status 'sending'), so a double click or two calls at once cannot both
--    send. A claim left by a crashed call can be taken again after 10 minutes.
-- 2. Go-live switch (K05). Until the Resident Pastor switches KYC sending on (after the
--    go-live checklist: privacy notice, Meta and Resend data processing terms, DPIA), the
--    function only delivers to leaders' own sign-in emails and to phone numbers of people
--    who are leaders in the app. Anything else is held back and the invitation stays
--    pending (no attempt used). Kept in its own table so the shared settings guard is
--    untouched.
-- 3. TECi Stage 1 (Paul: "record TECi Stage correctly"). After a session has started, the
--    TECi Coordinator or Operations Lead marks an invitee as attended. An existing person
--    with no TECi stage is given Stage 1; one already in TECi keeps their stage (never
--    lowered). A new contact is matched again by email and phone first, so an existing
--    member is linked rather than duplicated; otherwise they are added (no team) at
--    Stage 1. A Stage 1 given by the TECi Coordinator is verified; by the Operations Lead
--    it waits for the Coordinator to verify (people_guard decides, as on the TECi page).
-- 4. The duplicate check also says whether the person is in a team now (in_unit), so the
--    screen can say "already serving in a unit".
-- 5. Feedback (K10): at most 10 a day per leader; kept 12 months, then deleted nightly.
-- -------------------------------------------------------------------------------------

-- ---------------------------------------------------------------- 1. one resend
alter table public.kyc_invitations
  add column attempts       smallint    not null default 0 check (attempts between 0 and 2),
  add column channels_sent  text[]      not null default '{}' check (channels_sent <@ array['email','whatsapp']),
  add column claimed_at     timestamptz,
  add column attended_at    timestamptz,
  add column attended_by    uuid references auth.users(id);

alter table public.kyc_invitations drop constraint if exists kyc_invitations_status_check;
alter table public.kyc_invitations
  add constraint kyc_invitations_status_check check (status in ('pending','sending','sent','partial','failed'));

-- The browser still adds invitations only as fresh: nothing sent, no attempts, not attended.
drop policy if exists "kyc_invitations_insert" on public.kyc_invitations;
create policy "kyc_invitations_insert" on public.kyc_invitations
  for insert with check (
    church_id = app.current_church_id()
    and app.has_any_role(array['teci_coordinator','operations_lead']::public.app_role[])
    and created_by = auth.uid()
    and status = 'pending' and sent_at is null and error_detail is null
    and attempts = 0 and channels_sent = '{}' and claimed_at is null
    and attended_at is null and attended_by is null
  );

-- ---------------------------------------------------------------- 2. go-live switch
create table public.kyc_settings (
  church_id        uuid primary key references public.churches(id) on delete cascade,
  live             boolean not null default false,
  switched_at      timestamptz,
  switched_by      uuid references auth.users(id)
);
alter table public.kyc_settings enable row level security;
revoke all on table public.kyc_settings from public, anon, authenticated;
grant select, insert, update on table public.kyc_settings to authenticated;

create policy "kyc_settings_read" on public.kyc_settings for select using (
  church_id = app.current_church_id()
  and app.has_any_role(array['resident_pastor','teci_coordinator','operations_lead','gsquad_coordinator']::public.app_role[]));
-- Only the Resident Pastor switches sending on or off (as with The Greatness Brief).
create policy "kyc_settings_insert" on public.kyc_settings for insert with check (
  church_id = app.current_church_id() and app.has_role('resident_pastor'));
create policy "kyc_settings_update" on public.kyc_settings for update
  using (church_id = app.current_church_id() and app.has_role('resident_pastor'))
  with check (church_id = app.current_church_id() and app.has_role('resident_pastor'));

-- Who and when are stamped by the database, never sent by the browser.
create or replace function app.kyc_settings_stamp() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' or new.live is distinct from old.live then
    new.switched_at := now();
    new.switched_by := auth.uid();
  else
    new.switched_at := old.switched_at;
    new.switched_by := old.switched_by;
  end if;
  return new;
end $$;
revoke all on function app.kyc_settings_stamp() from public, anon, authenticated;
create trigger kyc_settings_stamp before insert or update on public.kyc_settings
  for each row execute function app.kyc_settings_stamp();

insert into public.kyc_settings (church_id) select id from public.churches on conflict do nothing;

-- Every new church gets its switch row (off), so the Resident Pastor only ever switches it.
create or replace function app.kyc_settings_for_new_church() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.kyc_settings (church_id) values (new.id) on conflict do nothing;
  return new;
end $$;
revoke all on function app.kyc_settings_for_new_church() from public, anon, authenticated;
create trigger kyc_settings_for_new_church after insert on public.churches
  for each row execute function app.kyc_settings_for_new_church();

-- Is this phone number a leader's (a person linked to an active app account)?
create or replace function app.is_leader_phone(p_church uuid, p_phone text) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.people p join public.app_users u on u.person_id = p.id and u.is_active
    where p.church_id = p_church and p.anonymised_at is null and btrim(p_phone) = any (p.phones))
$$;
revoke all on function app.is_leader_phone(uuid, text) from public, anon, authenticated;
grant execute on function app.is_leader_phone(uuid, text) to service_role;

-- The Edge Function's claim (service role only). In one step: refuses an invitation that is
-- sent, already used its resend, or being sent right now; works out the channels still to
-- send; in test mode keeps only leaders' own addresses and numbers; and, if anything is left
-- to send, marks the row 'sending' and counts the attempt. Returns what to send, or why not.
create or replace function public.kyc_claim_send(p_invitation_id uuid)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  inv     public.kyc_invitations;
  v_live  boolean;
  todo    text[];
  allowed text[] := '{}';
  held    text[] := '{}';
  ch      text;
begin
  select * into inv from public.kyc_invitations where id = p_invitation_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if inv.status = 'sent' then return jsonb_build_object('ok', false, 'reason', 'already_sent'); end if;
  if inv.status = 'sending' and inv.claimed_at > now() - interval '10 minutes' then
    return jsonb_build_object('ok', false, 'reason', 'in_progress');
  end if;
  if inv.attempts >= 2 then return jsonb_build_object('ok', false, 'reason', 'no_resends_left'); end if;

  select coalesce((select live from public.kyc_settings where church_id = inv.church_id), false) into v_live;
  select coalesce(array_agg(c), '{}') into todo from unnest(inv.channels) c where not (c = any (inv.channels_sent));

  foreach ch in array todo loop
    if v_live
       or (ch = 'email' and app.is_leader_email(inv.church_id, inv.invitee_email))
       or (ch = 'whatsapp' and app.is_leader_phone(inv.church_id, inv.invitee_phone)) then
      allowed := allowed || ch;
    else
      held := held || ch;
    end if;
  end loop;

  if cardinality(allowed) = 0 then
    -- Nothing may go: no attempt is used and the invitation stays as it was.
    return jsonb_build_object('ok', false, 'reason', case when cardinality(held) > 0 then 'test_mode' else 'nothing_to_send' end,
                              'held', to_jsonb(held));
  end if;

  update public.kyc_invitations
     set status = 'sending', claimed_at = now(), attempts = attempts + 1
   where id = inv.id;

  return jsonb_build_object('ok', true, 'channels', to_jsonb(allowed), 'held', to_jsonb(held),
                            'attempt', inv.attempts + 1, 'live', v_live);
end $$;
revoke all on function public.kyc_claim_send(uuid) from public, anon, authenticated;
grant execute on function public.kyc_claim_send(uuid) to service_role;

-- ---------------------------------------------------------------- 3. TECi Stage 1
create or replace function public.kyc_record_attended(
  p_invitation_id uuid,
  p_first_name text default null,
  p_surname text default null)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church  uuid := app.current_church_id();
  inv       public.kyc_invitations;
  v_start   timestamptz;
  v_stage1  uuid;
  v_person  uuid;
  v_current uuid;
  v_outcome text;
begin
  if not app.has_any_role(array['teci_coordinator','operations_lead']::public.app_role[]) then
    raise exception 'Only the TECi Coordinator or Operations Lead records KYC attendance' using errcode = '42501';
  end if;

  select * into inv from public.kyc_invitations
   where id = p_invitation_id and church_id = v_church for update;
  if not found then raise exception 'Invitation not found' using errcode = 'P0002'; end if;
  if inv.attended_at is not null then
    raise exception 'Attendance is already recorded for this invitation' using errcode = '23505';
  end if;

  select starts_at into v_start from public.projects where church_id = v_church and id = inv.project_id;
  if v_start is null or v_start > now() then
    raise exception 'Attendance can be recorded once the session has started' using errcode = '22023';
  end if;

  select id into v_stage1 from public.teci_stages where church_id = v_church and stage_no = 1;
  if v_stage1 is null then
    raise exception 'Add TECi Stage 1 on the TECi stages form first' using errcode = '22023';
  end if;

  v_person := inv.person_id;

  -- A new contact: look for them again by email and phone before adding anyone.
  if v_person is null then
    select p.id into v_person from public.people p
     where p.church_id = v_church and p.anonymised_at is null
       and ((inv.invitee_email is not null and lower(p.email) = lower(inv.invitee_email))
            or (inv.invitee_phone is not null and btrim(inv.invitee_phone) = any (p.phones)))
     order by p.created_at limit 1;
    if v_person is not null then v_outcome := 'linked_existing'; end if;
  end if;

  if v_person is null then
    if coalesce(btrim(p_first_name), '') = '' or coalesce(btrim(p_surname), '') = '' then
      raise exception 'Give their first name and surname to add them' using errcode = '22023';
    end if;
    -- Through create_member (no team), as on the TECi page; it checks the role and the data.
    v_person := public.create_member(
      jsonb_build_object(
        'first_name', btrim(p_first_name),
        'surname', btrim(p_surname),
        'email', inv.invitee_email,
        'phones', case when inv.invitee_phone is null then '[]'::jsonb else jsonb_build_array(btrim(inv.invitee_phone)) end,
        'teci_stage_id', v_stage1,
        'teci_verified_at', now()),
      null);
    v_outcome := 'added';
  else
    select teci_stage_id into v_current from public.people
     where id = v_person and church_id = v_church and anonymised_at is null;
    if not found then raise exception 'That person is no longer on record' using errcode = 'P0002'; end if;
    if v_current is null then
      -- people_guard keeps the verification only when the TECi Coordinator gives it.
      update public.people set teci_stage_id = v_stage1, teci_verified_at = now() where id = v_person;
      v_outcome := coalesce(v_outcome, 'stage_set');
    else
      -- Already in TECi: never lowered.
      v_outcome := coalesce(v_outcome, 'already_in_teci');
    end if;
  end if;

  update public.kyc_invitations
     set attended_at = now(), attended_by = auth.uid(), person_id = v_person
   where id = inv.id;

  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, auth.uid(), 'kyc_attended', 'kyc_invitations', inv.id,
          jsonb_build_object('outcome', v_outcome));

  return jsonb_build_object('person_id', v_person, 'outcome', v_outcome);
end $$;
revoke all on function public.kyc_record_attended(uuid, text, text) from public, anon;
grant execute on function public.kyc_record_attended(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------- 4. duplicate check + in_unit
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
  if not app.has_any_role(array['teci_coordinator','operations_lead']::public.app_role[]) then
    raise exception 'permission denied' using errcode = '42501';
  end if;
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
                       and a.status not in ('cancelled', 'no_show')) as serving,
             exists (select 1 from public.unit_memberships m
                     where m.church_id = per.church_id and m.person_id = per.id
                       and m.status = 'active') as in_unit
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
        'has_active_assignment', p.serving,
        'in_unit', p.in_unit
      );
    end loop;
  end loop;
  return results;
end;
$$;
revoke all on function public.kyc_duplicate_check(jsonb) from public, anon;
grant execute on function public.kyc_duplicate_check(jsonb) to authenticated;

-- ---------------------------------------------------------------- 5. feedback limits
create or replace function app.app_feedback_limit() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if (select count(*) from public.app_feedback
       where submitted_by = new.submitted_by and created_at > now() - interval '1 day') >= 10 then
    raise exception 'You have sent 10 pieces of feedback today; please try again tomorrow' using errcode = '54000';
  end if;
  return new;
end $$;
revoke all on function app.app_feedback_limit() from public, anon, authenticated;
create trigger app_feedback_limit before insert on public.app_feedback
  for each row execute function app.app_feedback_limit();

-- Kept 12 months (recorded in the DPIA), then deleted by a nightly job.
create or replace function app.app_feedback_retention() returns integer
language plpgsql security definer set search_path = ''
as $$
declare n integer;
begin
  delete from public.app_feedback where created_at < now() - interval '12 months';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function app.app_feedback_retention() from public, anon, authenticated;
grant execute on function app.app_feedback_retention() to service_role;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('gsquad-feedback-retention', '50 2 * * *', 'select app.app_feedback_retention()');
  end if;
end $$;
