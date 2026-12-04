-- -------------------------------------------------------------------------------------
-- Migration 53 (Paul, 4 Dec 2026):
--   1. Settling in: unticking a step failed ('record "old" has no field "ended_on"').
--   2. Leader notices: a second kind of notice, for the Resident Pastor and the Operations
--      Lead, beside the leadership notices of migration 39. First uses: a login linked to or
--      unlinked from a member record (Resident Pastor), and attendance restore requests
--      (Resident Pastor and Operations Lead). Inform only; ticked as seen.
--   3. Every leader is a member: giving any leader role needs the login linked to an active
--      member record, and a leader holding roles cannot be unlinked (anonymising still clears
--      the link). Go-live (sending to members) waits until every leader is linked.
--   4. Restoring attendance from a backup needs approval: a request, approved by both the
--      Resident Pastor and the Operations Lead (an Operations Lead's own request counts as
--      theirs), then applied. Calling the old restore directly is no longer possible.
--   5. KYC is TECi Stage 1: each church has one built-in event type, "TECi Stage 1 - Know
--      Your Church". Nobody marks a type as KYC any more; the built-in type cannot be
--      renamed, switched off or deleted.
-- -------------------------------------------------------------------------------------

-- ================================================================ 1. Settling in
CREATE OR REPLACE FUNCTION app.growth_record_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_person uuid := case when tg_op = 'DELETE' then old.person_id else new.person_id end;
  p public.people;
  v_today date := (now() at time zone 'Europe/London')::date;
