-- -------------------------------------------------------------------------------------
-- Migration 51: role rules from Paul (3 Dec 2026), and the newsletter team.
--
--   * The TECi Coordinator and Newsletter Editor are limited Maturity functions. They are
--     given only to a member of the Maturity Purpose or its Purpose Head, and their time off
--     goes to the Maturity Purpose Head. The Maturity Purpose is the one headed by the
--     G-Squad Coordinator (the Coordinator is a function of the Maturity Purpose Head,
--     foundation migration); purposes have no other marker.
--   * Finance is not a stand-alone role: only the Resident Pastor gives or removes it, and
--     only to a Purpose Head.
--   * The Operations Lead is the functional Deputy Resident Pastor: suggested first as the
--     Resident Pastor's proxy, and while the Resident Pastor is away decides the time off
--     that would go to the Resident Pastor.
--   * The Newsletter Editor's team: G-Squad members named as contributors. They have no
--     account and see nothing; the list holds a name, what they help with, and who added them.
-- Only the rules for giving roles change: existing role rows are not checked again (live
-- has no finance holder; review this with the go-live checklist).
-- -------------------------------------------------------------------------------------

-- The purposes headed by the church's G-Squad Coordinator(s): the Maturity Purpose.
create or replace function app.maturity_purpose_ids(p_church uuid default null) returns uuid[]
language sql stable security definer set search_path = ''
as $$
  select coalesce(array_agg(distinct ph.purpose_id), '{}')
  from public.role_assignments c
  join public.role_assignments ph on ph.user_id = c.user_id and ph.is_active and ph.role = 'purpose_head' and ph.purpose_id is not null
  where c.role = 'gsquad_coordinator' and c.is_active
    and c.church_id = coalesce(p_church, app.current_church_id())
$$;

-- Is the Resident Pastor away today (approved time off, account still on)?
create or replace function app.resident_pastor_away() returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.absences a
    join public.role_assignments ra on ra.user_id = a.user_id and ra.church_id = a.church_id
                                    and ra.is_active and ra.role = 'resident_pastor'
    join public.app_users u on u.id = a.user_id and u.is_active
    where a.church_id = app.current_church_id() and a.status = 'approved'
      and app.london_today() between a.starts_on and a.ends_on)
$$;

