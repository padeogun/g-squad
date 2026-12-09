-- -------------------------------------------------------------------------------------
-- Migration 68: the Deputy Resident Pastor (Operations Lead) is Interim Resident Pastor
-- while a church has no Resident Pastor (Paul, 9 Dec 2026).
--
-- Decisions (Paul chose "Automatic, decisions only"):
--   * When a church has no active Resident Pastor (no active role held by an active
--     account), its Operations Lead makes the Resident Pastor's DECISIONS at once, exactly
--     as a proxy does during approved time off (migration 50).
--   * Decisions only. Every READ check is unchanged, so the interim never gains access to
--     the Resident Pastor's one-to-ones with leaders, faith details or pastoral notes.
--   * The proxy limits still hold (migration 50, P01/P02): never the interim's own project,
--     goal or run of show; never an event with safeguarding notes; never time off.
--     The Operations Lead keeps church goals, edits every Sunday run of show and manages
--     every project, so those decisions would be approving their own work: they wait for the
--     new Resident Pastor. Team goals are what the interim decides. Time off that the
--     Resident Pastor would decide also waits (as P02).
--
-- Security review 80 changes (built in before this migration was first applied):
--   I01 goal-based projects are never approved through acting by an Operations Lead (they
--       manage every project and can change its owner), as interim or as a proxy; and never
--       a project in a team the caller leads.
--   I03 the church view is for leaders only (an active role), and gives the name only.
--   I04 an Operations Lead who still holds the Coordinator role (from before migration 42)
--       is not made interim, so no one holds three senior roles.
--   I05 "has a Resident Pastor" is app.church_has_pastor (migration 67) everywhere.
--   * Every interim decision is written to the audit log, marked as interim.
--   * The interim ends by itself the moment a Resident Pastor is in post again (the
--     network appoints one through migration 67's first-pastor route).
--   * The network sees which church has no Resident Pastor and who is interim (names and
--     roles only, as Paul decided for the network's leaders list).
--
-- Why change app.acting_assignments() rather than add new checks: every decision point
-- already asks it (through app.acting_has_role), so one change covers them all and keeps
-- the tested proxy limits.
-- -------------------------------------------------------------------------------------

-- Is the caller the Interim Resident Pastor of their own church right now?
-- One Operations Lead per church (migration 54), so at most one interim.
create or replace function app.is_interim_resident_pastor() returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.app_users me
    join public.role_assignments ra
      on ra.user_id = me.id and ra.church_id = me.church_id
     and ra.role = 'operations_lead' and ra.is_active
    where me.id = (select auth.uid()) and me.is_active
      -- I04: not while they still hold the Coordinator role too (migration 42, B06).
      and not exists (select 1 from public.role_assignments co
                      where co.user_id = me.id and co.church_id = me.church_id
                        and co.role = 'gsquad_coordinator' and co.is_active)
      -- The church has no Resident Pastor in post: no active role on an active account.
      -- A switched-off account does not count, so the interim starts at once (as P04).
      and not app.church_has_pastor(me.church_id))
$$;

-- As migration 50, plus one row for the interim: the Resident Pastor's role with no unit
-- or purpose, covering nobody in particular (for_user is null).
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
  union all
  -- Migration 68: the Operations Lead acts as Resident Pastor while the church has none.
  select 'resident_pastor'::public.app_role, null::uuid, null::uuid, null::uuid
  where app.is_interim_resident_pastor()
$$;

-- As migration 50 (P07), with the interim marked, so the log says why the decision passed.
create or replace function app.log_acting(p_table text, p_record uuid, p_what text) returns void
language sql volatile security definer set search_path = ''
as $$
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (app.current_church_id(), (select auth.uid()), 'acting_decision', p_table, p_record,
          jsonb_build_object('decision', p_what,
            -- Leaders covered on time off (the interim row covers nobody, so it is left out).
            'for', (select coalesce(jsonb_agg(distinct x.for_user), '[]'::jsonb)
                    from app.acting_assignments() x where x.for_user is not null),
            'interim_resident_pastor', app.is_interim_resident_pastor()))
$$;

-- For the church's own screens: is there a Resident Pastor, and who is interim if not.
-- I03: leaders only (an active role); members with a sign-in get nothing. Name only.
create or replace function public.church_resident_pastor_cover()
returns table (has_resident_pastor boolean, interim_name text)
language sql stable security definer set search_path = ''
as $$
  with me as (select u.church_id from public.app_users u
              where u.id = (select auth.uid()) and u.is_active
                and exists (select 1 from public.role_assignments r
                            where r.user_id = u.id and r.church_id = u.church_id and r.is_active))
  select app.church_has_pastor(me.church_id),
         case when app.church_has_pastor(me.church_id) then null else ol.display_name end
  from me
  left join lateral (select u.display_name from public.role_assignments r
                     join public.app_users u on u.id = r.user_id and u.is_active
                     where r.church_id = me.church_id and r.role = 'operations_lead' and r.is_active
                     limit 1) ol on true
$$;

-- For network leaders (two-step sign-in, via app.is_network_leader): each church in their
-- network, whether it has a Resident Pastor, and the interim's name. Names and roles only.
create or replace function public.network_resident_pastor_cover()
returns table (church_id uuid, church_name text, has_resident_pastor boolean, interim_name text)
language sql stable security definer set search_path = ''
as $$
  select c.id, c.name, rp.present,
         case when rp.present then null else ol.display_name end
  from public.churches c
  cross join lateral (select app.church_has_pastor(c.id) as present) rp
  left join lateral (select u.display_name from public.role_assignments r
                     join public.app_users u on u.id = r.user_id and u.is_active
                     where r.church_id = c.id and r.role = 'operations_lead' and r.is_active
                     limit 1) ol on true
  where app.is_network_leader() and c.network_id = app.current_network_id()
  order by c.name
$$;

-- I01: as migration 50, but a goal-based project is never approved through acting by an
-- Operations Lead (they manage every project and can change its owner), nor in a team the
-- caller leads. Applies to proxies as well as the interim.
create or replace function app.can_approve_project_acting(p_project uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((
    select case when p.is_goal then app.has_role('resident_pastor')
                else app.is_project_approver(p.level, p.unit_id) end
        or (not exists (select 1 from public.event_safeguarding s where s.project_id = p.id and coalesce(btrim(s.notes), '') <> '')
            and case when p.is_goal then app.acting_has_role('resident_pastor')
                                         and p.owner_user_id is distinct from (select auth.uid())
                                         and not app.has_role('operations_lead')
                                         and not (p.unit_id is not null and app.sees_unit(p.unit_id))
                     else app.is_project_approver_acting(p.level, p.unit_id, p.owner_user_id) end)
    from public.projects p where p.id = p_project and p.church_id = app.current_church_id()), false)
$$;

revoke all on function app.is_interim_resident_pastor(), app.acting_assignments(), app.log_acting(text, uuid, text),
  public.church_resident_pastor_cover(), public.network_resident_pastor_cover() from public, anon;
grant execute on function app.is_interim_resident_pastor(), app.acting_assignments(), app.log_acting(text, uuid, text),
  public.church_resident_pastor_cover(), public.network_resident_pastor_cover() to authenticated, service_role;
