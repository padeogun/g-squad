-- -------------------------------------------------------------------------------------
-- Migration 94: phone notifications for leaders (Paul, 30 Dec 2026: "Yes, build it").
--
-- A leader turns notifications on for each phone or computer, in My profile. The first message
-- is the weekly reminder to fill a team's two roles (migration 93), Mondays from 18:00 London.
--
--   1. push_devices: where each device's messages go (the browser maker's address and keys).
--      Whoever holds these can address the device, so no leader reads the table, not even
--      their own rows; the functions below answer yes or no.
--   2. push_messages: one row per device and message, so each is sent once. It holds a kind,
--      never words: a message can show on a locked phone, so the words are fixed, name nobody
--      and live in the send-push Edge Function.
--   3. push_keys: the app's own signing keys, made by the send-push function the first time it
--      runs, so nobody has to handle them. Only the server reads them. They are kept beside
--      the device addresses they work with, so this adds nothing to what a leak would give.
--   4. An hourly job queues the weekly reminder and asks the function to send what is due.
-- None of the functions is on the support view's list (migration 73).
-- -------------------------------------------------------------------------------------

create table public.push_devices (
  id uuid primary key default gen_random_uuid(),
  church_id uuid not null references public.churches (id) on delete cascade,
  user_id uuid not null references public.app_users (id) on delete cascade,
  -- Only the browser makers' own push services, so the server can never be made to call any
  -- other address. _shared/push.ts checks the same list before sending.
  endpoint text not null unique check (
    length(endpoint) <= 1000
    and endpoint ~ '^https://(fcm\.googleapis\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)*push\.services\.mozilla\.com|([a-z0-9-]+\.)+notify\.windows\.com)/[^[:space:]]+$'),
  p256dh text not null check (p256dh ~ '^[A-Za-z0-9_-]{87}$'),
  auth text not null check (auth ~ '^[A-Za-z0-9_-]{22}$'),
  created_at timestamptz not null default now()
);
comment on table public.push_devices is 'Phones and computers where a leader turned notifications on (migration 94). Server and functions only.';
create index push_devices_user_idx on public.push_devices (user_id);
create index push_devices_church_idx on public.push_devices (church_id);

create table public.push_messages (
  id uuid primary key default gen_random_uuid(),
  church_id uuid not null references public.churches (id) on delete cascade,
  -- SECURITY REVIEW 113 P01: the leader is kept here too, and the row outlives its device, so
  -- turning notifications off and on again resets neither the weekly reminder nor the test limit.
  user_id uuid not null references public.app_users (id) on delete cascade,
  device_id uuid references public.push_devices (id) on delete set null,
  kind text not null check (kind in ('team_roles', 'test')),
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  attempts integer not null default 0,
  sent_at timestamptz,
  outcome text check (length(outcome) <= 200)
);
comment on table public.push_messages is 'Phone notifications to send, one row per device (migration 94). Kept 30 days.';
create index push_messages_user_idx on public.push_messages (user_id, kind, created_at);
create index push_messages_device_idx on public.push_messages (device_id);
create index push_messages_church_idx on public.push_messages (church_id);
create index push_messages_due_idx on public.push_messages (created_at) where sent_at is null;

create table public.push_keys (
  only_row boolean primary key default true check (only_row),
  public_key text not null check (public_key ~ '^[A-Za-z0-9_-]{87}$'),
  private_key text not null check (private_key ~ '^[A-Za-z0-9_-]{43}$'),
  created_at timestamptz not null default now()
);
comment on table public.push_keys is 'The app''s own keys for signing phone notifications (migration 94). Server only.';

-- No policy on purpose: nobody signed in touches these tables directly.
alter table public.push_devices enable row level security;
alter table public.push_messages enable row level security;
alter table public.push_keys enable row level security;
revoke all on public.push_devices, public.push_messages, public.push_keys from public, anon, authenticated;