begin
  if app.is_system() then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  -- Decision of 25 Nov 2026: a member's open pairings end when they leave (people.status
  -- becomes 'left'). app.end_pairings_on_leaving sets the end date; whoever marked the member
  -- as left may not edit the other person in the pairing, so this one change (an end date,
  -- today or earlier, nothing else) is let through when either person has left.
  -- (Nested: PL/pgSQL looks up old.ended_on even when an earlier test is false.)
  -- SECURITY REVIEW 27 (P04): or on the day it starts, for a pairing dated to start later
  -- (only the system can write one). app.end_pairings_on_leaving never ends a pairing before
  -- it starts, so without this a future-dated pairing stopped the member being marked as
  -- left, and stopped an erasure request (anonymise_person) for them.
  if tg_op = 'UPDATE' and tg_table_name = 'member_mentors' then
    if old.ended_on is null and new.ended_on is not null and new.ended_on <= greatest(v_today, old.started_on)
     and new.id = old.id and new.church_id = old.church_id and new.person_id = old.person_id
     and new.mentor_person_id = old.mentor_person_id and new.kind = old.kind
     and new.started_on = old.started_on and new.set_by is not distinct from old.set_by
     and new.created_at = old.created_at
     and exists (select 1 from public.people x
                 where x.id in (old.person_id, old.mentor_person_id) and x.status = 'left') then
      return new;
    end if;
  end if;
  if tg_op = 'DELETE' then
    if app.person_gone(old.person_id) then
      return old;
    end if;
    -- (Nested: only member_mentors has a mentor column.)
    if tg_table_name = 'member_mentors' then
      if app.person_gone(old.mentor_person_id) then
        return old;
      end if;
    end if;
  end if;

  select * into p from public.people where id = v_person and church_id = app.current_church_id();
  if not found or p.anonymised_at is not null then
    raise exception 'Member not found' using errcode = '42501';
  end if;
  -- Their Team Lead or the G-Squad Coordinator; the TECi Coordinator may also record courses.
  if not (app.can_edit_person(v_person)
          or (tg_table_name = 'course_completions' and app.has_role('teci_coordinator'))) then
    raise exception 'Only the member''s Team Lead or the G-Squad Coordinator can change this' using errcode = '42501';
  end if;
  -- Decision of 25 Nov 2026 (all courses the same): every course completion is treated like
  -- the faith fields, so only someone who may see this member's faith records one.
  if tg_table_name = 'course_completions' and not app.can_see_faith(v_person) then
    raise exception 'Only the member''s Team Lead or the G-Squad Coordinator can change this' using errcode = '42501';
  end if;
  if tg_op = 'DELETE' then
    -- SECURITY REVIEW 26 (T04): a pairing is ended, never rewritten, so it is not deleted
    -- either (delete and re-add would rewrite its history). A slip may be taken back on
    -- the day it was recorded while it is still open; after that, end it.
    -- Decision of 25 Nov 2026: the G-Squad Coordinator may remove a pairing at any time.
    -- Migration 53: nested, because PL/pgSQL looks up old.ended_on even when the table test
    -- is false, so unticking a Settling-in step (assimilation_steps has no ended_on) failed
    -- with 'record "old" has no field "ended_on"'.
    if tg_table_name = 'member_mentors' then
      if not app.has_role('gsquad_coordinator')
         and (old.ended_on is not null or (old.created_at at time zone 'Europe/London')::date <> v_today) then
        raise exception 'End this pairing instead; only a pairing named today can be taken back' using errcode = '42501';
      end if;
    end if;
    -- SECURITY REVIEW 27 (P02): the Coordinator may now remove any pairing, history and all,
    -- so every removal by a leader is logged (who, which member, which pairing). Cascades
    -- and anonymising returned above and are not logged here.
    if tg_table_name = 'member_mentors' then
      perform app.audit('remove_pairing', 'member_mentors', old.person_id,
                        jsonb_build_object('pairing', old.id, 'kind', old.kind, 'mentor', old.mentor_person_id,
                                           'started_on', old.started_on, 'ended_on', old.ended_on));
    end if;
    return old;
  end if;

  -- SECURITY REVIEW 26 (T04): the row's own id does not change either.
  if tg_op = 'UPDATE' and (new.id <> old.id or new.person_id <> old.person_id or new.church_id <> old.church_id) then
    raise exception 'A record cannot be moved to another member' using errcode = '42501';
  end if;

  if tg_table_name = 'assimilation_steps' then
    if tg_op = 'UPDATE' and new.step <> old.step then
      raise exception 'Record another step instead' using errcode = '42501';
    end if;
    if new.done_on > v_today then
      raise exception 'A step is recorded once it has happened' using errcode = '23514';
    end if;
    new.recorded_by := (select auth.uid());
    new.recorded_at := now();

  elsif tg_table_name = 'course_completions' then
    if tg_op = 'UPDATE' and new.course_type_id <> old.course_type_id then
      raise exception 'Record the other course instead' using errcode = '42501';
    end if;
    if new.completed_on > v_today then
      raise exception 'A course is recorded once it is completed' using errcode = '23514';
    end if;
    if tg_op = 'INSERT' and not exists (select 1 from public.course_types t where t.id = new.course_type_id and t.is_active) then
      raise exception 'That course is switched off' using errcode = '23514';
    end if;
    new.recorded_by := (select auth.uid());
    new.recorded_at := now();

  else -- member_mentors
    if tg_op = 'UPDATE' then
      -- A pairing is ended, never rewritten: only the end date may be set, once.
      if new.mentor_person_id <> old.mentor_person_id or new.kind <> old.kind or new.started_on <> old.started_on
         or new.set_by is distinct from old.set_by or new.created_at <> old.created_at then
        raise exception 'End this pairing and start a new one instead' using errcode = '42501';
      end if;
      if old.ended_on is not null then
        raise exception 'This pairing has already ended' using errcode = '23514';
      end if;
      if new.ended_on is not null and new.ended_on > v_today then
        raise exception 'A pairing ends today or earlier' using errcode = '23514';
      end if;
      return new;
    end if;
    -- A new pairing: the person beside them is a current member of this church, not themselves.
    -- SECURITY REVIEW 26 (T02): and someone the person naming them may read. Otherwise a Team
    -- Lead could name (and so learn the status of) anyone in the church by id, beyond the
    -- people the page offers them. Same answer whichever way it fails.
    if not app.can_read_person(new.mentor_person_id)
       or not exists (select 1 from public.people m
                   where m.id = new.mentor_person_id and m.church_id = new.church_id
                     and m.status = 'active' and m.anonymised_at is null) then
      raise exception 'Choose an active G-Squad member' using errcode = '23514';
    end if;
    if new.started_on > v_today then
      raise exception 'A pairing starts today or earlier' using errcode = '23514';
    end if;
    if new.ended_on is not null then
      raise exception 'A new pairing starts open' using errcode = '23514';
    end if;
    new.set_by := (select auth.uid());
    new.created_at := now();
  end if;
  return new;
end $function$;


