-- -------------------------------------------------------------------------------------
-- Migration 77 (Paul, 22 Dec 2026): one pastor as both Resident Pastor and Network Pastor,
-- on one sign-in with a Church / Network switch, appointed by the Network Admin.
--
-- Paul: "A single sign-in with a 'Church / Network' switch is required" (Tosin Babalola is
-- TEC Manchester's Resident Pastor and the Network Pastor), and chose "Network Admin sets it".
--
-- 1. The Network Admin marks a church's Resident Pastor as the Network Pastor
--    (appoint_network_pastor), and can end it (end_network_role now covers the Network Pastor
--    too). Limits, because this gives cross-church powers (review 79 kept it host-only):
--      * only an active Resident Pastor of a church in the Network Admin's own network;
--      * never themself; one Network Pastor per network at a time;
--      * logged in the network log and in the pastor's church audit log (both read by others).
--    The Network Admin role itself stays host-only.
-- 2. Deciding for a church with no Resident Pastor (migration 69) worked only for a
--    network-only sign-in, because church role checks don't look at the church, so a
--    church leader's own roles would count in the other church (review 81 Q01/Q02). For a
--    pastor whose only church role is Resident Pastor, nothing carries over: deciding for the
--    other church already gives them exactly the Resident Pastor's role there, and their own
--    church can never be decided for this way (it has a Resident Pastor: them). So such a
--    sign-in may now decide; one with any other church role (Coordinator, Finance, Purpose
--    Head...) still may not.
-- 3. The switch is in the app: "Switch to Network" in the church app and "Switch to Church" on
--    the network screens. The database decides per request as above; the switch only chooses
--    the screens.
-- -------------------------------------------------------------------------------------

-- Is this sign-in a church leader whose only active church role is Resident Pastor?
create or replace function app.is_resident_pastor_only(p_user uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.app_users u
                 join public.role_assignments ra on ra.user_id = u.id and ra.church_id = u.church_id
                                                 and ra.is_active and ra.role = 'resident_pastor'
                 where u.id = p_user and u.is_active)
     and not exists (select 1 from public.role_assignments ra
                     where ra.user_id = p_user and ra.is_active and ra.role <> 'resident_pastor')
     -- SECURITY REVIEW U03: nor while covering another leader's time off. app.acting_assignments()
     -- adds the covered leader's roles (Operations Lead, Purpose Head, Coordinator...) by role
     -- name alone, so they would count in the other church too, as home roles would.
     and not exists (select 1 from public.absences a
                     where a.proxy_user_id = p_user and a.status = 'approved'
                       and app.london_today() between a.starts_on and a.ends_on)
$$;
revoke all on function app.is_resident_pastor_only(uuid) from public, anon, authenticated;

-- As migration 69, except that a sign-in that is a Resident Pastor and nothing else at church
-- level may also decide (see 2 above).
create or replace function app.network_acting_church() returns uuid
language sql stable security definer set search_path = ''
as $$
  select case
    when coalesce(current_setting('gsquad.network_acting', true), '') = '' then null
    else (select c.id from public.churches c
          where c.id::text = current_setting('gsquad.network_acting', true)
            and app.has_network_role('network_pastor')          -- active, two-step sign-in
            and c.network_id = app.current_network_id()          -- their own network only
            and not app.church_has_pastor(c.id)                  -- only while there is no RP
            -- Review 81 Q01/Q02, relaxed by migration 77: a network-only sign-in, or one whose
            -- only church role is Resident Pastor (nothing more than the acting role to carry).
            and (not exists (select 1 from public.app_users u where u.id = (select auth.uid()) and u.is_active)
                 or app.is_resident_pastor_only((select auth.uid()))))
  end
$$;

-- The Network Admin marks a church's Resident Pastor as the network's Network Pastor.
create or replace function public.appoint_network_pastor(p_user uuid)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_net uuid := app.current_network_id();
  v_name text;
  v_church uuid;
  v_id uuid;
begin
  if not app.has_network_role('network_admin') then
    raise exception 'Only a Network Admin can do this' using errcode = '42501';
  end if;
  if p_user = (select auth.uid()) then
    raise exception 'You cannot appoint yourself' using errcode = '42501';
  end if;
  select u.display_name, u.church_id into v_name, v_church
  from public.app_users u
  join public.churches c on c.id = u.church_id
  where u.id = p_user and u.is_active and c.network_id = v_net
    and exists (select 1 from public.role_assignments ra
                where ra.user_id = u.id and ra.church_id = u.church_id and ra.is_active and ra.role = 'resident_pastor');
  if v_name is null then
    raise exception 'Choose an active Resident Pastor of a church in your network' using errcode = '22023';
  end if;
  -- SECURITY REVIEW U04: the two senior roles stay on different people unless the host decides
  -- otherwise (two Network Admins would otherwise be one approver short for first Resident
  -- Pastors); and a sign-in the host switched off with roles still on is not switched back on
  -- here (add_network_user would revive those roles with it).
  if exists (select 1 from public.network_role_assignments r
             where r.user_id = p_user and r.network_id = v_net and r.is_active
               and (r.role = 'network_admin'
                    or not exists (select 1 from public.network_users nu where nu.id = p_user and nu.is_active))) then
    raise exception 'This person''s network roles are changed by the host, not in the app' using errcode = '42501';
  end if;
  -- SECURITY REVIEW U01: one at a time per network, so two calls at once cannot both pass the
  -- check below (there is no unique index: the host may still set roles by hand).
  perform 1 from public.networks where id = v_net for update;
  if exists (select 1 from public.network_role_assignments r
             join public.network_users nu on nu.id = r.user_id and nu.network_id = r.network_id and nu.is_active
             where r.network_id = v_net and r.role = 'network_pastor' and r.is_active) then
    raise exception 'The network already has a Network Pastor: end that role first' using errcode = '23505';
  end if;
  -- Their church sign-in also becomes a network sign-in (same account, migration 65 N02).
  perform app.add_network_user(p_user, v_net, v_name);
  insert into public.network_role_assignments (network_id, user_id, role, granted_by)
  values (v_net, p_user, 'network_pastor', (select auth.uid()))
  returning id into v_id;
  perform app.network_audit(v_net, 'appoint_network_pastor', 'network_role_assignments', v_id,
                            jsonb_build_object('user_id', p_user, 'role', 'network_pastor'));
  -- Their church's leaders can see it too.
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, (select auth.uid()), 'network_pastor_appointed', 'app_users', p_user,
          jsonb_build_object('network_role', 'network_pastor'));
  return v_id;
