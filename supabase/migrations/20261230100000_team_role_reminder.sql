-- -------------------------------------------------------------------------------------
-- Migration 93: the note and weekly reminder to fill a team's two roles (Paul, 30 Dec 2026:
-- "Add a note that every leader will get on their first login and weekly reminder to fill in
-- the 2 roles for their team").
--
-- The two roles are Deputy Team Lead and Welfare and Pastoral Coordinator, chosen in My Unit
-- (migrations 22 and 71). Every leader sees the note once. After they close it, it comes back
-- seven days later while a team of theirs still lacks a role, and stops when none does.
--
--   1. team_role_notes: when each leader last closed the note, so it follows them from phone
--      to laptop. One row per leader, two dates, nothing about members.
--   2. team_role_reminder(): the caller's own teams and which of the two roles are filled.
--      It gives yes or no, never who holds a role.
--   3. close_team_role_reminder(): records that the caller closed it.
-- Neither function is on the support view's list (migration 73): the note is the leader's own.
-- -------------------------------------------------------------------------------------

create table public.team_role_notes (
  user_id uuid primary key references public.app_users (id) on delete cascade,
  church_id uuid not null references public.churches (id) on delete cascade,
  first_closed_at timestamptz not null default now(),
  last_closed_at timestamptz not null default now()
);
comment on table public.team_role_notes is 'When a leader last closed the note about filling their team''s two roles (migration 93).';
create index team_role_notes_church_idx on public.team_role_notes (church_id);

-- Only the two functions below touch the table, so there is no direct access and no policy
-- (SECURITY REVIEW 112 O02: a policy would have let a support view read the leader's row).
alter table public.team_role_notes enable row level security;
revoke all on public.team_role_notes from public, anon, authenticated;

create or replace function public.team_role_reminder() returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();   -- null when the account is switched off
  v_closed timestamptz;
  v_teams jsonb;
  v_gap boolean;
begin
  if v_church is null then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  -- An account with no role yet is not a leader of anything.
  if not exists (select 1 from public.role_assignments r
                 where r.user_id = (select auth.uid()) and r.church_id = v_church and r.is_active) then
    return jsonb_build_object('first', false, 'due', false, 'teams', '[]'::jsonb);
  end if;

  -- SECURITY REVIEW 112 O03: a note closed while testing, before go-live, does not count, so
  -- everyone gets it at their first sign-in to the live church.
  select n.last_closed_at into v_closed
  from public.team_role_notes n
  left join public.church_settings s on s.church_id = n.church_id
  where n.user_id = (select auth.uid()) and n.last_closed_at >= coalesce(s.went_live_at, '-infinity');

  -- The caller's teams: those they lead, deputise for, or head the purpose of. The Leadership
  -- team is left out, as its places follow leaders' roles (migration 58).
  select coalesce(jsonb_agg(jsonb_build_object(
           'unit_id', t.id, 'name', t.name, 'part', t.part,
           'deputy', t.deputy, 'welfare', t.welfare, 'others', t.others) order by t.rank, t.name), '[]'::jsonb),
         coalesce(bool_or(not (t.deputy and t.welfare)), false)
    into v_teams, v_gap
  from (
    select u.id, u.name, p.part, p.rank, f.deputy, f.welfare, f.others
    from public.units u
    cross join lateral (
      select case when app.is_unit_lead_of(u.id) then 'lead'
                  when app.is_unit_deputy_of(u.id) then 'deputy'
                  when app.is_purpose_head_of_unit(u.id) then 'purpose_head' end as part,
             case when app.is_unit_lead_of(u.id) then 1 when app.is_unit_deputy_of(u.id) then 2 else 3 end as rank
    ) p
    cross join lateral (
      -- A paused place still holds its role, as in migration 71. "others" is how many members
      -- could still be chosen: with too few, the note says to add members first. It leaves out
      -- the caller's own record and leadership roles a Team Lead may not change. Someone who
      -- has left the church holds nothing, though their place may still be open (review 112, O01).
      select coalesce(bool_or(r.default_key = 'deputy_team_lead'), false) as deputy,
             coalesce(bool_or(r.default_key = 'welfare_pastoral'), false) as welfare,
             count(*) filter (where m.status = 'active'
                                and coalesce(r.default_key, '') <> 'welfare_pastoral'
                                and coalesce(r.role_kind::text, '') <> 'leadership'
                                and not exists (select 1 from public.app_users me
                                                where me.id = (select auth.uid()) and me.person_id = m.person_id)) as others
      from public.unit_memberships m
      join public.people pe on pe.id = m.person_id and pe.status <> 'left' and pe.anonymised_at is null
      left join public.church_roles r on r.id = m.church_role_id
      where m.unit_id = u.id and m.status <> 'ended'
    ) f
    where u.church_id = v_church and u.is_active and not u.is_leadership and p.part is not null
  ) t;

  return jsonb_build_object(
    'first', v_closed is null,
    'due', v_closed is null or (v_gap and v_closed <= now() - interval '7 days'),
    'teams', v_teams);
end $$;
revoke all on function public.team_role_reminder() from public, anon;
grant execute on function public.team_role_reminder() to authenticated;

create or replace function public.close_team_role_reminder() returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
begin
  if v_church is null then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  insert into public.team_role_notes (user_id, church_id) values ((select auth.uid()), v_church)
  on conflict (user_id) do update set last_closed_at = now(), church_id = excluded.church_id;
end $$;
revoke all on function public.close_team_role_reminder() from public, anon;
grant execute on function public.close_team_role_reminder() to authenticated;