-- ================================================================ 2. Leader notices
create table public.leader_notices (
  id           uuid primary key default gen_random_uuid(),
  church_id    uuid not null references public.churches(id) on delete restrict,
  -- Who it is for: one row per audience role.
  audience     public.app_role not null check (audience in ('resident_pastor', 'operations_lead')),
  kind         text not null check (kind in ('member_linked', 'member_unlinked',
                                             'restore_requested', 'restore_declined', 'restore_applied', 'restore_withdrawn')),
  -- The account it is about, with names as they were (no foreign keys: a notice outlives
  -- the account or member it names, as in migration 39).
  subject_user uuid,
  subject_name text,
  detail       jsonb not null default '{}',
  changed_by   uuid,
  changed_by_name text,
  created_at   timestamptz not null default now(),
  seen_by      uuid,
  seen_at      timestamptz,
  emailed_at   timestamptz,
  unique (church_id, id),
  check ((seen_by is null) = (seen_at is null))
);
create index leader_notices_unseen on public.leader_notices (church_id, audience, created_at desc) where seen_at is null;
comment on table public.leader_notices is
  'Migration 53: notices for the Resident Pastor / Operations Lead (member links, restore requests). Inform only.';

-- Writes one notice. The audience's own changes are marked seen at once.
create or replace function app.write_leader_notice(p_church uuid, p_audience public.app_role, p_kind text,
                                                   p_subject uuid, p_detail jsonb) returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_by uuid := (select auth.uid());
  v_own boolean := v_by is not null and app.has_role(p_audience);
begin
  if app.sample_data_running() then return; end if;
  insert into public.leader_notices (church_id, audience, kind, subject_user, subject_name, detail,
                                     changed_by, changed_by_name, seen_by, seen_at)
  values (p_church, p_audience, p_kind, p_subject,
          (select u.display_name from public.app_users u where u.id = p_subject),
          coalesce(p_detail, '{}'), v_by,
          (select u.display_name from public.app_users u where u.id = v_by),
          case when v_own then v_by end, case when v_own then now() end);
end $$;
revoke all on function app.write_leader_notice(uuid, public.app_role, text, uuid, jsonb) from public, anon, authenticated;

-- Only the seen tick changes, and only to the reader's own id and now.
create or replace function app.leader_notice_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if (to_jsonb(new) - array['seen_by','seen_at']) <> (to_jsonb(old) - array['seen_by','seen_at']) then
    raise exception 'Only the seen tick changes on a notice' using errcode = '42501';
  end if;
  if new.seen_by is not null then
    new.seen_by := (select auth.uid());
    new.seen_at := now();
  else
    new.seen_at := null;
  end if;
  return new;
end $$;
revoke all on function app.leader_notice_guard() from public, anon, authenticated;
create trigger leader_notices_guard before update on public.leader_notices
  for each row execute function app.leader_notice_guard();

alter table public.leader_notices enable row level security;
-- K01: Supabase grants everything on new tables; only reading and the seen tick here.
revoke all on public.leader_notices from public, anon, authenticated;
grant select, update (seen_by, seen_at) on public.leader_notices to authenticated;
create policy leader_notices_read on public.leader_notices for select to authenticated
  using (church_id = (select app.current_church_id()) and app.has_role(audience));
create policy leader_notices_update on public.leader_notices for update to authenticated
  using (church_id = (select app.current_church_id()) and app.has_role(audience))
  with check (church_id = (select app.current_church_id()) and app.has_role(audience));

