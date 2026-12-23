-- -------------------------------------------------------------------------------------
-- Migration 75 (Paul, 22 Dec 2026): the Super-Admin can work across the whole network.
--
-- Paul chose "Any church, plus network leaders". A Super-Admin with network scope can open
-- the same read-only support view (migration 73) as:
--   * any active leader of any church in their network (not only their own church), or
--   * any active network leader of their network (Network Admin, Network Pastor, portfolio),
--     to see the network screens exactly as that person does.
-- A Super-Admin with church scope (the default, and every existing one) is unchanged.
--
-- What stays the same (why it is safe):
--   * Only the host makes someone a Super-Admin, and only the host gives network scope (SQL).
--   * Every view is still read-only (transaction_read_only), lasts at most an hour, needs
--     two-step sign-in, and is logged: church views in that church's audit log (its Resident
--     Pastor reads it), network views in the network's log.
--   * Restricted content stays hidden in every view: faith, pastoral notes, one-to-ones, time
--     off, safeguarding, contact details, the audit logs, first Resident Pastor requests (they
--     hold an email address), and the rest of migration 73's list.
--   * Functions are deny-by-default. A church view keeps migration 73's list.
--   * A network view is deny-by-default for tables too (review 95 F1): only the network
--     screens' read-only functions and network tables. So a network leader who also has a
--     church sign-in shows nothing of their church in a network view; that needs a church
--     view, which is logged in the church's own audit log for its Resident Pastor.
-- What changes for a network view only:
--   * The two-step level stays aal2 (a church view lowers it to aal1, review 90 G01), because
--     network rights need aal2. That is the point of the view; it is still read-only.
--   * Network leaders' names and roles (network_users, network_role_assignments) can be read,
--     as the Network team page shows them. Neither table holds contact details.
-- -------------------------------------------------------------------------------------

-- 1. Network scope for a Super-Admin ------------------------------------------------------
-- Review 95 F2: the triggers below guard new rows; refuse to start if an old row already mixes.
do $$
begin
  if exists (select 1 from public.support_admins s join public.network_users n on n.id = s.user_id) then
    raise exception 'A Super-Admin is also a network sign-in: fix that before this migration';
  end if;
end $$;
alter table public.support_admins
  add column scope text not null default 'church' check (scope in ('church', 'network'));
comment on column public.support_admins.scope is
  'Migration 75: church = view leaders of their own church only; network = any church of their church''s network, and its network leaders. Set by the host in SQL.';

-- A Super-Admin is never also a network sign-in, and the reverse (as with app_users in
-- migration 73): one login must not mix a support view with network rights of its own.
create or replace function app.support_admin_not_network_user() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- Nested, because each table's row has a different id column.
  if tg_table_name = 'support_admins' then
    if exists (select 1 from public.network_users n where n.id = new.user_id) then
      raise exception 'A Super-Admin cannot also be a network sign-in' using errcode = '23514';
    end if;
  elsif exists (select 1 from public.support_admins s where s.user_id = new.id) then
    raise exception 'A Super-Admin cannot also be a network sign-in' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.support_admin_not_network_user() from public, anon, authenticated;
create trigger support_admins_not_network_user before insert or update on public.support_admins
  for each row execute function app.support_admin_not_network_user();
create trigger network_users_not_support_admin before insert or update of id on public.network_users
  for each row execute function app.support_admin_not_network_user();

-- May this Super-Admin view leaders of this church? Their own church, or (network scope) any
-- church of their church's network. Used by the functions below and the pre-request.
create or replace function app.support_can_view_church(p_admin uuid, p_church uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.support_admins a
    join public.churches home on home.id = a.church_id
    where a.user_id = p_admin and a.is_active
      and (a.church_id = p_church
           or (a.scope = 'network' and home.network_id is not null
               and exists (select 1 from public.churches c where c.id = p_church and c.network_id = home.network_id))))
$$;
revoke all on function app.support_can_view_church(uuid, uuid) from public, anon, authenticated;

-- May this Super-Admin view this network's leaders? Network scope, and their church's network.
create or replace function app.support_can_view_network(p_admin uuid, p_network uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.support_admins a
    join public.churches home on home.id = a.church_id
    where a.user_id = p_admin and a.is_active and a.scope = 'network' and home.network_id = p_network)
