-- =====================================================================================
-- Migration 65: network foundation (decisions of 6 Dec 2026, Paul). Slice 1 of the
-- network platform, design "Option A2" in the review doc
-- (https://claude.ai/artifact/D4f5GDzzG1a1Z8ejuFuaem).
--
-- All TEC churches are one UK charity with locations in different cities; TEC Manchester
-- hosts the app and is the pilot church. Network leaders (the Network Pastor and church
-- leaders with network portfolios) now sign in at network level.
--
-- What this migration adds, and why it is shaped this way:
-- 1. networks, and churches.network_id: which network each church belongs to. Every
--    existing church joins one starting network, renamed later by a Network Admin.
-- 2. network_users and network_role_assignments: network sign-ins and their roles, kept
--    APART from app_users. Church access rules all ask app.current_church_id(), which
--    reads app_users only, so network rights can never open a church table. A church
--    leader with a network portfolio may hold both: their church rights stay exactly as
--    they are and their network rights reach network tables only (security review of the
--    design, finding 2, answered by design and checked by tests).
-- 3. Network rights need two-step sign-in (security review finding 7): a session that has
--    not passed it (JWT "aal" claim other than aal2) holds no network role.
-- 4. network_audit_log (finding 6): church creation, invites, role changes and, in later
--    slices, pack reads are logged with the network, not a church.
-- 5. Role changes go through logged functions only. No one grants, changes or ends their
--    own network role. Adding a network sign-in is a server job (service role), because
--    it creates the Supabase Auth account; the network invite Edge Function comes in
--    slice 2.
-- Later slices: create_church (finding 3) and first Resident Pastor confirmation
-- (finding 1), figures packs with small-number rules (findings 4, 5), network screens.
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- 1. Networks
-- -------------------------------------------------------------------------------------
create table public.networks (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (length(name) between 1 and 200),
  slug        text not null unique check (slug ~ '^[a-z0-9-]{2,60}$'),
  created_at  timestamptz not null default now()
);
comment on table public.networks is 'A network of TEC churches. All churches are locations of one UK charity.';
alter table public.networks enable row level security;

-- Starting network: every church that exists today joins it. The name is a placeholder
-- a Network Admin changes with public.rename_network().
insert into public.networks (name, slug) values ('TEC Network', 'tec-network');

alter table public.churches add column network_id uuid references public.networks(id) on delete restrict;
update public.churches set network_id = (select id from public.networks where slug = 'tec-network');
-- Every church belongs to a network. While there is exactly one network, a new church
-- joins it by default (keeps existing set-up and test scripts working); once there are
-- several, the network must be named (create_church in slice 2 always names it).
create or replace function app.only_network_id() returns uuid
language sql stable security definer set search_path = ''
as $$
  select case when count(*) = 1 then min(id::text)::uuid end from public.networks
$$;
revoke all on function app.only_network_id() from public, anon, authenticated;
alter table public.churches alter column network_id set default app.only_network_id();
alter table public.churches alter column network_id set not null;
create index churches_network on public.churches (network_id);

-- -------------------------------------------------------------------------------------
-- 2. Network sign-ins and roles
-- -------------------------------------------------------------------------------------
create type public.network_role as enum (
  'network_admin',      -- sets up churches and network sign-ins; sees no church figures
  'network_pastor',     -- the Network Pastor: reads every church's figures and leaders
  'network_portfolio'   -- a church leader holding a network portfolio (portfolio named)
);

create table public.network_users (
  id            uuid primary key references auth.users(id) on delete cascade,
  network_id    uuid not null references public.networks(id) on delete restrict,
  display_name  text not null check (length(display_name) between 1 and 200),
  is_active     boolean not null default true,   -- deactivate instead of deleting, so the log stays readable
  created_at    timestamptz not null default now(),
  unique (network_id, id)
);
comment on table public.network_users is 'Network-level sign-ins. Separate from app_users: a network login never gains church-table rights.';
alter table public.network_users enable row level security;

create table public.network_role_assignments (
  id          uuid primary key default gen_random_uuid(),
  network_id  uuid not null references public.networks(id) on delete restrict,
  user_id     uuid not null,
  role        public.network_role not null,
  portfolio   text check (length(portfolio) between 1 and 100),   -- e.g. 'Maturity'; network_portfolio only
  is_active   boolean not null default true,
  granted_by  uuid,                                                 -- null = set up by the system
  created_at  timestamptz not null default now(),
  foreign key (network_id, user_id) references public.network_users(network_id, id) on delete cascade,
  -- A portfolio role names its portfolio; the other roles carry none.
  check ((role = 'network_portfolio') = (portfolio is not null))
);
-- One active assignment of each role (and portfolio) per person.
create unique index network_roles_one_active
  on public.network_role_assignments (user_id, role, coalesce(portfolio, ''))
  where is_active;
alter table public.network_role_assignments enable row level security;

-- -------------------------------------------------------------------------------------
-- 3. Who is signed in, at network level
-- -------------------------------------------------------------------------------------
-- The session's sign-in strength. PostgREST puts the verified JWT in request.jwt.claims; the
-- local test shim may set request.jwt.claim.aal instead.
-- SECURITY REVIEW N01: when request.jwt.claims is present (always, on Supabase) it is the
-- only source. The single-claim key is read only when there is no claims object at all, so
-- a stray or injected request.jwt.claim.aal can never lift an aal1 session to aal2.
create or replace function app.session_aal() returns text
language sql stable set search_path = ''
as $$
  select case
    when nullif(current_setting('request.jwt.claims', true), '') is not null
      then current_setting('request.jwt.claims', true)::jsonb ->> 'aal'
    else nullif(current_setting('request.jwt.claim.aal', true), '')
  end
$$;

-- The signed-in user's network, or null: no active network sign-in, or the session has
-- not passed two-step sign-in.
create or replace function app.current_network_id() returns uuid
language sql stable security definer set search_path = ''
as $$
  select nu.network_id
  from public.network_users nu
  where nu.id = (select auth.uid()) and nu.is_active
    and app.session_aal() = 'aal2'
$$;

-- Does the signed-in user hold this network role (under the same conditions)?
create or replace function app.has_network_role(r public.network_role) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.network_role_assignments nra
    join public.network_users nu on nu.id = nra.user_id and nu.network_id = nra.network_id and nu.is_active
    where nra.user_id = (select auth.uid()) and nra.role = r and nra.is_active
      and app.session_aal() = 'aal2'
  )
