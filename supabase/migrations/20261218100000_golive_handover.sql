-- -------------------------------------------------------------------------------------
-- Migration 71 (Paul, 18 Dec 2026): go-live set-up by the G-Squad Coordinator, then hand-over.
--
-- Paul chose "Quiet set-up, invite at hand-over":
--   * The set-up window opens when the Coordinator presses "Reset all data for go-live"
--     (church_settings.went_live_at, migration 59) and closes when they press "Hand over"
--     (church_settings.handed_over_at, below). Before go-live (sample data, testing) nothing
--     changes: invitations are emailed at once, as today.
--   * In the window, a leader added on the Leaders page gets their account, roles and member
--     link straight away, so the Coordinator sees the whole structure (Leadership team, Deputy
--     notices, who leads what), but NO email: app_users.invite_held is set. Nobody can sign in
--     to a held account (Supabase Auth never sent it a link).
--   * "Hand over" (typed phrase, Coordinator only, through the data-controls Edge Function)
--     closes the window for good and the function then emails every held invitation. Any it
--     could not send (an email limit) stay held and are sent with "Send the remaining
--     invitations" on the same page.
--   * No new rights: everything the set-up needs the Coordinator could already do (migration
--     18: members, teams, places, leader invitations and senior roles, Sunday templates). Sites
--     were the one Operations Lead-only item, but they have no screen yet, so nothing changes
--     there. The Resident Pastor role stays with the Resident Pastor.
--
-- Why in the database: CLAUDE.md, access lives in the database. The Edge Functions ask which
-- mode applies; the database marks held accounts itself and refuses any other change to the
-- flag, so a browser can't skip the hold or clear it.
-- -------------------------------------------------------------------------------------

-- 1. When the set-up was handed over ---------------------------------------------------
alter table public.church_settings add column handed_over_at timestamptz;
comment on column public.church_settings.handed_over_at is
  'Migration 71: set once by "Hand over" after the go-live reset; never changed after. Ends the set-up window.';

-- Set only by the system (the hand-over, through the Edge Function), only after go-live, and
-- never changed once set. Same pattern as app.went_live_guard (migration 59).
create or replace function app.handed_over_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if new.handed_over_at is not null and not app.is_system() then
      raise exception 'Only the hand-over marks the set-up as handed over' using errcode = '42501';
    end if;
    return new;
  end if;
  if new.handed_over_at is distinct from old.handed_over_at then
    if old.handed_over_at is not null then
      raise exception 'The set-up has been handed over; that date cannot be changed' using errcode = '42501';
    end if;
    if not app.is_system() then
      raise exception 'Only the hand-over marks the set-up as handed over' using errcode = '42501';
    end if;
    if new.went_live_at is null then
      raise exception 'Reset for go-live before handing over' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
revoke all on function app.handed_over_guard() from public, anon, authenticated;
create trigger church_settings_handed_over_guard before insert or update on public.church_settings
  for each row execute function app.handed_over_guard();

-- Is this church in its go-live set-up window (reset done, not yet handed over)?
create or replace function app.in_setup_window(p_church uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.church_settings s
                 where s.church_id = p_church and s.went_live_at is not null and s.handed_over_at is null)
$$;
revoke all on function app.in_setup_window(uuid) from public, anon;
grant execute on function app.in_setup_window(uuid) to authenticated, service_role;

-- 2. Held invitations -------------------------------------------------------------------
alter table public.app_users add column invite_held boolean not null default false;
-- SECURITY REVIEW 88 G05: when the hand-over last picked this invitation to email, so two
-- presses at once never email the same leader twice (a pick older than 10 minutes is retried).
alter table public.app_users add column invite_claimed_at timestamptz;
comment on column public.app_users.invite_held is
  'Migration 71: added during the go-live set-up window; their invitation is emailed at hand-over. Set and cleared by the database only.';

