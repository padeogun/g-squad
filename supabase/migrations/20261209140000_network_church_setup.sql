-- =====================================================================================
-- Migration 67: adding a church to the network, and its first Resident Pastor.
-- Slice 2 of the network platform (design A2, review doc
-- https://claude.ai/artifact/D4f5GDzzG1a1Z8ejuFuaem; decisions of 6 Dec 2026).
--
-- 1. app.add_starter_lists(church): the starting reference lists TEC Manchester got from
--    supabase/seed.sql (TECi and leadership stages, courses, pathway, community types, event
--    types, reusable blocks, ASHLIE). Other starting rows (settings, team roles, report
--    sections, KYC settings and type, Leadership team, resource categories) are already made
--    by the after-insert triggers on churches. No site, purposes or teams: each church's
--    Resident Pastor sets those up.
-- 2. Adding a church: public.can_add_church() (as the caller: Network Admin, two-step
--    sign-in), then public.server_create_church(actor, name, slug) with the server key from
--    the network-admin Edge Function, because the churches triggers' guards accept starting
--    rows only from the system. The network is the actor's own, never a parameter (design
--    review finding 3; security review 76 N07: the network is always named). Logged.
-- 3. The first Resident Pastor of a new church (design review finding 1): a Network Admin
--    could otherwise make a church and invite their own second email as its pastor, gaining
--    its faith and pastoral data. So:
--      a Network Admin REQUESTS (name and email) -> a DIFFERENT network leader (Network
--      Pastor or another Network Admin) APPROVES -> the network-admin Edge Function sends
--      the invitation with the server key and calls server_complete_first_pastor, which
--      creates the login's account, member record and Resident Pastor role.
--    Only for a church with no Resident Pastor yet. Every step is in the network log.
-- 4. Network leader sign-ins: the Edge Function checks the caller, invites (or finds) the
--    sign-in, and server_add_network_user adds it to the actor's network; the role is then
--    given as the caller with grant_network_role.
-- Server-only functions live in public (the API exposes only public) with EXECUTE for
-- service_role alone, and re-check the actor named by the Edge Function.
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- 1. Starting reference lists for a new church (same lists and wording as seed.sql)
-- -------------------------------------------------------------------------------------
create or replace function app.add_starter_lists(p_church uuid) returns void
language plpgsql security definer set search_path = ''
as $$
begin
  -- Words the app uses for G-Squad, a team and a service (only if the church has none yet).
  update public.church_settings
     set labels = '{"g_squad":"G-Squad","unit":"unit","service":"service"}'
   where church_id = p_church and labels = '{}'::jsonb;

  insert into public.teci_stages (church_id, stage_no, name)
  select p_church, n, 'TECi Stage ' || n || ' (name to be confirmed)'
  from generate_series(1, 5) n
  on conflict do nothing;

  insert into public.leadership_stages (church_id, sort_order, name) values
    (p_church, 1, 'Spotted'), (p_church, 2, 'Developing'), (p_church, 3, 'Ready'), (p_church, 4, 'Leading')
  on conflict do nothing;

  insert into public.course_types (church_id, sort_order, name, kind, description) values
    (p_church, 1, 'New converts class', 'discipleship', 'Foundations for someone new to faith.'),
    (p_church, 2, 'Discipleship class', 'discipleship', 'Growing as a follower of Jesus.'),
    (p_church, 3, 'Greatness Track Program', 'discipleship', 'TEC''s discipleship track.'),
    (p_church, 4, 'Water baptism class', 'discipleship', 'Preparation for water baptism.'),
    (p_church, 5, 'Leadership training', 'leadership', 'Training for those leading or about to lead a team.')
  on conflict do nothing;

  insert into public.pathway_stages (church_id, stage_no, name, description) values
    (p_church, 1, 'Encounter', 'Meeting Jesus and the church for the first time.'),
    (p_church, 2, 'Foundation', 'Laying the foundations of faith: the new converts class and water baptism.'),
    (p_church, 3, 'Community', 'Belonging: in a Greatness Community and growing with others.'),
    (p_church, 4, 'Depth', 'Growing deeper: the discipleship class, the Greatness Track Program and daily habits.'),
    (p_church, 5, 'Sending', 'Serving and leading others: the G-Squad.')
  on conflict do nothing;

  insert into public.community_types (church_id, name, category) values
    (p_church, 'Business and Career',        'interest'),
    (p_church, 'Health and Sport',           'interest'),
    (p_church, 'Art and Media',              'interest'),
    (p_church, 'Family and Relationship',    'interest'),
    (p_church, 'Faith and Spirituality',     'interest'),
    (p_church, 'Governance and Politics',    'interest'),
    (p_church, 'Geography or Location Based','location')
  on conflict do nothing;

  insert into public.project_types (church_id, name, default_level, newsletter_tag) values
    (p_church, 'Sunday Service',  'church', null),
    (p_church, 'In-House',        'church', 'EVENT'),
    (p_church, 'Unit-level',      'unit',   'EVENT'),
    (p_church, 'Themed Sunday',   'church', 'SUNDAY'),
    (p_church, 'Outreach',        'church', 'OUTREACH'),
    (p_church, 'Social',          'church', 'SOCIAL'),
    (p_church, 'Meeting',         'church', 'MEETING'),
    (p_church, 'Prayer',          'church', 'PRAYER'),
    (p_church, 'Newsletter',      'church', null)
  on conflict do nothing;
  update public.project_types set maturity_habit = true where church_id = p_church and name = 'Prayer';
  insert into public.project_types (church_id, name, default_level, newsletter_tag, maturity_habit)
  values (p_church, 'Bible study', 'unit', null, true)
  on conflict do nothing;

  insert into public.reusable_blocks (church_id, name, body) values
    (p_church, 'After Service Notes',  'To be added by the Operations Lead.'),
    (p_church, 'Guest Welcome Script', 'To be added by the Operations Lead.')
  on conflict do nothing;

  -- ASHLIE in TEC's own wording (all churches are TEC; the Resident Pastor may reword).
  insert into public.core_values (church_id, letter, name, behaviour, sort_order) values
    (p_church, 'A', 'Accountability', 'We serve responsibly: owning our roles, our actions and our commitments without excuses.', 1),
    (p_church, 'S', 'Service',        'We serve faithfully: showing up consistently for God''s people with a willing heart, every time.', 2),
    (p_church, 'H', 'Humility',       'We serve selflessly: never placing personal ambition above the shared mission of the church.', 3),
    (p_church, 'L', 'Love',           'We serve people genuinely: every interaction reflects the love of Christ, not just politeness.', 4),
    (p_church, 'I', 'Integrity',      'We serve transparently: who we are privately matches how we present ourselves publicly.', 5),
    (p_church, 'E', 'Excellence',     'We serve exceptionally: giving our best because God and His people deserve our best always.', 6)
  on conflict do nothing;
