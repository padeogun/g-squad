-- -------------------------------------------------------------------------------------
-- Migration 50: absence (time off) for leaders, with proxies who act for them (Paul,
-- 3 Dec 2026).
--
-- Decisions:
--   * Leaders only for now (members' holidays stay as they are: recorded by their Team Lead).
--   * A leader books time off for approval by their immediate lead:
--       Deputy Team Lead          -> their Team Lead
--       Team Lead                 -> the Purpose Head of their team's purpose
--       Purpose Head, Operations Lead, G-Squad Coordinator, Pastoral Lead -> Resident Pastor
--       TECi Coordinator, newsletter editor, finance (no team) -> G-Squad Coordinator
--       Resident Pastor           -> recorded at once (no one above); everyone can see it.
--     The highest role decides the route. The Resident Pastor may decide any request that
--     is waiting (so nothing is stuck if a purpose has no Purpose Head).
--   * Every booking names a proxy (another active leader). The screen suggests the Deputy
--     Team Lead for a Team Lead.
--   * Acting approvals: while an approved absence is running, the proxy may make the absent
--     leader's DECISIONS (time off, project and event approvals, run of show and Sunday grid
--     approval, goal decisions, the Coordinator's serving approvals). Only decision points
--     use the acting checks; every READ check is unchanged, so a proxy never gains access to
--     faith details, pastoral notes, one-to-ones or safeguarding notes.
--   * All leaders see all absences (purpose/team, person, period, proxy).
--   * No reason is recorded (it could be health information); only the dates.
--   * An approved absence also creates a holiday (when the leader has a member record and no
--     holiday overlaps), so the rota keeps them off; cancelling removes the days not yet taken.
--
-- Security review 53 changes (built in before this migration was first applied):
--   P01 a proxy never decides their own work: not a project they own or whose team they
--       lead, not a run of show they edit, not a goal they keep; nor an event with
--       safeguarding notes (they cannot read them). Proxy decisions are logged (P07).
--   P02 a proxy never decides time off (acting is for the other decisions), and nobody
--       decides time off that names them as proxy.
--   P03 the roles handed over are recorded when time off is approved; only those (if still
--       held) pass to the proxy, and a decision is refused if the route changed since booking.
--   P04 switching off the absent leader's account ends the hand-over.
--   P05 the Resident Pastor or the original decider can end approved time off early.
--   P06 a proxy for the G-Squad Coordinator can approve serving requests, not only decline.
--   P08 the proxy must hold a leader role (a senior one for the Resident Pastor); at most
--       90 days per booking.
--   P10 two-part (church, account) links; a deleted proxy account only clears the proxy;
--       time off cannot be decided after it has ended; kept 12 months after it ends.
-- -------------------------------------------------------------------------------------

-- Today in London (absences are whole days).
create or replace function app.london_today() returns date
language sql stable set search_path = ''
as $$ select (now() at time zone 'Europe/London')::date $$;

-- ---------------------------------------------------------------- the table
create table public.absences (
  id                   uuid primary key default gen_random_uuid(),
  church_id            uuid not null default app.current_church_id() references public.churches(id) on delete restrict,
  user_id              uuid not null,
  starts_on            date not null,
  ends_on              date not null,
  -- Null only if the proxy's account is later deleted (P10); booking always needs one.
  proxy_user_id        uuid,
  status               text not null default 'pending' check (status in ('pending','approved','declined','cancelled')),
  -- Who decides, worked out when it is booked (app.absence_route).
  approver_role        text not null check (approver_role in ('none','resident_pastor','purpose_head','unit_lead','gsquad_coordinator')),
  approver_purpose_ids uuid[] not null default '{}',
  approver_unit_ids    uuid[] not null default '{}',
  decided_by           uuid references auth.users(id),
  decided_at           timestamptz,
  holiday_id           uuid,
  -- P03: the leader's decision roles when approved; only these pass to the proxy.
  handed_roles         jsonb not null default '[]',
  created_at           timestamptz not null default now(),
  unique (church_id, id),
  check (ends_on >= starts_on and ends_on - starts_on <= 90),
  foreign key (church_id, user_id) references public.app_users (church_id, id) on delete cascade,
  foreign key (church_id, proxy_user_id) references public.app_users (church_id, id) on delete set null (proxy_user_id),
  check (proxy_user_id <> user_id),
  -- One booking at a time for the same days (cancelled and declined ones don't count).
  exclude using gist (user_id with =, daterange(starts_on, ends_on, '[]') with &&)
    where (status in ('pending', 'approved'))
);
create index absences_church_dates on public.absences (church_id, starts_on, ends_on);
create index absences_proxy on public.absences (proxy_user_id) where status = 'approved';

alter table public.absences enable row level security;
-- Supabase gives signed-in users every right on new tables (review 51, K01): take them back.
-- The screens read through absence_list(); every change goes through the functions below.
revoke all on table public.absences from public, anon, authenticated;
grant select on table public.absences to authenticated;
-- All leaders see all absences (Paul, 3 Dec 2026).
create policy "absences_read" on public.absences for select using (
  church_id = (select app.current_church_id())
  and exists (select 1 from public.app_users u where u.id = (select auth.uid()) and u.is_active));

-- ---------------------------------------------------------------- acting for an absent leader
-- The roles the caller holds today as proxy for leaders on approved absence. Only the roles
-- that make decisions; only while the absence runs; only for an active proxy account.
create or replace function app.acting_assignments()
returns table (role public.app_role, unit_id uuid, purpose_id uuid, for_user uuid)
language sql stable security definer set search_path = ''
as $$
  select ra.role, ra.unit_id, ra.purpose_id, a.user_id
  from public.absences a
  join public.app_users me on me.id = (select auth.uid()) and me.is_active and me.church_id = a.church_id
  -- P04: only while the absent leader's own account is switched on.
  join public.app_users away on away.id = a.user_id and away.is_active
  join public.role_assignments ra on ra.user_id = a.user_id and ra.church_id = a.church_id and ra.is_active
  where a.proxy_user_id = (select auth.uid())
    and a.status = 'approved'
    and app.london_today() between a.starts_on and a.ends_on
    and ra.role in ('resident_pastor', 'purpose_head', 'unit_lead', 'operations_lead', 'gsquad_coordinator')
    -- P03: only roles handed over when the time off was approved (and still held).
    and exists (select 1 from jsonb_array_elements(a.handed_roles) h
                where h->>'role' = ra.role::text
                  and (h->>'unit_id') is not distinct from ra.unit_id::text
                  and (h->>'purpose_id') is not distinct from ra.purpose_id::text)
$$;

-- The decision roles a leader holds now (recorded when their time off is approved).
create or replace function app.absence_snapshot(p_user uuid) returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('role', ra.role, 'unit_id', ra.unit_id, 'purpose_id', ra.purpose_id)), '[]'::jsonb)
  from public.role_assignments ra
  where ra.user_id = p_user and ra.is_active
    and ra.role in ('resident_pastor', 'purpose_head', 'unit_lead', 'operations_lead', 'gsquad_coordinator')
$$;

-- P07: a decision that passes only because the caller covers an absent leader is logged.
create or replace function app.log_acting(p_table text, p_record uuid, p_what text) returns void
language sql volatile security definer set search_path = ''
as $$
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (app.current_church_id(), (select auth.uid()), 'acting_decision', p_table, p_record,
          jsonb_build_object('decision', p_what,
            'for', (select coalesce(jsonb_agg(distinct x.for_user), '[]'::jsonb) from app.acting_assignments() x)))
$$;

create or replace function app.acting_has_role(r public.app_role) returns boolean
language sql stable security definer set search_path = ''
as $$ select exists (select 1 from app.acting_assignments() x where x.role = r) $$;

create or replace function app.acting_purpose_head_of_unit(p_unit uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from app.acting_assignments() x join public.units u on u.purpose_id = x.purpose_id
                 where x.role = 'purpose_head' and u.id = p_unit)
$$;

-- Decision checks with acting: the real check, or the same check for a leader the caller covers.
-- P01: never for the caller's own project, nor a team they lead.
create or replace function app.is_project_approver_acting(p_level public.project_level, p_unit uuid, p_owner uuid default null) returns boolean
language sql stable security definer set search_path = ''
as $$
  select app.is_project_approver(p_level, p_unit)
      or (p_owner is distinct from (select auth.uid())
          and not (p_unit is not null and app.sees_unit(p_unit))
          and ((p_level = 'church' and app.acting_has_role('operations_lead'))
               or (p_level = 'unit' and app.acting_purpose_head_of_unit(p_unit))))