-- Is this account a member of the Maturity Purpose (serving in, or leading, one of its teams)
-- or its Purpose Head?
create or replace function app.is_maturity_member(p_user uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  with m as (select app.maturity_purpose_ids((select church_id from public.app_users where id = p_user)) ids)
  select exists (select 1 from public.role_assignments ra, m
                 where ra.user_id = p_user and ra.is_active and ra.role = 'purpose_head' and ra.purpose_id = any (m.ids))
      or exists (select 1 from public.role_assignments ra join public.units un on un.id = ra.unit_id, m
                 where ra.user_id = p_user and ra.is_active and ra.role in ('unit_lead','deputy_unit_lead') and un.purpose_id = any (m.ids))
      or exists (select 1 from public.app_users u
                 join public.unit_memberships um on um.person_id = u.person_id and um.status = 'active'
                 join public.units un on un.id = um.unit_id, m
                 where u.id = p_user and un.purpose_id = any (m.ids))
$$;

revoke all on function app.maturity_purpose_ids(uuid), app.resident_pastor_away(), app.is_maturity_member(uuid) from public, anon;
grant execute on function app.maturity_purpose_ids(uuid), app.resident_pastor_away() to authenticated, service_role;
revoke all on function app.is_maturity_member(uuid) from authenticated;

-- ---------------------------------------------------------------- giving the limited roles
create or replace function app.limited_role_rules() returns trigger
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_person uuid;
begin
  if app.is_system() then return coalesce(new, old); end if;
  -- The same per-person lock as app.role_rules, so a role and its holder's Purpose Head
  -- cannot be changed past each other at the same time.
  foreach v_person in array array_remove(array[least(old.user_id, new.user_id), greatest(old.user_id, new.user_id)], null) loop
    perform pg_advisory_xact_lock(hashtextextended('gsquad.role_rules:' || v_person::text, 0));
  end loop;

  -- Finance: the Resident Pastor's alone to give, change or remove.
  if ((tg_op <> 'DELETE' and new.role = 'finance') or (tg_op <> 'INSERT' and old.role = 'finance'))
     and not app.has_role('resident_pastor') then
    raise exception 'Only the Resident Pastor gives or removes the finance function' using errcode = '42501';
  end if;

  if tg_op <> 'DELETE' and new.is_active
     and (tg_op = 'INSERT' or not old.is_active or old.role <> new.role or old.user_id <> new.user_id) then
    -- Finance goes only to a Purpose Head.
    if new.role = 'finance' and not exists (select 1 from public.role_assignments ra
          where ra.user_id = new.user_id and ra.is_active and ra.role = 'purpose_head' and ra.id <> new.id) then
      raise exception 'The finance function is given only to a Purpose Head' using errcode = '42501';
    end if;
    -- TECi Coordinator and Newsletter Editor: a Maturity member or the Maturity Purpose Head.
    if new.role in ('teci_coordinator', 'newsletter_editor') then
      if cardinality(app.maturity_purpose_ids(new.church_id)) = 0 then
        raise exception 'Give the G-Squad Coordinator role to the Maturity Purpose Head first' using errcode = '42501';
      end if;
      if not app.is_maturity_member(new.user_id) then
        raise exception 'This role is given only to a member of the Maturity Purpose or its Purpose Head' using errcode = '42501';
      end if;
    end if;
  end if;

  -- Removing (or switching off) someone's last Purpose Head role while they hold finance.
  if tg_op <> 'INSERT' and old.is_active and old.role = 'purpose_head'
     and (tg_op = 'DELETE' or not new.is_active or new.role <> 'purpose_head' or new.user_id <> old.user_id)
     and exists (select 1 from public.role_assignments ra where ra.user_id = old.user_id and ra.is_active and ra.role = 'finance')
     and not exists (select 1 from public.role_assignments ra
                     where ra.user_id = old.user_id and ra.is_active and ra.role = 'purpose_head' and ra.id <> old.id) then
    raise exception 'Ask the Resident Pastor to remove their finance function first; it is held by a Purpose Head' using errcode = '42501';
  end if;
  return coalesce(new, old);
end $$;
revoke all on function app.limited_role_rules() from public, anon, authenticated;
drop trigger if exists c_limited_role_rules on public.role_assignments;
create trigger c_limited_role_rules before insert or update or delete on public.role_assignments
  for each row execute function app.limited_role_rules();

-- ---------------------------------------------------------------- time off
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
  -- Migration 51 (Paul, 3 Dec 2026): the TECi Coordinator and Newsletter Editor are Maturity
  -- functions, so their time off goes to the Maturity Purpose Head. (A Maturity Purpose Head
  -- holding one of them is caught above and goes to the Resident Pastor.)
  elsif roles && array['teci_coordinator','newsletter_editor']::public.app_role[]
        and cardinality(app.maturity_purpose_ids((select church_id from public.app_users where id = p_user))) > 0 then
    return query select 'purpose_head'::text,
      app.maturity_purpose_ids((select church_id from public.app_users where id = p_user)), '{}'::uuid[];
  elsif cardinality(roles) > 0 then
    return query select 'gsquad_coordinator'::text, '{}'::uuid[], '{}'::uuid[];
  end if;
  -- No active role: no route (request_absence refuses).
end $$;

create or replace function app.can_decide_absence(p_id uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  -- P02: never one's own, never time off naming the caller as proxy, and a proxy's acting
  -- rights do not decide time off. P10: not after it has ended.
  select coalesce((
    select a.user_id <> (select auth.uid()) and a.proxy_user_id is distinct from (select auth.uid())
       and a.status = 'pending' and a.ends_on >= app.london_today() and (
         app.has_role('resident_pastor')
      -- Migration 51: the Operations Lead is the Deputy Resident Pastor, and decides what would
      -- go to the Resident Pastor while the Resident Pastor is away.
      or (a.approver_role = 'resident_pastor' and app.has_role('operations_lead') and app.resident_pastor_away())
      or (a.approver_role = 'gsquad_coordinator' and app.has_role('gsquad_coordinator'))
      or (a.approver_role = 'purpose_head' and exists (select 1 from unnest(a.approver_purpose_ids) p where app.is_purpose_head_of(p)))
      or (a.approver_role = 'unit_lead' and exists (select 1 from unnest(a.approver_unit_ids) u where app.is_unit_lead_of(u)))
    )
    from public.absences a where a.id = p_id and a.church_id = app.current_church_id()), false)
$$;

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
          jsonb_build_object('approved', p_approve, 'holiday', (select holiday_id from public.absences where id = p_id),
                             -- Migration 51: decided by the Operations Lead as Deputy Resident Pastor.
                             'as_deputy_resident_pastor', a.approver_role = 'resident_pastor' and not app.has_role('resident_pastor')));
end $$;

create or replace function public.absence_proxy_options()
returns table (user_id uuid, display_name text, is_my_deputy boolean)
language sql stable security definer set search_path = ''
as $$
  select u.id, u.display_name,
    exists (select 1 from public.role_assignments mine join public.role_assignments dep
              on dep.unit_id = mine.unit_id and dep.role = 'deputy_unit_lead' and dep.is_active
            where mine.user_id = (select auth.uid()) and mine.role = 'unit_lead' and mine.is_active and dep.user_id = u.id)
    -- Migration 51: for the Resident Pastor, the Operations Lead (Deputy Resident Pastor).
    or (app.has_role('resident_pastor')
        and exists (select 1 from public.role_assignments ra where ra.user_id = u.id and ra.is_active and ra.role = 'operations_lead'))
  from public.app_users u
  where u.church_id = app.current_church_id() and u.is_active and u.id <> (select auth.uid())
    and exists (select 1 from public.role_assignments ra where ra.user_id = u.id and ra.is_active)
    and exists (select 1 from public.app_users me where me.id = (select auth.uid()) and me.is_active)
  order by 3 desc, 2
$$;

-- ---------------------------------------------------------------- the newsletter team
create table public.newsletter_team (
  id            uuid primary key default gen_random_uuid(),
  church_id     uuid not null default app.current_church_id(),
  person_id     uuid not null,
  -- What they help with, e.g. "photos", "proof-reading". Short, free text.
  contribution  text check (contribution is null or char_length(contribution) <= 60),
  added_by      uuid default auth.uid() references public.app_users(id) on delete set null,
  created_at    timestamptz not null default now(),
  unique (church_id, person_id),
  foreign key (church_id, person_id) references public.people (church_id, id) on delete cascade
);
comment on table public.newsletter_team is
  'Migration 51: G-Squad members named as the Newsletter Editor''s team. No account, no app access.';
alter table public.newsletter_team enable row level security;
-- K01: Supabase grants every right on new tables; writes go through the functions below.
revoke all on public.newsletter_team from public, anon, authenticated;
grant select on public.newsletter_team to authenticated;
create policy "newsletter_team_read" on public.newsletter_team for select to authenticated
  using (church_id = (select app.current_church_id())
         and (select app.has_any_role(array['newsletter_editor','gsquad_coordinator','resident_pastor','operations_lead']::public.app_role[])));
create trigger newsletter_team_audit after insert or update or delete on public.newsletter_team
  for each row execute function app.audit_row_change();

-- Who keeps the team: the editors and the G-Squad Coordinator (Maturity Purpose Head).
create or replace function app.can_keep_newsletter_team() returns boolean
language sql stable security definer set search_path = ''
as $$ select app.has_any_role(array['newsletter_editor','gsquad_coordinator']::public.app_role[]) $$;

-- Find G-Squad members to add (search as you type): active members serving in a team.
-- Name and team names only; nothing else about the person.
create or replace function public.newsletter_member_search(p_q text)
returns table (person_id uuid, display_name text, teams text)
language sql stable security definer set search_path = ''
as $$
  select p.id, p.first_name || ' ' || p.surname,
         string_agg(distinct un.name, ', ')
  from public.people p
  join public.unit_memberships um on um.person_id = p.id and um.status = 'active'
  join public.units un on un.id = um.unit_id
  where app.can_keep_newsletter_team()
    and p.church_id = app.current_church_id() and p.status = 'active' and p.anonymised_at is null
    and char_length(btrim(coalesce(p_q, ''))) between 2 and 60
    and (p.first_name ilike btrim(p_q) || '%' escape '\' or p.surname ilike btrim(p_q) || '%' escape '\'
         or (p.first_name || ' ' || p.surname) ilike btrim(p_q) || '%' escape '\')
    and not exists (select 1 from public.newsletter_team t where t.person_id = p.id)
  group by p.id
  order by 2
  limit 10
$$;

-- The team, with names (the editor cannot read member records).
create or replace function public.newsletter_team_list()
returns table (id uuid, display_name text, contribution text, still_serving boolean)
language sql stable security definer set search_path = ''
as $$
  select t.id, p.first_name || ' ' || p.surname, t.contribution,
         p.status = 'active' and exists (select 1 from public.unit_memberships um where um.person_id = p.id and um.status = 'active')
  from public.newsletter_team t join public.people p on p.id = t.person_id
  where t.church_id = app.current_church_id()
    and app.has_any_role(array['newsletter_editor','gsquad_coordinator','resident_pastor','operations_lead']::public.app_role[])
  order by 2
$$;

create or replace function public.add_newsletter_team_member(p_person uuid, p_contribution text default null)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare v_id uuid;
begin
  if not app.can_keep_newsletter_team() then
    raise exception 'Only a Newsletter Editor or the G-Squad Coordinator keeps the newsletter team' using errcode = '42501';
  end if;
  if not exists (select 1 from public.people p
                 join public.unit_memberships um on um.person_id = p.id and um.status = 'active'
                 where p.id = p_person and p.church_id = app.current_church_id() and p.status = 'active' and p.anonymised_at is null) then
    raise exception 'Choose a G-Squad member who is serving in a team' using errcode = '22023';
  end if;
  insert into public.newsletter_team (church_id, person_id, contribution)
  values (app.current_church_id(), p_person, nullif(btrim(left(p_contribution, 60)), ''))
  on conflict (church_id, person_id) do nothing
  returning id into v_id;
  if v_id is null then raise exception 'They are already on the team' using errcode = '23505'; end if;
  return v_id;
end $$;

create or replace function public.remove_newsletter_team_member(p_id uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app.can_keep_newsletter_team() then
    raise exception 'Only a Newsletter Editor or the G-Squad Coordinator keeps the newsletter team' using errcode = '42501';
  end if;
  delete from public.newsletter_team where id = p_id and church_id = app.current_church_id();
  if not found then raise exception 'Not on the team' using errcode = 'P0002'; end if;
end $$;

-- A member who leaves, or is anonymised, comes off the team (data minimisation).
create or replace function app.newsletter_team_on_leaving() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.status = 'left' or new.anonymised_at is not null then
    delete from public.newsletter_team where person_id = new.id;
  end if;
  return null;
end $$;
create trigger newsletter_team_on_leaving after update of status, anonymised_at on public.people
  for each row when (new.status = 'left' or new.anonymised_at is not null)
  execute function app.newsletter_team_on_leaving();

revoke all on function app.can_keep_newsletter_team(), app.newsletter_team_on_leaving(),
  public.newsletter_member_search(text), public.newsletter_team_list(),
  public.add_newsletter_team_member(uuid, text), public.remove_newsletter_team_member(uuid) from public, anon;
revoke all on function app.newsletter_team_on_leaving() from authenticated;
grant execute on function app.can_keep_newsletter_team(), public.newsletter_member_search(text), public.newsletter_team_list(),
  public.add_newsletter_team_member(uuid, text), public.remove_newsletter_team_member(uuid) to authenticated, service_role;