-- ---------------------------------------------------------------- the leader's own devices
create or replace function public.save_push_device(p_endpoint text, p_p256dh text, p_auth text) returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_me uuid := (select auth.uid());
begin
  if v_church is null then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  -- SECURITY REVIEW 113 P04: checked here first, so a refusal is plain words and Postgres never
  -- logs a device's address, as it would for a broken constraint. The table's checks stay.
  if p_endpoint is null or p_p256dh is null or p_auth is null
     or length(p_endpoint) > 1000 or p_p256dh !~ '^[A-Za-z0-9_-]{87}$' or p_auth !~ '^[A-Za-z0-9_-]{22}$'
     or p_endpoint !~ '^https://(fcm\.googleapis\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)*push\.services\.mozilla\.com|([a-z0-9-]+\.)+notify\.windows\.com)/[^[:space:]]+$' then
    raise exception 'Notifications from this browser are not supported. Try Chrome, Edge, Firefox or Safari' using errcode = '23514';
  end if;
  -- One device belongs to one leader: on a shared phone it goes to whoever turned it on last.
  -- The old row is deleted, not moved, so nothing queued for the last leader reaches this one.
  delete from public.push_devices where endpoint = p_endpoint;
  insert into public.push_devices (church_id, user_id, endpoint, p256dh, auth)
  values (v_church, v_me, p_endpoint, p_p256dh, p_auth);
  -- The ten newest are kept, so nobody fills the table.
  delete from public.push_devices d where d.user_id = v_me and d.id not in (
    select k.id from public.push_devices k where k.user_id = v_me order by k.created_at desc, k.id limit 10);
end $$;

create or replace function public.remove_push_device(p_endpoint text) returns void
language sql volatile security definer set search_path = ''
as $$
  delete from public.push_devices where endpoint = p_endpoint and user_id = (select auth.uid())
$$;

-- Is this device on, for the caller?
create or replace function public.push_device_on(p_endpoint text) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.push_devices
                 where endpoint = p_endpoint and user_id = (select auth.uid()) and church_id = app.current_church_id())
$$;

-- "Send a test": to this device only, at most five an hour for each leader.
create or replace function public.queue_test_push(p_endpoint text) returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_device public.push_devices;
begin
  select * into v_device from public.push_devices
   where endpoint = p_endpoint and user_id = (select auth.uid()) and church_id = app.current_church_id();
  if not found then
    raise exception 'Turn notifications on for this device first' using errcode = '42501';
  end if;
  -- One at a time for each leader, so presses on two devices are both counted.
  perform pg_advisory_xact_lock(hashtextextended('push-test:' || v_device.user_id, 0));
  if (select count(*) from public.push_messages m
      where m.user_id = v_device.user_id and m.kind = 'test' and m.created_at > now() - interval '1 hour') >= 5 then
    raise exception 'That is five tests in an hour. Try again later' using errcode = '23514';
  end if;
  insert into public.push_messages (church_id, user_id, device_id, kind) values (v_device.church_id, v_device.user_id, v_device.id, 'test');
end $$;

-- Did this device's latest test go? The sending function's own answer says nothing on purpose,
-- so the leader asks here, about their own device (SECURITY REVIEW 113 P05).
create or replace function public.push_test_sent(p_endpoint text) returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((select m.sent_at is not null
                   from public.push_messages m join public.push_devices d on d.id = m.device_id
                   where d.endpoint = p_endpoint and d.user_id = (select auth.uid()) and m.kind = 'test'
                   order by m.created_at desc, m.id limit 1), false)
$$;
revoke all on function public.save_push_device(text, text, text), public.remove_push_device(text),
  public.push_device_on(text), public.queue_test_push(text), public.push_test_sent(text) from public, anon;
grant execute on function public.save_push_device(text, text, text), public.remove_push_device(text),
  public.push_device_on(text), public.queue_test_push(text), public.push_test_sent(text) to authenticated;

-- ---------------------------------------------------------------- the weekly reminder
-- Does this leader have a team lacking one of its two roles? The same teams and the same rule
-- as public.team_role_reminder() (migration 93), which can only answer about its caller.
create or replace function app.leader_has_role_gap(p_user uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.role_assignments ra
    join public.app_users me on me.id = ra.user_id and me.is_active and me.church_id = ra.church_id
    join public.units u on u.church_id = ra.church_id and u.is_active and not u.is_leadership
      and ((ra.role in ('unit_lead', 'deputy_unit_lead') and u.id = ra.unit_id)
           or (ra.role = 'purpose_head' and u.purpose_id = ra.purpose_id))
    where ra.user_id = p_user and ra.is_active
      and (select count(distinct r.default_key)
           from public.unit_memberships m
           join public.people pe on pe.id = m.person_id and pe.status <> 'left' and pe.anonymised_at is null
           join public.church_roles r on r.id = m.church_role_id and r.default_key in ('deputy_team_lead', 'welfare_pastoral')
           where m.unit_id = u.id and m.status <> 'ended') < 2)
$$;

