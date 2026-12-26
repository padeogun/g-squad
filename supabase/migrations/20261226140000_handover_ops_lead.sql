-- -------------------------------------------------------------------------------------
-- Migration 85 (Paul, 26 Dec 2026): at the go-live hand-over, the Operations Lead (the
-- Deputy Resident Pastor) passes to the leader the Resident Pastor has named.
--
-- Paul chose "Pastor Tosin names him now": during the set-up window the Resident Pastor
-- names who becomes Operations Lead at hand-over. The screen offers, ready chosen, the leader
-- who holds the church's "Deputy Resident Pastor" team label (Babatunde Adegbite today), and
-- the Resident Pastor may pick someone else or clear the choice. When the G-Squad
-- Coordinator presses Hand over, the role moves in the same transaction: the current
-- Operations Lead's role ends and the named leader's begins, before anyone is told.
--
-- Why the Resident Pastor names it: rule U01 (migration 55, review 58) says only the Resident
-- Pastor appoints or removes the Operations Lead, so the Coordinator never appoints the
-- approver of their own requests. The switch itself is a system change inside run_handover
-- (U01's trigger lets the system through), but it only ever carries out the Resident
-- Pastor's recorded choice.
--
-- The "Deputy Resident Pastor" team label is not moved: it is a team place, kept by whoever
-- holds it (today the same person). Nothing else about hand-over changes.
-- -------------------------------------------------------------------------------------

-- 1. The Resident Pastor's choice (one per church) ------------------------------------------
create table public.handover_ops_lead (
  church_id   uuid primary key references public.churches(id) on delete cascade,
  user_id     uuid not null,
  named_by    uuid not null,
  named_at    timestamptz not null default now(),
  -- SECURITY REVIEW 105 H01: the sign-in address of the account as the Resident Pastor saw it
  -- when naming. If it changes before hand-over, the hand-over refuses (someone else could
  -- otherwise swap in an address they control under the same name).
  named_email text not null,
  -- Set when the hand-over carried it out (kept as a record; nothing changes it after).
  applied_at  timestamptz,
  foreign key (church_id, user_id) references public.app_users(church_id, id) on delete cascade
);
comment on table public.handover_ops_lead is
  'Migration 85: who the Resident Pastor named to become Operations Lead at the go-live hand-over. Read and written through handover_ops_lead_state / set_handover_ops_lead only.';
-- No policies and no API grants: the two functions below are the only way in.
alter table public.handover_ops_lead enable row level security;
revoke all on public.handover_ops_lead from public, anon, authenticated;

-- Who may become Operations Lead at hand-over (checked when named and again at hand-over):
-- an active account of this church, linked to an active, not anonymised member record (every
-- leader is a member, migration 53; review 105 H02), holding neither Resident Pastor nor
-- G-Squad Coordinator (migration 42; review 105 H06).
create or replace function app.can_be_next_ops_lead(p_church uuid, p_user uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.app_users u
    join public.people p on p.id = u.person_id and p.church_id = u.church_id
    where u.id = p_user and u.church_id = p_church and u.is_active
      and p.status = 'active' and p.anonymised_at is null)
  and not exists (select 1 from public.role_assignments ra
                  where ra.user_id = p_user and ra.is_active and ra.role in ('resident_pastor', 'gsquad_coordinator'))
$$;
revoke all on function app.can_be_next_ops_lead(uuid, uuid) from public, anon, authenticated;

-- Why a saved choice can no longer be carried out (null when it can). Review 105 H01/H03/H04:
-- the hand-over refuses rather than silently skipping, so the Resident Pastor's decision is
-- never dropped without anyone knowing.
create or replace function app.next_ops_lead_problem(p_church uuid) returns text
language sql stable security definer set search_path = ''
as $$
  select case
    when h.church_id is null or h.applied_at is not null then null
    when not app.can_be_next_ops_lead(p_church, h.user_id) then
      'The leader the Resident Pastor named for Operations Lead can no longer take the role'
    when (select lower(a.email) from auth.users a where a.id = h.user_id) is distinct from h.named_email then
      'The sign-in address of the leader named for Operations Lead has changed since the Resident Pastor chose them'
    when not exists (select 1 from public.role_assignments ra join public.app_users u on u.id = ra.user_id and u.is_active
                     where ra.user_id = h.named_by and ra.is_active and ra.role = 'resident_pastor') then
      'The Resident Pastor who named the next Operations Lead is no longer in post'
  end
  from (select 1) one left join public.handover_ops_lead h on h.church_id = p_church
$$;
revoke all on function app.next_ops_lead_problem(uuid) from public, anon, authenticated;

-- The leader the screen offers first: an active account whose member record holds the
-- church's "Deputy Resident Pastor" team label (a current place) who could take the role.
create or replace function app.suggested_ops_lead(p_church uuid) returns uuid
language sql stable security definer set search_path = ''
as $$
  select u.id
  from public.app_users u
  join public.unit_memberships m on m.person_id = u.person_id and m.church_id = u.church_id
  join public.church_roles r on r.id = m.church_role_id
  where u.church_id = p_church and u.is_active
    and m.status = 'active' and m.ended_on is null
    and r.church_id = p_church and r.role_kind = 'leadership'
    and lower(btrim(r.name)) = 'deputy resident pastor'
    and app.can_be_next_ops_lead(p_church, u.id)
  order by m.joined_on, u.created_at
  limit 1
$$;
revoke all on function app.suggested_ops_lead(uuid) from public, anon, authenticated;

-- 2. What the screens show ---------------------------------------------------------------
-- The Resident Pastor (who chooses), the Coordinator (who hands over) and the Operations Lead
-- (whose role it is) see it; anyone else gets no row. Names only, no contact details.
create or replace function public.handover_ops_lead_state()
returns table (
  in_setup boolean,
  can_name boolean,
  named_user_id uuid,
  named_name text,
  named_by_name text,
  named_at timestamptz,
  applied_at timestamptz,
  suggested_user_id uuid,
  suggested_name text,
  current_names text[],
  -- Review 105 H01: the Resident Pastor (only) sees the sign-in addresses, to be sure who
  -- they are choosing; and whether another active leader has the same name.
  named_email text,
  suggested_email text,
  duplicate_names text[],
  -- Review 105 H03: why the saved choice can't be carried out now (null when it can).
  problem text
)
language plpgsql stable security definer set search_path = ''
as $fn$
declare
  v_church uuid := app.current_church_id();
  h public.handover_ops_lead;
  v_suggested uuid;
  -- Review 105 H07: in a Super-Admin view (read-only) nobody is offered the choice.
  v_rp boolean := app.has_role('resident_pastor') and current_setting('gsquad.support_view', true) is null;
begin
  if v_church is null
     or not app.has_any_role(array['resident_pastor', 'gsquad_coordinator', 'operations_lead']::public.app_role[]) then
    return;
  end if;
  select * into h from public.handover_ops_lead where church_id = v_church;
  v_suggested := app.suggested_ops_lead(v_church);
  return query
  select app.in_setup_window(v_church),
         app.in_setup_window(v_church) and v_rp,
         h.user_id,
         (select u.display_name from public.app_users u where u.id = h.user_id),
         (select u.display_name from public.app_users u where u.id = h.named_by),
         h.named_at,
         h.applied_at,
         v_suggested,
         (select u.display_name from public.app_users u where u.id = v_suggested),
         coalesce((select array_agg(u.display_name order by u.display_name)
                   from public.role_assignments ra join public.app_users u on u.id = ra.user_id
                   where ra.church_id = v_church and ra.is_active and ra.role = 'operations_lead'), '{}'),
         case when v_rp then (select a.email::text from auth.users a where a.id = h.user_id) end,
         case when v_rp then (select a.email::text from auth.users a where a.id = v_suggested) end,
         coalesce((select array_agg(d.n) from (select lower(btrim(u.display_name)) n from public.app_users u
                    where u.church_id = v_church and u.is_active group by 1 having count(*) > 1) d), '{}'),
         app.next_ops_lead_problem(v_church);
end $fn$;
revoke all on function public.handover_ops_lead_state() from public, anon;
grant execute on function public.handover_ops_lead_state() to authenticated;

-- 3. The Resident Pastor names (or clears) the next Operations Lead -----------------------
create or replace function public.set_handover_ops_lead(p_user uuid) returns void
language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  v_church uuid := app.current_church_id();
  v_me uuid := (select auth.uid());
begin
  -- U01: the Deputy Resident Pastor is the Resident Pastor's appointment. A real, active
  -- Resident Pastor role only (has_role reads the signed-in leader's own roles).
  if v_church is null or not app.has_role('resident_pastor') then
    raise exception 'Only the Resident Pastor names the Operations Lead (Deputy Resident Pastor)' using errcode = '42501';
  end if;
  -- Only while the set-up is waiting to be handed over; afterwards roles are given as usual.
  if not app.in_setup_window(v_church) then
    raise exception 'This is only for the go-live hand-over, which is not waiting now' using errcode = '22023';
  end if;
  -- One at a time with the hand-over itself (same lock as the data controls).
  perform pg_advisory_xact_lock(hashtextextended('gsquad-data-controls:' || v_church::text, 0));
  if not app.in_setup_window(v_church) then
    raise exception 'This is only for the go-live hand-over, which is not waiting now' using errcode = '22023';
  end if;

  if p_user is null then
    delete from public.handover_ops_lead where church_id = v_church;
    insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
    values (v_church, v_me, 'handover_ops_lead_cleared', 'handover_ops_lead', v_church, '{}'::jsonb);
    return;
  end if;

  if not exists (select 1 from public.app_users u where u.id = p_user and u.church_id = v_church and u.is_active) then
    raise exception 'Choose an active leader of this church' using errcode = '22023';
  end if;
  -- Review 105 H02: every leader is a member (an active member record).
  if not exists (select 1 from public.app_users u join public.people p on p.id = u.person_id and p.church_id = u.church_id
                 where u.id = p_user and p.status = 'active' and p.anonymised_at is null) then
    raise exception 'Link this leader to an active member record first' using errcode = '22023';
  end if;
  -- The Resident Pastor cannot be their own deputy (two of the three senior roles, migration 42).
  if p_user = v_me or exists (select 1 from public.role_assignments ra
                              where ra.user_id = p_user and ra.is_active and ra.role = 'resident_pastor') then
    raise exception 'The Resident Pastor cannot also be the Operations Lead' using errcode = '22023';
  end if;
  -- The G-Squad Coordinator neither (migration 42: nobody holds two senior roles; and the
  -- Operations Lead approves the Coordinator's requests).
  if exists (select 1 from public.role_assignments ra
             where ra.user_id = p_user and ra.is_active and ra.role = 'gsquad_coordinator') then
    raise exception 'The G-Squad Coordinator cannot also be the Operations Lead: choose someone else' using errcode = '22023';
  end if;

  insert into public.handover_ops_lead (church_id, user_id, named_by, named_at, named_email)
  values (v_church, p_user, v_me, now(), (select lower(a.email) from auth.users a where a.id = p_user))
  on conflict (church_id) do update set user_id = excluded.user_id, named_by = excluded.named_by,
                                        named_at = excluded.named_at, named_email = excluded.named_email, applied_at = null;
  -- Ids only, never names.
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (v_church, v_me, 'handover_ops_lead_named', 'handover_ops_lead', v_church,
          jsonb_build_object('user_id', p_user));
end $fn$;
revoke all on function public.set_handover_ops_lead(uuid) from public, anon;
grant execute on function public.set_handover_ops_lead(uuid) to authenticated;

-- 4. Hand over carries it out (migration 72's function; changes marked "Migration 85") -----
create or replace function public.run_handover(p_actor uuid, p_phrase text, p_limit integer default 20)
returns table (user_id uuid, held_total bigint)
language plpgsql security definer set search_path = ''
as $fn$
declare
  v_church uuid;
  v_settings public.church_settings;
  v_budget integer;
  v_total bigint;
  v_next public.handover_ops_lead;
  v_from uuid[];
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

    -- Migration 85: the Operations Lead the Resident Pastor named takes over now, before the
    -- notices below (so the new Operations Lead is the one told). Checked again here, since
    -- accounts and roles may have changed since it was named.
    select * into v_next from public.handover_ops_lead h where h.church_id = v_church and h.applied_at is null;
    if found then
      -- Review 105 H05: hold the account so no role is given to it meanwhile.
      perform 1 from public.app_users u where u.id = v_next.user_id for no key update;
      -- Review 105 H03: if the choice no longer fits, the whole hand-over stops with the reason,
      -- so the Resident Pastor chooses again (or clears it) rather than it passing unnoticed.
      if app.next_ops_lead_problem(v_church) is not null then
        raise exception '%: ask them to choose again on the Leaders page, then hand over', app.next_ops_lead_problem(v_church)
          using errcode = '22023';
      end if;
      select coalesce(array_agg(ra.user_id), '{}') into v_from
      from public.role_assignments ra
      where ra.church_id = v_church and ra.is_active and ra.role = 'operations_lead' and ra.user_id <> v_next.user_id;
      -- End the current role first (one Operations Lead at a time, migration 56).
      update public.role_assignments ra set is_active = false
       where ra.church_id = v_church and ra.is_active and ra.role = 'operations_lead' and ra.user_id <> v_next.user_id;
      if not exists (select 1 from public.role_assignments ra
                     where ra.user_id = v_next.user_id and ra.is_active and ra.role = 'operations_lead') then
        insert into public.role_assignments (church_id, user_id, role) values (v_church, v_next.user_id, 'operations_lead');
      end if;
      update public.handover_ops_lead h set applied_at = now() where h.church_id = v_church;
      insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
      values (v_church, p_actor, 'handover_ops_lead_applied', 'handover_ops_lead', v_church,
              jsonb_build_object('user_id', v_next.user_id, 'named_by', v_next.named_by, 'from', to_jsonb(v_from)));
    end if;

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

-- 5. The Leaders page reads the state in a support view too (names only, read-only) ------
create or replace function app.support_view_allowed_paths() returns text[]
language sql immutable set search_path = ''
as $$
  select array[
    '/rpc/absence_counts', '/rpc/absence_proxy_options', '/rpc/budget_alerts', '/rpc/can_change_signin_email',
    '/rpc/capacity_calendar', '/rpc/church_dashboard', '/rpc/combined_senior_roles', '/rpc/data_controls_status',
    '/rpc/event_attendance_candidates', '/rpc/fair_share', '/rpc/focus_areas_summary', '/rpc/goals_i_decide',
    '/rpc/goals_overview', '/rpc/grid_segment_leaders', '/rpc/leaders_carrying_too_much', '/rpc/maturity_report',
    '/rpc/my_acting_for', '/rpc/newsletter_issue_stats', '/rpc/newsletter_recipient_count', '/rpc/pending_invitations',
    '/rpc/programme_report_figures', '/rpc/project_money', '/rpc/project_readiness', '/rpc/rota_candidates',
    '/rpc/run_of_show_rights', '/rpc/serving_approvals', '/rpc/setup_status', '/rpc/support_people',
    '/rpc/team_engagement', '/rpc/unit_dashboard', '/rpc/unlinked_leaders', '/rpc/values_in_action_counts',
    '/rpc/volunteer_shortfalls',
    -- Migration 85
    '/rpc/handover_ops_lead_state'
  ]
$$;
revoke all on function app.support_view_allowed_paths() from public, anon;
grant execute on function app.support_view_allowed_paths() to authenticated;
