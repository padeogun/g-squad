-- -------------------------------------------------------------------------------------
-- Migration 54 (Paul, 4 Dec 2026):
--   1. Leader details can be edited by the leader themselves and by the G-Squad
--      Coordinator: display name, contact details (email and phones on their own member
--      record) and sign-in email. Sign-in email changes go through Supabase Auth: a leader
--      changes their own in the app (Supabase confirms by email); the Coordinator ASKS to
--      change another leader's, and the Resident Pastor approves before the leader-account
--      Edge Function sends the confirmation link (review 57 T01: otherwise the Coordinator
--      could take over a login by giving an address they control).
--   2. Deleting a member or a leader is asked for and then approved by the Operations Lead:
--        * a member: the G-Squad Coordinator, or a Team Lead for a member serving only in
--          teams they lead; approval anonymises the record (UK GDPR erasure: names, contact
--          and faith details gone; counts and history stay);
--        * a leader: the G-Squad Coordinator; approval ends their roles, switches the
--          account off and blocks sign-in (the Edge Function, with the service key, does the
--          last step). They stay a G-Squad member. The Resident Pastor is told.
--      The Operations Lead is told of each request.
-- Security review 57 (fixed before first applied): T01 Resident Pastor approval for another
-- leader's sign-in email; T03 a deleted member's KYC invitations go and request reasons are
-- cleared; T04 approval re-checks who is deleted (never the Resident Pastor, the approver,
-- or the last Operations Lead / Coordinator); T05 an approved leader deletion is finished by
-- a scheduled job if the Edge Function did not; T06 display names are unique in a church;
-- T07 the old address is told before the new one gets a link, changes are rate-limited;
-- T08 a deleted member's login (without roles) is switched off too.
-- (T02: 'Confirm email' and 'Secure email change' must be ON in Supabase Auth: go-live.)
-- -------------------------------------------------------------------------------------

-- ================================================================ notice kinds
alter table public.leader_notices drop constraint if exists leader_notices_kind_check;
alter table public.leader_notices add constraint leader_notices_kind_check check (kind in (
  'member_linked', 'member_unlinked',
  'restore_requested', 'restore_declined', 'restore_applied', 'restore_withdrawn',
  'attendance_deleted',
  'deletion_requested', 'deletion_declined', 'member_deleted', 'leader_deleted',
  'signin_email_changed', 'signin_email_requested'));

-- ================================================================ 1. editing leader details
-- A leader may update their own account row (the display name only; app.app_user_self_edit).
drop policy if exists app_users_self_update on public.app_users;
create policy app_users_self_update on public.app_users for update to authenticated
  using (id = (select auth.uid()) and church_id = (select app.current_church_id()))
  with check (id = (select auth.uid()) and church_id = (select app.current_church_id()));

create or replace function app.app_user_self_edit() returns trigger
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  -- Changing your own account: only the display name, unless you may run accounts anyway
  -- (whose other limits, K02/K04, still apply in app.app_user_guard).
  if old.id = (select auth.uid())
     and not app.has_any_role(array['operations_lead','gsquad_coordinator','resident_pastor']::public.app_role[])
     and (to_jsonb(new) - 'display_name') <> (to_jsonb(old) - 'display_name') then
    raise exception 'You can change your own display name here; ask the G-Squad Coordinator for anything else' using errcode = '42501';
  end if;
  -- T06: names are how approvers and notices tell leaders apart, so no two alike in a church.
  if new.display_name is distinct from old.display_name
     and exists (select 1 from public.app_users u where u.church_id = new.church_id and u.id <> new.id
                 and lower(btrim(u.display_name)) = lower(btrim(new.display_name))) then
    raise exception 'Another leader already has that name; add something to tell you apart' using errcode = '23505';
  end if;
  return new;
end $$;
revoke all on function app.app_user_self_edit() from public, anon, authenticated;
create trigger zz_app_user_self_edit before update on public.app_users
  for each row execute function app.app_user_self_edit();