$$;
revoke all on function app.support_can_view_network(uuid, uuid) from public, anon, authenticated;

-- 2. A session views either a church leader or a network leader --------------------------
alter table public.support_sessions
  alter column church_id drop not null,
  alter column target_user_id drop not null,
  add column network_id uuid references public.networks(id) on delete restrict,
  add column target_network_user_id uuid references public.network_users(id) on delete cascade,
  add constraint support_sessions_one_target check (
    (target_user_id is not null and church_id is not null and target_network_user_id is null and network_id is null)
    or (target_user_id is null and church_id is null and target_network_user_id is not null and network_id is not null));

-- Is this request a network support view? (set only by the pre-request, for this transaction)
create or replace function app.support_view_is_network() returns boolean
language sql stable set search_path = ''
as $$
  select app.in_support_view() and coalesce(current_setting('gsquad.support_view_kind', true), '') = 'network'
$$;
revoke all on function app.support_view_is_network() from public, anon;
grant execute on function app.support_view_is_network() to authenticated;

-- 3. The start page's calls -----------------------------------------------------------------
-- Return types change, so these are dropped and made again.
drop function public.my_support_admin();
create function public.my_support_admin()
returns table (display_name text, church_name text, two_step boolean, scope text, network_name text)
language sql stable security definer set search_path = ''
as $$
  select s.display_name, c.name, app.request_is_aal2(), s.scope,
         case when s.scope = 'network' then n.name end
  from public.support_admins s
  join public.churches c on c.id = s.church_id
  left join public.networks n on n.id = c.network_id
  where s.user_id = (select auth.uid()) and s.is_active and not app.in_support_view()
$$;
revoke all on function public.my_support_admin() from public, anon;
grant execute on function public.my_support_admin() to authenticated;

-- Whom this Super-Admin may view as: church leaders (names and roles only) and, with network
-- scope, network leaders (names and network roles only).
drop function public.support_view_targets();
create function public.support_view_targets()
returns table (user_id uuid, display_name text, roles text[], kind text, place text)
language plpgsql stable security definer set search_path = ''
as $fn$
declare
  v_admin uuid := (select auth.uid());
begin
  if app.my_support_church() is null then
    raise exception 'Only a Super-Admin can do this' using errcode = '42501';
  end if;
  if not app.request_is_aal2() then
    raise exception 'Finish two-step sign-in first' using errcode = '42501';
  end if;
  return query
  select u.id, u.display_name,
         coalesce(array_agg(distinct ra.role::text order by ra.role::text) filter (where ra.role is not null), '{}'),
         'church'::text, c.name
  from public.app_users u
  join public.churches c on c.id = u.church_id
  left join public.role_assignments ra on ra.user_id = u.id and ra.is_active
  where u.is_active and app.support_can_view_church(v_admin, u.church_id)
  group by u.id, u.display_name, c.name
  union all
  select nu.id, nu.display_name,
         coalesce(array_agg(distinct nr.role::text order by nr.role::text) filter (where nr.role is not null), '{}'),
         'network'::text, n.name
  from public.network_users nu
  join public.networks n on n.id = nu.network_id
  left join public.network_role_assignments nr on nr.user_id = nu.id and nr.network_id = nu.network_id and nr.is_active
  where nu.is_active and app.support_can_view_network(v_admin, nu.network_id)
  group by nu.id, nu.display_name, n.name
  order by 4, 5, 2;
end $fn$;
revoke all on function public.support_view_targets() from public, anon;
grant execute on function public.support_view_targets() to authenticated;

-- Start a view of a church leader (p_kind 'church') or a network leader ('network'). Ends any
-- open session of this Super-Admin and logs the start where the viewed person's leaders read.
drop function public.support_view_start(uuid);
create function public.support_view_start(p_target uuid, p_kind text default 'church')
returns table (session_id uuid, expires_at timestamptz, display_name text)
language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  v_admin uuid := (select auth.uid());
  v_admin_name text;
  v_name text;
  v_church uuid;
  v_net uuid;
  v_session public.support_sessions;