-- The database decides the flag: held for every leader added in the set-up window (whatever
-- the browser sent), never held otherwise, and only the system (the hand-over sending) clears
-- it. "a_" so it runs before the other app_users triggers see the row.
create or replace function app.app_user_invite_hold() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then
    return new;   -- the hand-over's sending marks invitations sent; sample data and seeding
  end if;
  if tg_op = 'INSERT' then
    new.invite_held := app.in_setup_window(new.church_id);
    new.invite_claimed_at := null;
    -- SECURITY REVIEW 88 G05: a bounded number of held invitations per church, so a misused
    -- session can't queue an unlimited batch of emails for the hand-over.
    if new.invite_held and (select count(*) from public.app_users u
                            where u.church_id = new.church_id and u.invite_held) >= 300 then
      raise exception 'At most 300 invitations can wait for hand-over' using errcode = '42501';
    end if;
  elsif new.invite_held is distinct from old.invite_held
     or new.invite_claimed_at is distinct from old.invite_claimed_at then
    raise exception 'Held invitations are sent at hand-over' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app.app_user_invite_hold() from public, anon, authenticated;
create trigger a_app_user_invite_hold before insert or update on public.app_users
  for each row execute function app.app_user_invite_hold();

-- What the invite-leader function should do for the signed-in inviter: 'hold' in the set-up
-- window (make the account, send nothing), 'send' otherwise. Inviters only; the account
-- insert is still checked by the trigger above, so a wrong answer can't skip the hold.
create or replace function public.leader_invite_mode() returns text
language sql stable security definer set search_path = ''
as $$
  select case
    when not app.has_any_role(array['operations_lead','gsquad_coordinator','resident_pastor']::public.app_role[]) then null
    when app.in_setup_window(app.current_church_id()) then 'hold'
    else 'send' end
$$;
revoke all on function public.leader_invite_mode() from public, anon;
grant execute on function public.leader_invite_mode() to authenticated;

-- 3. Leaders page: who has not accepted, now with "held until hand-over" ---------------
-- Same rows as migration 40 (inviters only, own church, never accepted), plus the flag.
drop function public.pending_invitations();
create function public.pending_invitations()
returns table (user_id uuid, invited_at timestamptz, invite_held boolean)
language sql stable security definer set search_path = ''
as $$
  select u.id, au.invited_at, u.invite_held
  from public.app_users u
  join auth.users au on au.id = u.id
  where u.church_id = app.current_church_id()
    and au.email_confirmed_at is null
    and au.last_sign_in_at is null
    and (app.has_role('operations_lead') or app.has_role('gsquad_coordinator') or app.has_role('resident_pastor'))
$$;
comment on function public.pending_invitations() is
  'Leaders of the caller''s church who have not accepted their invitation (id, last invited, held until hand-over). Inviters only.';
revoke all on function public.pending_invitations() from public, anon;
grant execute on function public.pending_invitations() to authenticated;

-- A held invitation is not resent by hand: it goes at hand-over. Same function as migration
-- 40 / review 37 apart from the 'held' answer.
create or replace function public.claim_invitation_email(p_user uuid, p_limit integer)
returns text
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 200);
begin
  if v_church is null
     or not (app.has_role('operations_lead') or app.has_role('gsquad_coordinator') or app.has_role('resident_pastor')) then
    return 'not_allowed';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('invitation_email:' || v_church::text, 0));

  if p_user is not null then
    if not exists (
      select 1
      from public.app_users u
      join auth.users au on au.id = u.id
      where u.id = p_user and u.church_id = v_church and u.is_active
        and au.email_confirmed_at is null and au.last_sign_in_at is null
    ) then
      return 'not_pending';
    end if;
    -- Migration 71: held until hand-over.
    if exists (select 1 from public.app_users u where u.id = p_user and u.invite_held) then
      return 'held';
    end if;
    if exists (
      select 1 from public.audit_log a
      where a.church_id = v_church and a.action = 'invitation_email'
        and a.record_id = p_user and a.at > now() - interval '60 seconds'
    ) then
      return 'too_soon';
    end if;
  end if;

  if (select count(*) from public.audit_log a
      where a.church_id = v_church and a.action = 'invitation_email'
        and a.at > now() - interval '1 hour') >= v_limit then
    return 'church_limit';
  end if;

  perform app.audit('invitation_email', 'app_users', p_user,
                    jsonb_build_object('kind', case when p_user is null then 'new' else 'resend' end));
  return 'ok';