-- Queues the reminder for every device of every leader with a gap, once a week for each leader. Six days, not seven, so a
-- Monday a few minutes earlier than the last still counts as the next week.
create or replace function app.queue_role_pushes() returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  n integer;
begin
  insert into public.push_messages (church_id, user_id, device_id, kind)
  select d.church_id, d.user_id, d.id, 'team_roles'
  from public.push_devices d
  where not exists (select 1 from public.push_messages m
                    where m.user_id = d.user_id and m.kind = 'team_roles' and m.created_at > now() - interval '6 days')
    and app.leader_has_role_gap(d.user_id);
  get diagnostics n = row_count;
  return n;
end $$;

-- The hourly job. Mondays 18:00 to 20:59 London time, so one missed run does not lose a week.
-- It calls the Edge Function only when something is due. The request carries no secret: the
-- function only sends what this queue holds, each once (as the absence emails do).
create or replace function app.push_hourly(p_now timestamptz default now()) returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_now timestamp := p_now at time zone 'Europe/London';
begin
  -- Keeping less: old messages, and devices of leaders whose account is switched off.
  delete from public.push_messages where created_at < now() - interval '30 days';
  delete from public.push_devices d using public.app_users u where u.id = d.user_id and not u.is_active;
  if extract(isodow from v_now) = 1 and extract(hour from v_now) between 18 and 20 then
    perform app.queue_role_pushes();
  end if;
  if exists (select 1 from public.push_messages where sent_at is null and device_id is not null and attempts < 4 and created_at > now() - interval '1 day') then
    perform net.http_post(
      url := 'https://zcysodfxcpjzinjxvayx.supabase.co/functions/v1/send-push',
      body := '{"action":"tick"}'::jsonb,
      headers := '{"Content-Type":"application/json"}'::jsonb);
  end if;
end $$;
revoke all on function app.leader_has_role_gap(uuid), app.queue_role_pushes(), app.push_hourly(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------- the server's side
-- Hands out what is due and marks it, so two runs never send the same message.
create or replace function public.push_claim(p_limit integer default 100)
returns table (id uuid, kind text, endpoint text, p256dh text, auth text)
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  return query
    with due as (
      select m.id from public.push_messages m
      join public.push_devices d on d.id = m.device_id
      join public.app_users u on u.id = d.user_id and u.is_active
      where m.sent_at is null and m.attempts < 4 and m.created_at > now() - interval '1 day'
        and (m.claimed_at is null or m.claimed_at < now() - interval '15 minutes')
      order by m.created_at
      limit greatest(1, least(coalesce(p_limit, 100), 200))
      for update of m skip locked
    ), claimed as (
      update public.push_messages m set claimed_at = now(), attempts = m.attempts + 1
        from due where m.id = due.id
      returning m.id, m.kind, m.device_id
    )
    select c.id, c.kind, d.endpoint, d.p256dh, d.auth
    from claimed c join public.push_devices d on d.id = c.device_id;
end $$;

-- Records one claimed message: sent (p_error null) or not. p_gone: the browser maker says the
-- device no longer takes messages, so it is forgotten. The message stays, unsent, with no device.
create or replace function public.push_finish(p_id uuid, p_error text default null, p_gone boolean default false) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  if p_gone then
    delete from public.push_devices d using public.push_messages m where m.id = p_id and d.id = m.device_id;
    return;
  end if;
  update public.push_messages set sent_at = case when p_error is null then now() end, outcome = left(p_error, 200)
   where id = p_id and sent_at is null;
end $$;

-- The signing keys. Called with a new pair, it keeps the first ever given and answers with
-- that one, so two runs at the same moment agree. Called with none, it only reads.
-- To replace the keys, delete push_keys and push_devices together: devices signed up with the
-- old key refuse the new one, and each leader then turns notifications on again.
create or replace function public.push_keys_get(p_public text default null, p_private text default null)
returns table (public_key text, private_key text)
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  if p_public is not null and p_private is not null then
    insert into public.push_keys (public_key, private_key) values (p_public, p_private) on conflict do nothing;
  end if;
  return query select k.public_key, k.private_key from public.push_keys k;
end $$;
revoke all on function public.push_claim(integer), public.push_finish(uuid, text, boolean), public.push_keys_get(text, text) from public, anon, authenticated;
grant execute on function public.push_claim(integer), public.push_finish(uuid, text, boolean), public.push_keys_get(text, text) to service_role;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron')
     and exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_cron;
    create extension if not exists pg_net;
    perform cron.schedule('gsquad-push', '5 * * * *', 'select app.push_hourly()');
  else
    raise notice 'pg_cron or pg_net is not available: phone notifications are sent only when the app asks';
  end if;
end $$;