begin
  if app.my_support_church() is null then
    raise exception 'Only a Super-Admin can do this' using errcode = '42501';
  end if;
  if not app.request_is_aal2() then
    raise exception 'Finish two-step sign-in first' using errcode = '42501';
  end if;
  select s.display_name into v_admin_name from public.support_admins s where s.user_id = v_admin;
  if p_kind = 'church' then
    select u.display_name, u.church_id into v_name, v_church from public.app_users u
    where u.id = p_target and u.is_active and app.support_can_view_church(v_admin, u.church_id);
    if v_name is null then
      raise exception 'Choose an active leader of a church you look after' using errcode = '22023';
    end if;
  elsif p_kind = 'network' then
    select nu.display_name, nu.network_id into v_name, v_net from public.network_users nu
    where nu.id = p_target and nu.is_active and app.support_can_view_network(v_admin, nu.network_id);
    if v_name is null then
      raise exception 'Choose an active network leader of your network' using errcode = '22023';
    end if;
  else
    raise exception 'Choose a church leader or a network leader' using errcode = '22023';
  end if;
  update public.support_sessions s set ended_at = now()
  where s.admin_user_id = v_admin and s.ended_at is null;
  insert into public.support_sessions (admin_user_id, church_id, target_user_id, network_id, target_network_user_id)
  values (v_admin, v_church, case when v_church is not null then p_target end,
          v_net, case when v_net is not null then p_target end)
  returning * into v_session;
  if v_church is not null then
    insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
    values (v_church, v_admin, 'support_view_started', 'app_users', p_target,
            jsonb_build_object('super_admin', v_admin_name, 'viewed_as', v_name, 'session', v_session.id));
  else
    perform app.network_audit(v_net, 'support_view_started', 'network_users', p_target,
      jsonb_build_object('super_admin', v_admin_name, 'viewed_as', v_name, 'session', v_session.id));
  end if;
  return query select v_session.id, v_session.expires_at, v_name;
end $fn$;
revoke all on function public.support_view_start(uuid, text) from public, anon;
grant execute on function public.support_view_start(uuid, text) to authenticated;

-- End a view (called without the header, as the Super-Admin); the end is logged beside the start.
create or replace function public.support_view_end(p_session uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  s public.support_sessions;
begin
  if app.my_support_church() is null then
    raise exception 'Only a Super-Admin can do this' using errcode = '42501';
  end if;
  update public.support_sessions x set ended_at = now()
  where x.id = p_session and x.admin_user_id = (select auth.uid()) and x.ended_at is null
  returning * into s;
  if s.id is null then
    return;
  end if;
  if s.church_id is not null then
    insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
    values (s.church_id, s.admin_user_id, 'support_view_ended', 'app_users', s.target_user_id, jsonb_build_object('session', s.id));
  else
    perform app.network_audit(s.network_id, 'support_view_ended', 'network_users', s.target_network_user_id,
      jsonb_build_object('session', s.id));
  end if;
end $fn$;

-- 4. The pre-request ---------------------------------------------------------------------
-- Everything a NETWORK view may reach (review 95 F1: deny by default, tables too): the network
-- screens' read-only functions, which return names, roles, counts or statuses (small numbers
-- already hidden), and the network tables they read. The log and first Resident Pastor
-- requests are listed so their pages load, but their rows stay hidden (restrictive policies).
-- Nothing of a church: a network leader with a church sign-in is seen as a church leader only
-- in a church view. Everything that changes something is left out (and it is read-only).
create or replace function app.support_view_network_paths() returns text[]
language sql immutable set search_path = ''
as $$
  select array[
    '/rpc/my_network_status', '/rpc/network_figures', '/rpc/network_church_leaders',
    '/rpc/network_resident_pastor_cover', '/rpc/network_waiting_decisions',
    '/networks', '/network_users', '/network_role_assignments', '/network_settings',
    '/network_audit_log', '/first_pastor_requests'
  ]
$$;
revoke all on function app.support_view_network_paths() from public, anon;
grant execute on function app.support_view_network_paths() to authenticated;

