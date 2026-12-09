-- =====================================================================================
-- Migration 66: Time off reasons, decline comments, emails and the leaders-off count
-- (Paul, 8 Dec 2026).
--
-- Why: Paul compared the app's Time off with a "Leadership Absence Manager" specification and
-- chose its best parts for the app:
--   1. The leader may give a reason for their time off (optional, at most 500 characters).
--      This reverses the "no reason" decision of 3 Dec 2026, so the reason is kept narrow:
--        * only the leader, the leaders on its route who decide it (the Resident Pastor only
--          when the route has nobody; the Operations Lead for the Resident Pastor's share while
--          the Resident Pastor is away) and the leader who decided it see it. Never a proxy as
--          such (a Team Lead covering their own Deputy sees it as their decider), never the rest
--          of the leadership, never in an email (SECURITY REVIEW 77, C01);
--        * the column is not readable through the table at all (column grants); the screens
--          read it through absence_list(), which applies the rule above;
--        * it is cleared when the request is declined or cancelled, the night after the time off
--          ends, and whenever the leader removes it (clear_absence_reason); the screen asks for
--          no medical details (C02). Add it to the DPIA.
--   2. Declining needs a comment (at most 500 characters). The leader sees it; approving may
--      carry one too.
--   3. Emails: the leader's approvers when they book, the leader when it is decided or ended
--      early, the proxy when the hand-over starts and when it is no longer needed, the
--      approvers when a waiting request is withdrawn, and the Operations Lead when the
--      Resident Pastor records time off. The database queues them in the same transaction
--      as the change (absence_emails); the send-absence-emails Edge Function sends them,
--      called every 5 minutes by pg_cron and straight after each change by the app.
--      Emails never carry the reason.
--   4. The Dashboard shows how many leaders have taken time off this year.
--   (The Sunday count is worked out on the screens from the dates; nothing is stored.)
--   Covers are the existing proxies (Paul, 8 Dec 2026), so nothing changes there.
--
-- Access lives here (CLAUDE.md): absence_emails has row-level security and no grants to
-- signed-in users; checks are in supabase/tests/10_access_and_rules.sql (section M66).
-- =====================================================================================

-- ---------------------------------------------------------------- 1. new columns
alter table public.absences
  add column reason text check (reason is null or char_length(reason) between 1 and 500),
  add column decision_note text check (decision_note is null or char_length(decision_note) between 1 and 500),
  -- When it was cancelled or ended early, so time off already under way still counts as taken.
  add column cancelled_at timestamptz;

-- The reason and the decision note are not readable through the table: every other column
-- stays readable as before (all leaders see all time off), these two only through
-- absence_list(). Column grants replace the table-wide grant.
revoke select on table public.absences from authenticated;
grant select (id, church_id, user_id, starts_on, ends_on, proxy_user_id, status, approver_role,
              approver_purpose_ids, approver_unit_ids, decided_by, decided_at, holiday_id,
              handed_roles, created_at, cancelled_at)
  on table public.absences to authenticated;

-- Free text from the leader: trimmed, control characters (other than line breaks) removed,
-- empty becomes null. Length is checked by the caller and by the column.
create or replace function app.clean_note(p text) returns text
language sql immutable set search_path = ''
as $$
  select nullif(btrim(regexp_replace(coalesce(p, ''), '[\x01-\x09\x0B\x0C\x0E-\x1F\x7F]', '', 'g')), '')
$$;
revoke all on function app.clean_note(text) from public, anon, authenticated;