end $$;
revoke all on function app.add_starter_lists(uuid) from public, anon, authenticated;

-- -------------------------------------------------------------------------------------
-- 2. Adding a church (Network Admin, through the network-admin Edge Function)
-- -------------------------------------------------------------------------------------
-- Why through the server: the after-insert triggers on churches (settings, team roles,
-- Leadership team, report sections...) and their guards accept a new church's starting rows
-- only from the system (app.is_system: no signed-in user). So the Edge Function first asks
-- the database AS THE CALLER whether they may add a church (role and two-step sign-in), then
-- adds it with the server key, naming the caller as the actor, which is checked again here.

-- Network log entry naming the actor explicitly (server calls have no signed-in user).
create or replace function app.network_audit_as(p_network uuid, p_actor uuid, p_action text, p_table text,
                                                p_record uuid, p_detail jsonb default '{}'::jsonb)
returns void
language sql security definer set search_path = ''
as $$
  insert into public.network_audit_log (network_id, actor_id, action, table_name, record_id, detail)
  values (p_network, p_actor, p_action, p_table, p_record, coalesce(p_detail, '{}'::jsonb))
$$;
revoke all on function app.network_audit_as(uuid, uuid, text, text, uuid, jsonb) from public, anon, authenticated;

-- The network a server call acts for: the actor's, if the actor is an active Network Admin.
create or replace function app.admin_network_of(p_actor uuid) returns uuid
language sql stable security definer set search_path = ''
as $$
  select nu.network_id
  from public.network_users nu
  join public.network_role_assignments nra
    on nra.user_id = nu.id and nra.network_id = nu.network_id and nra.role = 'network_admin' and nra.is_active
  where nu.id = p_actor and nu.is_active
  limit 1