-- A login linked to, changed or unlinked from a member record: tell the Resident Pastor
-- (review 55 R03). System changes too (an anonymised member's link being cleared).
-- Migration 52's guard, re-created: the only change is marked "Migration 53".
CREATE OR REPLACE FUNCTION app.app_user_link_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- Service role (invites, imports), SQL editor and scheduled jobs: not limited.
  if app.is_system() then return new; end if;
  if tg_op = 'UPDATE' and new.person_id is not distinct from old.person_id then return new; end if;
  -- New accounts come from the invite function (service role); a member link is set afterwards.
  if tg_op = 'INSERT' and new.person_id is null then return new; end if;
  -- R01: the link is being cleared because the member is anonymised (app.anonymise) or their
  -- record deleted (foreign key): always allowed, so erasure is never undone.
  if tg_op = 'UPDATE' and new.person_id is null
     and not exists (select 1 from public.people p where p.id = old.person_id and p.anonymised_at is null) then
    return new;
  end if;
  -- R02: the same per-person lock as app.role_rules / app.limited_role_rules.
  perform pg_advisory_xact_lock(hashtextextended('gsquad.role_rules:' || new.id::text, 0));

  -- Migration 53: a new login is linked as it is created by whoever may invite (the Operations
  -- Lead too), since every leader is a member; changing an existing link stays with the
  -- Resident Pastor or G-Squad Coordinator. Either way the Resident Pastor is told.
  if not (app.has_any_role(array['resident_pastor', 'gsquad_coordinator']::public.app_role[])
          or (tg_op = 'INSERT' and app.has_role('operations_lead'))) then
    raise exception 'Only the Resident Pastor or G-Squad Coordinator links a login to a member record' using errcode = '42501';
  end if;
  if exists (select 1 from public.role_assignments ra
             where ra.user_id = new.id and ra.is_active and ra.role = 'resident_pastor')
     and not app.has_role('resident_pastor') then
    raise exception 'Only the Resident Pastor links the Resident Pastor''s login' using errcode = '42501';
  end if;
  if new.person_id is not null and not exists (
       select 1 from public.people p
       where p.id = new.person_id and p.church_id = new.church_id
         and p.status = 'active' and p.anonymised_at is null) then
    raise exception 'Choose an active G-Squad member' using errcode = '22023';
  end if;
  if new.person_id is not null and exists (
       select 1 from public.app_users u where u.person_id = new.person_id and u.id <> new.id) then
    raise exception 'That member is already linked to another login' using errcode = '23505';
  end if;
  -- R02: a TECi Coordinator or Newsletter Editor must stay a Maturity member (migration 51).
  if exists (select 1 from public.role_assignments ra
             where ra.user_id = new.id and ra.is_active and ra.role in ('teci_coordinator', 'newsletter_editor'))
     and cardinality(app.maturity_purpose_ids(new.church_id)) > 0
     and not app.is_maturity_member_as(new.id, new.person_id) then
    raise exception 'They hold the TECi Coordinator or Newsletter Editor role, which needs a Maturity member. Remove that role first.'
      using errcode = '42501';
  end if;
  return new;
end $function$;

create or replace function app.tell_member_link() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- A new login linked as it is invited, or a link changed later.
  if tg_op = 'INSERT' then
    if new.person_id is null then return null; end if;
    perform app.write_leader_notice(new.church_id, 'resident_pastor', 'member_linked', new.id,
      jsonb_build_object('member', (select p.first_name || ' ' || p.surname from public.people p where p.id = new.person_id),
                         'invited', true));
    return null;
  end if;
  if new.person_id is not distinct from old.person_id then return null; end if;
  perform app.write_leader_notice(new.church_id, 'resident_pastor',
    case when new.person_id is null then 'member_unlinked' else 'member_linked' end, new.id,
    jsonb_build_object(
      'member', (select p.first_name || ' ' || p.surname from public.people p where p.id = new.person_id),
      'previous_member', (select p.first_name || ' ' || p.surname from public.people p where p.id = old.person_id),
      'anonymised', old.person_id is not null and new.person_id is null
                    and exists (select 1 from public.people p where p.id = old.person_id and p.anonymised_at is not null)));
  return null;
end $$;
revoke all on function app.tell_member_link() from public, anon, authenticated;
create trigger app_users_tell_member_link after insert or update of person_id on public.app_users
  for each row execute function app.tell_member_link();

-- ================================================================ 3. Every leader is a member
create or replace function app.leader_must_be_member() returns trigger
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if new.is_active and (tg_op = 'INSERT' or not old.is_active or new.user_id <> old.user_id)
     and not exists (select 1 from public.app_users u join public.people p on p.id = u.person_id
                     where u.id = new.user_id and p.status = 'active' and p.anonymised_at is null) then
    raise exception 'Link this leader''s login to their member record first (Leaders > Member record): every leader is a G-Squad member'
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.leader_must_be_member() from public, anon, authenticated;
-- Named to fire after the role guards (z_limited_role_rules), so who-may-give answers first.
create trigger zz_leader_must_be_member before insert or update on public.role_assignments
  for each row execute function app.leader_must_be_member();

-- A leader with roles cannot be unlinked (change the link instead). Anonymising clears it
-- regardless (app.app_user_link_guard returns before this, migration 52 R01).
create or replace function app.app_user_keep_member() returns trigger
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if new.person_id is null and old.person_id is not null
     and exists (select 1 from public.people p where p.id = old.person_id and p.anonymised_at is null)
     and exists (select 1 from public.role_assignments ra where ra.user_id = new.id and ra.is_active) then
    raise exception 'A leader with roles stays linked to a member record: change the link, or remove their roles first'
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.app_user_keep_member() from public, anon, authenticated;
create trigger zz_app_user_keep_member before update of person_id on public.app_users
  for each row execute function app.app_user_keep_member();

-- Go-live: sending to members is not switched on while a leader is unlinked.
create or replace function app.go_live_leaders_linked() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- As app.church_settings_guard: the SQL editor / service role is not checked.
  if app.is_system() then return new; end if;
  if new.newsletter_live and not old.newsletter_live
     and exists (select 1 from public.app_users u
                 where u.church_id = new.church_id and u.is_active
                   and exists (select 1 from public.role_assignments ra where ra.user_id = u.id and ra.is_active)
                   and not exists (select 1 from public.people p where p.id = u.person_id and p.status = 'active' and p.anonymised_at is null)) then
    raise exception 'Every leader must be linked to their member record (Leaders > Member record) before sending to members is switched on'
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.go_live_leaders_linked() from public, anon, authenticated;
create trigger church_settings_leaders_linked before update on public.church_settings
  for each row execute function app.go_live_leaders_linked();

-- The Leaders page lists leaders not yet linked.
create or replace function public.unlinked_leaders() returns table (user_id uuid)
language sql stable security definer set search_path = ''
as $$
  select u.id from public.app_users u
  where u.church_id = app.current_church_id()
    and app.has_any_role(array['resident_pastor','gsquad_coordinator','operations_lead']::public.app_role[])
    and exists (select 1 from public.role_assignments ra where ra.user_id = u.id and ra.is_active)
    and not exists (select 1 from public.people p where p.id = u.person_id and p.status = 'active' and p.anonymised_at is null)
$$;
revoke all on function public.unlinked_leaders() from public, anon;
grant execute on function public.unlinked_leaders() to authenticated;

-- ================================================================ 4. Restore needs approval
create table public.attendance_restore_requests (
  id            uuid primary key default gen_random_uuid(),
  church_id     uuid not null default app.current_church_id() references public.churches(id) on delete cascade,
  requested_by  uuid references public.app_users(id) on delete set null,
  rows          jsonb not null check (jsonb_typeof(rows) = 'array' and jsonb_array_length(rows) <= 10000),
  row_count     int not null,
  backup_exported_at text check (backup_exported_at is null or char_length(backup_exported_at) <= 40),
  status        text not null default 'pending' check (status in ('pending', 'applying', 'applied', 'declined', 'withdrawn', 'expired')),
  rp_approved_by  uuid, rp_approved_at  timestamptz,
  ops_approved_by uuid, ops_approved_at timestamptz,
  decided_by    uuid, decided_at timestamptz,
  applied_count int,
  created_at    timestamptz not null default now()
);
-- One waiting request per church at a time.
create unique index attendance_restore_one_pending on public.attendance_restore_requests (church_id)
  where status in ('pending', 'applying');
alter table public.attendance_restore_requests enable row level security;
revoke all on public.attendance_restore_requests from public, anon, authenticated;
grant select on public.attendance_restore_requests to authenticated;
create policy restore_requests_read on public.attendance_restore_requests for select to authenticated
  using (church_id = (select app.current_church_id())
         and app.has_any_role(array['resident_pastor','operations_lead','gsquad_coordinator']::public.app_role[]));
create trigger attendance_restore_requests_audit after insert or update or delete on public.attendance_restore_requests
  for each row execute function app.audit_row_change();

-- Is an approved restore being applied in this transaction? (read by the attendance guard)
create or replace function app.restore_in_progress() returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.attendance_restore_requests r
                 where r.id::text = nullif(current_setting('gsquad.attendance_restore', true), '')
                   and r.status = 'applying' and r.church_id = app.current_church_id())