$$;

-- Any active network role at all (used by read rules: an account with no role reads nothing).
create or replace function app.is_network_leader() returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.network_role_assignments nra
    join public.network_users nu on nu.id = nra.user_id and nu.network_id = nra.network_id and nu.is_active
    where nra.user_id = (select auth.uid()) and nra.is_active
      and app.session_aal() = 'aal2'
  )
$$;

revoke all on function app.session_aal(), app.current_network_id(), app.has_network_role(public.network_role),
  app.is_network_leader() from public, anon;
grant execute on function app.session_aal(), app.current_network_id(), app.has_network_role(public.network_role),
  app.is_network_leader() to authenticated, service_role;

-- -------------------------------------------------------------------------------------
-- 4. Network audit log
-- -------------------------------------------------------------------------------------
create table public.network_audit_log (
  id          bigint generated always as identity primary key,
  network_id  uuid not null references public.networks(id) on delete cascade,
  actor_id    uuid,                         -- auth user id; null for system jobs
  action      text not null check (length(action) between 1 and 60),
  table_name  text,
  record_id   uuid,
  detail      jsonb not null default '{}'::jsonb,   -- ids and role names only, never personal free text
  at          timestamptz not null default now()
);
create index network_audit_at on public.network_audit_log (network_id, at desc);
alter table public.network_audit_log enable row level security;