$$;
revoke all on function app.admin_network_of(uuid) from public, anon, authenticated;

-- As the caller: may I add a church? (Network Admin, two-step sign-in.) Returns the network.
create or replace function public.can_add_church() returns uuid
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not app.has_network_role('network_admin') then
    raise exception 'Only a Network Admin can add a church';
  end if;
  return app.current_network_id();
end $$;
revoke all on function public.can_add_church() from public, anon;
grant execute on function public.can_add_church() to authenticated, service_role;

-- Server only: add the church to the actor's network, with its starting lists. Logged.
create or replace function public.server_create_church(p_actor uuid, p_name text, p_slug text) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_net  uuid := app.admin_network_of(p_actor);
  v_slug text := lower(btrim(p_slug));
  v_id   uuid;
begin
  if v_net is null then
    raise exception 'Only a Network Admin can add a church';
  end if;
  if v_slug !~ '^[a-z0-9-]{2,60}$' then
    raise exception 'The short name can use only small letters, numbers and dashes';
  end if;
  -- SECURITY REVIEW P06: the church name goes into emails and WhatsApp messages sent in the
  -- church's own name, so no line breaks or control characters (no extra lines in a message).
  if p_name is null or btrim(p_name) = '' or p_name ~ '[[:cntrl:]]' then
    raise exception 'Give the church a name on one line';
  end if;
  if exists (select 1 from public.churches where slug = v_slug) then
    raise exception 'That short name is already in use';
  end if;
  -- The network is named (security review 76 N07): never the one-network default.
  insert into public.churches (name, slug, network_id)
  values (btrim(p_name), v_slug, v_net)
  returning id into v_id;
  perform app.add_starter_lists(v_id);
  perform app.network_audit_as(v_net, p_actor, 'create_church', 'churches', v_id);
  return v_id;
end $$;
revoke all on function public.server_create_church(uuid, text, text) from public, anon, authenticated;
grant execute on function public.server_create_church(uuid, text, text) to service_role;