$$;
revoke all on function app.restore_in_progress() from public, anon, authenticated;

CREATE OR REPLACE FUNCTION app.service_attendance_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_today date := (now() at time zone 'Europe/London')::date;
  -- Migration 53: or an approved restore being applied (app.apply_attendance_restore marks
  -- its own transaction with the request id; the request must be in 'applying').
  v_senior boolean := app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])
                      or app.restore_in_progress();
begin
  if app.is_system() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    -- Row-level security already limits deleting to the Operations Lead and Coordinator.
    -- SECURITY REVIEW 47 O02: a delete is the biggest correction of all, so it is logged too,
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
end $function$;


-- Checks every row of a backup before it is stored (the same casts the restore uses), so a
-- bad file is refused at the request, not at the approval.
create or replace function app.check_restore_rows(p_rows jsonb) returns int
language plpgsql immutable set search_path = ''
as $$
declare r jsonb; n int := 0;
begin
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'The backup must hold a list of rows' using errcode = '22023';
  end if;
  if jsonb_array_length(p_rows) > 10000 then
    raise exception 'Backup file is too large: more than 10,000 rows' using errcode = '22023';
  end if;
  for r in select value from jsonb_array_elements(p_rows) loop
    perform (r->>'service_date')::date, (r->>'section')::public.service_section,
            (r->>'males')::int, (r->>'females')::int, (r->>'infants')::int, (r->>'cars')::int,
            (r->>'male_teachers')::int, (r->>'female_teachers')::int,
            (r->>'youtube_viewers')::int, (r->>'instagram_viewers')::int, (r->>'other_viewers')::int;
    if char_length(coalesce(r->>'other_channel', '')) > 200 then
      raise exception 'Row % has an over-long channel name', n + 1 using errcode = '22023';
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function app.check_restore_rows(jsonb) from public, anon, authenticated;