-- ---------------------------------------------------------------- 2. the email queue
-- One row per email to send. Recipients are leaders (app_users); their address is read from
-- the sign-in at send time, so it is never copied here. Rows go with their absence.
create table public.absence_emails (
  id          uuid primary key default gen_random_uuid(),
  church_id   uuid not null references public.churches(id) on delete cascade,
  absence_id  uuid not null,
  kind        text not null check (kind in ('approval_needed', 'withdrawn', 'approved', 'declined', 'ended_early',
                                            'proxy_start', 'proxy_released', 'recorded')),
  recipient   uuid not null,
  created_at  timestamptz not null default now(),
  claimed_at  timestamptz,
  attempts    integer not null default 0,
  sent_at     timestamptz,
  -- Why it was not sent (a short sentence, never an address or a key).
  outcome     text check (outcome is null or char_length(outcome) <= 200),
  unique (absence_id, kind, recipient, created_at),
  -- C05: two-part (church, row) links, as elsewhere (P10), so a row can never cross churches.
  foreign key (church_id, absence_id) references public.absences (church_id, id) on delete cascade,
  foreign key (church_id, recipient) references public.app_users (church_id, id) on delete cascade
);
create index absence_emails_due on public.absence_emails (created_at) where sent_at is null;
alter table public.absence_emails enable row level security;
-- Nobody signed in reads or changes the queue; only the server (service role) works it,
-- through the functions below. No policy is created, so row-level security denies all.
revoke all on table public.absence_emails from public, anon, authenticated;