-- -------------------------------------------------------------------------------------
-- 3. First Resident Pastor: request, approval by a second network leader, completion
-- -------------------------------------------------------------------------------------
create table public.first_pastor_requests (
  id            uuid primary key default gen_random_uuid(),
  network_id    uuid not null references public.networks(id) on delete restrict,
  church_id     uuid not null references public.churches(id) on delete cascade,
  first_name    text not null check (length(btrim(first_name)) between 1 and 100),
  surname       text not null check (length(btrim(surname)) between 1 and 100),
  email         text not null check (email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' and length(email) <= 254),
  status        text not null default 'waiting' check (status in ('waiting', 'approved', 'refused', 'done', 'withdrawn')),
  requested_by  uuid not null,
  requested_at  timestamptz not null default now(),
  decided_by    uuid,
  decided_at    timestamptz,
  user_id       uuid,                      -- the sign-in made when done
  completed_at  timestamptz,
  -- Who decides is never who asked (also checked in the function, with a clear message).
  check (decided_by is null or decided_by <> requested_by)
);
comment on table public.first_pastor_requests is 'First Resident Pastor of a new church: asked by a Network Admin, approved by a different network leader.';
-- One open request per church at a time.
create unique index first_pastor_one_open on public.first_pastor_requests (church_id)
  where status in ('waiting', 'approved');
alter table public.first_pastor_requests enable row level security;

-- Read by the Network Admins and the Network Pastor of that network (names and emails of
-- the people being appointed: needed to approve them, and no wider).
create policy first_pastor_read on public.first_pastor_requests for select to authenticated
  using (network_id = (select app.current_network_id())
         and ((select app.has_network_role('network_admin')) or (select app.has_network_role('network_pastor'))));
revoke insert, update, delete, truncate on public.first_pastor_requests from anon, authenticated;
revoke all on public.first_pastor_requests from anon;

-- Does this church already have an active Resident Pastor?
create or replace function app.church_has_pastor(p_church uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.role_assignments ra
                 join public.app_users u on u.id = ra.user_id and u.is_active
                 where ra.church_id = p_church and ra.role = 'resident_pastor' and ra.is_active)
$$;
revoke all on function app.church_has_pastor(uuid) from public, anon, authenticated;

-- Network Admin: ask for a church's first Resident Pastor.
create or replace function public.request_first_pastor(p_church uuid, p_first_name text, p_surname text, p_email text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_net   uuid := app.current_network_id();
  v_email text := lower(btrim(p_email));
  v_id    uuid;
begin
  if not app.has_network_role('network_admin') then
    raise exception 'Only a Network Admin can ask for a first Resident Pastor';
  end if;
  if not exists (select 1 from public.churches where id = p_church and network_id = v_net) then
    raise exception 'That church is not in your network';
  end if;
  if app.church_has_pastor(p_church) then
    raise exception 'This church already has a Resident Pastor, who appoints its leaders';
  end if;
  -- Not oneself. A second address of one's own is caught by the approval: approvers are the
  -- Network Pastor or another Network Admin, appointed by the host only (section 5, P01).
  if v_email = (select lower(email) from auth.users where id = (select auth.uid())) then
    raise exception 'You cannot ask for yourself';
  end if;
  insert into public.first_pastor_requests (network_id, church_id, first_name, surname, email, requested_by)
  values (v_net, p_church, btrim(p_first_name), btrim(p_surname), v_email, (select auth.uid()))
  returning id into v_id;
  perform app.network_audit(v_net, 'request_first_pastor', 'first_pastor_requests', v_id,
                            jsonb_build_object('church_id', p_church));
  return v_id;
exception when unique_violation then
  raise exception 'This church already has a request waiting';
end $$;

-- A different Network Admin or the Network Pastor: approve or refuse.
create or replace function public.decide_first_pastor(p_request uuid, p_approve boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_net uuid := app.current_network_id();
  r public.first_pastor_requests;
  v_by_requester boolean;
begin
  if not (app.has_network_role('network_admin') or app.has_network_role('network_pastor')) then
    raise exception 'Only the Network Pastor or a Network Admin can decide this';
  end if;
  select * into r from public.first_pastor_requests
  where id = p_request and network_id = v_net for update;
  if not found or r.status <> 'waiting' then
    raise exception 'No such request waiting in your network';
  end if;
  if r.requested_by = (select auth.uid()) then
    raise exception 'Someone other than the person who asked must decide';
  end if;
  -- SECURITY REVIEW P02: nobody approves their own appointment.
  if r.email = (select lower(email) from auth.users where id = (select auth.uid())) then
    raise exception 'You cannot approve your own appointment';
  end if;
  -- SECURITY REVIEW P01: a Network Admin can appoint network leaders alone, so the "different
  -- leader" may be someone the requester appointed (or a second address of their own). Not
  -- refused (the Network Pastor is normally appointed by a Network Admin), but written in the
  -- log so the Network Pastor can see it: does the decider's role trace back, through who
  -- granted it, to the requester?
  with recursive chain(uid) as (
    select nra.granted_by from public.network_role_assignments nra
    where nra.user_id = (select auth.uid()) and nra.network_id = v_net and nra.granted_by is not null
    union
    select nra.granted_by from public.network_role_assignments nra join chain c on nra.user_id = c.uid
    where nra.network_id = v_net and nra.granted_by is not null
  )
  select exists (select 1 from chain where uid = r.requested_by) into v_by_requester;
  update public.first_pastor_requests
     set status = case when p_approve then 'approved' else 'refused' end,
         decided_by = (select auth.uid()), decided_at = now()
   where id = p_request;
  perform app.network_audit(v_net, case when p_approve then 'approve_first_pastor' else 'refuse_first_pastor' end,
                            'first_pastor_requests', p_request,
                            jsonb_build_object('approver_appointed_by_requester', v_by_requester));
end $$;

-- The person who asked, or any Network Admin: withdraw a request not yet completed.
create or replace function public.withdraw_first_pastor(p_request uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare v_net uuid := app.current_network_id();
begin
  if not app.has_network_role('network_admin') then
    raise exception 'Only a Network Admin can withdraw a request';
  end if;
  update public.first_pastor_requests set status = 'withdrawn'
  where id = p_request and network_id = v_net and status in ('waiting', 'approved');
  if not found then
    raise exception 'No such open request in your network';
  end if;
  perform app.network_audit(v_net, 'withdraw_first_pastor', 'first_pastor_requests', p_request);
end $$;

revoke all on function public.request_first_pastor(uuid, text, text, text), public.decide_first_pastor(uuid, boolean),
  public.withdraw_first_pastor(uuid) from public, anon;
grant execute on function public.request_first_pastor(uuid, text, text, text), public.decide_first_pastor(uuid, boolean),
  public.withdraw_first_pastor(uuid) to authenticated, service_role;

-- Server only (network-admin Edge Function, after it has sent the invitation): make the
-- approved person the church's Resident Pastor. p_user is the Supabase Auth account the
-- invitation created; its email must match the approved request. p_actor is the Network
-- Admin who pressed Send, checked again here.
create or replace function public.server_complete_first_pastor(p_actor uuid, p_request uuid, p_user uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  r public.first_pastor_requests;
  v_person uuid;
begin
  select * into r from public.first_pastor_requests where id = p_request for update;
  if not found or r.network_id is distinct from app.admin_network_of(p_actor) then
    raise exception 'Only a Network Admin of that network can complete this';
  end if;
  if r.status <> 'approved' then
    raise exception 'This request is not approved';
  end if;
  if (select lower(email) from auth.users where id = p_user) is distinct from r.email then
    raise exception 'The sign-in does not match the approved email';
  end if;
  if app.church_has_pastor(r.church_id) then
    raise exception 'This church already has a Resident Pastor';
  end if;
  if exists (select 1 from public.app_users where id = p_user) then
    raise exception 'This sign-in already belongs to a church';
  end if;
  -- SECURITY REVIEW P05: the reverse of migration 65's N02. A network sign-in in another
  -- network never becomes a leader here (it would read this church and that network).
  if exists (select 1 from public.network_users where id = p_user and network_id <> r.network_id) then
    raise exception 'That sign-in belongs to another network';
  end if;
  -- Every leader is a G-Squad member (migration 53): their member record first.
  insert into public.people (church_id, first_name, surname, email, date_joined)
  values (r.church_id, r.first_name, r.surname, r.email, current_date)
  returning id into v_person;
  insert into public.app_users (id, church_id, display_name, person_id)
  values (p_user, r.church_id, r.first_name || ' ' || r.surname, v_person);
  insert into public.role_assignments (church_id, user_id, role)
  values (r.church_id, p_user, 'resident_pastor');
  update public.first_pastor_requests set status = 'done', user_id = p_user, completed_at = now()
  where id = p_request;
  perform app.network_audit_as(r.network_id, p_actor, 'complete_first_pastor', 'first_pastor_requests', p_request,
                               jsonb_build_object('church_id', r.church_id, 'user_id', p_user));
end $$;
revoke all on function public.server_complete_first_pastor(uuid, uuid, uuid) from public, anon, authenticated;
grant execute on function public.server_complete_first_pastor(uuid, uuid, uuid) to service_role;

-- -------------------------------------------------------------------------------------
-- 4. Network leader sign-ins (network-admin Edge Function)
-- -------------------------------------------------------------------------------------
-- Server only: an existing sign-in's id by email (null if none). A network leader who
-- already leads a church keeps that one login; network rights are added to it.
create or replace function public.server_user_id_by_email(p_email text) returns uuid
language sql stable security definer set search_path = ''
as $$
  select id from auth.users where lower(email) = lower(btrim(p_email)) limit 1
$$;
revoke all on function public.server_user_id_by_email(text) from public, anon, authenticated;
grant execute on function public.server_user_id_by_email(text) to service_role;

-- As the caller: may I invite network leaders? Returns the network.
create or replace function public.can_invite_network_leader() returns uuid
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not app.has_network_role('network_admin') then
    raise exception 'Only a Network Admin can invite network leaders';
  end if;
  return app.current_network_id();
end $$;
revoke all on function public.can_invite_network_leader() from public, anon;
grant execute on function public.can_invite_network_leader() to authenticated, service_role;

-- Server only: give a sign-in network access in the actor's network (migration 65's
-- app.add_network_user, which is not reachable through the API), logged with the actor.
-- The role itself is then given AS THE CALLER with grant_network_role (never their own).
create or replace function public.server_add_network_user(p_actor uuid, p_user uuid, p_name text) returns void
language plpgsql security definer set search_path = ''
as $$
declare v_net uuid := app.admin_network_of(p_actor);
begin
  if v_net is null then
    raise exception 'Only a Network Admin can invite network leaders';
  end if;
  if p_user = p_actor then
    raise exception 'You cannot invite yourself';
  end if;
  perform app.add_network_user(p_user, v_net, btrim(p_name));
  perform app.network_audit_as(v_net, p_actor, 'invite_network_user', 'network_users', p_user);
end $$;
revoke all on function public.server_add_network_user(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.server_add_network_user(uuid, uuid, text) to service_role;

-- As the caller: the approved request a Network Admin may send (name and email).
create or replace function public.first_pastor_to_send(p_request uuid)
returns table (church_id uuid, first_name text, surname text, email text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not app.has_network_role('network_admin') then
    raise exception 'Only a Network Admin can send this invitation';
  end if;
  return query
    select r.church_id, r.first_name, r.surname, r.email
    from public.first_pastor_requests r
    where r.id = p_request and r.network_id = app.current_network_id() and r.status = 'approved';
end $$;
revoke all on function public.first_pastor_to_send(uuid) from public, anon;
grant execute on function public.first_pastor_to_send(uuid) to authenticated, service_role;

-- -------------------------------------------------------------------------------------
-- 5. Senior network roles are appointed by the host only (security review 78, P01)
-- -------------------------------------------------------------------------------------
-- Without this, one Network Admin could invite a second address of their own, make it a
-- Network Pastor or Admin, and approve their own first-Resident-Pastor request with it,
-- gaining a church's faith and pastoral data. Now Network Admin and Network Pastor roles
-- are given only by the system: TEC Manchester, as host, adds them on the server (SQL
-- editor or a server job), so the second approval is always a genuinely separate person.
-- Network Admins give portfolio roles only.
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
  if p_role <> 'network_portfolio' then
    raise exception 'Network Admin and Network Pastor roles are appointed by the host, not in the app';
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
                            jsonb_build_object('user_id', p_user, 'role', p_role, 'portfolio', nullif(btrim(p_portfolio), '')));
  return v_id;
end $$;

-- Ending a senior role is also the host's job (an Admin must not remove the other approver).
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
  if r.role <> 'network_portfolio' then
    raise exception 'Network Admin and Network Pastor roles are changed by the host, not in the app';
  end if;
  if r.user_id = (select auth.uid()) then
    raise exception 'You cannot change your own network roles';
  end if;
  update public.network_role_assignments set is_active = false where id = p_assignment;
  perform app.network_audit(v_net, 'end_network_role', 'network_role_assignments', p_assignment,
                            jsonb_build_object('user_id', r.user_id, 'role', r.role));
end $$;

-- Switching off a sign-in that holds a senior role is also the host's job.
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
  if exists (select 1 from public.network_role_assignments
             where user_id = p_user and network_id = v_net and is_active and role <> 'network_portfolio') then
    raise exception 'Network Admins and the Network Pastor are switched off by the host, not in the app';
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