-- Applies an approved request: deletes the church's attendance and loads the backup. Runs
-- inside the deciding transaction, marked so the attendance guard treats it as senior.
create or replace function app.apply_attendance_restore(p_id uuid) returns int
language plpgsql volatile security definer set search_path = ''
as $$
declare
  rq public.attendance_restore_requests;
  v_row jsonb; n int := 0;
begin
  select * into rq from public.attendance_restore_requests where id = p_id for update;
  update public.attendance_restore_requests set status = 'applying' where id = p_id;
  perform set_config('gsquad.attendance_restore', p_id::text, true);
  delete from public.service_attendance where church_id = rq.church_id;
  for v_row in select value from jsonb_array_elements(rq.rows) loop
    insert into public.service_attendance (church_id, service_date, section, males, females, infants, cars,
      male_teachers, female_teachers, youtube_viewers, instagram_viewers, other_channel, other_viewers)
    values (rq.church_id, (v_row->>'service_date')::date, (v_row->>'section')::public.service_section,
      (v_row->>'males')::int, (v_row->>'females')::int, (v_row->>'infants')::int, (v_row->>'cars')::int,
      (v_row->>'male_teachers')::int, (v_row->>'female_teachers')::int,
      (v_row->>'youtube_viewers')::int, (v_row->>'instagram_viewers')::int,
      v_row->>'other_channel', (v_row->>'other_viewers')::int);
    n := n + 1;
  end loop;
  perform set_config('gsquad.attendance_restore', '', true);
  -- The stored backup is no longer needed once applied (data minimisation).
  update public.attendance_restore_requests set status = 'applied', applied_count = n, rows = '[]' where id = p_id;
  return n;
end $$;
revoke all on function app.apply_attendance_restore(uuid) from public, anon, authenticated;

-- Ask for a restore: the Operations Lead or G-Squad Coordinator uploads the backup.
create or replace function public.request_attendance_restore(p_rows jsonb, p_exported_at text default null)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_ops boolean := app.has_role('operations_lead');
  v_n int; v_id uuid;
