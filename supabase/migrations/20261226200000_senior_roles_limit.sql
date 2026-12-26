-- -------------------------------------------------------------------------------------
-- Migration 86 (Paul, 26 Dec 2026): the G-Squad Coordinator sets how many senior roles one
-- leader can hold at the same time.
--
-- Senior roles here are the three that check one another: Resident Pastor, G-Squad Coordinator
-- and Operations Lead (Deputy Resident Pastor). Migration 42 fixed the limit at one. It is now
-- a church setting from 1 to 3 that starts at 1, so nothing changes until it is raised.
--
--   * Only the G-Squad Coordinator changes it (app.church_settings_guard).
--   * Raising it gives nobody a role. Who gives each role is unchanged: nobody changes their
--     own roles, only the Resident Pastor gives Resident Pastor or Operations Lead, and there
--     is one Coordinator and one Operations Lead. So the Coordinator cannot use the limit to
--     combine roles alone; the Resident Pastor always has to act.
--   * SECURITY REVIEW 107 J01: whatever the limit, the Coordinator who starts sending to members
--     holds only that senior role (Paul, 2 Dec 2026). Otherwise a Coordinator holding two from
--     before migration 42 could raise the limit and lift the go-live check on themselves.
--   * J02: whoever holds both approving roles still gives only one of the two approvals on an
--     attendance restore, which replaces every attendance figure.
--   * J06: each change of the limit is logged with the old and new number.
--   * Lowering it ends no role. Leaders above the new limit keep their roles, are marked on
--     the Leaders page, and hold up "Start sending to members" until one is ended.
--   * The go-live hand-over (migration 85) still refuses a Resident Pastor or Coordinator as
--     the next Operations Lead, whatever the limit.
-- "Leadership roles at once" (leader_roles_max, migration 30) is separate: it counts team and
-- project load, and only flags a leader for care.
-- -------------------------------------------------------------------------------------

alter table public.church_settings
  add column senior_roles_max smallint not null default 1 check (senior_roles_max between 1 and 3);
comment on column public.church_settings.senior_roles_max is
  'Migration 86: how many of Resident Pastor, G-Squad Coordinator and Operations Lead one leader may hold at once. Set by the G-Squad Coordinator.';

-- A church's limit; 1 (the strictest) if the church has no settings row.
create or replace function app.senior_roles_max(p_church uuid) returns integer
language sql stable security definer set search_path = ''
as $$
  select coalesce((select s.senior_roles_max from public.church_settings s where s.church_id = p_church), 1)::integer
$$;
revoke all on function app.senior_roles_max(uuid) from public, anon, authenticated;