create or replace function app.network_audit(p_network uuid, p_action text, p_table text, p_record uuid,
                                             p_detail jsonb default '{}'::jsonb)
returns void
language sql security definer set search_path = ''
as $$
  insert into public.network_audit_log (network_id, actor_id, action, table_name, record_id, detail)
  values (p_network, (select auth.uid()), p_action, p_table, p_record, coalesce(p_detail, '{}'::jsonb))
$$;
revoke all on function app.network_audit(uuid, text, text, uuid, jsonb) from public, anon, authenticated;

-- -------------------------------------------------------------------------------------
-- 5. Read rules. Writes to the network tables go through the functions below only.
-- -------------------------------------------------------------------------------------
-- A church user reads their own church's network (its name, for headers); a network
-- leader reads their own network.
create policy networks_read on public.networks for select to authenticated
  using (id = (select app.current_network_id())
         or id = (select c.network_id from public.churches c where c.id = (select app.current_church_id())));

-- Network leaders read the churches of their network (name and slug only matter here).
-- Added beside churches_read: for a church user with no network role this is always false,
-- so church users see exactly what they saw before.
create policy churches_network_read on public.churches for select to authenticated
  using ((select app.is_network_leader()) and network_id = (select app.current_network_id()));

create policy network_users_read on public.network_users for select to authenticated
  using ((select app.is_network_leader()) and network_id = (select app.current_network_id()));

create policy network_roles_read on public.network_role_assignments for select to authenticated
  using ((select app.is_network_leader()) and network_id = (select app.current_network_id()));

-- The log is read by the Network Admin and the Network Pastor.
create policy network_audit_read on public.network_audit_log for select to authenticated
  using (network_id = (select app.current_network_id())
         and ((select app.has_network_role('network_admin')) or (select app.has_network_role('network_pastor'))));

-- No direct writes from the app: revoke the default table rights too, so a missing policy
-- can never be the only guard.
revoke insert, update, delete, truncate on public.networks, public.network_users,
  public.network_role_assignments, public.network_audit_log from anon, authenticated;
revoke all on public.networks, public.network_users, public.network_role_assignments,
  public.network_audit_log from anon;

-- Moving a church between networks: the churches table has no insert, update or delete
-- rule for signed-in users, so only the server can do it (tested).
-- SECURITY REVIEW N04: a move changes which network leaders see the church, so it is logged
-- in both networks' logs (actor null when the server or a migration does it).
create or replace function app.log_church_network_move() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.network_id is distinct from old.network_id then
    perform app.network_audit(old.network_id, 'church_left_network', 'churches', new.id,
                              jsonb_build_object('to_network', new.network_id));
    perform app.network_audit(new.network_id, 'church_joined_network', 'churches', new.id,
                              jsonb_build_object('from_network', old.network_id));
  end if;
  return new;
end $$;
revoke all on function app.log_church_network_move() from public, anon, authenticated;
create trigger churches_network_move after update of network_id on public.churches
  for each row execute function app.log_church_network_move();