begin
  if not app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Operations Lead or G-Squad Coordinator asks for a restore' using errcode = '42501';
  end if;
  -- Requests older than 7 days lapse.
  update public.attendance_restore_requests set status = 'expired'
   where church_id = v_church and status = 'pending' and created_at < now() - interval '7 days';
  if exists (select 1 from public.attendance_restore_requests where church_id = v_church and status in ('pending','applying')) then
    raise exception 'A restore is already waiting for approval' using errcode = '23505';
  end if;
  v_n := app.check_restore_rows(p_rows);
  insert into public.attendance_restore_requests (church_id, requested_by, rows, row_count, backup_exported_at,
                                                  ops_approved_by, ops_approved_at)
  values (v_church, (select auth.uid()), p_rows, v_n, left(p_exported_at, 40),
          case when v_ops then (select auth.uid()) end, case when v_ops then now() end)
  returning id into v_id;
  perform app.write_leader_notice(v_church, 'resident_pastor', 'restore_requested', (select auth.uid()),
                                  jsonb_build_object('request', v_id, 'rows', v_n));
  perform app.write_leader_notice(v_church, 'operations_lead', 'restore_requested', (select auth.uid()),
                                  jsonb_build_object('request', v_id, 'rows', v_n));
  return v_id;
end $$;

-- Approve or decline. The Resident Pastor and the Operations Lead each approve their part;
-- when both have, the restore runs. Either may decline. Never one's own request for the
-- Resident Pastor's part.
create or replace function public.decide_attendance_restore(p_id uuid, p_approve boolean)
returns text
language plpgsql volatile security definer set search_path = ''
as $$
declare
  rq public.attendance_restore_requests;
  v_me uuid := (select auth.uid());
  v_rp boolean := app.has_role('resident_pastor');
  v_ops boolean := app.has_role('operations_lead');
  n int;
begin
  if p_approve is null then raise exception 'Say whether it is approved' using errcode = '22023'; end if;
  select * into rq from public.attendance_restore_requests
   where id = p_id and church_id = app.current_church_id() for update;
  if not found then raise exception 'Restore request not found' using errcode = 'P0002'; end if;
  if not (v_rp or v_ops) then
    raise exception 'Only the Resident Pastor or Operations Lead decides a restore' using errcode = '42501';
  end if;
  if rq.status <> 'pending' then raise exception 'This request is no longer waiting' using errcode = '22023'; end if;
  if rq.created_at < now() - interval '7 days' then
    update public.attendance_restore_requests set status = 'expired' where id = p_id;
    return 'expired';
  end if;
  if not p_approve then
    update public.attendance_restore_requests set status = 'declined', decided_by = v_me, decided_at = now(), rows = '[]' where id = p_id;
    perform app.write_leader_notice(rq.church_id, a, 'restore_declined', rq.requested_by, jsonb_build_object('request', p_id))
      from unnest(array['resident_pastor','operations_lead']::public.app_role[]) a;
    return 'declined';
  end if;
  if v_rp and rq.rp_approved_by is null then
    if rq.requested_by = v_me then
      raise exception 'Someone else approves your own request' using errcode = '42501';
    end if;
    update public.attendance_restore_requests set rp_approved_by = v_me, rp_approved_at = now() where id = p_id;
  elsif v_ops and rq.ops_approved_by is null then
    update public.attendance_restore_requests set ops_approved_by = v_me, ops_approved_at = now() where id = p_id;
  else
    raise exception 'You have already approved this request' using errcode = '22023';
  end if;
  select * into rq from public.attendance_restore_requests where id = p_id;
  if rq.rp_approved_by is not null and rq.ops_approved_by is not null then
    n := app.apply_attendance_restore(p_id);
    perform app.write_leader_notice(rq.church_id, a, 'restore_applied', rq.requested_by,
                                    jsonb_build_object('request', p_id, 'rows', n))
      from unnest(array['resident_pastor','operations_lead']::public.app_role[]) a;
    return 'applied';
  end if;
  return 'approved';
end $$;

-- The requester may withdraw a waiting request.
create or replace function public.withdraw_attendance_restore(p_id uuid) returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare rq public.attendance_restore_requests;
begin
  select * into rq from public.attendance_restore_requests
   where id = p_id and church_id = app.current_church_id() for update;
  if not found or rq.requested_by is distinct from (select auth.uid()) or rq.status <> 'pending' then
    raise exception 'Only the person who asked can withdraw a waiting request' using errcode = '42501';
  end if;
  update public.attendance_restore_requests set status = 'withdrawn', decided_by = rq.requested_by, decided_at = now(), rows = '[]' where id = p_id;
  perform app.write_leader_notice(rq.church_id, a, 'restore_withdrawn', rq.requested_by, jsonb_build_object('request', p_id))
    from unnest(array['resident_pastor','operations_lead']::public.app_role[]) a;