end $$;
revoke all on function public.appoint_network_pastor(uuid) from public, anon;
grant execute on function public.appoint_network_pastor(uuid) to authenticated;

-- As migration 67, plus: the Network Admin may also end the Network Pastor role (Paul chose
-- that the Network Admin sets it). The Network Admin role stays with the host.
create or replace function public.end_network_role(p_assignment uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_net uuid := app.current_network_id();
  r public.network_role_assignments;
begin
  if not app.has_network_role('network_admin') then
    raise exception 'Only a Network Admin can end network roles';
  end if;
  select * into r from public.network_role_assignments
  where id = p_assignment and network_id = v_net and is_active;
  if not found then
    raise exception 'No such active network role in your network';
  end if;
  if r.role not in ('network_portfolio', 'network_pastor') then
    raise exception 'The Network Admin role is changed by the host, not in the app';
  end if;
  if r.user_id = (select auth.uid()) then
    raise exception 'You cannot change your own network roles';
  end if;
  update public.network_role_assignments set is_active = false where id = p_assignment;
  perform app.network_audit(v_net, 'end_network_role', 'network_role_assignments', p_assignment,
                            jsonb_build_object('user_id', r.user_id, 'role', r.role));
end $$;

-- The app asks whether this sign-in may decide for churches with no Resident Pastor, so the
-- Decisions page warns only a sign-in that the database would refuse (one with other church
-- roles). Same as migration 74 plus can_decide_for_churches; a new column needs drop/create.
drop function public.my_network_status();
create function public.my_network_status()
returns table (is_network_user boolean, display_name text, network_name text, roles public.network_role[],
               has_two_step boolean, has_church_account boolean, can_decide_for_churches boolean)
language sql stable security definer set search_path = ''
as $$
  select nu.id is not null,
         nu.display_name,
         n.name,
         coalesce((select array_agg(distinct r.role order by r.role) from public.network_role_assignments r
                   where r.user_id = nu.id and r.network_id = nu.network_id and r.is_active), '{}'),
         app.session_aal() = 'aal2',
         exists (select 1 from public.app_users u where u.id = (select auth.uid()) and u.is_active),
         -- The same sign-in rule as app.network_acting_church() (the database still decides).
         nu.id is not null
           and exists (select 1 from public.network_role_assignments r
                       where r.user_id = nu.id and r.network_id = nu.network_id and r.is_active and r.role = 'network_pastor')
           and (not exists (select 1 from public.app_users u where u.id = (select auth.uid()) and u.is_active)
                or app.is_resident_pastor_only((select auth.uid())))
  from (select 1) x
  left join public.network_users nu on nu.id = (select auth.uid()) and nu.is_active
  left join public.networks n on n.id = nu.network_id
$$;
revoke all on function public.my_network_status() from public, anon;
grant execute on function public.my_network_status() to authenticated;