-- Contact details on a leader's own member record: by the leader, or the G-Squad
-- Coordinator (the Resident Pastor's only by the Resident Pastor). Logged.
create or replace function public.set_leader_contact(p_user uuid, p_email text, p_phones text[])
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_me uuid := (select auth.uid());
  v_person uuid;
begin
  select u.person_id into v_person from public.app_users u
   where u.id = p_user and u.church_id = app.current_church_id();
  if not (p_user = v_me or app.has_role('gsquad_coordinator')) then
    raise exception 'Only the leader or the G-Squad Coordinator changes these details' using errcode = '42501';
  end if;
  if p_user <> v_me and exists (select 1 from public.role_assignments ra where ra.user_id = p_user and ra.is_active and ra.role = 'resident_pastor') then
    raise exception 'Only the Resident Pastor changes their own details' using errcode = '42501';
  end if;
  if v_person is null then
    raise exception 'Link this login to its member record first (Leaders > Member record)' using errcode = '22023';
  end if;
  if coalesce(cardinality(p_phones), 0) > 3 then
    raise exception 'At most three phone numbers' using errcode = '22023';
  end if;
  -- The people table's own checks validate the email and phone formats. The mark lets
  -- app.people_guard accept a leader's change to their own email and phones only.
  perform set_config('gsquad.leader_contact', v_person::text, true);
  update public.people
     set email = nullif(lower(btrim(p_email)), ''),
         phones = coalesce((select array_agg(btrim(x)) from unnest(p_phones) x where btrim(x) <> ''), '{}')
   where id = v_person and anonymised_at is null;
  if not found then raise exception 'This member record cannot be changed' using errcode = '22023'; end if;
  perform set_config('gsquad.leader_contact', '', true);
  perform app.audit('leader_contact_changed', 'people', v_person);
end $$;
revoke all on function public.set_leader_contact(uuid, text, text[]) from public, anon;
grant execute on function public.set_leader_contact(uuid, text, text[]) to authenticated;

-- A leader's own contact details (for the Leaders page edit form): the leader and the
-- Coordinator only; nothing else about the member record.
create or replace function public.leader_contact(p_user uuid)
returns table (email text, phones text[])
language sql stable security definer set search_path = ''
as $$
  select p.email, p.phones from public.app_users u join public.people p on p.id = u.person_id
  where u.id = p_user and u.church_id = app.current_church_id()
    and (p_user = (select auth.uid()) or app.has_role('gsquad_coordinator'))
$$;
revoke all on function public.leader_contact(uuid) from public, anon;
grant execute on function public.leader_contact(uuid) to authenticated;

-- May the caller change another leader's sign-in email (checked by the leader-account Edge
-- Function as the caller)? The G-Squad Coordinator, for a leader in their church who holds
-- no senior role (an account-takeover guard: a senior login's sign-in stays with its owner
-- or the Resident Pastor's own action). Never your own: that is done in the app.
create or replace function public.can_change_signin_email(p_user uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select app.has_role('gsquad_coordinator')
     and p_user <> (select auth.uid())
     and exists (select 1 from public.app_users u where u.id = p_user and u.church_id = app.current_church_id())
     and not exists (select 1 from public.role_assignments ra where ra.user_id = p_user and ra.is_active
                     and ra.role in ('resident_pastor','gsquad_coordinator','operations_lead','pastoral_lead','teci_coordinator'))
$$;
revoke all on function public.can_change_signin_email(uuid) from public, anon;
grant execute on function public.can_change_signin_email(uuid) to authenticated;

-- T01: the Coordinator asks; the Resident Pastor approves; only then does the Edge Function
-- send the confirmation link. The new address is kept only until it is sent or refused.
create table public.signin_email_requests (
  id            uuid primary key default gen_random_uuid(),
  church_id     uuid not null default app.current_church_id() references public.churches(id) on delete cascade,
  user_id       uuid not null references public.app_users(id) on delete cascade,
  new_email     text check (new_email is null or (char_length(new_email) <= 254 and new_email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$')),
  requested_by  uuid references public.app_users(id) on delete set null,
  status        text not null default 'pending' check (status in ('pending','sending','sent','declined','expired')),
  decided_by    uuid references public.app_users(id) on delete set null,
  decided_at    timestamptz,
  created_at    timestamptz not null default now()
);
create unique index signin_email_one_pending on public.signin_email_requests (user_id) where status in ('pending','sending');
alter table public.signin_email_requests enable row level security;
revoke all on public.signin_email_requests from public, anon, authenticated;
grant select (id, church_id, user_id, requested_by, status, decided_by, decided_at, created_at) on public.signin_email_requests to authenticated;
-- The Resident Pastor (approver) and the Coordinator see the requests, never the address
-- itself (it goes only to the Edge Function, for the Resident Pastor's approval).
create policy signin_email_requests_read on public.signin_email_requests for select to authenticated
  using (church_id = (select app.current_church_id())
         and app.has_any_role(array['resident_pastor','gsquad_coordinator']::public.app_role[]));
create trigger signin_email_requests_audit after insert or update or delete on public.signin_email_requests
  for each row execute function app.audit_row_change();

create or replace function public.request_signin_email_change(p_user uuid, p_email text) returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare v_id uuid; v_email text := lower(btrim(coalesce(p_email, '')));
begin
  if not public.can_change_signin_email(p_user) then
    raise exception 'Only the G-Squad Coordinator asks to change another leader''s sign-in email, and never a senior leader''s' using errcode = '42501';
  end if;
  -- T07: at most two asks for one leader in seven days.
  if (select count(*) from public.signin_email_requests where user_id = p_user and created_at > now() - interval '7 days') >= 2 then
    raise exception 'Their sign-in email has been asked to change twice this week already' using errcode = '22023';
  end if;
  insert into public.signin_email_requests (church_id, user_id, new_email, requested_by)
  values (app.current_church_id(), p_user, v_email, (select auth.uid()))
  returning id into v_id;
  perform app.write_leader_notice(app.current_church_id(), 'resident_pastor', 'signin_email_requested', p_user,
                                  jsonb_build_object('request', v_id));
  return v_id;
exception when unique_violation then
  raise exception 'A change of their sign-in email is already waiting' using errcode = '23505';
end $$;

-- The Resident Pastor approves (the Edge Function, as the Resident Pastor): claims the
-- request and returns the address to send to, re-checking that the leader is still not
-- senior. A failed send gives it back (public.release_signin_email_change).
create or replace function public.claim_signin_email_change(p_id uuid)
returns table (user_id uuid, new_email text)
language plpgsql volatile security definer set search_path = ''
as $$
declare rq public.signin_email_requests;
begin
  if not app.has_role('resident_pastor') then
    raise exception 'The Resident Pastor approves sign-in email changes' using errcode = '42501';
  end if;
  select * into rq from public.signin_email_requests where id = p_id and church_id = app.current_church_id() for update;
  if not found or rq.status <> 'pending' then raise exception 'This request is no longer waiting' using errcode = '22023'; end if;
  if rq.created_at < now() - interval '7 days' then
    update public.signin_email_requests set status = 'expired', new_email = null where id = p_id;
    raise exception 'This request has lapsed (7 days)' using errcode = '22023';
  end if;
  if exists (select 1 from public.role_assignments ra where ra.user_id = rq.user_id and ra.is_active
             and ra.role in ('resident_pastor','gsquad_coordinator','operations_lead','pastoral_lead','teci_coordinator')) then
    update public.signin_email_requests set status = 'declined', new_email = null, decided_by = (select auth.uid()), decided_at = now() where id = p_id;
    raise exception 'They now hold a senior role: they change their own sign-in email' using errcode = '42501';
  end if;
  update public.signin_email_requests set status = 'sending', decided_by = (select auth.uid()), decided_at = now() where id = p_id;
  return query select rq.user_id, rq.new_email;
end $$;

create or replace function public.finish_signin_email_change(p_id uuid, p_sent boolean) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app.has_role('resident_pastor') then raise exception 'Not allowed' using errcode = '42501'; end if;
  update public.signin_email_requests
     set status = case when p_sent then 'sent' else 'pending' end,
         new_email = case when p_sent then null else new_email end
   where id = p_id and church_id = app.current_church_id() and status = 'sending';
  if p_sent then
    perform app.audit('signin_email_change_sent', 'app_users', (select user_id from public.signin_email_requests where id = p_id));
  end if;
end $$;

create or replace function public.decline_signin_email_change(p_id uuid) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app.has_role('resident_pastor') then
    raise exception 'The Resident Pastor decides sign-in email changes' using errcode = '42501';
  end if;
  update public.signin_email_requests set status = 'declined', new_email = null, decided_by = (select auth.uid()), decided_at = now()
   where id = p_id and church_id = app.current_church_id() and status = 'pending';
  if not found then raise exception 'This request is no longer waiting' using errcode = '22023'; end if;
end $$;

revoke all on function public.request_signin_email_change(uuid, text), public.claim_signin_email_change(uuid),
  public.finish_signin_email_change(uuid, boolean), public.decline_signin_email_change(uuid) from public, anon;
grant execute on function public.request_signin_email_change(uuid, text), public.claim_signin_email_change(uuid),
  public.finish_signin_email_change(uuid, boolean), public.decline_signin_email_change(uuid) to authenticated;

-- Re-created from its current definition; the only change is marked "Migration 54".
CREATE OR REPLACE FUNCTION app.people_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if app.is_system() then return new; end if;

  if tg_op = 'INSERT' then
    -- The TECi stage is set by the TECi Coordinator (or the Ops Lead), not on entry.
    if new.teci_stage_id is not null
       and not app.has_any_role(array['teci_coordinator','operations_lead','gsquad_coordinator']::public.app_role[]) then
      raise exception 'Only the TECi Coordinator can set a TECi stage' using errcode = '42501';
    end if;
    -- The TECi Coordinator adds members who have completed a TECi level.
    if new.teci_stage_id is null and not app.has_any_role(array['unit_lead','operations_lead','gsquad_coordinator']::public.app_role[]) then
      raise exception 'Choose the TECi stage they have completed' using errcode = '22023';
    end if;
    -- SECURITY REVIEW 13 (S04): the TECi route records the minimum: name, email and the stage.
    -- create_member (and a direct insert) accepted birthdays, marital status, anniversaries,
    -- area, availability and so on from the TECi Coordinator, who cannot edit or correct the
    -- record afterwards (only the G-Squad Coordinator can until they join a team). The rest is
    -- added once the Operations Lead has put them in a team and their Team Lead can edit them.
    if not app.has_any_role(array['unit_lead','operations_lead','gsquad_coordinator']::public.app_role[])
       and (new.birth_day is not null or new.birth_month is not null or new.marital_status is not null
            or new.anniversary_day is not null or new.anniversary_month is not null or new.area is not null
            or new.greatness_community_id is not null or new.available_hours_month is not null
            or coalesce(cardinality(new.preferred_times), 0) > 0 or new.date_left is not null
            or new.status <> 'active' or new.celebration_opt_in
            or coalesce(cardinality(new.phones), 0) > 0 or coalesce(cardinality(new.other_emails), 0) > 0
            or new.consent_notice_version is not null or new.consent_at is not null) then
      raise exception 'The TECi Coordinator records only a name, email address and TECi stage; the rest is added when they join a team'
        using errcode = '42501';
    end if;
    if new.teci_verified_at is not null and new.teci_stage_id is not null and app.has_role('teci_coordinator') then
      new.teci_verified_at := now();
      new.teci_verified_by := (select auth.uid());
    else
      new.teci_verified_at := null;
      new.teci_verified_by := null;
    end if;
    new.anonymised_at := null;
    return new;
  end if;

  -- An anonymised record stays anonymised (migration 15, L02).
  if old.anonymised_at is not null then
    raise exception 'This record has been anonymised and cannot be changed' using errcode = '42501';
  end if;

  -- UPDATE: identity columns never change through the API.
  if new.id <> old.id or new.church_id <> old.church_id or new.created_by is distinct from old.created_by then
    raise exception 'id, church and creator cannot be changed' using errcode = '42501';
  end if;
  -- Anonymising goes through app.anonymise() (migration 8, F09).
  if current_setting('gsquad.anonymising', true) = 'on' then
    if new.anonymised_at is null or new.email is not null or new.area is not null
       or cardinality(new.phones) > 0 or cardinality(new.other_emails) > 0
       or new.status <> 'left' or new.birth_day is not null or new.anniversary_day is not null then
      raise exception 'The anonymising marker may only be used to anonymise' using errcode = '42501';
    end if;
    return new;
  end if;
  if new.anonymised_at is distinct from old.anonymised_at then
    raise exception 'Use public.anonymise_person() to anonymise a record' using errcode = '42501';
  end if;
  -- Decision 1 (migration 16): the TECi stage of an existing member is the TECi Coordinator's alone.
  if new.teci_stage_id is distinct from old.teci_stage_id and not app.has_role('teci_coordinator') then
    raise exception 'Only the TECi Coordinator can change a TECi stage' using errcode = '42501';
  end if;
  -- Verification: only the TECi Coordinator, always as themselves and now.
  if new.teci_verified_at is distinct from old.teci_verified_at or new.teci_verified_by is distinct from old.teci_verified_by then
    if not app.has_role('teci_coordinator') then
      raise exception 'Only the TECi Coordinator can verify a TECi stage' using errcode = '42501';
    end if;
    if new.teci_verified_at is not null then
      if new.teci_stage_id is null then
        raise exception 'Set a TECi stage before verifying it' using errcode = '22023';
      end if;
      new.teci_verified_at := now();
      new.teci_verified_by := (select auth.uid());
    else
      new.teci_verified_by := null;
    end if;
  elsif new.teci_stage_id is distinct from old.teci_stage_id then
    -- A changed stage is unverified until it is confirmed again.
    new.teci_verified_at := null;
    new.teci_verified_by := null;
  end if;
  -- Migration 54: a leader changing their own contact details through
  -- public.set_leader_contact (which marks the record): email and phones only.
  if current_setting('gsquad.leader_contact', true) = old.id::text
     and old.id = (select u.person_id from public.app_users u where u.id = (select auth.uid()))
     and (to_jsonb(new) - 'email' - 'phones' - 'updated_at') = (to_jsonb(old) - 'email' - 'phones' - 'updated_at') then
    return new;
  end if;
  -- Someone who is not this person's editor (the TECi Coordinator route) changes TECi only.
  if not app.can_edit_person(old.id)
     and (to_jsonb(new) - 'teci_stage_id' - 'teci_verified_at' - 'teci_verified_by' - 'updated_at')
         <> (to_jsonb(old) - 'teci_stage_id' - 'teci_verified_at' - 'teci_verified_by' - 'updated_at') then
    raise exception 'Only their Team Lead or the G-Squad Coordinator can edit this record' using errcode = '42501';
  end if;
  return new;
end $function$;

-- ================================================================ 2. deletion requests
create table public.deletion_requests (
  id            uuid primary key default gen_random_uuid(),
  church_id     uuid not null default app.current_church_id() references public.churches(id) on delete cascade,
  kind          text not null check (kind in ('member', 'leader')),
  person_id     uuid,          -- kind = member (no FK: the record is anonymised, not deleted)
  user_id       uuid,          -- kind = leader
  subject_name  text,          -- as it was, cleared once the request ends (data minimisation)
  reason        text check (reason is null or char_length(reason) <= 300),
  requested_by  uuid references public.app_users(id) on delete set null,
  status        text not null default 'pending' check (status in ('pending','approved','applied','declined','withdrawn','expired')),
  decided_by    uuid references public.app_users(id) on delete set null,
  decided_at    timestamptz,
  applied_at    timestamptz,
  created_at    timestamptz not null default now(),
  check ((kind = 'member') = (person_id is not null) and (kind = 'leader') = (user_id is not null))
);
create unique index deletion_requests_one_pending_member on public.deletion_requests (person_id) where status in ('pending','approved');
create unique index deletion_requests_one_pending_leader on public.deletion_requests (user_id) where status in ('pending','approved');
alter table public.deletion_requests enable row level security;
revoke all on public.deletion_requests from public, anon, authenticated;
grant select on public.deletion_requests to authenticated;
-- The Operations Lead (approver) and G-Squad Coordinator see all; a requester sees their own.
create policy deletion_requests_read on public.deletion_requests for select to authenticated
  using (church_id = (select app.current_church_id())
         and (app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])
              or requested_by = (select auth.uid())));
create trigger deletion_requests_audit after insert or update or delete on public.deletion_requests
  for each row execute function app.audit_row_change();

-- Is this member serving only in teams the caller leads (and in at least one)?
create or replace function app.only_in_my_teams(p_person uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.unit_memberships m where m.person_id = p_person and m.status <> 'ended')
     and not exists (select 1 from public.unit_memberships m
                     where m.person_id = p_person and m.status <> 'ended' and not app.is_unit_lead_of(m.unit_id))
$$;
revoke all on function app.only_in_my_teams(uuid) from public, anon, authenticated;

create or replace function public.request_member_deletion(p_person uuid, p_reason text default null)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare v_church uuid := app.current_church_id(); v_id uuid; v_name text;
begin
  select p.first_name || ' ' || p.surname into v_name from public.people p
   where p.id = p_person and p.church_id = v_church and p.anonymised_at is null;
  if v_name is null then raise exception 'Member not found' using errcode = 'P0002'; end if;
  if not (app.has_role('gsquad_coordinator')
          or (app.has_role('unit_lead') and app.only_in_my_teams(p_person))) then
    raise exception 'The G-Squad Coordinator, or the Team Lead of every team they serve in, asks for this' using errcode = '42501';
  end if;
  if exists (select 1 from public.app_users u join public.role_assignments ra on ra.user_id = u.id and ra.is_active
             where u.person_id = p_person) then
    raise exception 'They are a leader: ask to delete the leader first (Leaders)' using errcode = '23514';
  end if;
  insert into public.deletion_requests (church_id, kind, person_id, subject_name, reason, requested_by)
  values (v_church, 'member', p_person, v_name, nullif(btrim(left(p_reason, 300)), ''), (select auth.uid()))
  returning id into v_id;
  perform app.write_leader_notice(v_church, 'operations_lead', 'deletion_requested', (select auth.uid()),
                                  -- No member name in the notice: it would outlive the erasure.
                                  jsonb_build_object('request', v_id, 'kind', 'member'));
  return v_id;
exception when unique_violation then
  raise exception 'Deleting them has already been asked for' using errcode = '23505';
end $$;

create or replace function public.request_leader_deletion(p_user uuid, p_reason text default null)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare v_church uuid := app.current_church_id(); v_id uuid; v_name text;
begin
  if not app.has_role('gsquad_coordinator') then
    raise exception 'The G-Squad Coordinator asks to delete a leader' using errcode = '42501';
  end if;
  select u.display_name into v_name from public.app_users u where u.id = p_user and u.church_id = v_church;
  if v_name is null then raise exception 'Leader not found' using errcode = 'P0002'; end if;
  if p_user = (select auth.uid()) then raise exception 'Someone else asks to delete your own login' using errcode = '42501'; end if;
  if exists (select 1 from public.role_assignments ra where ra.user_id = p_user and ra.is_active and ra.role = 'resident_pastor') then
    raise exception 'The Resident Pastor''s login cannot be deleted this way' using errcode = '42501';
  end if;
  insert into public.deletion_requests (church_id, kind, user_id, subject_name, reason, requested_by)
  values (v_church, 'leader', p_user, v_name, nullif(btrim(left(p_reason, 300)), ''), (select auth.uid()))
  returning id into v_id;
  perform app.write_leader_notice(v_church, 'operations_lead', 'deletion_requested', p_user,
                                  jsonb_build_object('request', v_id, 'kind', 'leader'));
  -- Paul, 4 Dec 2026: the Resident Pastor is told of every leader deletion request, as well
  -- as when it is approved (app.finish_leader_deletion).
  perform app.write_leader_notice(v_church, 'resident_pastor', 'deletion_requested', p_user,
                                  jsonb_build_object('request', v_id, 'kind', 'leader'));
  return v_id;
exception when unique_violation then
  raise exception 'Deleting this leader has already been asked for' using errcode = '23505';
end $$;

-- The Operations Lead decides. A member is anonymised at once. A leader's request becomes
-- 'approved'; the leader-account Edge Function then finishes it with the service key
-- (app.finish_leader_deletion) and blocks sign-in.
create or replace function public.decide_deletion(p_id uuid, p_approve boolean)
returns text
language plpgsql volatile security definer set search_path = ''
as $$
declare rq public.deletion_requests; v_me uuid := (select auth.uid());
begin
  if p_approve is null then raise exception 'Say whether it is approved' using errcode = '22023'; end if;
  if not app.has_role('operations_lead') then
    raise exception 'The Operations Lead approves deletions' using errcode = '42501';
  end if;
  select * into rq from public.deletion_requests where id = p_id and church_id = app.current_church_id() for update;
  if not found then raise exception 'Request not found' using errcode = 'P0002'; end if;
  if rq.status <> 'pending' then raise exception 'This request is no longer waiting' using errcode = '22023'; end if;
  if rq.requested_by = v_me then raise exception 'Someone else approves your own request' using errcode = '42501'; end if;
  if rq.created_at < now() - interval '30 days' then
    update public.deletion_requests set status = 'expired', subject_name = null, reason = null where id = p_id;
    return 'expired';
  end if;
  if not p_approve then
    update public.deletion_requests set status = 'declined', decided_by = v_me, decided_at = now(), subject_name = null, reason = null where id = p_id;
    return 'declined';
  end if;
  if rq.kind = 'member' then
    -- Still not a leader (they may have been given a role since the request).
    if exists (select 1 from public.app_users u join public.role_assignments ra on ra.user_id = u.id and ra.is_active
               where u.person_id = rq.person_id) then
      raise exception 'They have become a leader since: delete the leader first' using errcode = '23514';
    end if;
    -- T08: a login linked to them (without roles) is switched off too.
    update public.app_users set is_active = false where person_id = rq.person_id and is_active;
    -- T03: KYC invitations hold their name and contact details: removed.
    delete from public.kyc_invitations where person_id = rq.person_id;
    perform app.anonymise(rq.person_id);
    update public.deletion_requests set status = 'applied', decided_by = v_me, decided_at = now(), applied_at = now(),
           subject_name = null, reason = null where id = p_id;
    perform app.audit('deletion_applied', 'people', rq.person_id);
    return 'applied';
  end if;
  -- T04: who is deleted is checked again now, not only when asked.
  if rq.user_id = v_me then raise exception 'Someone else approves deleting your own login' using errcode = '42501'; end if;
  if exists (select 1 from public.role_assignments ra where ra.user_id = rq.user_id and ra.is_active and ra.role = 'resident_pastor') then
    raise exception 'The Resident Pastor''s login cannot be deleted this way' using errcode = '42501';
  end if;
  if exists (select 1 from public.role_assignments ra where ra.user_id = rq.user_id and ra.is_active
             and ra.role in ('operations_lead','gsquad_coordinator')
             and not exists (select 1 from public.role_assignments o where o.church_id = ra.church_id and o.role = ra.role
                             and o.is_active and o.user_id <> rq.user_id)) then
    raise exception 'They are the only % : give the role to someone else first', 'Operations Lead or G-Squad Coordinator' using errcode = '23514';
  end if;
  update public.deletion_requests set status = 'approved', decided_by = v_me, decided_at = now() where id = p_id;
  return 'approved';
end $$;

-- Finishing an approved leader deletion: service key only (the Edge Function). Ends every
-- role, switches the account off, and tells the Resident Pastor.
create or replace function app.finish_leader_deletion(p_id uuid) returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare rq public.deletion_requests;
begin
  select * into rq from public.deletion_requests where id = p_id for update;
  if not found or rq.kind <> 'leader' or rq.status <> 'approved' then
    raise exception 'No approved leader deletion to finish' using errcode = '22023';
  end if;
  update public.role_assignments set is_active = false where user_id = rq.user_id and is_active;
  update public.app_users set is_active = false where id = rq.user_id;
  update public.deletion_requests set status = 'applied', applied_at = now() where id = p_id;
  insert into public.leader_notices (church_id, audience, kind, subject_user, subject_name, detail, changed_by, changed_by_name)
  values (rq.church_id, 'resident_pastor', 'leader_deleted', rq.user_id, rq.subject_name,
          jsonb_build_object('request', p_id), rq.decided_by,
          (select display_name from public.app_users where id = rq.decided_by));
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (rq.church_id, rq.decided_by, 'leader_deleted', 'app_users', rq.user_id, jsonb_build_object('request', p_id));
  update public.deletion_requests set subject_name = null, reason = null where id = p_id;
  return rq.user_id;
end $$;
revoke all on function app.finish_leader_deletion(uuid) from public, anon, authenticated;
grant execute on function app.finish_leader_deletion(uuid) to service_role;
-- The Edge Function reaches it through the API, which serves only the public schema.
create or replace function public.finish_leader_deletion(p_id uuid) returns uuid
language sql volatile security definer set search_path = ''
as $$ select app.finish_leader_deletion(p_id) $$;
revoke all on function public.finish_leader_deletion(uuid) from public, anon, authenticated;
grant execute on function public.finish_leader_deletion(uuid) to service_role;

-- The requester may withdraw a waiting request.
create or replace function public.withdraw_deletion(p_id uuid) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  update public.deletion_requests set status = 'withdrawn', decided_at = now(), subject_name = null, reason = null
   where id = p_id and church_id = app.current_church_id() and status = 'pending' and requested_by = (select auth.uid());
  if not found then raise exception 'Only the person who asked can withdraw a waiting request' using errcode = '42501'; end if;
end $$;

revoke all on function public.request_member_deletion(uuid, text), public.request_leader_deletion(uuid, text),
  public.decide_deletion(uuid, boolean), public.withdraw_deletion(uuid) from public, anon;
grant execute on function public.request_member_deletion(uuid, text), public.request_leader_deletion(uuid, text),
  public.decide_deletion(uuid, boolean), public.withdraw_deletion(uuid) to authenticated;

-- Waiting requests lapse after 30 days (nightly, with the restore tidy).
create or replace function app.deletion_requests_tidy() returns integer
language plpgsql security definer set search_path = ''
as $$
declare n integer;
begin
  update public.deletion_requests set status = 'expired', subject_name = null, reason = null
   where status = 'pending' and created_at < now() - interval '30 days';
  get diagnostics n = row_count;
  -- T05: an approved leader deletion the Edge Function did not finish (approved directly,
  -- or a failure part-way) is finished here: roles end and the account is switched off,
  -- which already stops all access to data. (Blocking Supabase sign-in needs the function.)
  perform app.finish_leader_deletion(d.id) from public.deletion_requests d
   where d.kind = 'leader' and d.status = 'approved' and d.decided_at < now() - interval '15 minutes';
  update public.signin_email_requests set status = 'expired', new_email = null
   where status in ('pending','sending') and created_at < now() - interval '7 days';
  return n;
end $$;
revoke all on function app.deletion_requests_tidy() from public, anon, authenticated;
grant execute on function app.deletion_requests_tidy() to service_role;
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('gsquad-deletion-requests-tidy', '*/15 * * * *', 'select app.deletion_requests_tidy()');
  else
    raise notice 'pg_cron is not available: app.deletion_requests_tidy() is not scheduled';
  end if;
end $$;