end $$;

revoke all on function public.request_attendance_restore(jsonb, text), public.decide_attendance_restore(uuid, boolean),
  public.withdraw_attendance_restore(uuid) from public, anon;
grant execute on function public.request_attendance_restore(jsonb, text), public.decide_attendance_restore(uuid, boolean),
  public.withdraw_attendance_restore(uuid) to authenticated;

-- The old one-step restore is closed: restores go through approval.
revoke execute on function public.restore_service_attendance(jsonb) from authenticated;

-- Stored backups are cleared when a request ends; any left (e.g. lapsed) are cleared nightly.
create or replace function app.restore_requests_tidy() returns integer
language plpgsql security definer set search_path = ''
as $$
declare n integer;
begin
  update public.attendance_restore_requests set status = 'expired', rows = '[]'
   where status = 'pending' and created_at < now() - interval '7 days';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function app.restore_requests_tidy() from public, anon, authenticated;
grant execute on function app.restore_requests_tidy() to service_role;
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('gsquad-restore-requests-tidy', '20 3 * * *', 'select app.restore_requests_tidy()');
  else
    raise notice 'pg_cron is not available: app.restore_requests_tidy() is not scheduled';
  end if;
end $$;

-- ================================================================ 5. KYC = TECi Stage 1
alter table public.project_types add column if not exists is_builtin boolean not null default false;

-- Each church's built-in KYC type. Any type marked by hand before is unmarked (live had none).
update public.project_types set is_teci_kyc = false where is_teci_kyc and not is_builtin;
insert into public.project_types (church_id, name, default_level, is_active, is_teci_kyc, is_builtin)
select c.id, 'TECi Stage 1 – Know Your Church', 'church', true, true, true
from public.churches c
where not exists (select 1 from public.project_types t where t.church_id = c.id and t.is_builtin and t.is_teci_kyc);

create or replace function app.kyc_type_for_new_church() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.project_types (church_id, name, default_level, is_active, is_teci_kyc, is_builtin)
  values (new.id, 'TECi Stage 1 – Know Your Church', 'church', true, true, true);
  return new;
end $$;
revoke all on function app.kyc_type_for_new_church() from public, anon, authenticated;
create trigger kyc_type_for_new_church after insert on public.churches
  for each row execute function app.kyc_type_for_new_church();

-- Nobody marks a type as KYC or built-in, and the built-in type stays as it is.
create or replace function app.project_type_builtin_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return coalesce(new, old); end if;
  if tg_op = 'INSERT' then
    if new.is_teci_kyc or new.is_builtin then
      raise exception 'The KYC event type is built in: use "TECi Stage 1 – Know Your Church"' using errcode = '42501';
    end if;
    return new;
  end if;
  if tg_op = 'DELETE' then
    -- Deleting the whole church (app.church_delete_builtin_types marks it) removes it too.
    if old.is_builtin and current_setting('gsquad.church_deleting', true) is distinct from old.church_id::text then
      raise exception 'The built-in KYC event type cannot be deleted' using errcode = '42501';
    end if;
    return old;
  end if;
  if new.is_teci_kyc <> old.is_teci_kyc or new.is_builtin <> old.is_builtin then
    raise exception 'The KYC event type is built in: use "TECi Stage 1 – Know Your Church"' using errcode = '42501';
  end if;
  if old.is_builtin and (new.name <> old.name or not new.is_active or new.church_id <> old.church_id) then
    raise exception 'The built-in KYC event type cannot be renamed or switched off' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app.project_type_builtin_guard() from public, anon, authenticated;
create trigger project_types_builtin_guard before insert or update or delete on public.project_types
  for each row execute function app.project_type_builtin_guard();

-- A church being deleted takes its built-in type with it (project_types restricts the
-- church's deletion otherwise).
create or replace function app.church_delete_builtin_types() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform set_config('gsquad.church_deleting', old.id::text, true);
  delete from public.project_types where church_id = old.id and is_builtin;
  perform set_config('gsquad.church_deleting', '', true);
  return old;
end $$;
revoke all on function app.church_delete_builtin_types() from public, anon, authenticated;
create trigger churches_delete_builtin_types before delete on public.churches
  for each row execute function app.church_delete_builtin_types();