-- The leaders who may decide this absence now (as app.can_decide_absence works it out for
-- the caller, but listed for everyone). If nobody holds the route's role, the Resident
-- Pastor (who may decide any waiting request). Never the leader themselves; never the proxy,
-- except a Deputy's own Team Lead (migration 60). Runs inside the change, as the caller.
create or replace function app.absence_deciders(p_absence uuid) returns setof uuid
language sql stable security definer set search_path = ''
as $$
  with a as (select * from public.absences where id = p_absence),
  holders as (
    select ra.user_id, ra.role, ra.unit_id, ra.purpose_id
    from public.role_assignments ra
    join public.app_users u on u.id = ra.user_id and u.is_active
    join a on a.church_id = ra.church_id
    where ra.is_active
  ),
  route as (
    select h.user_id from holders h, a
    where (a.approver_role = 'unit_lead' and h.role = 'unit_lead' and h.unit_id = any (a.approver_unit_ids))
       or (a.approver_role = 'purpose_head' and h.role = 'purpose_head' and h.purpose_id = any (a.approver_purpose_ids))
       or (a.approver_role = 'gsquad_coordinator' and h.role = 'gsquad_coordinator')
       or (a.approver_role = 'resident_pastor' and h.role = 'resident_pastor')
       -- Migration 51: the Operations Lead decides the Resident Pastor's share while every
       -- Resident Pastor is away (never another Operations Lead's time off).
       or (a.approver_role = 'resident_pastor' and h.role = 'operations_lead' and app.resident_pastor_away()
           and not exists (select 1 from holders x where x.user_id = a.user_id and x.role = 'operations_lead'))
  ),
  eligible as (
    select r.user_id from route r, a
    where r.user_id <> a.user_id
      and (r.user_id is distinct from a.proxy_user_id or a.approver_role = 'unit_lead')
  )
  select distinct user_id from eligible
  union
  select distinct h.user_id from holders h, a
  where h.role = 'resident_pastor' and h.user_id <> a.user_id and h.user_id is distinct from a.proxy_user_id
    and not exists (select 1 from eligible)
$$;
revoke all on function app.absence_deciders(uuid) from public, anon, authenticated;

-- Queue one email (nothing for a missing recipient).
create or replace function app.queue_absence_email(p_absence uuid, p_kind text, p_to uuid) returns void
language sql volatile security definer set search_path = ''
as $$
  insert into public.absence_emails (church_id, absence_id, kind, recipient)
  select a.church_id, a.id, p_kind, p_to from public.absences a
  where a.id = p_absence and p_to is not null
  on conflict do nothing
$$;
revoke all on function app.queue_absence_email(uuid, text, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- 3. booking with a reason
-- request_absence, re-created whole from migration 60. Changes: the optional reason, and the
-- emails (marked "Migration 66").
drop function public.request_absence(date, date, uuid);
create function public.request_absence(p_starts date, p_ends date, p_proxy uuid, p_reason text default null)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_me uuid := (select auth.uid());
  -- Migration 66: the reason, cleaned (null when blank).
  v_reason text := app.clean_note(p_reason);
  r record;
  v_id uuid;
  v_to uuid;
begin
  if not exists (select 1 from public.app_users where id = v_me and church_id = v_church and is_active) then
    raise exception 'Sign in as a leader to book time off' using errcode = '42501';
  end if;
  if p_starts is null or p_ends is null or p_ends < p_starts then
    raise exception 'Give a first and last day, the last on or after the first' using errcode = '22023';
  end if;
  if p_starts < app.london_today() then
    raise exception 'Time off cannot start in the past' using errcode = '22023';
  end if;
  if p_ends - p_starts > 90 then
    raise exception 'Book at most 91 days at a time' using errcode = '22023';
  end if;
  if char_length(v_reason) > 500 then
    raise exception 'Keep the reason to 500 characters or fewer' using errcode = '22023';
  end if;
  -- SECURITY REVIEW 77 (C03): each booking emails the leader's approvers, so at most 10
  -- bookings a day (cancelled ones included).
  if (select count(*) from public.absences where user_id = v_me and created_at > now() - interval '1 day') >= 10 then
    raise exception 'You have booked time off 10 times today; please try again tomorrow' using errcode = '54000';
  end if;
  if p_proxy is null or p_proxy = v_me
     or not exists (select 1 from public.app_users where id = p_proxy and church_id = v_church and is_active) then
    raise exception 'Choose another leader as your proxy' using errcode = '22023';
  end if;
  select * into r from app.absence_route(v_me);
  if r.approver_role is null then
    raise exception 'Only leaders with a role book time off here' using errcode = '42501';
  end if;
  -- P08: the proxy must be a leader with a role; for the Resident Pastor, a senior one.
  if not exists (select 1 from public.role_assignments ra where ra.user_id = p_proxy and ra.is_active
                 and (r.approver_role <> 'none'
                      or ra.role in ('purpose_head','operations_lead','gsquad_coordinator','pastoral_lead'))) then
    raise exception '%', case when r.approver_role = 'none'
      then 'Choose a Purpose Head, the Operations Lead, the G-Squad Coordinator or the Pastoral Lead as proxy'
      else 'Choose a leader who holds a role as your proxy' end using errcode = '22023';
  end if;
  -- Migration 60 (Paul, 5 Dec 2026): the proxy comes from the leader's own team.
  if not app.is_from_team(app.proxy_team_units(v_me), p_proxy) then
    raise exception 'Choose someone from your own team as your proxy (your Deputy, your Team Lead, or a team member who signs in as a leader)'
      using errcode = '22023';
  end if;
  begin
    insert into public.absences (church_id, user_id, starts_on, ends_on, proxy_user_id, status,
                                 approver_role, approver_purpose_ids, approver_unit_ids, decided_by, decided_at, handed_roles, reason)
    values (v_church, v_me, p_starts, p_ends, p_proxy,
            case when r.approver_role = 'none' then 'approved' else 'pending' end,
            r.approver_role, r.purpose_ids, r.unit_ids,
            case when r.approver_role = 'none' then v_me end,
            case when r.approver_role = 'none' then now() end,
            case when r.approver_role = 'none' then app.absence_snapshot(v_me) else '[]'::jsonb end,
            v_reason)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'You already have time off booked for some of these days' using errcode = '23P01';
  end;
  if r.approver_role = 'none' then perform app.absence_holiday(v_id); end if;
  -- Migration 66: emails. Waiting: the leaders who can decide it. Recorded at once (the
  -- Resident Pastor): the proxy, whose hand-over is set, and the Operations Lead (the Deputy
  -- Resident Pastor, who decides in the Resident Pastor's place while they are away).
  if r.approver_role = 'none' then
    perform app.queue_absence_email(v_id, 'proxy_start', p_proxy);
    for v_to in select distinct ra.user_id from public.role_assignments ra join public.app_users u on u.id = ra.user_id and u.is_active
                where ra.church_id = v_church and ra.is_active and ra.role = 'operations_lead' and ra.user_id <> v_me and ra.user_id <> p_proxy loop
      perform app.queue_absence_email(v_id, 'recorded', v_to);
    end loop;
  else
    for v_to in select * from app.absence_deciders(v_id) loop
      perform app.queue_absence_email(v_id, 'approval_needed', v_to);
    end loop;
  end if;
  -- The reason is never copied into the audit log (only whether one was given).
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, v_me, 'absence_requested', 'absences', v_id,
          jsonb_build_object('starts_on', p_starts, 'ends_on', p_ends, 'route', r.approver_role, 'proxy', p_proxy,
                             'holiday', (select holiday_id from public.absences where id = v_id),
                             'reason_given', v_reason is not null));
  return v_id;
end $$;

-- ---------------------------------------------------------------- 4. deciding with a comment
-- decide_absence, re-created whole from migration 51. Changes: the comment (required to
-- decline) and the emails (marked "Migration 66").
drop function public.decide_absence(uuid, boolean);
create function public.decide_absence(p_id uuid, p_approve boolean, p_comment text default null)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_note text := app.clean_note(p_comment);
  a public.absences;
  r record;
begin
  if p_approve is null then raise exception 'Say whether it is approved' using errcode = '22023'; end if;
  -- Migration 66: a decline says why; any comment is at most 500 characters.
  if not p_approve and v_note is null then
    raise exception 'Say why it is declined' using errcode = '22023';
  end if;
  if char_length(v_note) > 500 then
    raise exception 'Keep the comment to 500 characters or fewer' using errcode = '22023';
  end if;
  select * into a from public.absences where id = p_id and church_id = v_church for update;
  if not found then raise exception 'Time off not found' using errcode = 'P0002'; end if;
  if not app.can_decide_absence(p_id) then
    raise exception 'You cannot decide this time off (it is decided by the leader''s own lead)' using errcode = '42501';
  end if;
  -- P03: refuse if the leader's roles (and so the route) changed since they booked.
  select * into r from app.absence_route(a.user_id);
  if p_approve and (r.approver_role is distinct from a.approver_role
       or coalesce(r.purpose_ids, '{}') is distinct from a.approver_purpose_ids
       or coalesce(r.unit_ids, '{}') is distinct from a.approver_unit_ids) then
    raise exception 'Their roles have changed since this was booked; ask them to book again' using errcode = '22023';
  end if;
  update public.absences
     set status = case when p_approve then 'approved' else 'declined' end,
         decided_by = (select auth.uid()), decided_at = now(),
         decision_note = v_note,
         -- C02: a declined request no longer needs its reason.
         reason = case when p_approve then a.reason end,
         handed_roles = case when p_approve then app.absence_snapshot(a.user_id) else '[]'::jsonb end
   where id = p_id;
  if p_approve then perform app.absence_holiday(p_id); end if;
  -- Migration 66: the leader hears the decision; the proxy hears their hand-over is set.
  perform app.queue_absence_email(p_id, case when p_approve then 'approved' else 'declined' end, a.user_id);
  if p_approve then perform app.queue_absence_email(p_id, 'proxy_start', a.proxy_user_id); end if;
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, (select auth.uid()), 'absence_decided', 'absences', p_id,
          jsonb_build_object('approved', p_approve, 'holiday', (select holiday_id from public.absences where id = p_id),
                             -- Migration 51: decided by the Operations Lead as Deputy Resident Pastor.
                             'as_deputy_resident_pastor', a.approver_role = 'resident_pastor' and not app.has_role('resident_pastor'),
                             'comment_given', v_note is not null));
end $$;

-- ---------------------------------------------------------------- 5. cancelling and ending early
-- Re-created whole from migration 50; the only change is the emails (marked "Migration 66").
create or replace function public.cancel_absence(p_id uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  a public.absences;
  v_to uuid;
begin
  select * into a from public.absences where id = p_id and church_id = app.current_church_id() for update;
  if not found or a.user_id <> (select auth.uid()) then
    raise exception 'You can cancel only your own time off' using errcode = '42501';
  end if;
  if a.status not in ('pending', 'approved') or a.ends_on < app.london_today() then
    raise exception 'This time off can no longer be cancelled' using errcode = '22023';
  end if;
  -- Migration 66: listed before the change, while the request is still waiting.
  if a.status = 'pending' then
    for v_to in select * from app.absence_deciders(p_id) loop
      perform app.queue_absence_email(p_id, 'withdrawn', v_to);
    end loop;
  end if;
  -- C02: a cancelled request no longer needs its reason.
  update public.absences set status = 'cancelled', cancelled_at = now(), reason = null where id = p_id;
  perform app.absence_end_holiday(p_id);
  -- Migration 66: a proxy whose hand-over was set hears it is no longer needed.
  if a.status = 'approved' then perform app.queue_absence_email(p_id, 'proxy_released', a.proxy_user_id); end if;
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (a.church_id, (select auth.uid()), 'absence_cancelled', 'absences', p_id, '{}'::jsonb);
end $$;

create or replace function public.revoke_absence(p_id uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  a public.absences;
begin
  select * into a from public.absences where id = p_id and church_id = app.current_church_id() for update;
  if not found then raise exception 'Time off not found' using errcode = 'P0002'; end if;
  if not (app.has_role('resident_pastor') or a.decided_by = (select auth.uid())) or a.user_id = (select auth.uid()) then
    raise exception 'Only the Resident Pastor or the leader who approved it can end this time off' using errcode = '42501';
  end if;
  if a.status <> 'approved' or a.ends_on < app.london_today() then
    raise exception 'Only approved time off that has not ended can be ended' using errcode = '22023';
  end if;
  update public.absences set status = 'cancelled', cancelled_at = now() where id = p_id;
  perform app.absence_end_holiday(p_id);
  -- Migration 66: the leader and the proxy are told.
  perform app.queue_absence_email(p_id, 'ended_early', a.user_id);
  perform app.queue_absence_email(p_id, 'proxy_released', a.proxy_user_id);
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (a.church_id, (select auth.uid()), 'absence_revoked', 'absences', p_id, '{}'::jsonb);
end $$;

-- ---------------------------------------------------------------- 6. what the screens read
-- absence_list, re-created from migration 50 with two more columns (so dropped first):
--   reason          to the leader, to whoever can decide it now, and to whoever decided it;
--   decision_note   to the leader and to whoever decided it.
drop function public.absence_list(date);
create function public.absence_list(p_from date default null)
returns table (id uuid, person_name text, teams text, purposes text, roles text,
               starts_on date, ends_on date, status text, proxy_name text, decider text,
               mine boolean, i_am_proxy boolean, can_decide boolean, can_cancel boolean, can_revoke boolean,
               reason text, decision_note text)
language sql stable security definer set search_path = ''
as $$
  select a.id, u.display_name,
    (select string_agg(distinct un.name, ', ') from public.role_assignments ra join public.units un on un.id = ra.unit_id
      where ra.user_id = a.user_id and ra.is_active),
    (select string_agg(distinct pu.name, ', ') from public.role_assignments ra
       left join public.units un on un.id = ra.unit_id
       join public.purposes pu on pu.id = coalesce(ra.purpose_id, un.purpose_id)
      where ra.user_id = a.user_id and ra.is_active),
    (select string_agg(distinct ra.role::text, ', ') from public.role_assignments ra where ra.user_id = a.user_id and ra.is_active),
    a.starts_on, a.ends_on, a.status, p.display_name,
    case a.approver_role when 'none' then 'No approval needed' when 'resident_pastor' then 'Resident Pastor'
      when 'purpose_head' then 'Purpose Head' when 'unit_lead' then 'Team Lead' when 'gsquad_coordinator' then 'G-Squad Coordinator' end,
    a.user_id = (select auth.uid()), a.proxy_user_id = (select auth.uid()),
    app.can_decide_absence(a.id),
    a.user_id = (select auth.uid()) and a.status in ('pending','approved') and a.ends_on >= app.london_today(),
    a.user_id <> (select auth.uid()) and a.status = 'approved' and a.ends_on >= app.london_today()
      and (app.has_role('resident_pastor') or a.decided_by = (select auth.uid())),
    -- Migration 66: the reason, narrowly (see the header).
    -- C01: the route's deciders only (app.absence_deciders), not everyone who may decide.
    case when a.user_id = (select auth.uid()) or a.decided_by = (select auth.uid())
              or (a.status = 'pending' and a.reason is not null
                  and (select auth.uid()) in (select app.absence_deciders(a.id)))
         then a.reason end,
    case when a.user_id = (select auth.uid()) or a.decided_by = (select auth.uid()) then a.decision_note end
  from public.absences a
  join public.app_users u on u.id = a.user_id
  left join public.app_users p on p.id = a.proxy_user_id
  where a.church_id = app.current_church_id()
    and exists (select 1 from public.app_users me where me.id = (select auth.uid()) and me.is_active)
    and a.ends_on >= coalesce(p_from, app.london_today() - 30)
  order by a.starts_on, u.display_name
$$;

-- absence_counts, re-created from migration 50 with one more number (so dropped first):
--   taken_this_year  leaders whose approved time off has started this calendar year (London).
drop function public.absence_counts();
create function public.absence_counts()
returns table (away_today integer, starting_soon integer, waiting_for_me integer, taken_this_year integer)
language sql stable security definer set search_path = ''
as $$
  select
    (select count(*)::int from public.absences a where a.church_id = app.current_church_id() and a.status = 'approved'
       and app.london_today() between a.starts_on and a.ends_on),
    (select count(*)::int from public.absences a where a.church_id = app.current_church_id() and a.status = 'approved'
       and a.starts_on > app.london_today() and a.starts_on <= app.london_today() + 14),
    (select count(*)::int from public.absences a where a.church_id = app.current_church_id() and a.status = 'pending'
       and app.can_decide_absence(a.id)),
    -- Migration 66 (Paul, 8 Dec 2026): distinct leaders, so two bookings count once. Time off
    -- ended early still counts (it was taken); cancelled before it began does not.
    (select count(distinct a.user_id)::int from public.absences a where a.church_id = app.current_church_id()
       and a.starts_on <= app.london_today()
       and a.starts_on >= date_trunc('year', app.london_today())::date
       and (a.status = 'approved'
            or (a.status = 'cancelled' and a.decided_by is not null
                and a.starts_on <= (a.cancelled_at at time zone 'Europe/London')::date)))
  where exists (select 1 from public.app_users me where me.id = (select auth.uid()) and me.is_active)
$$;

revoke all on function public.request_absence(date, date, uuid, text), public.decide_absence(uuid, boolean, text),
  public.absence_list(date), public.absence_counts() from public, anon;
grant execute on function public.request_absence(date, date, uuid, text), public.decide_absence(uuid, boolean, text),
  public.absence_list(date), public.absence_counts() to authenticated;

-- C02: the leader removes their own reason at any time (it is optional, so they may take it back).
create or replace function public.clear_absence_reason(p_id uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  update public.absences set reason = null
   where id = p_id and church_id = app.current_church_id() and user_id = (select auth.uid());
  if not found then raise exception 'You can remove only your own reason' using errcode = '42501'; end if;
end $$;
revoke all on function public.clear_absence_reason(uuid) from public, anon;
grant execute on function public.clear_absence_reason(uuid) to authenticated;

-- ---------------------------------------------------------------- 7. the server's side of the queue
-- Claims emails to send now (at most p_limit), with what each needs. Only the server calls it
-- (service role). An email is retried up to 5 times, 15 minutes apart, and given up after
-- 7 days. Emails that no longer apply are closed unsent: a request already decided or
-- withdrawn, a hand-over that never started, or a recipient switched off.
create or replace function public.absence_email_claim(p_limit integer default 50)
returns table (id uuid, kind text, to_email text, to_name text, person_name text, starts_on date, ends_on date,
               proxy_name text, decider_name text, decision_note text, church_name text)
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  update public.absence_emails e set outcome = 'No longer needed', sent_at = now()
    from public.absences a, public.app_users r
   where e.sent_at is null and a.id = e.absence_id and r.id = e.recipient
     and (not r.is_active
          or (e.kind = 'approval_needed' and a.status <> 'pending')
          or (e.kind = 'proxy_start' and a.status <> 'approved')
          -- C03: no "withdrawn" to someone never told of the request.
          or (e.kind = 'withdrawn' and not exists (
                select 1 from public.absence_emails x where x.absence_id = e.absence_id and x.recipient = e.recipient
                  and x.kind = 'approval_needed' and x.sent_at is not null and x.outcome is null)));
  return query
    with due as (
      select e.id from public.absence_emails e
      where e.sent_at is null and e.attempts < 5 and e.created_at > now() - interval '7 days'
        and (e.claimed_at is null or e.claimed_at < now() - interval '15 minutes')
      order by e.created_at
      limit greatest(1, least(coalesce(p_limit, 50), 100))
      for update skip locked
    ), claimed as (
      update public.absence_emails e set claimed_at = now(), attempts = e.attempts + 1
        from due where e.id = due.id
      returning e.*
    )
    select c.id, c.kind, lower(au.email)::text, r.display_name, u.display_name, a.starts_on, a.ends_on,
           p.display_name, d.display_name,
           -- The decision note goes only to the leader it was written for.
           case when c.kind in ('approved', 'declined') and c.recipient = a.user_id then a.decision_note end,
           ch.name
    from claimed c
    join public.absences a on a.id = c.absence_id
    join public.app_users r on r.id = c.recipient
    join auth.users au on au.id = c.recipient
    join public.app_users u on u.id = a.user_id
    left join public.app_users p on p.id = a.proxy_user_id
    left join public.app_users d on d.id = a.decided_by
    join public.churches ch on ch.id = c.church_id;
end $$;

-- Records the outcome of one claimed email: sent (p_error null), or not sent with a short
-- reason (tried again later, up to 5 times). p_final closes it unsent for good (an address
-- that can never receive email).
create or replace function public.absence_email_finish(p_id uuid, p_error text default null, p_final boolean default false)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  update public.absence_emails
     set sent_at = case when p_error is null or p_final then now() end,
         -- A failure keeps claimed_at, so the next try waits 15 minutes.
         outcome = left(p_error, 200)
   where id = p_id and sent_at is null;
end $$;
revoke all on function public.absence_email_claim(integer), public.absence_email_finish(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.absence_email_claim(integer), public.absence_email_finish(uuid, text, boolean) to service_role;

-- ---------------------------------------------------------------- 8. keeping less
-- absence_retention, re-created from migration 50. Migration 66: the reason is cleared once
-- the time off has ended, and the email queue keeps 30 days (both for the DPIA).
create or replace function app.absence_retention() returns integer
language plpgsql security definer set search_path = ''
as $$
declare n integer;
begin
  update public.absences set reason = null
   where reason is not null and (ends_on < app.london_today() or status in ('declined', 'cancelled'));
  delete from public.absence_emails where created_at < now() - interval '30 days';
  delete from public.absences where ends_on < app.london_today() - interval '12 months';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function app.absence_retention() from public, anon, authenticated;
grant execute on function app.absence_retention() to service_role;

-- ---------------------------------------------------------------- 9. sending every 5 minutes
-- Asks the Edge Function to send what is queued (Supabase only). The request carries no
-- secret: the function only sends what this queue holds, each email once.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron')
     and exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_cron;
    create extension if not exists pg_net;
    perform cron.schedule('gsquad-absence-emails', '*/5 * * * *',
      $job$select net.http_post(
              url := 'https://zcysodfxcpjzinjxvayx.supabase.co/functions/v1/send-absence-emails',
              body := '{"action":"tick"}'::jsonb,
              headers := '{"Content-Type":"application/json"}'::jsonb)$job$);
  else
    raise notice 'pg_cron or pg_net is not available: absence emails are sent only when the app asks';
  end if;
end $$;
