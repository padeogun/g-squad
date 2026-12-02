-- =====================================================================================
-- Migration 41: the Greatness Brief is sent by the G-Squad Coordinator, not the Resident
-- Pastor (Paul's decision, 2 Dec 2026).
--
-- The Resident Pastor still gives the final approval and may send an issue back. Two powers
-- move from the Resident Pastor to the Coordinator alone:
--   1. "Send now" / "Try again" on an approved issue (app.issue_guard);
--   2. the one-time go-live switch "Start sending to members" (app.church_settings_guard).
-- 3. (Paul, 2 Dec 2026, review 40 B05) an issue the Resident Pastor approves AFTER its send
--    time is not sent by itself: it waits for the Coordinator's "Send now"
--    (public.newsletter_claim_due).
-- 4. Go-live also waits until nobody holds two of the three senior roles (see migration 42).
-- Stopping sending to members stays open to the Resident Pastor, Coordinator and Operations
-- Lead, because it is an emergency brake. Both functions are copied from migration 27 with
-- only those lines changed (applied migrations are never edited), plus one go-live check
-- added by security review 40 (B02: no sample people left when sending is switched on).
-- =====================================================================================

create or replace function app.issue_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_content_changed boolean;
  v_editor boolean;
  v_in_progress boolean;
  v_version text;
begin
  if tg_op = 'INSERT' then
    if not app.is_system() then
      new.status := 'draft';
      new.coordinator_approved_by := null; new.coordinator_approved_at := null;
      new.pastor_approved_by := null; new.pastor_approved_at := null; new.sent_at := null;
      new.send_now_at := null; new.send_started_at := null; new.send_attempts := 0;
      new.send_error := null; new.sent_as_test := false;
      new.send_live := null; new.approved_version := null;   -- SECURITY REVIEW 18 (Y01, Y02)
    end if;
    return new;
  end if;

  if new.project_id <> old.project_id or new.church_id <> old.church_id or new.issue_month <> old.issue_month then
    raise exception 'An issue cannot move' using errcode = '42501';
  end if;

  -- Sending is done by the email job (service role) only; a sent issue is final.
  if old.status = 'sent' then
    raise exception 'A sent issue cannot be changed' using errcode = '23514';
  end if;
  if app.is_system() then
    if new.status = 'sent' and old.status <> 'approved' then
      raise exception 'Only an approved issue can be sent' using errcode = '23514';
    end if;
    -- SECURITY REVIEW FIX F06 (R18): re-checked at every step, see below.
    if new.status = 'sent' and exists (select 1 from public.newsletter_items i
               where i.issue_id = new.id and i.names_a_person and not i.agreement_ticked) then
      raise exception 'A named item is missing the person''s agreement (R18)' using errcode = '23514';
    end if;
    if new.status = 'sent' then new.sent_at := coalesce(new.sent_at, now()); end if;
    return new;
  end if;
  if new.status = 'sent' then
    raise exception 'Issues are sent by the email job' using errcode = '42501';
  end if;

  v_in_progress := old.send_started_at is not null and old.send_started_at > now() - interval '15 minutes';

  -- "Send now": the G-Squad Coordinator, on an approved issue, changing nothing else.
  -- Migration 41 (Paul, 2 Dec 2026): the Resident Pastor approves but does not send.
  -- SECURITY REVIEW 18 (Y08): also "Try again" once sending has given up (5 attempts), even
  -- part-sent: nobody could restart such an issue, and it stayed approved and unsent for good.
  -- Checked before the "already received" lock below, which would refuse it.
  if new.send_now_at is distinct from old.send_now_at then
    if v_in_progress then
      raise exception 'This issue is being sent and cannot be changed' using errcode = '23514';
    end if;
    if new.send_now_at is null or old.status <> 'approved' or new.status <> 'approved'
       or (old.send_now_at is not null and old.send_attempts < 5)
       or not app.has_role('gsquad_coordinator')
       or (to_jsonb(new) - array['send_now_at','updated_at']) <> (to_jsonb(old) - array['send_now_at','updated_at']) then
      raise exception 'Only the G-Squad Coordinator can send an approved issue now' using errcode = '42501';
    end if;
    new.send_now_at := now();
    new.send_attempts := 0;
    return new;
  end if;

  -- Migration 27: once sending has begun, or anyone has received the issue, it is fixed.
  if exists (select 1 from public.newsletter_deliveries d where d.issue_id = old.id and d.person_id is not null)
     or v_in_progress then
    raise exception 'This issue is being sent and cannot be changed' using errcode = '23514';
  end if;
  -- The sending job's own columns.
  if (new.send_started_at, new.send_attempts, new.send_error, new.sent_as_test, new.sent_at, new.send_live)
     is distinct from (old.send_started_at, old.send_attempts, old.send_error, old.sent_as_test, old.sent_at, old.send_live) then
    raise exception 'Sending is recorded automatically' using errcode = '42501';
  end if;

  if (new.coordinator_approved_by, new.coordinator_approved_at, new.pastor_approved_by, new.pastor_approved_at, new.approved_version)
     is distinct from (old.coordinator_approved_by, old.coordinator_approved_at, old.pastor_approved_by, old.pastor_approved_at, old.approved_version)
     and new.status = old.status then
    raise exception 'Approvals are recorded automatically' using errcode = '42501';
  end if;

  v_editor := app.has_any_role(array['newsletter_editor','operations_lead']::public.app_role[]);
  v_content_changed := (new.headline, new.standfirst, new.pastor_word, new.pastor_name, new.send_on, new.excluded)
                       is distinct from (old.headline, old.standfirst, old.pastor_word, old.pastor_name, old.send_on, old.excluded);

  if v_content_changed and not v_editor then
    raise exception 'Only newsletter editors change the content' using errcode = '42501';
  end if;
  if new.send_on is distinct from old.send_on and new.send_on is not null and new.send_on < current_date then
    raise exception 'The send date cannot be in the past' using errcode = '23514';
  end if;

  -- An edit after any approval sends the issue back to the Coordinator.
  if v_content_changed and old.status in ('awaiting_pastor', 'approved') then
    new.status := 'awaiting_coordinator';
    new.coordinator_approved_by := null; new.coordinator_approved_at := null;
    new.pastor_approved_by := null; new.pastor_approved_at := null;
    new.send_now_at := null; new.approved_version := null;
    new.send_attempts := 0; new.send_error := null; new.send_started_at := null; new.send_live := null;
    return new;
  end if;

  if new.status = old.status then return new; end if;

  -- SECURITY REVIEW FIX F06 (R18): every forward step re-checks named items.
  if new.status in ('awaiting_coordinator', 'awaiting_pastor', 'approved')
     and exists (select 1 from public.newsletter_items i
                 where i.issue_id = new.id and i.names_a_person and not i.agreement_ticked) then
    raise exception 'A named item is missing the person''s agreement (R18)' using errcode = '23514';
  end if;

  -- Leaving "approved" in any direction cancels a pending "Send now".
  new.send_now_at := null;

  if new.status = 'awaiting_coordinator' then
    if not v_editor then
      raise exception 'Only newsletter editors submit an issue' using errcode = '42501';
    end if;
    new.coordinator_approved_by := null; new.coordinator_approved_at := null;
    new.pastor_approved_by := null; new.pastor_approved_at := null;
    new.approved_version := null;
  elsif new.status = 'awaiting_pastor' then
    if old.status <> 'awaiting_coordinator' or not app.has_role('gsquad_coordinator') then
      raise exception 'The G-Squad Coordinator approves first' using errcode = '42501';
    end if;
    -- SECURITY REVIEW 18 (Y01): the Coordinator approves the version they were shown.
    v_version := app.newsletter_content_version(new.id);
    if new.approved_version is distinct from v_version then
      raise exception 'The issue has changed since you opened it. Look at it again, then approve' using errcode = '40001';
    end if;
    new.coordinator_approved_by := (select auth.uid()); new.coordinator_approved_at := now();
    new.pastor_approved_by := null; new.pastor_approved_at := null;   -- F10: cannot be pre-filled
  elsif new.status = 'approved' then
    if old.status <> 'awaiting_pastor' or not app.has_role('resident_pastor') then
      raise exception 'The Resident Pastor approves after the Coordinator' using errcode = '42501';
    end if;
    -- SECURITY REVIEW 18 (Y01, R17): the Resident Pastor approves the version they were shown,
    -- and it must be the one the Coordinator approved. A team update, recognition or gathering
    -- that arrived or changed in between would otherwise go out without the Coordinator's
    -- approval (and, if it changed after the page was opened, without the Pastor's either).
    v_version := app.newsletter_content_version(new.id);
    if new.approved_version is distinct from v_version then
      raise exception 'The issue has changed since you opened it. Look at it again, then approve' using errcode = '40001';
    end if;
    if old.approved_version is distinct from v_version then
      raise exception 'The issue has changed since the G-Squad Coordinator approved it. Return it to the editors so it is approved again'
        using errcode = '23514';
    end if;
    new.pastor_approved_by := (select auth.uid()); new.pastor_approved_at := now();
    -- F10: the Coordinator's approval record cannot be rewritten by the second approver.
    new.coordinator_approved_by := old.coordinator_approved_by; new.coordinator_approved_at := old.coordinator_approved_at;
  elsif new.status = 'draft' then
    if not (v_editor or app.has_any_role(array['gsquad_coordinator','resident_pastor']::public.app_role[])) then
      raise exception 'You cannot return this issue to draft' using errcode = '42501';
    end if;
    new.coordinator_approved_by := null; new.coordinator_approved_at := null;
    new.pastor_approved_by := null; new.pastor_approved_at := null;
    new.approved_version := null;
  end if;
  -- A fresh approval round starts with a clean sending record (and no fixed mode, Y02).
  new.send_attempts := 0; new.send_error := null; new.send_started_at := null; new.send_live := null;
  return new;
end $$;
revoke all on function app.issue_guard() from public, anon, authenticated;
grant execute on function app.issue_guard() to service_role;

create or replace function app.church_settings_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if new.church_id <> old.church_id then
    raise exception 'Church cannot be changed' using errcode = '42501';
  end if;
  if new.purpose_heads_read_pastoral is distinct from old.purpose_heads_read_pastoral
     and not app.has_any_role(array['resident_pastor','gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Resident Pastor or G-Squad Coordinator decides whether Purpose Heads read pastoral notes'
      using errcode = '42501';
  end if;
  -- Migration 41 (Paul, 2 Dec 2026): the G-Squad Coordinator, who sends the Brief, switches on
  -- sending to members at go-live (after the privacy notice). The Resident Pastor approves issues
  -- only. Anyone listed below may still STOP sending: a brake, not a send.
  if new.newsletter_live and not old.newsletter_live and not app.has_role('gsquad_coordinator') then
    raise exception 'Only the G-Squad Coordinator switches on sending to members (after the privacy notice is given)' using errcode = '42501';
  end if;
  -- SECURITY REVIEW 40 B02: the privacy notice is an on-screen tick the database cannot see, but
  -- one go-live condition it can check: no sample people (sample-data.sql's @g-squad.example
  -- addresses) are left in the church. Otherwise one person could switch on sending to members
  -- with invented people still mixed in (CLAUDE.md: never mix sample and real members).
  if new.newsletter_live and not old.newsletter_live
     and exists (select 1 from public.people p
                 where p.church_id = new.church_id and p.email like '%@g-squad.example') then
    raise exception 'Remove the sample data before switching on sending to members' using errcode = '23514';
  end if;
  -- Paul's decision (2 Dec 2026, migration 42): nobody holds two of Resident Pastor, G-Squad
  -- Coordinator and Operations Lead. Accounts that held two before migration 42 (Paul's, for
  -- the test period) keep them until go-live, so go-live waits until none is left.
  -- SECURITY REVIEW 41 C02: switched-off accounts count too. Switching an account off keeps
  -- its role rows, and switching it back on after go-live would bring the two roles back.
  if new.newsletter_live and not old.newsletter_live
     and exists (select 1 from public.role_assignments ra
                 where ra.church_id = new.church_id and ra.is_active
                   and ra.role in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')
                 group by ra.user_id having count(distinct ra.role) > 1) then
    raise exception 'Someone still holds two of Resident Pastor, G-Squad Coordinator and Operations Lead. End one on Leaders before switching on sending to members'
      using errcode = '23514';
  end if;
  if not new.newsletter_live and old.newsletter_live
     and not app.has_any_role(array['resident_pastor','gsquad_coordinator','operations_lead']::public.app_role[]) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  if not app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])
     and (to_jsonb(new) - array['purpose_heads_read_pastoral','newsletter_live','updated_at'])
         <> (to_jsonb(old) - array['purpose_heads_read_pastoral','newsletter_live','updated_at']) then
    raise exception 'Only the Operations Lead or G-Squad Coordinator changes the other settings' using errcode = '42501';
  end if;
  -- SECURITY REVIEW 41 C03 (B05): an issue approved after its send time waits for the
  -- Coordinator's Send now. Moving the send hour later would release it by itself, so while
  -- one waits only the Coordinator (who could press Send now anyway) changes the send hour.
  if new.newsletter_send_hour is distinct from old.newsletter_send_hour
     and not app.has_role('gsquad_coordinator')
     and exists (select 1 from public.newsletter_issues i
                 where i.church_id = new.church_id and i.status = 'approved' and i.send_now_at is null
                   and i.send_on is not null
                   and i.pastor_approved_at > ((i.send_on::timestamp + make_interval(hours => old.newsletter_send_hour)) at time zone 'Europe/London')) then
    raise exception 'An issue is waiting for the G-Squad Coordinator''s Send now. Only the Coordinator can change the send time until then'
      using errcode = '42501';
  end if;
  -- SECURITY REVIEW 18 (Y04): leaders' own sign-in addresses only.
  if new.newsletter_test_recipients is distinct from old.newsletter_test_recipients
     and exists (select 1 from unnest(new.newsletter_test_recipients) t(addr) where not app.is_leader_email(new.church_id, t.addr)) then
    raise exception 'Test addresses must be the sign-in addresses of leaders in the app' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.church_settings_guard() from public, anon, authenticated;
grant execute on function app.church_settings_guard() to service_role;

-- -------------------------------------------------------------------------------------
-- Paul's decision (2 Dec 2026, review 40 B05): an issue approved by the Resident Pastor
-- after its send time is held for the G-Squad Coordinator's "Send now", so nobody is
-- surprised by an issue going out late the moment it is approved. Copied from migration 27
-- with one added condition: sent on its date only if approved by then.
-- -------------------------------------------------------------------------------------
create or replace function public.newsletter_claim_due()
returns table (issue_id uuid, church_id uuid, live boolean)
language plpgsql security definer set search_path = ''
as $$
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  return query
    with due as (
      select i.id from public.newsletter_issues i
      join public.church_settings s on s.church_id = i.church_id
      where i.status = 'approved'
        and (i.send_now_at is not null
             or (i.send_on is not null
                 and now() >= ((i.send_on::timestamp + make_interval(hours => s.newsletter_send_hour)) at time zone 'Europe/London')
                 -- Migration 41 (B05): approved in time for its send date; otherwise held.
                 and i.pastor_approved_at <= ((i.send_on::timestamp + make_interval(hours => s.newsletter_send_hour)) at time zone 'Europe/London')))
        and (i.send_started_at is null or i.send_started_at < now() - interval '15 minutes')
        and i.send_attempts < 5
        and not (coalesce(i.send_live, false) and not s.newsletter_live)
      for update of i skip locked
    ), claimed as (
      update public.newsletter_issues i
         set send_started_at = now(), send_attempts = i.send_attempts + 1,
             send_live = coalesce(i.send_live, s.newsletter_live)
        from due, public.church_settings s
       where i.id = due.id and s.church_id = i.church_id
      returning i.id, i.church_id, i.send_live
    ), released as (
      delete from public.newsletter_deliveries d using claimed c
       where d.issue_id = c.id and d.provider_id is null
      returning d.id
    )
    select c.id, c.church_id, c.send_live from claimed c;
end $$;
revoke all on function public.newsletter_claim_due() from public, anon, authenticated;
grant execute on function public.newsletter_claim_due() to service_role;