-- 1. Giving a role (migration 42's trigger function, with the limit in place of "one") --------
create or replace function app.senior_roles_not_combined() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_max integer;
  v_others integer;
begin
  -- Only a role becoming active matters: a new row, a role switched back on, or a row changed
  -- into one of the three. Ending a role, or editing an existing row, is never blocked, so
  -- leaders above the limit can still be put right.
  -- SECURITY REVIEW 41 C01: "the same row" means the same person too.
  if not new.is_active
     or new.role not in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')
     or (tg_op = 'UPDATE' and old.is_active and old.role = new.role and old.user_id = new.user_id) then
    return new;
  end if;
  v_max := app.senior_roles_max(new.church_id);
  select count(distinct ra.role) into v_others
  from public.role_assignments ra
  where ra.user_id = new.user_id and ra.is_active and ra.id <> new.id
    and ra.role in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')
    and ra.role <> new.role;
  -- This role makes one more than the others they hold.
  if v_others + 1 > v_max then
    raise exception 'Nobody holds % of Resident Pastor, G-Squad Coordinator and Operations Lead at once (the limit the G-Squad Coordinator has set)',
      case v_max when 1 then 'two' else 'more than ' || v_max end
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.senior_roles_not_combined() from public, anon, authenticated;
grant execute on function app.senior_roles_not_combined() to service_role;

-- 2. The Leaders page: who holds more than the limit now ------------------------------------
create or replace function public.combined_senior_roles()
returns table (user_id uuid)
language sql stable security definer set search_path = ''
as $$
  select ra.user_id
  from public.role_assignments ra
  where ra.church_id = app.current_church_id() and ra.is_active
    and ra.role in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')
    and (app.has_role('operations_lead') or app.has_role('gsquad_coordinator') or app.has_role('resident_pastor'))
  group by ra.user_id
  having count(distinct ra.role) > app.senior_roles_max(app.current_church_id())
$$;
revoke all on function public.combined_senior_roles() from public, anon;
grant execute on function public.combined_senior_roles() to authenticated;

-- 3. Who changes the limit, and go-live (migration 74's function; changes marked "Migration 86")
create or replace function app.church_settings_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if new.church_id <> old.church_id then
    raise exception 'Church cannot be changed' using errcode = '42501';
  end if;
  if new.purpose_heads_read_pastoral is distinct from old.purpose_heads_read_pastoral
     and not app.has_any_role(array['resident_pastor','gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Resident Pastor or G-Squad Coordinator decides whether Purpose Heads read pastoral notes'
      using errcode = '42501';
  end if;
  -- Migration 74: church public profile details (used in The Greatness Brief) are set up
  -- by the G-Squad Coordinator only.
  if (new.church_display_name, new.service_times, new.church_address, new.church_website,
      new.church_phone, new.church_email, new.social_instagram, new.social_youtube,
      new.social_facebook, new.social_x)
     is distinct from
     (old.church_display_name, old.service_times, old.church_address, old.church_website,
      old.church_phone, old.church_email, old.social_instagram, old.social_youtube,
      old.social_facebook, old.social_x)
     and not app.has_role('gsquad_coordinator') then
    raise exception 'Only the G-Squad Coordinator changes the church setup details' using errcode = '42501';
  end if;
  -- Migration 86 (Paul, 26 Dec 2026): how many senior roles one leader may hold at once.
  if new.senior_roles_max is distinct from old.senior_roles_max and not app.has_role('gsquad_coordinator') then
    raise exception 'Only the G-Squad Coordinator sets how many senior roles a leader can hold' using errcode = '42501';
  end if;
  -- Review 107 J06: the general audit row names the column only, so log the numbers too.
  if new.senior_roles_max is distinct from old.senior_roles_max then
    insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
    values (new.church_id, (select auth.uid()), 'senior_roles_limit_changed', 'church_settings', new.church_id,
            jsonb_build_object('from', old.senior_roles_max, 'to', new.senior_roles_max));
  end if;
  -- Migration 41 (Paul, 2 Dec 2026): the G-Squad Coordinator switches on sending to members
  -- at go-live. Anyone listed below may still STOP sending.
  if new.newsletter_live and not old.newsletter_live and not app.has_role('gsquad_coordinator') then
    raise exception 'Only the G-Squad Coordinator switches on sending to members (after the privacy notice is given)' using errcode = '42501';
  end if;
  if new.newsletter_live and not old.newsletter_live
     and exists (select 1 from public.people p
                 where p.church_id = new.church_id and p.email like '%@g-squad.example') then
    raise exception 'Remove the sample data before switching on sending to members' using errcode = '23514';
  end if;
  if new.newsletter_live and not old.newsletter_live
     and exists (select 1 from public.role_assignments ra
                 where ra.church_id = new.church_id and ra.is_active
                   and ra.role in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')
                 group by ra.user_id having count(distinct ra.role) > new.senior_roles_max) then  -- Migration 86: the church's limit
    raise exception 'Someone still holds % of Resident Pastor, G-Squad Coordinator and Operations Lead. End one on Leaders before switching on sending to members',
      case new.senior_roles_max when 1 then 'two' else 'more than ' || new.senior_roles_max end
      using errcode = '23514';
  end if;
  -- Review 107 J01: the Coordinator can't lift this check on themselves by raising the limit.
  if new.newsletter_live and not old.newsletter_live
     and exists (select 1 from public.role_assignments ra
                 where ra.user_id = (select auth.uid()) and ra.is_active
                   and ra.role in ('resident_pastor', 'operations_lead')) then
    raise exception 'You also hold Resident Pastor or Operations Lead. Whoever starts sending to members holds only the G-Squad Coordinator senior role: end the other one first'
      using errcode = '42501';
  end if;
  if not new.newsletter_live and old.newsletter_live
     and not app.has_any_role(array['resident_pastor','gsquad_coordinator','operations_lead']::public.app_role[]) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  if not app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])
     and (to_jsonb(new) - array['purpose_heads_read_pastoral','newsletter_live','updated_at'])
         <> (to_jsonb(old) - array['purpose_heads_read_pastoral','newsletter_live','updated_at']) then
    raise exception 'Only the Operations Lead or G-Squad Coordinator changes the other settings' using errcode = '42501';
  end if;
  if new.newsletter_send_hour is distinct from old.newsletter_send_hour
     and not app.has_role('gsquad_coordinator')
     and exists (select 1 from public.newsletter_issues i
                 where i.church_id = new.church_id and i.status = 'approved' and i.send_now_at is null
                   and i.send_on is not null
                   and i.pastor_approved_at > ((i.send_on::timestamp + make_interval(hours => old.newsletter_send_hour)) at time zone 'Europe/London')) then
    raise exception 'An issue is waiting for the G-Squad Coordinator''s Send now. Only the Coordinator can change the send time until then'
      using errcode = '42501';
  end if;
  if new.newsletter_test_recipients is distinct from old.newsletter_test_recipients
     and exists (select 1 from unnest(new.newsletter_test_recipients) t(addr) where not app.is_leader_email(new.church_id, t.addr)) then
    raise exception 'Test addresses must be the sign-in addresses of leaders in the app' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.church_settings_guard() from public, anon, authenticated;

-- 4. Attendance restore: two approvals from two people (migration 53's function, one check added)
create or replace function public.decide_attendance_restore(p_id uuid, p_approve boolean)
returns text
language plpgsql volatile security definer set search_path = ''
as $$
declare
  rq public.attendance_restore_requests;
  v_me uuid := (select auth.uid());
  v_rp boolean := app.has_role('resident_pastor');
  v_ops boolean := app.has_role('operations_lead');
  n int;
begin
  if p_approve is null then raise exception 'Say whether it is approved' using errcode = '22023'; end if;
  select * into rq from public.attendance_restore_requests
   where id = p_id and church_id = app.current_church_id() for update;
  if not found then raise exception 'Restore request not found' using errcode = 'P0002'; end if;
  if not (v_rp or v_ops) then
    raise exception 'Only the Resident Pastor or Operations Lead decides a restore' using errcode = '42501';
  end if;
  if rq.status <> 'pending' then raise exception 'This request is no longer waiting' using errcode = '22023'; end if;
  if rq.created_at < now() - interval '7 days' then
    update public.attendance_restore_requests set status = 'expired', rows = '[]' where id = p_id;
    return 'expired';
  end if;
  if not p_approve then
    update public.attendance_restore_requests set status = 'declined', decided_by = v_me, decided_at = now(), rows = '[]' where id = p_id;
    perform app.write_leader_notice(rq.church_id, a, 'restore_declined', rq.requested_by, jsonb_build_object('request', p_id))
      from unnest(array['resident_pastor','operations_lead']::public.app_role[]) a;
    return 'declined';
  end if;
  -- Migration 86 (review 107 J02): two approvals means two people, also when one leader holds
  -- both Resident Pastor and Operations Lead.
  if v_me in (rq.rp_approved_by, rq.ops_approved_by) then
    raise exception 'You have already approved this request. Someone else gives the second approval' using errcode = '22023';
  end if;
  if v_rp and rq.rp_approved_by is null then
    if rq.requested_by = v_me then
      raise exception 'Someone else approves your own request' using errcode = '42501';
    end if;
    update public.attendance_restore_requests set rp_approved_by = v_me, rp_approved_at = now() where id = p_id;
  elsif v_ops and rq.ops_approved_by is null then
    update public.attendance_restore_requests set ops_approved_by = v_me, ops_approved_at = now() where id = p_id;
  else
    raise exception 'You have already approved this request' using errcode = '22023';
  end if;
  select * into rq from public.attendance_restore_requests where id = p_id;
  if rq.rp_approved_by is not null and rq.ops_approved_by is not null then
    n := app.apply_attendance_restore(p_id);
    perform app.write_leader_notice(rq.church_id, a, 'restore_applied', rq.requested_by,
                                    jsonb_build_object('request', p_id, 'rows', n))
      from unnest(array['resident_pastor','operations_lead']::public.app_role[]) a;
    return 'applied';
  end if;
  return 'approved';
end $$;
revoke all on function public.decide_attendance_restore(uuid, boolean) from public, anon;
grant execute on function public.decide_attendance_restore(uuid, boolean) to authenticated;