$$;

-- A project's decider, acting included (P01, P09): goal-based projects by the Resident
-- Pastor; never the caller's own; never an event with safeguarding notes through acting.
create or replace function app.can_approve_project_acting(p_project uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((
    select case when p.is_goal then app.has_role('resident_pastor')
                else app.is_project_approver(p.level, p.unit_id) end
        or (not exists (select 1 from public.event_safeguarding s where s.project_id = p.id and coalesce(btrim(s.notes), '') <> '')
            and case when p.is_goal then app.acting_has_role('resident_pastor') and p.owner_user_id is distinct from (select auth.uid())
                     else app.is_project_approver_acting(p.level, p.unit_id, p.owner_user_id) end)
    from public.projects p where p.id = p_project and p.church_id = app.current_church_id()), false)
$$;

create or replace function app.can_approve_run_of_show_acting(p_grid uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  -- P01: never a grid the caller edits.
  select app.can_approve_run_of_show(p_grid)
      or (not app.can_edit_run_of_show(p_grid) and coalesce((select case when g.is_sunday then app.acting_has_role('resident_pastor')
                               else app.is_project_approver_acting(p.level, p.unit_id, p.owner_user_id) end
                   from public.service_grids g join public.projects p on p.id = g.project_id
                   where g.id = p_grid and g.church_id = app.current_church_id()), false))
$$;

-- As app.can_decide_goal, with the team's own leaders still never deciding (J02).
create or replace function app.can_decide_goal_acting(p_unit uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  -- P01: never a goal the caller keeps.
  select app.can_decide_goal(p_unit) or (not app.can_keep_goal(p_unit) and case
    when p_unit is null then app.acting_has_role('resident_pastor')
    when app.sees_unit(p_unit) then false
    else app.acting_has_role('resident_pastor')
      or app.acting_purpose_head_of_unit(p_unit)
      or (app.acting_has_role('operations_lead') and app.team_lead_heads_purpose(p_unit))
  end)
$$;

revoke all on function app.london_today(), app.acting_assignments(), app.acting_has_role(public.app_role),
  app.acting_purpose_head_of_unit(uuid), app.is_project_approver_acting(public.project_level, uuid, uuid),
  app.can_approve_project_acting(uuid), app.can_approve_run_of_show_acting(uuid), app.can_decide_goal_acting(uuid),
  app.absence_snapshot(uuid), app.log_acting(text, uuid, text) from public, anon;
grant execute on function app.london_today(), app.acting_assignments(), app.acting_has_role(public.app_role),
  app.acting_purpose_head_of_unit(uuid), app.is_project_approver_acting(public.project_level, uuid, uuid),
  app.can_approve_project_acting(uuid), app.can_approve_run_of_show_acting(uuid), app.can_decide_goal_acting(uuid),
  app.log_acting(text, uuid, text) to authenticated, service_role;
revoke all on function app.absence_snapshot(uuid) from authenticated;

-- ---------------------------------------------------------------- who decides an absence
create or replace function app.absence_route(p_user uuid)
returns table (approver_role text, purpose_ids uuid[], unit_ids uuid[])
language plpgsql stable security definer set search_path = ''
as $$
declare
  roles public.app_role[];
begin
  select coalesce(array_agg(ra.role), '{}') into roles
    from public.role_assignments ra where ra.user_id = p_user and ra.is_active;
  if 'resident_pastor' = any (roles) then
    return query select 'none'::text, '{}'::uuid[], '{}'::uuid[];
  elsif roles && array['purpose_head','operations_lead','gsquad_coordinator','pastoral_lead']::public.app_role[] then
    return query select 'resident_pastor'::text, '{}'::uuid[], '{}'::uuid[];
  elsif 'unit_lead' = any (roles) then
    return query select 'purpose_head'::text,
      coalesce((select array_agg(distinct u.purpose_id) from public.role_assignments ra join public.units u on u.id = ra.unit_id
                 where ra.user_id = p_user and ra.is_active and ra.role = 'unit_lead' and u.purpose_id is not null), '{}'),
      '{}'::uuid[];
  elsif 'deputy_unit_lead' = any (roles) then
    return query select 'unit_lead'::text, '{}'::uuid[],
      coalesce((select array_agg(distinct ra.unit_id) from public.role_assignments ra
                 where ra.user_id = p_user and ra.is_active and ra.role = 'deputy_unit_lead' and ra.unit_id is not null), '{}');
  elsif cardinality(roles) > 0 then
    return query select 'gsquad_coordinator'::text, '{}'::uuid[], '{}'::uuid[];
  end if;
  -- No active role: no route (request_absence refuses).
end $$;
revoke all on function app.absence_route(uuid) from public, anon, authenticated;

-- May the caller decide this absence? Their own lead decides; the Resident Pastor may decide
-- any waiting request (so nothing is stuck).
create or replace function app.can_decide_absence(p_id uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  -- P02: never one's own, never time off naming the caller as proxy, and a proxy's acting
  -- rights do not decide time off. P10: not after it has ended.
  select coalesce((
    select a.user_id <> (select auth.uid()) and a.proxy_user_id is distinct from (select auth.uid())
       and a.status = 'pending' and a.ends_on >= app.london_today() and (
         app.has_role('resident_pastor')
      or (a.approver_role = 'gsquad_coordinator' and app.has_role('gsquad_coordinator'))
      or (a.approver_role = 'purpose_head' and exists (select 1 from unnest(a.approver_purpose_ids) p where app.is_purpose_head_of(p)))
      or (a.approver_role = 'unit_lead' and exists (select 1 from unnest(a.approver_unit_ids) u where app.is_unit_lead_of(u)))
    )
    from public.absences a where a.id = p_id and a.church_id = app.current_church_id()), false)
$$;
revoke all on function app.can_decide_absence(uuid) from public, anon;
grant execute on function app.can_decide_absence(uuid) to authenticated;

-- An approved absence keeps a leader with a member record off the rota: a holiday for the
-- same days, unless one already overlaps. Returns the holiday made, if any.
create or replace function app.absence_holiday(p_absence uuid) returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  a public.absences;
  v_person uuid;
  v_id uuid;
begin
  select * into a from public.absences where id = p_absence;
  select person_id into v_person from public.app_users where id = a.user_id;
  if v_person is null or exists (select 1 from public.holidays h where h.person_id = v_person
       and daterange(h.starts_on, h.ends_on, '[]') && daterange(a.starts_on, a.ends_on, '[]')) then
    return null;
  end if;
  insert into public.holidays (church_id, person_id, starts_on, ends_on)
  values (a.church_id, v_person, a.starts_on, a.ends_on) returning id into v_id;
  update public.absences set holiday_id = v_id where id = p_absence;
  return v_id;
end $$;
revoke all on function app.absence_holiday(uuid) from public, anon, authenticated;

-- P10: ending time off removes only the holiday days not yet taken (from today on).
create or replace function app.absence_end_holiday(p_absence uuid) returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  h public.holidays;
  v_today date := app.london_today();
begin
  select hh.* into h from public.holidays hh join public.absences a on a.holiday_id = hh.id where a.id = p_absence;
  if h.id is null then return; end if;
  if h.starts_on >= v_today then
    delete from public.holidays where id = h.id;
  elsif h.ends_on >= v_today then
    update public.holidays set ends_on = v_today - 1 where id = h.id;
  end if;
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (h.church_id, (select auth.uid()), 'absence_holiday_ended', 'holidays', h.id, jsonb_build_object('absence', p_absence));
end $$;
revoke all on function app.absence_end_holiday(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- booking and deciding
create or replace function public.request_absence(p_starts date, p_ends date, p_proxy uuid)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_me uuid := (select auth.uid());
  r record;
  v_id uuid;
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
  begin
    insert into public.absences (church_id, user_id, starts_on, ends_on, proxy_user_id, status,
                                 approver_role, approver_purpose_ids, approver_unit_ids, decided_by, decided_at, handed_roles)
    values (v_church, v_me, p_starts, p_ends, p_proxy,
            case when r.approver_role = 'none' then 'approved' else 'pending' end,
            r.approver_role, r.purpose_ids, r.unit_ids,
            case when r.approver_role = 'none' then v_me end,
            case when r.approver_role = 'none' then now() end,
            case when r.approver_role = 'none' then app.absence_snapshot(v_me) else '[]'::jsonb end)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'You already have time off booked for some of these days' using errcode = '23P01';
  end;
  if r.approver_role = 'none' then perform app.absence_holiday(v_id); end if;
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, v_me, 'absence_requested', 'absences', v_id,
          jsonb_build_object('starts_on', p_starts, 'ends_on', p_ends, 'route', r.approver_role, 'proxy', p_proxy,
                             'holiday', (select holiday_id from public.absences where id = v_id)));
  return v_id;
end $$;

create or replace function public.decide_absence(p_id uuid, p_approve boolean)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  a public.absences;
  r record;
begin
  if p_approve is null then raise exception 'Say whether it is approved' using errcode = '22023'; end if;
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
         handed_roles = case when p_approve then app.absence_snapshot(a.user_id) else '[]'::jsonb end
   where id = p_id;
  if p_approve then perform app.absence_holiday(p_id); end if;
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, (select auth.uid()), 'absence_decided', 'absences', p_id,
          jsonb_build_object('approved', p_approve, 'holiday', (select holiday_id from public.absences where id = p_id)));
end $$;

-- The leader cancels their own booking (waiting, or approved and not yet over).
create or replace function public.cancel_absence(p_id uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  a public.absences;
begin
  select * into a from public.absences where id = p_id and church_id = app.current_church_id() for update;
  if not found or a.user_id <> (select auth.uid()) then
    raise exception 'You can cancel only your own time off' using errcode = '42501';
  end if;
  if a.status not in ('pending', 'approved') or a.ends_on < app.london_today() then
    raise exception 'This time off can no longer be cancelled' using errcode = '22023';
  end if;
  update public.absences set status = 'cancelled' where id = p_id;
  perform app.absence_end_holiday(p_id);
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (a.church_id, (select auth.uid()), 'absence_cancelled', 'absences', p_id, '{}'::jsonb);
end $$;

-- P05: the Resident Pastor, or whoever approved it, can end approved time off early (for
-- example to take a hand-over back). Logged.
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
  update public.absences set status = 'cancelled' where id = p_id;
  perform app.absence_end_holiday(p_id);
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (a.church_id, (select auth.uid()), 'absence_revoked', 'absences', p_id, '{}'::jsonb);
end $$;

-- ---------------------------------------------------------------- what the screens read
-- Every absence from p_from on, for any leader (all leaders see all), with team and purpose.
create or replace function public.absence_list(p_from date default null)
returns table (id uuid, person_name text, teams text, purposes text, roles text,
               starts_on date, ends_on date, status text, proxy_name text, decider text,
               mine boolean, i_am_proxy boolean, can_decide boolean, can_cancel boolean, can_revoke boolean)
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
      and (app.has_role('resident_pastor') or a.decided_by = (select auth.uid()))
  from public.absences a
  join public.app_users u on u.id = a.user_id
  left join public.app_users p on p.id = a.proxy_user_id
  where a.church_id = app.current_church_id()
    and exists (select 1 from public.app_users me where me.id = (select auth.uid()) and me.is_active)
    and a.ends_on >= coalesce(p_from, app.london_today() - 30)
  order by a.starts_on, u.display_name
$$;

-- The Dashboard numbers: leaders away today, approved time off starting in the next 14
-- days, and requests waiting for the caller (or for a leader they cover).
create or replace function public.absence_counts()
returns table (away_today integer, starting_soon integer, waiting_for_me integer)
language sql stable security definer set search_path = ''
as $$
  select
    (select count(*)::int from public.absences a where a.church_id = app.current_church_id() and a.status = 'approved'
       and app.london_today() between a.starts_on and a.ends_on),
    (select count(*)::int from public.absences a where a.church_id = app.current_church_id() and a.status = 'approved'
       and a.starts_on > app.london_today() and a.starts_on <= app.london_today() + 14),
    (select count(*)::int from public.absences a where a.church_id = app.current_church_id() and a.status = 'pending'
       and app.can_decide_absence(a.id))
  where exists (select 1 from public.app_users me where me.id = (select auth.uid()) and me.is_active)
$$;

-- Whom the caller is covering today, so the screens can say "Acting for ...".
create or replace function public.my_acting_for()
returns table (user_id uuid, display_name text, ends_on date)
language sql stable security definer set search_path = ''
as $$
  select a.user_id, u.display_name, a.ends_on
  from public.absences a join public.app_users u on u.id = a.user_id
  join public.app_users me on me.id = (select auth.uid()) and me.is_active and me.church_id = a.church_id
  where a.proxy_user_id = (select auth.uid()) and a.status = 'approved' and u.is_active
    and app.london_today() between a.starts_on and a.ends_on
$$;

-- Leaders who may be named as a proxy (any other active leader in the church).
create or replace function public.absence_proxy_options()
returns table (user_id uuid, display_name text, is_my_deputy boolean)
language sql stable security definer set search_path = ''
as $$
  select u.id, u.display_name,
    exists (select 1 from public.role_assignments mine join public.role_assignments dep
              on dep.unit_id = mine.unit_id and dep.role = 'deputy_unit_lead' and dep.is_active
            where mine.user_id = (select auth.uid()) and mine.role = 'unit_lead' and mine.is_active and dep.user_id = u.id)
  from public.app_users u
  where u.church_id = app.current_church_id() and u.is_active and u.id <> (select auth.uid())
    and exists (select 1 from public.role_assignments ra where ra.user_id = u.id and ra.is_active)
    and exists (select 1 from public.app_users me where me.id = (select auth.uid()) and me.is_active)
  order by 3 desc, 2
$$;

revoke all on function public.request_absence(date, date, uuid), public.decide_absence(uuid, boolean),
  public.cancel_absence(uuid), public.revoke_absence(uuid), public.absence_list(date), public.absence_counts(), public.my_acting_for(),
  public.absence_proxy_options() from public, anon;
grant execute on function public.request_absence(date, date, uuid), public.decide_absence(uuid, boolean),
  public.cancel_absence(uuid), public.revoke_absence(uuid), public.absence_list(date), public.absence_counts(), public.my_acting_for(),
  public.absence_proxy_options() to authenticated;

-- P10: time off is kept 12 months after it ends, then deleted nightly (DPIA).
create or replace function app.absence_retention() returns integer
language plpgsql security definer set search_path = ''
as $$
declare n integer;
begin
  delete from public.absences where ends_on < app.london_today() - interval '12 months';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function app.absence_retention() from public, anon, authenticated;
grant execute on function app.absence_retention() to service_role;
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('gsquad-absence-retention', '55 2 * * *', 'select app.absence_retention()');
  else
    raise notice 'pg_cron is not available: app.absence_retention() is not scheduled';
  end if;
end $$;

-- ---------------------------------------------------------------- acting at the decision points
-- Re-created from their current definitions; the only changes are marked "Migration 50".
CREATE OR REPLACE FUNCTION app.project_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_plan public.event_plans%rowtype;
  v_has_plan boolean;
  v_short text;
  v_weeks int;
  v_is_manager boolean;
  v_is_approver boolean;
begin
  if tg_op = 'INSERT' then
    -- Decision of 25 Oct 2026: the Resident Pastor does not own projects.
    if not app.is_system() and app.user_is_resident_pastor(new.owner_user_id) then
      raise exception 'The Resident Pastor does not own projects: ask the Operations Lead or a Purpose Head to start it'
        using errcode = '42501';
    end if;
    -- Every project starts as a draft with no approval, whatever the app sends.
    if not app.is_system() then
      new.status := 'draft';
      new.approved_by := null;
      new.approved_at := null;
      new.decision_note := null;   -- SECURITY REVIEW 15 (U05): the note is the approver's
    end if;
    return new;
  end if;

  if app.is_system() then return new; end if;

  -- SECURITY REVIEW 15 (U02): an approved event whose plan changed in a way the approval
  -- checked (size, complexity, committee, budget) goes back for approval. app.event_plan_resubmit
  -- marks the one project it is moving with the transaction-local gsquad.plan_resubmit setting
  -- (set only inside that trigger function; set_config is not reachable through the API), so
  -- Finance or the Resident Pastor rejecting a budget can move the status they could not
  -- otherwise change. Only that move is accepted on this path.
  if current_setting('gsquad.plan_resubmit', true) = old.id::text then
    if new.status <> 'submitted' or old.status not in ('approved', 'in_progress')
       or (to_jsonb(new) - array['status','approved_by','approved_at','updated_at'])
          <> (to_jsonb(old) - array['status','approved_by','approved_at','updated_at']) then
      raise exception 'Unexpected change while sending the project back for approval' using errcode = '42501';
    end if;
    new.approved_by := null; new.approved_at := null; new.decision_note := null;
    return new;
  end if;

  if new.church_id <> old.church_id then
    raise exception 'Church cannot be changed' using errcode = '42501';
  end if;
  if new.owner_user_id <> old.owner_user_id and not app.has_role('operations_lead') then
    raise exception 'Only the Operations Lead can change a project owner' using errcode = '42501';
  end if;
  if new.owner_user_id <> old.owner_user_id and app.user_is_resident_pastor(new.owner_user_id) then
    raise exception 'The Resident Pastor does not own projects' using errcode = '42501';
  end if;
  if new.approved_by is distinct from old.approved_by or new.approved_at is distinct from old.approved_at then
    if new.status = old.status then
      raise exception 'Approval is recorded automatically' using errcode = '42501';
    end if;
  end if;

  v_is_manager := old.owner_user_id = (select auth.uid()) or app.has_role('operations_lead');
  -- The person who decides this project (migration 25): the Operations Lead, for the
  -- leadership team, for church projects; the unit's Purpose Head for unit projects.
  -- Migration 37 (decision of 27 Nov 2026): a goal-based project at any level is decided by
  -- the Resident Pastor, with the leadership, usually in the year plan.
  -- Migration 50: a proxy covering an approved absence decides as the absent leader would
  -- (never their own project, a team they lead, or an event with safeguarding notes).
  v_is_approver := app.can_approve_project_acting(old.id);

  -- Non-managers (approvers) may only change the status, the shortfall action and their note.
  -- Migration 37: is_special_sunday too; app.project_kind_guard lets only the Resident Pastor
  -- or the Operations Lead change it.
  if not v_is_manager and
     (to_jsonb(new) - array['status','approved_by','approved_at','updated_at','shortfall_action','shortfall_action_note','decision_note','is_special_sunday'])
     <> (to_jsonb(old) - array['status','approved_by','approved_at','updated_at','shortfall_action','shortfall_action_note','decision_note','is_special_sunday']) then
    raise exception 'Only the project owner or the Operations Lead can edit the project' using errcode = '42501';
  end if;

  -- The decision note is the approver's: written by them, kept when others edit.
  -- SECURITY REVIEW 15 (U05): checked before the "dates changed" return below (the owner could
  -- write it alongside a date change), and only while the project waits for their decision,
  -- so a note cannot be rewritten after approval or after the project has closed.
  if new.decision_note is distinct from old.decision_note then
    if not v_is_approver then
      raise exception 'Only the person approving this project can write the decision note' using errcode = '42501';
    end if;
    if old.status <> 'submitted' then
      raise exception 'The decision note is written when approving or sending back' using errcode = '23514';
    end if;
  end if;

  -- SECURITY REVIEW 15 (U06): the shortfall action (R6) is part of the approval record. It is
  -- recorded before or at approval, by the project's managers or its approver, and is then
  -- kept. Before, the Resident Pastor could change it on any unit project, and anyone with
  -- update rights could clear it after approval.
  if new.shortfall_action is distinct from old.shortfall_action
     or new.shortfall_action_note is distinct from old.shortfall_action_note then
    if old.status not in ('draft', 'submitted') then
      raise exception 'The shortfall action is part of the approval and cannot be changed now' using errcode = '23514';
    end if;
    if not (v_is_manager or (v_is_approver and old.status = 'submitted')) then
      raise exception 'Only the owner, the Operations Lead or the approver can record the shortfall action' using errcode = '42501';
    end if;
  end if;

  -- SECURITY REVIEW 15 (U08): volunteers needed must stay within the project's (London) dates
  -- when the dates change, as app.demand_dates_guard checks when they are added.
  if (new.starts_at <> old.starts_at or new.ends_at <> old.ends_at)
     and exists (select 1 from public.team_demand td
                 where td.project_id = old.id
                   and (td.on_date < (new.starts_at at time zone 'Europe/London')::date
                        or td.on_date > (new.ends_at at time zone 'Europe/London')::date)) then
    raise exception 'Volunteers are needed on a day outside the new dates: move or remove them first' using errcode = '23514';
  end if;

  -- Changing dates, level or unit of an approved project sends it back for approval.
  -- SECURITY REVIEW 15 (U01): also when the same request moves it on (to in progress or done),
  -- which before kept the approval for dates the approver never saw (R14).
  if old.status in ('approved', 'in_progress') and new.status in ('approved', 'in_progress', 'done') and
     (new.starts_at <> old.starts_at or new.ends_at <> old.ends_at or new.level <> old.level
      or new.unit_id is distinct from old.unit_id or new.purpose_id is distinct from old.purpose_id) then
    -- (Review 30 G08: a purpose change is in fact refused earlier, by app.project_kind_guard,
    -- once a project leaves draft; kept here so the rule still holds if that ever changes.)
    new.status := 'submitted';
    new.approved_by := null;
    new.approved_at := null;
    new.decision_note := null;
    return new;
  end if;

  if new.status = old.status then return new; end if;

  select * into v_plan from public.event_plans e where e.project_id = new.id;
  v_has_plan := found;

  -- draft -> submitted (owner / Ops Lead): R15 owner and committee.
  if new.status = 'submitted' then
    if not v_is_manager then
      raise exception 'Only the owner or the Operations Lead can submit' using errcode = '42501';
    end if;
    -- SECURITY REVIEW 15 (U03): a finished project cannot be reopened this way either.
    if old.status = 'done' then
      raise exception 'A finished project cannot be reopened' using errcode = '23514';
    end if;
    if v_has_plan and v_plan.complexity = 'high' and not v_plan.has_planning_committee then
      raise exception 'A High complexity event needs a planning committee (R15)' using errcode = '23514';
    end if;
    new.approved_by := null; new.approved_at := null;
    -- A new submission starts without the last decision's note (U05).
    new.decision_note := null;
    return new;
  end if;

  -- submitted -> approved: unit projects by the unit's Purpose Head, church projects by the
  -- Operations Lead for the leadership team (migration 25). Checks R6, R14, R15, R16.
  -- An Operations Lead approving a church project they own is allowed (decision of 25 Oct
  -- 2026); the page shows it as self-approved (approved_by = owner_user_id).
  if new.status = 'approved' then
    if old.status <> 'submitted' then
      raise exception 'Only a submitted project can be approved' using errcode = '23514';
    end if;
    -- SECURITY REVIEW 16 (V02): the approver was worked out from the NEW level and unit, so a
    -- manager could change them in the approving request: the Operations Lead turning a
    -- submitted unit project into a church project and approving it at once, or an owner who
    -- heads another unit's purpose moving it there. The approval is now for the project as it
    -- was submitted: level and unit cannot change in the same request.
    if new.level <> old.level or new.unit_id is distinct from old.unit_id
       or new.is_goal <> old.is_goal or new.purpose_id is distinct from old.purpose_id then
      raise exception 'Change the level or unit on its own first; the new approver then decides' using errcode = '42501';
    end if;
    -- Migration 37: goal-based projects by the Resident Pastor; others as before.
    -- Migration 50: acting included (the level and unit are unchanged here, so old.id fits).
    if not app.can_approve_project_acting(old.id) then
      raise exception 'You cannot approve this project' using errcode = '42501';
    end if;
    -- Migration 50 (review 53, P07): a decision made only as a proxy is logged.
    if not (case when new.is_goal then app.has_role('resident_pastor')
                 else app.is_project_approver(new.level, new.unit_id) end) then
      perform app.log_acting('projects', new.id, new.status::text);
    end if;
    -- R6: shortfall needs a recorded action.
    v_short := app.project_shortfall(new.id);
    if v_short is not null and new.shortfall_action is null then
      raise exception 'Shortfall in %: record the action taken (move, scale down, borrow, recruit) (R6)', v_short
        using errcode = '23514';
    end if;
    if v_has_plan then
      -- SECURITY REVIEW 15 (U02): R15 again at approval, since the plan can change after submission.
      if v_plan.complexity = 'high' and not v_plan.has_planning_committee then
        raise exception 'A High complexity event needs a planning committee (R15)' using errcode = '23514';
      end if;
      -- R14: minimum lead time by size.
      select case v_plan.size when 'small' then s.lead_time_small_weeks
                              when 'medium' then s.lead_time_medium_weeks
                              else s.lead_time_large_weeks end
        into v_weeks from public.church_settings s where s.church_id = new.church_id;
      if new.starts_at < now() + make_interval(weeks => v_weeks) then
        raise exception 'Lead time is under % weeks for a % event: scale down or reschedule (R14)', v_weeks, v_plan.size
          using errcode = '23514';
      end if;
      -- R16: budget approved or not needed.
      if v_plan.budget_status not in ('approved', 'not_needed') then
        raise exception 'The budget must be approved or marked not needed (R16)' using errcode = '23514';
      end if;
    end if;
    new.approved_by := (select auth.uid());
    new.approved_at := now();
    return new;
  end if;

  -- approved -> in_progress -> done (owner / Ops Lead). R9 and the event review.
  if new.status in ('in_progress', 'done') then
    if not v_is_manager then
      raise exception 'Only the owner or the Operations Lead can move the project on' using errcode = '42501';
    end if;
    if old.status not in ('approved', 'in_progress') then
      raise exception 'The project must be approved first' using errcode = '23514';
    end if;
    -- SECURITY REVIEW FIX F10: the approval record cannot be rewritten while moving on.
    new.approved_by := old.approved_by; new.approved_at := old.approved_at;
    if new.status = 'done' then
      if exists (select 1 from public.project_inputs i
                 where i.project_id = new.id and i.is_required and i.status <> 'received') then
        raise exception 'A required input is still outstanding (R9)' using errcode = '23514';
      end if;
      if v_has_plan and v_plan.review_completed_at is null then
        raise exception 'Complete the event review before closing' using errcode = '23514';
      end if;
    end if;
    return new;
  end if;

  -- Back to draft (rework) or cancelled: owner, Ops Lead, or Resident Pastor; and the approver
  -- of a submitted project may send it back to draft (migration 24: before, a Purpose Head
  -- could approve a unit project but not return it for changes).
  if new.status in ('draft', 'cancelled') then
    if not (v_is_manager or app.has_role('resident_pastor')
            or (v_is_approver and old.status = 'submitted' and new.status = 'draft')) then
      raise exception 'You cannot change this project''s status' using errcode = '42501';
    end if;
    if old.status = 'done' then
      raise exception 'A finished project cannot be reopened' using errcode = '23514';
    end if;
    new.approved_by := null; new.approved_at := null;
    -- U05: only the approver's send-back carries a note; any other move back drops the last one,
    -- so an old approval note is never shown as the reason for a draft.
    if not (v_is_approver and old.status = 'submitted' and new.status = 'draft') then
      new.decision_note := null;
    end if;
    return new;
  end if;

  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.project_readiness(p_project uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p public.projects;
  v_plan public.event_plans;
  v_has_plan boolean;
  v_weeks_needed int;
  v_weeks_to_go numeric;
begin
  select * into p from public.projects where id = p_project and church_id = app.current_church_id();
  if not found then
    raise exception 'Project not found' using errcode = '42501';
  end if;
  if not (app.can_manage_project(p.id)
          or app.can_approve_project_acting(p.id)
          or app.has_any_role(array['resident_pastor','purpose_head','gsquad_coordinator','unit_lead',
                                    'deputy_unit_lead','operations_lead']::public.app_role[])) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;

  select * into v_plan from public.event_plans e where e.project_id = p.id;
  v_has_plan := found;
  if v_has_plan then
    select case v_plan.size when 'small' then s.lead_time_small_weeks
                            when 'medium' then s.lead_time_medium_weeks
                            else s.lead_time_large_weeks end
      into v_weeks_needed from public.church_settings s where s.church_id = p.church_id;
  end if;
  v_weeks_to_go := round((extract(epoch from (p.starts_at - now())) / 604800)::numeric, 1);

  return jsonb_build_object(
    'status', p.status,
    'is_event', v_has_plan,
    -- R14: weeks before the start, against the minimum for the event's size.
    'lead_time', case when v_has_plan then jsonb_build_object(
        'size', v_plan.size, 'weeks_to_go', v_weeks_to_go, 'weeks_needed', v_weeks_needed,
        'ok', p.starts_at >= now() + make_interval(weeks => coalesce(v_weeks_needed, 0))) end,
    -- R15: a High complexity event needs a planning committee.
    'committee', case when v_has_plan then jsonb_build_object(
        'needed', v_plan.complexity = 'high', 'ok', v_plan.complexity <> 'high' or v_plan.has_planning_committee) end,
    -- R16: budget approved or not needed.
    'budget', case when v_has_plan then jsonb_build_object(
        'status', v_plan.budget_status, 'ok', v_plan.budget_status in ('approved', 'not_needed')) end,
    -- R6: the first unit-month short of volunteers, and whether an action is recorded.
    'shortfall', app.project_shortfall(p.id),
    'shortfall_action', p.shortfall_action,
    -- R9: required inputs still to come (closing needs none).
    'inputs_outstanding', (select count(*) from public.project_inputs i
                           where i.project_id = p.id and i.is_required and i.status <> 'received'),
    'inputs_overdue', (select count(*) from public.project_inputs i
                       where i.project_id = p.id and i.status <> 'received' and i.due_on < current_date),
    'review_done', case when v_has_plan then v_plan.review_completed_at is not null end,
    -- Migration 33: the focus areas (needed to approve an event; each rated before closing).
    'focus', case when p.is_event and not p.is_sunday_service then jsonb_build_object(
        'named', (select count(*) from public.project_focus f where f.project_id = p.id),
        'ok', exists (select 1 from public.project_focus f where f.project_id = p.id and f.is_primary),
        'unrated', (select count(*) from public.project_focus f where f.project_id = p.id
                    and not exists (select 1 from public.project_focus_review r
                                    where r.project_id = f.project_id and r.area = f.area))) end,
    -- Who may do what next (the guard decides; this is for showing the right buttons).
    'can_manage', app.can_manage_project(p.id),
    -- Migration 37: milestones of a goal-based project (needed to submit; all met to close).
    'milestones', case when p.is_goal then jsonb_build_object(
        'named', (select count(*) from public.project_milestones m where m.project_id = p.id),
        'open', (select count(*) from public.project_milestones m where m.project_id = p.id and m.done_on is null)) end,
    -- Migration 37: a goal-based project is decided by the Resident Pastor.
    'can_approve', app.can_approve_project_acting(p.id),
    -- Migration 50: deciding only as a proxy, and whether the safeguarding notes may be read.
    'approving_as_proxy', app.can_approve_project_acting(p.id) and not (case when p.is_goal then app.has_role('resident_pastor')
                                                                             else app.is_project_approver(p.level, p.unit_id) end),
    'sees_safeguarding', app.can_see_safeguarding(p.id),
    'self_approval', case when p.is_goal then false
                          else app.is_project_approver(p.level, p.unit_id) and p.owner_user_id = (select auth.uid()) end
  );
end $function$;

CREATE OR REPLACE FUNCTION app.grid_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'INSERT' then
    if not app.is_system() then
      new.status := 'draft'; new.version := 1;
      new.finalised_at := null; new.approved_by := null; new.approved_at := null;
    end if;
    return new;
  end if;
  if app.is_system() then return new; end if;

  if new.project_id <> old.project_id or new.church_id <> old.church_id then
    raise exception 'A grid cannot move to another service' using errcode = '42501';
  end if;
  if new.version < old.version then
    raise exception 'Version numbers only go up' using errcode = '42501';
  end if;

  -- SECURITY REVIEW FIX Q05: "new version, approval withdrawn" is always allowed, whoever's
  -- change caused it. The content triggers (segments, blocks, reusable block text) make exactly
  -- this change; before, it was refused unless the caller was the Operations Lead, so any other
  -- path that touched a finalised grid (a Coordinator editing a block's text, a cascade) either
  -- failed or had to skip re-approval. It only ever takes approval away, so it is safe for
  -- anyone who can reach it (row-level security still limits direct updates to the Operations
  -- Lead and Resident Pastor).
  if old.status in ('finalised', 'approved') and new.status = 'finalised'
     and new.version = old.version + 1 and new.approved_by is null and new.approved_at is null
     and (to_jsonb(new) - array['status', 'version', 'approved_by', 'approved_at', 'updated_at'])
         = (to_jsonb(old) - array['status', 'version', 'approved_by', 'approved_at', 'updated_at']) then
    return new;
  end if;

  -- Approval: Resident Pastor only, from a finalised grid.
  if new.status = 'approved' and old.status <> 'approved' then
    -- MIGRATION 32: the Resident Pastor for a Sunday; the event's approver for an event.
    -- Migration 50: or a proxy covering that approver (never for a grid they edit).
    if not app.can_approve_run_of_show_acting(new.id) then
      raise exception 'Only the Resident Pastor approves a Sunday grid, and the event''s approver its run of show' using errcode = '42501';
    end if;
    if not app.can_approve_run_of_show(new.id) then
      perform app.log_acting('service_grids', new.id, 'approved');
    end if;
    if old.status <> 'finalised' then
      raise exception 'Finalise the grid before approval' using errcode = '23514';
    end if;
    -- SECURITY REVIEW FIX F10: approving is not editing: the content must be what was finalised.
    if (new.theme, new.service_date, new.version) is distinct from (old.theme, old.service_date, old.version) then
      raise exception 'Approve the grid without changing it' using errcode = '42501';
    end if;
    new.approved_by := (select auth.uid()); new.approved_at := now();
    return new;
  end if;

  -- The Resident Pastor's other right here is approval; edits are the Ops Lead's.
  -- MIGRATION 32: the Operations Lead for a Sunday; the event's owner or the Operations Lead for an event.
  if not app.can_edit_run_of_show(new.id) then
    raise exception 'Only the Operations Lead edits a Sunday grid, and the event''s owner its run of show' using errcode = '42501';
  end if;
  -- SECURITY REVIEW FIX F10: approval and finalising stamps are set by this trigger only.
  new.approved_by := old.approved_by; new.approved_at := old.approved_at; new.finalised_at := old.finalised_at;

  if new.status = 'finalised' and old.status = 'draft' then
    new.finalised_at := now();
  end if;
  -- Editing the header of a finalised or approved grid issues a new version (needs re-approval).
  if old.status in ('finalised', 'approved') and new.status = old.status
     and (new.theme is distinct from old.theme or new.service_date <> old.service_date) then
    new.version := old.version + 1;
    new.status := 'finalised';
    new.approved_by := null; new.approved_at := null;
  end if;
  if new.status <> 'approved' then
    new.approved_by := null; new.approved_at := null;   -- F10: only an approved grid carries an approver
  end if;
  if new.status = 'draft' then
    new.finalised_at := null;
    -- SECURITY REVIEW FIX Q04: back to draft starts the next version. Before, approved v3 ->
    -- draft -> edits -> finalised came back as v3 again, so two different grids (and PDFs named
    -- "...-v3.pdf") carried the same number and the Resident Pastor could not tell them apart.
    if old.status <> 'draft' then
      new.version := greatest(new.version, old.version + 1);
    end if;
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.run_of_show_rights(p_grid uuid)
 RETURNS TABLE(can_edit boolean, can_approve boolean, is_sunday boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select app.can_edit_run_of_show(g.id), app.can_approve_run_of_show_acting(g.id), g.is_sunday
  from public.service_grids g
  where g.id = p_grid and g.church_id = app.current_church_id()
$function$;

CREATE OR REPLACE FUNCTION app.goal_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_keeper boolean;
  v_decider boolean;
begin
  if app.is_system() then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then
    -- Only a draft that nothing serves yet, by its keeper (foreign keys refuse a goal in use).
    if old.status <> 'draft' or not app.can_keep_goal(old.unit_id) then
      raise exception 'Only a draft goal is deleted, by whoever keeps it; retire an approved goal instead' using errcode = '42501';
    end if;
    return old;
  end if;
  v_keeper := app.can_keep_goal(new.unit_id);
  -- Migration 50: or a proxy covering the decider (never for a goal they keep); logged.
  v_decider := app.can_decide_goal_acting(new.unit_id);
  if tg_op = 'UPDATE' and new.status is distinct from old.status and v_decider and not v_keeper
     and not app.can_decide_goal(new.unit_id) then
    perform app.log_acting('goals', new.id, new.status::text);
  end if;
  if tg_op = 'INSERT' then
    if not v_keeper then
      raise exception 'Church goals are entered by the Resident Pastor or the Operations Lead; team goals are drafted by the team''s Team Lead' using errcode = '42501';
    end if;
    if new.status <> 'draft' then
      raise exception 'A goal starts as a draft' using errcode = '23514';
    end if;
    new.created_by := (select auth.uid());
    new.created_at := now();
    new.approved_by := null;
    new.approved_at := null;
    -- SECURITY REVIEW 31 (H03): a note is written only by the decider, when sending back.
    new.decision_note := null;
  else
    if new.unit_id is distinct from old.unit_id or new.church_id <> old.church_id or new.goal_year <> old.goal_year then
      raise exception 'A goal stays with its level and year' using errcode = '42501';
    end if;
    new.created_by := old.created_by;
    new.created_at := old.created_at;
    -- What the goal says is changed only while it is a draft (once approved, projects and team
    -- goals rest on it; to change it, its decider sends it back to draft first).
    if (new.statement, new.focus_area, new.measure, new.baseline, new.target)
       is distinct from (old.statement, old.focus_area, old.measure, old.baseline, old.target) then
      if old.status <> 'draft' or new.status <> 'draft' or not v_keeper then
        raise exception 'A goal is changed as a draft, by whoever keeps it' using errcode = '23514';
      end if;
    end if;
    if new.status <> old.status then
      case
        when old.status = 'draft' and new.status = 'submitted' then
          -- Team goals go to the Purpose Head; church goals are approved directly.
          if new.unit_id is null or not v_keeper then
            raise exception 'A team''s Team Lead submits its goals for approval' using errcode = '42501';
          end if;
        when new.status = 'approved' and (old.status = 'submitted' or (old.status = 'draft' and new.unit_id is null)) then
          -- (Church goals: the Resident Pastor approves, whoever entered them.)
          if not v_decider then
            raise exception 'Team goals are approved by the team''s Purpose Head (the Operations Lead where its Team Lead is that Purpose Head) or the Resident Pastor; church goals by the Resident Pastor' using errcode = '42501';
          end if;
        when new.status = 'draft' and old.status in ('submitted', 'approved') then
          -- Sent back (or withdrawn while submitted) for changes.
          if not (v_decider or (old.status = 'submitted' and v_keeper)) then
            raise exception 'Only whoever decides this goal sends it back' using errcode = '42501';
          end if;
          -- An approved goal that projects or team goals already serve stays as it is (they were
          -- approved against it); retire it and set a new one instead.
          -- SECURITY REVIEW 31 (H04): nor one with recorded progress (it would show against new words).
          if old.status = 'approved'
             and (exists (select 1 from public.project_goals pg where pg.goal_id = old.id)
                  or exists (select 1 from public.goal_supports gs where gs.church_goal_id = old.id)
                  or exists (select 1 from public.goal_progress gp where gp.goal_id = old.id)) then
            raise exception 'Projects, team goals or recorded progress rest on this goal: retire it and set a new one instead' using errcode = '23514';
          end if;
        when new.status = 'retired' and old.status = 'approved' then
          if not (v_keeper or v_decider) then
            raise exception 'Only whoever keeps or decides this goal retires it' using errcode = '42501';
          end if;
        when new.status = 'approved' and old.status = 'retired' then
          if not v_decider then
            raise exception 'Only whoever decides this goal brings it back' using errcode = '42501';
          end if;
        else
          raise exception 'A goal moves draft, submitted, approved, retired' using errcode = '23514';
      end case;
    elsif not (v_keeper or v_decider) then
      raise exception 'Only whoever keeps or decides this goal changes it' using errcode = '42501';
    end if;
    -- A team goal serves at least one approved church goal before it is submitted or approved.
    -- SECURITY REVIEW 31 (H05): checked at every move to approved too, in case the church goal was
    -- retired while the team goal waited.
    if new.unit_id is not null and new.status in ('submitted', 'approved') and new.status <> old.status
       and not exists (select 1 from public.goal_supports s join public.goals c on c.id = s.church_goal_id
                       where s.team_goal_id = new.id and c.status = 'approved') then
      raise exception 'Link the team goal to at least one church goal first' using errcode = '23514';
    end if;
    -- Approval is recorded by the database.
    if new.status = 'approved' and old.status <> 'approved' then
      new.decision_note := null;       -- (review 31 H09: an old send-back note does not linger)
      if old.status <> 'retired' then
        new.approved_by := (select auth.uid());
        new.approved_at := now();
      else
        new.approved_by := old.approved_by;
        new.approved_at := old.approved_at;
      end if;
    elsif new.status = 'draft' then
      new.approved_by := null;
      new.approved_at := null;
    elsif new.status = 'submitted' then
      new.approved_by := null;
      new.approved_at := null;
      new.decision_note := null;
    else
      new.approved_by := old.approved_by;
      new.approved_at := old.approved_at;
    end if;
    -- A sent-back note is written only by the decider, when sending back.
    if new.decision_note is distinct from old.decision_note
       and not (v_decider and new.status = 'draft' and old.status in ('submitted', 'approved'))
       and new.status <> 'submitted' then
      raise exception 'The decider adds a note when sending a goal back' using errcode = '42501';
    end if;
  end if;
  new.church_id := (select app.current_church_id());
  new.updated_at := now();
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.goals_i_decide(p_year integer)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select g.id from public.goals g
  where g.church_id = app.current_church_id() and g.goal_year = p_year and app.can_decide_goal_acting(g.unit_id)
$function$;

CREATE OR REPLACE FUNCTION public.decide_serving_approval(p_kind text, p_id uuid, p_approve boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_row record;
begin
  -- Migration 50: or a proxy covering the Coordinator (logged).
  if not (app.has_role('gsquad_coordinator') or app.acting_has_role('gsquad_coordinator')) then
    raise exception 'Only the G-Squad Coordinator decides these requests' using errcode = '42501';
  end if;
  if not app.has_role('gsquad_coordinator') then
    perform app.log_acting(case when p_kind = 'team' then 'unit_memberships' else 'assignments' end, p_id,
                           case when p_approve then 'approved' else 'declined' end);
  end if;
  if p_approve is null or p_kind not in ('team', 'project') then
    raise exception 'Say which request and whether it is approved' using errcode = '22023';
  end if;
  -- SECURITY REVIEW 23 (R03, R04): marks the one request being decided, so the guards know this
  -- is the Coordinator's decision (logged below), not a withdrawal (logged by the guards).
  perform set_config('gsquad.serving_decision', coalesce(p_id::text, ''), true);
  if p_kind = 'team' then
    select m.id, m.person_id, m.unit_id, null::uuid as project_id into v_row
      from public.unit_memberships m
     where m.id = p_id and m.church_id = app.current_church_id() and m.status = 'pending_approval'
       for update;
    if v_row.id is null then
      raise exception 'That request is no longer waiting' using errcode = 'P0002';
    end if;
    update public.unit_memberships set status = case when p_approve then 'active' else 'ended' end::public.membership_status
     where id = p_id;
  else
    select a.id, a.person_id, a.unit_id, a.project_id into v_row
      from public.assignments a
     where a.id = p_id and a.church_id = app.current_church_id() and a.status = 'pending_approval'
       for update;
    if v_row.id is null then
      raise exception 'That request is no longer waiting' using errcode = 'P0002';
    end if;
    update public.assignments set status = case when p_approve then 'planned' else 'cancelled' end::public.assignment_status
     where id = p_id;
  end if;
  perform app.audit('serving_approval_decided', case when p_kind = 'team' then 'unit_memberships' else 'assignments' end, p_id,
                    jsonb_build_object('kind', p_kind, 'decision', case when p_approve then 'approved' else 'declined' end,
                                       'person_id', v_row.person_id, 'unit_id', v_row.unit_id, 'project_id', v_row.project_id));
  perform set_config('gsquad.serving_decision', '', true);
end $function$;

CREATE OR REPLACE FUNCTION public.serving_approvals(p_days integer DEFAULT 90)
 RETURNS TABLE(kind text, request_id uuid, state text, person_name text, unit_name text, project_name text, starts_on date, ends_on date, requested_at timestamp with time zone, decided_at timestamp with time zone, decided_by text, overlapping integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_church uuid := app.current_church_id();
  v_since timestamptz := now() - make_interval(days => greatest(1, least(coalesce(p_days, 90), 366)));
begin
  if not (app.has_any_role(array['gsquad_coordinator', 'operations_lead', 'resident_pastor']::public.app_role[])
          or app.acting_has_role('gsquad_coordinator')) then
    raise exception 'Not allowed to see serving approvals' using errcode = '42501';
  end if;
  return query
  with req as (
    select distinct on (l.record_id) l.record_id, l.at, l.detail
    from public.audit_log l
    where l.church_id = v_church and l.action = 'serving_approval_requested'
    order by l.record_id, l.at desc
  ), dec as (
    select distinct on (l.record_id) l.record_id, l.at, l.actor_id, l.detail
    from public.audit_log l
    where l.church_id = v_church and l.action = 'serving_approval_decided' and l.at >= v_since
    order by l.record_id, l.at desc
  )
  -- Waiting: extra teams
  select 'team'::text, m.id, 'waiting'::text, p.first_name || ' ' || p.surname, u.name,
         null::text, null::date, null::date, r.at, null::timestamptz, null::text, null::int
  from public.unit_memberships m
  join public.people p on p.id = m.person_id
  join public.units u on u.id = m.unit_id
  left join req r on r.record_id = m.id
  where m.church_id = v_church and m.status = 'pending_approval'
  union all
  -- Waiting: extra overlapping projects
  select 'project', a.id, 'waiting', p.first_name || ' ' || p.surname, u.name,
         pr.name, a.serve_date, a.serve_date, r.at, null, null, (r.detail->>'overlapping')::int
  from public.assignments a
  join public.people p on p.id = a.person_id
  join public.units u on u.id = a.unit_id
  join public.projects pr on pr.id = a.project_id
  left join req r on r.record_id = a.id
  where a.church_id = v_church and a.status = 'pending_approval'
  union all
  -- Decided in the window
  select d.detail->>'kind', d.record_id, d.detail->>'decision',
         coalesce(p.first_name || ' ' || p.surname, 'Former member'), u.name, pr.name,
         a.serve_date, a.serve_date, r.at, d.at, au.display_name,
         coalesce((r.detail->>'overlapping')::int, (d.detail->>'overlapping')::int)
  from dec d
  -- The request this decision answered: the latest one before it (a booking can be asked for again).
  left join lateral (select l.at, l.detail from public.audit_log l
                     where l.church_id = v_church and l.action = 'serving_approval_requested'
                       and l.record_id = d.record_id and l.at <= d.at
                     order by l.at desc limit 1) r on true
  left join public.people p on p.id = (d.detail->>'person_id')::uuid
  left join public.units u on u.id = (d.detail->>'unit_id')::uuid
  left join public.projects pr on pr.id = nullif(d.detail->>'project_id', '')::uuid
  left join public.assignments a on a.id = d.record_id and d.detail->>'kind' = 'project'
  left join public.app_users au on au.id = d.actor_id
  order by 3 desc, 9 desc nulls last;
end $function$;

CREATE OR REPLACE FUNCTION app.membership_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_live int;
  v_max int;
begin
  if app.is_system() then return new; end if;

  if tg_op = 'UPDATE' and (new.person_id <> old.person_id or new.unit_id <> old.unit_id or new.church_id <> old.church_id) then
    raise exception 'Person and unit of a membership cannot be changed; end it and add a new one' using errcode = '42501';
  end if;

  -- SECURITY REVIEW 23 (R05): one team change at a time per person, so two teams adding the
  -- same person at the same moment cannot both count the other as not yet there.
  perform pg_advisory_xact_lock(hashtextextended('gsquad-teams:' || new.person_id::text, 0));
  select s.units_before_approval into v_max from public.church_settings s where s.church_id = new.church_id;
  select count(*) into v_live from public.unit_memberships m
  where m.person_id = new.person_id and m.status = 'active' and m.id <> new.id;

  if tg_op = 'INSERT' then
    new.approved_by := null;
    if v_live >= v_max then
      if app.has_role('gsquad_coordinator') then
        new.status := 'active';
        new.approved_by := (select auth.uid());
      else
        new.status := 'pending_approval';     -- waits for the G-Squad Coordinator
        perform app.audit('serving_approval_requested', 'unit_memberships', new.id,
                          jsonb_build_object('kind', 'team', 'person_id', new.person_id, 'unit_id', new.unit_id));
      end if;
    elsif new.status = 'pending_approval' then
      new.status := 'active';
    end if;
    return new;
  end if;

  -- UPDATE: approving a pending membership is for the G-Squad Coordinator only.
  if old.status = 'pending_approval' and new.status = 'active' then
    -- Migration 50 (review 53, P06): or a proxy covering the Coordinator, deciding through
    -- public.decide_serving_approval (which marks the request).
    if not (app.has_role('gsquad_coordinator') or (current_setting('gsquad.serving_decision', true) = new.id::text and app.acting_has_role('gsquad_coordinator'))) then
      raise exception 'The G-Squad Coordinator must approve joining another team' using errcode = '42501';
    end if;
    new.approved_by := (select auth.uid());
  elsif new.approved_by is distinct from old.approved_by then
    raise exception 'approved_by is set automatically' using errcode = '42501';
  end if;
  -- SECURITY REVIEW 23 (R03): only the Coordinator decides a waiting request. Others may
  -- withdraw it (end it): the team's lead, who asked, or the Operations Lead. Before, the
  -- Resident Pastor, who may update memberships (migration 7), could end a waiting request,
  -- which declines it, although the Resident Pastor is kept in the loop read-only.
  -- SECURITY REVIEW 23 (R04): a withdrawal is logged, so it does not just vanish from the list.
  if old.status = 'pending_approval' and new.status = 'ended'
     and current_setting('gsquad.serving_decision', true) is distinct from new.id::text then
    if not (app.is_unit_lead_of(new.unit_id) or app.has_role('operations_lead')) then
      raise exception 'The G-Squad Coordinator decides this request; the team''s lead can withdraw it' using errcode = '42501';
    end if;
    perform app.audit('serving_approval_decided', 'unit_memberships', new.id,
                      jsonb_build_object('kind', 'team', 'decision', 'withdrawn', 'person_id', new.person_id, 'unit_id', new.unit_id));
  end if;
  -- Re-activating an ended membership counts as joining again.
  if old.status = 'ended' and new.status = 'active' and v_live >= v_max and not app.has_role('gsquad_coordinator') then
    new.status := 'pending_approval';
    perform app.audit('serving_approval_requested', 'unit_memberships', new.id,
                      jsonb_build_object('kind', 'team', 'person_id', new.person_id, 'unit_id', new.unit_id));
  end if;
  -- ended_on follows status.
  if new.status = 'ended' and new.ended_on is null then new.ended_on := current_date; end if;
  if new.status <> 'ended' then new.ended_on := null; end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION app.assignment_spread_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_max int;
  v_other int;
begin
  if app.is_system() then return new; end if;

  -- SECURITY REVIEW 23 (R02): app.project_spread_recheck (below) moves bookings on a project
  -- whose dates changed, or which came back from cancelled, into "waiting". It marks the one
  -- project it is working on with the transaction-local gsquad.spread_recheck setting (set only
  -- inside that trigger function; set_config is not reachable through the API, as
  -- gsquad.plan_resubmit in project_guard). Only that move, and nothing else, is accepted here.
  if tg_op = 'UPDATE' and old.status = 'planned' and new.status = 'pending_approval'
     and current_setting('gsquad.spread_recheck', true) = new.project_id::text
     and (to_jsonb(new) - array['status', 'updated_at']) = (to_jsonb(old) - array['status', 'updated_at']) then
    return new;
  end if;

  -- Only the database puts a booking into "waiting for approval", and only the Coordinator's
  -- decision (or the Team Lead withdrawing it, which cancels it) takes it out.
  if new.status = 'pending_approval' and (tg_op = 'INSERT' or old.status <> 'pending_approval') then
    raise exception 'Book the person; the database decides whether approval is needed' using errcode = '42501';
  end if;
  if tg_op = 'UPDATE' and old.status = 'pending_approval' then
    if new.status = 'pending_approval' then
      if (new.project_id, new.unit_id, new.serve_date, new.church_role_id)
         is distinct from (old.project_id, old.unit_id, old.serve_date, old.church_role_id) then
        raise exception 'Withdraw this request and book again' using errcode = '23514';
      end if;
      return new;
    end if;
    -- Migration 50 (review 53, P06): or a proxy covering the Coordinator, deciding through
    -- public.decide_serving_approval (which marks the request).
    if new.status <> 'cancelled' and not (app.has_role('gsquad_coordinator') or (current_setting('gsquad.serving_decision', true) = new.id::text and app.acting_has_role('gsquad_coordinator'))) then
      raise exception 'The G-Squad Coordinator approves serving on another overlapping project' using errcode = '42501';
    end if;
    -- SECURITY REVIEW 23 (R04): a request withdrawn by the Team Lead or the Operations Lead is
    -- logged, so the Coordinator (and the Resident Pastor) see it was withdrawn and by whom,
    -- rather than it silently leaving the list. The Coordinator's own decision is logged by
    -- public.decide_serving_approval, which marks the request it is deciding.
    if new.status = 'cancelled' and current_setting('gsquad.serving_decision', true) is distinct from new.id::text then
      perform app.audit('serving_approval_decided', 'assignments', new.id,
                        jsonb_build_object('kind', 'project', 'decision', 'withdrawn', 'person_id', new.person_id,
                                           'project_id', new.project_id, 'unit_id', new.unit_id));
    end if;
    return new;   -- approved (re-checked by the guards before this one) or withdrawn
  end if;

  -- A booking that newly puts the person on this project.
  -- SECURITY REVIEW 23 (R01): "served" counts as well as "planned". Before, a slot added (or
  -- brought back from cancelled) straight as served, on or after the day, skipped the check,
  -- so a third overlapping event could be recorded without the Coordinator.
  if new.status not in ('planned', 'served')
     or (tg_op = 'UPDATE' and old.status in ('planned', 'served') and new.project_id = old.project_id) then
    return new;
  end if;
  -- SECURITY REVIEW 23 (R05): one serving request at a time per person. The hours lock taken by
  -- app.assignment_guard is per month, but overlapping projects can span months, so two
  -- bookings for different months at the same moment could each count one other project and
  -- both pass. Re-entrant and held to the end of the transaction.
  perform pg_advisory_xact_lock(hashtextextended('gsquad-spread:' || new.person_id::text, 0));
  if app.is_sunday_project(new.project_id) then return new; end if;
  if exists (select 1 from public.assignments a
             where a.person_id = new.person_id and a.project_id = new.project_id and a.id <> new.id
               and a.status in ('planned', 'served')) then
    return new;   -- already serving on this project (another day or role)
  end if;
  v_max := coalesce((select s.projects_before_approval from public.church_settings s where s.church_id = new.church_id), 2);
  v_other := app.overlapping_projects(new.person_id, new.project_id);
  if v_other >= v_max then
    if new.status = 'served' and not app.has_role('gsquad_coordinator') then
      -- SECURITY REVIEW 23 (R01): a record of serving cannot wait for approval; book first.
      raise exception 'Serving on another event at the same time needs the G-Squad Coordinator''s approval: book the person first'
        using errcode = '42501';
    end if;
    if app.has_role('gsquad_coordinator') then
      perform app.audit('serving_approval_decided', 'assignments', new.id,
                        jsonb_build_object('kind', 'project', 'decision', 'approved', 'direct', true,
                                           'person_id', new.person_id, 'project_id', new.project_id,
                                           'unit_id', new.unit_id, 'overlapping', v_other));
    else
      new.status := 'pending_approval';
      perform app.audit('serving_approval_requested', 'assignments', new.id,
                        jsonb_build_object('kind', 'project', 'person_id', new.person_id, 'project_id', new.project_id,
                                           'unit_id', new.unit_id, 'overlapping', v_other));
    end if;
  end if;
  return new;
end $function$;

-- Table rules that make decisions: the acting checks too (reads are unchanged).
drop policy if exists "grids_update" on public.service_grids;
create policy "grids_update" on public.service_grids for update to authenticated
  using ((church_id = (select app.current_church_id())) and (app.can_edit_run_of_show(id) or app.can_approve_run_of_show_acting(id)))
  with check (church_id = (select app.current_church_id()));
drop policy if exists "goals_update" on public.goals;
create policy "goals_update" on public.goals for update to authenticated
  using ((church_id = (select app.current_church_id())) and (app.can_keep_goal(unit_id) or app.can_decide_goal_acting(unit_id)))
  with check ((church_id = (select app.current_church_id())) and (app.can_keep_goal(unit_id) or app.can_decide_goal_acting(unit_id)));