end $$;
revoke all on function public.claim_invitation_email(uuid, integer) from public, anon;
grant execute on function public.claim_invitation_email(uuid, integer) to authenticated;

-- New notice kind for the Resident Pastor and Operations Lead: the set-up was handed over.
alter table public.leader_notices drop constraint if exists leader_notices_kind_check;
alter table public.leader_notices add constraint leader_notices_kind_check check (kind in (
  'member_linked', 'member_unlinked', 'restore_requested', 'restore_declined', 'restore_applied',
  'restore_withdrawn', 'attendance_deleted', 'deletion_requested', 'deletion_declined', 'member_deleted',
  'leader_deleted', 'signin_email_changed', 'signin_email_requested', 'unplanned_cost', 'deputy_named',
  'setup_handed_over'));

-- 4. Hand over, and mark each held invitation sent (service key only) -------------------
-- The Coordinator presses "Hand over" (typed phrase); the data-controls Edge Function names
-- them from their verified sign-in. Returns the held accounts to email now. With p_phrase null
-- it is "Send the remaining invitations": allowed only once handed over.
-- SECURITY REVIEW 88 G05: the emails count against the church's hourly invitation budget
-- (p_limit, the function's INVITES_PER_HOUR, same audit rows as every other invitation), at
-- most 25 a press, and each pick is marked so a second press at once picks other leaders.
-- held_total says how many are still held in all (a row with no user when none fit now).
create or replace function public.run_handover(p_actor uuid, p_phrase text, p_limit integer default 20)
returns table (user_id uuid, held_total bigint)
language plpgsql security definer set search_path = ''
as $fn$
declare
  v_church uuid;
  v_settings public.church_settings;
  v_budget integer;
  v_total bigint;
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  select u.church_id into v_church
  from public.app_users u
  join public.role_assignments ra on ra.user_id = u.id and ra.is_active and ra.role = 'gsquad_coordinator'
  where u.id = p_actor and u.is_active
  limit 1;
  if v_church is null then
    raise exception 'Only the G-Squad Coordinator can hand over' using errcode = '42501';
  end if;
  -- One at a time per church (same lock as the other data controls).
  perform pg_advisory_xact_lock(hashtextextended('gsquad-data-controls:' || v_church::text, 0));
  select * into v_settings from public.church_settings where church_id = v_church for update;

  if p_phrase is not null then
    if upper(btrim(p_phrase)) <> 'HAND OVER' then
      raise exception 'Type HAND OVER to confirm' using errcode = '22023';
    end if;
    if v_settings.went_live_at is null then
      raise exception 'Reset all data for go-live first, then set up and hand over' using errcode = '22023';
    end if;
    if v_settings.handed_over_at is not null then
      raise exception 'The set-up has already been handed over' using errcode = '22023';
    end if;
    update public.church_settings set handed_over_at = now() where church_id = v_church;
    insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
    values (v_church, p_actor, 'data_control_hand_over', 'church_settings', v_church,
            jsonb_build_object('held_invitations',
              (select count(*) from public.app_users u where u.church_id = v_church and u.invite_held and u.is_active)));
    -- Tell the Resident Pastor and Operations Lead (the subject is the Coordinator who handed over).
    perform app.write_leader_notice(v_church, 'resident_pastor', 'setup_handed_over', p_actor, '{}'::jsonb);
    perform app.write_leader_notice(v_church, 'operations_lead', 'setup_handed_over', p_actor, '{}'::jsonb);
  elsif v_settings.handed_over_at is null then
    raise exception 'Hand over first' using errcode = '22023';
  end if;

  -- Switched-off accounts are not invited (switch them on and resend from Leaders).
  select count(*) into v_total from public.app_users u where u.church_id = v_church and u.invite_held and u.is_active;
  v_budget := least(25, least(greatest(coalesce(p_limit, 20), 1), 200)
                        - (select count(*) from public.audit_log a
                           where a.church_id = v_church and a.action = 'invitation_email' and a.at > now() - interval '1 hour')::integer);
  if v_budget <= 0 or v_total = 0 then
    return query select null::uuid, v_total;
    return;
  end if;
  return query
  with picked as (
    select u.id from public.app_users u
    where u.church_id = v_church and u.invite_held and u.is_active
      and (u.invite_claimed_at is null or u.invite_claimed_at < now() - interval '10 minutes')
    order by u.created_at
    limit v_budget
    for update skip locked
  )
  update public.app_users u set invite_claimed_at = now()
  from picked where u.id = picked.id
  returning u.id, v_total;
  if not found then
    return query select null::uuid, v_total;
  end if;
end $fn$;
revoke all on function public.run_handover(uuid, text, integer) from public, anon, authenticated;
grant execute on function public.run_handover(uuid, text, integer) to service_role;

-- After the email went: clear the hold and record it (no personal details).
create or replace function public.mark_held_invite_sent(p_actor uuid, p_user uuid)
returns void
language plpgsql security definer set search_path = ''
as $fn$
declare
  v_church uuid;
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  select u.church_id into v_church
  from public.app_users u
  join public.role_assignments ra on ra.user_id = u.id and ra.is_active and ra.role = 'gsquad_coordinator'
  where u.id = p_actor and u.is_active
  limit 1;
  if v_church is null then
    raise exception 'Only the G-Squad Coordinator can hand over' using errcode = '42501';
  end if;
  update public.app_users set invite_held = false, invite_claimed_at = null
  where id = p_user and church_id = v_church and invite_held
    and exists (select 1 from public.church_settings s where s.church_id = v_church and s.handed_over_at is not null);
  if found then
    insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
    values (v_church, p_actor, 'invitation_email', 'app_users', p_user, jsonb_build_object('kind', 'hand_over'));
  end if;
end $fn$;
revoke all on function public.mark_held_invite_sent(uuid, uuid) from public, anon, authenticated;
grant execute on function public.mark_held_invite_sent(uuid, uuid) to service_role;

-- 5. What the Coordinator's go-live page shows -----------------------------------------
-- Counts only: a checklist of gaps before hand-over. Coordinator only.
create or replace function public.setup_status()
returns table (went_live_at timestamptz, handed_over_at timestamptz, held_invitations bigint,
               teams_without_lead bigint, members_without_team bigint, has_operations_lead boolean,
               has_resident_pastor boolean)
language plpgsql stable security definer set search_path = ''
as $fn$
declare
  v_church uuid := app.current_church_id();
begin
  if not app.has_role('gsquad_coordinator') then
    raise exception 'Only the G-Squad Coordinator can see this' using errcode = '42501';
  end if;
  return query
  select s.went_live_at, s.handed_over_at,
    (select count(*) from public.app_users u where u.church_id = v_church and u.invite_held and u.is_active),
    -- Serving teams (not the Leadership team) with no active Team Lead role.
    (select count(*) from public.units un
      where un.church_id = v_church and un.is_active and not un.is_leadership
        and not exists (select 1 from public.role_assignments ra join public.app_users au on au.id = ra.user_id and au.is_active
                        where ra.unit_id = un.id and ra.role = 'unit_lead' and ra.is_active)),
    -- Active members with no live team place.
    (select count(*) from public.people p
      where p.church_id = v_church and p.status = 'active' and p.anonymised_at is null
        and not exists (select 1 from public.unit_memberships m where m.person_id = p.id and m.status <> 'ended')),
    exists (select 1 from public.role_assignments ra join public.app_users au on au.id = ra.user_id and au.is_active
            where au.church_id = v_church and ra.role = 'operations_lead' and ra.is_active),
    app.church_has_pastor(v_church)
  from public.church_settings s where s.church_id = v_church;
end $fn$;
revoke all on function public.setup_status() from public, anon;
grant execute on function public.setup_status() to authenticated;