create or replace function public.gsquad_pre_request() returns void
language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  v_raw text;
  v_session uuid;
  v_claims jsonb;
  v_caller uuid;
  v_target uuid;
  v_kind text;
  v_path text;
begin
  -- Ordinary requests: nothing to do. (Any request header named so starts the checks.)
  v_raw := nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-support-session';
  if v_raw is null then
    return;
  end if;
  -- From here on, refuse rather than fall back: a request that asked for a support view must
  -- never run as anything else.
  if v_raw !~ '^[0-9a-fA-F-]{36}$' then
    raise exception 'This support view has ended' using errcode = '42501';
  end if;
  v_session := v_raw::uuid;
  v_claims := nullif(current_setting('request.jwt.claims', true), '')::jsonb;
  v_caller := nullif(v_claims ->> 'sub', '')::uuid;
  if v_caller is null or coalesce(current_setting('role', true), '') <> 'authenticated' then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  if coalesce(v_claims ->> 'aal', '') <> 'aal2' then
    raise exception 'Finish two-step sign-in first' using errcode = '42501';
  end if;
  -- The session must be live, the caller's own, and the person viewed still active and still
  -- within the Super-Admin's scope (checked on every request, not only at the start).
  select coalesce(s.target_user_id, s.target_network_user_id),
         case when s.target_user_id is not null then 'church' else 'network' end
    into v_target, v_kind
  from public.support_sessions s
  where s.id = v_session and s.admin_user_id = v_caller and s.ended_at is null and s.expires_at > now()
    and ((s.target_user_id is not null
          and exists (select 1 from public.app_users u where u.id = s.target_user_id and u.church_id = s.church_id and u.is_active)
          and app.support_can_view_church(v_caller, s.church_id))
      or (s.target_network_user_id is not null
          and exists (select 1 from public.network_users nu
                      where nu.id = s.target_network_user_id and nu.network_id = s.network_id and nu.is_active)
          and app.support_can_view_network(v_caller, s.network_id)));
  if v_target is null then
    raise exception 'This support view has ended' using errcode = '42501';
  end if;
  -- A church view: table reads (RLS and the restrictive policies decide), or an allowed
  -- function only. A network view: only the network list, tables included (review 95 F1).
  v_path := coalesce(current_setting('request.path', true), '');
  if v_path = ''
     or (v_kind = 'church' and v_path like '/rpc/%' and not (v_path = any (app.support_view_allowed_paths())))
     or (v_kind = 'network' and not (v_path = any (app.support_view_network_paths()))) then
    raise exception 'Hidden in support view: restricted content' using errcode = '42501';
  end if;
  -- Read only, for the whole request (Postgres refuses any write from here on).
  perform set_config('transaction_read_only', 'on', true);
  -- Marks the request as a support view, and which kind (restrictive policies, helpers).
  perform set_config('gsquad.support_view', v_caller::text, true);
  perform set_config('gsquad.support_view_kind', v_kind, true);
  -- Every access rule now answers for the person viewed. A church view drops to aal1 so the
  -- leader's network roles stay off (review 90 G01); a network view keeps aal2, because
  -- network rights need it and seeing the network screens is what the view is for.
  perform set_config('request.jwt.claims',
    (v_claims || jsonb_build_object('sub', v_target::text, 'aal', case when v_kind = 'network' then 'aal2' else 'aal1' end))::text, true);
  perform set_config('request.jwt.claim.sub', v_target::text, true);
  perform set_config('request.jwt.claim.aal', case when v_kind = 'network' then 'aal2' else 'aal1' end, true);
end $fn$;

-- 5. Network leaders' names and roles show in a network view ------------------------------
-- Migration 73 hides these in every view. A network view shows them (the Network team page);
-- they hold names and roles only. A church view still hides them.
drop policy support_view_hidden on public.network_users;
create policy support_view_hidden on public.network_users as restrictive for select to authenticated
  using (not app.in_support_view() or app.support_view_is_network());
drop policy support_view_hidden on public.network_role_assignments;
create policy support_view_hidden on public.network_role_assignments as restrictive for select to authenticated
  using (not app.in_support_view() or app.support_view_is_network());