-- -------------------------------------------------------------------------------------
-- 6. Managing network sign-ins and roles (logged)
-- -------------------------------------------------------------------------------------
-- Server only (the network invite Edge Function, slice 2): add or re-activate a network
-- sign-in for an existing Supabase Auth account. Not callable from the browser.
create or replace function app.add_network_user(p_user uuid, p_network uuid, p_name text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare v_existing boolean;
begin
  if not exists (select 1 from auth.users where id = p_user) then
    raise exception 'No sign-in account with that id';
  end if;
  -- SECURITY REVIEW N02: a church leader may hold a network role only in their own church's
  -- network; otherwise churches_network_read would show them another network's churches.
  if exists (select 1 from public.app_users au join public.churches c on c.id = au.church_id
             where au.id = p_user and c.network_id <> p_network) then
    raise exception 'That account''s church is in another network';
  end if;
  v_existing := exists (select 1 from public.network_users where id = p_user);
  insert into public.network_users (id, network_id, display_name)
  values (p_user, p_network, p_name)
  on conflict (id) do update set display_name = excluded.display_name, is_active = true
    where public.network_users.network_id = excluded.network_id;
  if not found then
    raise exception 'That account already belongs to another network';
  end if;
  -- SECURITY REVIEW N03: say whether this switched a leaver's sign-in back on (roles stay ended).
  perform app.network_audit(p_network, 'add_network_user', 'network_users', p_user,
                            jsonb_build_object('reactivated', v_existing));
end $$;
revoke all on function app.add_network_user(uuid, uuid, text) from public, anon, authenticated;
grant execute on function app.add_network_user(uuid, uuid, text) to service_role;

-- Network Admin: give a network sign-in a role. Never to oneself.
create or replace function public.grant_network_role(p_user uuid, p_role public.network_role,
                                                     p_portfolio text default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_net uuid := app.current_network_id();
  v_id  uuid;
begin
  if not app.has_network_role('network_admin') then
    raise exception 'Only a Network Admin can give network roles';
  end if;
  if p_user = (select auth.uid()) then
    raise exception 'You cannot change your own network roles';
  end if;
  if not exists (select 1 from public.network_users
                 where id = p_user and network_id = v_net and is_active) then
    raise exception 'That person has no active network sign-in in your network';
  end if;
  insert into public.network_role_assignments (network_id, user_id, role, portfolio, granted_by)
  values (v_net, p_user, p_role, nullif(btrim(p_portfolio), ''), (select auth.uid()))
  returning id into v_id;
  perform app.network_audit(v_net, 'grant_network_role', 'network_role_assignments', v_id,
                            jsonb_build_object('user_id', p_user, 'role', p_role,
                                               'portfolio', nullif(btrim(p_portfolio), '')));
  return v_id;
end $$;

-- Network Admin: end a role. Never one's own.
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
  if r.user_id = (select auth.uid()) then
    raise exception 'You cannot change your own network roles';
  end if;
  update public.network_role_assignments set is_active = false where id = p_assignment;
  perform app.network_audit(v_net, 'end_network_role', 'network_role_assignments', p_assignment,
                            jsonb_build_object('user_id', r.user_id, 'role', r.role));
end $$;

-- Network Admin: switch off a network sign-in (a leaver). Never one's own. Roles end too.
create or replace function public.deactivate_network_user(p_user uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare v_net uuid := app.current_network_id();
begin
  if not app.has_network_role('network_admin') then
    raise exception 'Only a Network Admin can switch off network sign-ins';
  end if;
  if p_user = (select auth.uid()) then
    raise exception 'You cannot switch off your own network sign-in';
  end if;
  update public.network_users set is_active = false
  where id = p_user and network_id = v_net and is_active;
  if not found then
    raise exception 'No such active network sign-in in your network';
  end if;
  update public.network_role_assignments set is_active = false
  where user_id = p_user and network_id = v_net and is_active;
  perform app.network_audit(v_net, 'deactivate_network_user', 'network_users', p_user);
end $$;

-- Network Admin: rename the network (the starting name is a placeholder).
create or replace function public.rename_network(p_name text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare v_net uuid := app.current_network_id();
begin
  if not app.has_network_role('network_admin') then
    raise exception 'Only a Network Admin can rename the network';
  end if;
  update public.networks set name = btrim(p_name) where id = v_net;
  perform app.network_audit(v_net, 'rename_network', 'networks', v_net);
end $$;

revoke all on function public.grant_network_role(uuid, public.network_role, text),
  public.end_network_role(uuid), public.deactivate_network_user(uuid), public.rename_network(text)
  from public, anon;
grant execute on function public.grant_network_role(uuid, public.network_role, text),
  public.end_network_role(uuid), public.deactivate_network_user(uuid), public.rename_network(text)
  to authenticated, service_role;
