-- -------------------------------------------------------------------------------------
-- Migration 69: the Network Pastor decides what the interim cannot, while a church has no
-- Resident Pastor (Paul, 9 Dec 2026: "Network Pastor decides them").
--
-- Migration 68 made the Operations Lead interim, but the Operations Lead keeps church goals,
-- manages every project and edits every Sunday run of show, so approving those would be
-- approving their own work. Until the network appoints a new Resident Pastor, the Network
-- Pastor (two-step sign-in) decides, for a church in their own network with no Resident
-- Pastor in post:
--   * church and team goals waiting for the Resident Pastor (approve, or send back with a note)
--   * goal-based projects that are submitted (approve, or send back with a note)
--   * the Sunday run of show once finalised (approve)
--   * leaders' time off that the Resident Pastor would decide (approve, or decline saying why)
--
-- How (why this design): the Network Pastor has no church sign-in, so every church check
-- refuses them. Rather than copy each decision's business rules (R6, R14, R15, R16, the time
-- off route, emails), public.network_decide() opens a "network acting" context for ONE church
-- for the rest of its own transaction, then makes the same update a Resident Pastor would.
-- In that context:
--   * app.current_church_id() is that church (only for a Network Pastor, only for a church
--     in their network with no Resident Pastor, only while the setting is on);
--   * app.acting_assignments() gives the Resident Pastor's role, so the existing triggers
--     run every check exactly as for a proxy, and log the decision as acting.
-- The setting is transaction-local (set_config(..., true)), is set only inside
-- network_decide (set_config is not reachable through the API, as gsquad.serving_decision
-- in migration 50), and is cleared before network_decide returns. Reads are unchanged: the
-- Network Pastor sees only the short list from network_waiting_decisions() (titles, dates,
-- leaders' names), never notes, faith details or safeguarding notes.
--
-- Security review 81 changes (built in before this migration was first applied):
--   Q01/Q02 network acting is only for a network-only sign-in: a Network Pastor who also has
--           a church sign-in decides nothing this way (their home roles would count).
--   Q01     time off only on the Resident Pastor's route.
--   Q03     a goal is approved when submitted (or a church goal in draft) and sent back only
--           when submitted; Q04 a Sunday run of show only when finalised.
--   Q07     goal-based projects with safeguarding notes are not listed (acting cannot approve them).
-- -------------------------------------------------------------------------------------

-- The church the caller is deciding for as Network Pastor, or null. Cheap when the setting
-- is off (every RLS check reaches this through app.current_church_id()).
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
            -- Review 81 Q01/Q02: never for a sign-in that is also a church sign-in. Church role
            -- checks (app.has_role and the rest) do not look at the church, so home roles would
            -- count in the other church; and no one decides for their own church this way.
            and not exists (select 1 from public.app_users u where u.id = (select auth.uid()) and u.is_active))
  end
$$;

-- As migration 1, with the network acting church first (only while network_decide runs).
create or replace function app.current_church_id() returns uuid
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    app.network_acting_church(),
    (select u.church_id from public.app_users u where u.id = (select auth.uid()) and u.is_active))
$$;

-- As migration 68, plus the Resident Pastor's role for the Network Pastor in network acting.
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
  union all
  -- Migration 69: the Network Pastor, inside network_decide only.
  select 'resident_pastor'::public.app_role, null::uuid, null::uuid, null::uuid
  where app.network_acting_church() is not null
$$;

-- As migration 68, with network decisions marked.
create or replace function app.log_acting(p_table text, p_record uuid, p_what text) returns void
language sql volatile security definer set search_path = ''
as $$
  insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
  values (app.current_church_id(), (select auth.uid()), 'acting_decision', p_table, p_record,
          jsonb_build_object('decision', p_what,
            'for', (select coalesce(jsonb_agg(distinct x.for_user), '[]'::jsonb)
                    from app.acting_assignments() x where x.for_user is not null),
            'interim_resident_pastor', app.is_interim_resident_pastor(),
            'network_pastor', app.network_acting_church() is not null))
$$;

-- As migration 60 (time off), plus: the Network Pastor decides what would go to the Resident
-- Pastor, in network acting only.
create or replace function app.can_decide_absence(p_id uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  -- P02: never one's own, never time off naming the caller as proxy, and a proxy's acting
  -- rights do not decide time off. P10: not after it has ended.
  select coalesce((
    select a.user_id <> (select auth.uid())
       -- Migration 60: a Deputy's proxy now comes from their own team, which is usually their
       -- Team Lead, who also decides their time off. That one case is allowed: the Team Lead
       -- gains nothing by covering (a Deputy's decisions are a part of their own).
       -- SECURITY REVIEW 68 (Y04): only the Deputy's own Team Lead, not any other decider.
       and (a.proxy_user_id is distinct from (select auth.uid())
            or (a.approver_role = 'unit_lead' and exists (select 1 from unnest(a.approver_unit_ids) u where app.is_unit_lead_of(u))))
       and a.status = 'pending' and a.ends_on >= app.london_today() and (
         app.has_role('resident_pastor')
      -- Migration 51: the Operations Lead is the Deputy Resident Pastor, and decides what would
      -- go to the Resident Pastor while the Resident Pastor is away.
      -- Q09: never for another Operations Lead's time off.
      or (a.approver_role = 'resident_pastor' and app.has_role('operations_lead') and app.resident_pastor_away()
          and not exists (select 1 from public.role_assignments x where x.user_id = a.user_id and x.is_active and x.role = 'operations_lead'))
      -- Migration 69: the Network Pastor, for a church with no Resident Pastor.
      or (a.approver_role = 'resident_pastor' and app.network_acting_church() = a.church_id)
      or (a.approver_role = 'gsquad_coordinator' and app.has_role('gsquad_coordinator'))
      or (a.approver_role = 'purpose_head' and exists (select 1 from unnest(a.approver_purpose_ids) p where app.is_purpose_head_of(p)))
      or (a.approver_role = 'unit_lead' and exists (select 1 from unnest(a.approver_unit_ids) u where app.is_unit_lead_of(u)))
    )
    from public.absences a where a.id = p_id and a.church_id = app.current_church_id()), false)
$$;

-- What waits for the Network Pastor: churches in their network with no Resident Pastor.
-- Titles, dates and leaders' names only (Paul: names and roles for the network).
create or replace function public.network_waiting_decisions()
returns table (church_id uuid, church_name text, kind text, item_id uuid, title text, item_date date, leader_name text)
language sql stable security definer set search_path = ''
as $$
  with ch as (
    select c.id, c.name from public.churches c
    where app.has_network_role('network_pastor') and c.network_id = app.current_network_id()
      and not app.church_has_pastor(c.id))
  -- Church goals (draft or submitted) and team goals submitted.
  select ch.id, ch.name, 'goal', g.id, g.statement, null::date, null::text
  from ch join public.goals g on g.church_id = ch.id
  where (g.unit_id is null and g.status in ('draft', 'submitted')) or (g.unit_id is not null and g.status = 'submitted')
  union all
  -- Goal-based projects submitted for approval.
  select ch.id, ch.name, 'project', p.id, p.name, (p.starts_at at time zone 'Europe/London')::date, o.display_name
  from ch join public.projects p on p.church_id = ch.id and p.is_goal and p.status = 'submitted'
   and not exists (select 1 from public.event_safeguarding sg where sg.project_id = p.id and coalesce(btrim(sg.notes), '') <> '')
  left join public.app_users o on o.id = p.owner_user_id
  union all
  -- Sunday runs of show finalised and waiting for approval.
  select ch.id, ch.name, 'sunday', g.id, coalesce(g.theme, 'Sunday service'), g.service_date, null::text
  from ch join public.service_grids g on g.church_id = ch.id and g.is_sunday and g.status = 'finalised'
  union all
  -- Leaders' time off on the Resident Pastor's route.
  select ch.id, ch.name, 'time_off', a.id, 'Time off to ' || to_char(a.ends_on, 'DD Mon YYYY'), a.starts_on, u.display_name
  from ch join public.absences a on a.church_id = ch.id and a.status = 'pending'
                                and a.approver_role = 'resident_pastor' and a.ends_on >= app.london_today()
  join public.app_users u on u.id = a.user_id
  order by 2, 3, 6 nulls last
$$;

-- The Network Pastor decides one item. Every check of the normal path still runs (triggers
-- and decide_absence), with the Network Pastor acting as the church's Resident Pastor.
create or replace function public.network_decide(p_kind text, p_id uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid;
  v_note text := app.clean_note(p_note);
  v_n int;
begin
  if not app.has_network_role('network_pastor') then
    raise exception 'Only the Network Pastor decides for a church without a Resident Pastor' using errcode = '42501';
  end if;
  if p_approve is null then raise exception 'Say whether it is approved' using errcode = '22023'; end if;
  if char_length(v_note) > 500 then
    raise exception 'Keep the note to 500 characters or fewer' using errcode = '22023';
  end if;
  -- Which church the item belongs to (checked below through network_acting_church).
  v_church := case p_kind
    when 'goal'     then (select church_id from public.goals where id = p_id)
    when 'project'  then (select church_id from public.projects where id = p_id and is_goal)
    when 'sunday'   then (select church_id from public.service_grids where id = p_id and is_sunday)
    -- Q01: only time off on the Resident Pastor's route.
    when 'time_off' then (select church_id from public.absences where id = p_id and approver_role = 'resident_pastor')
  end;
  if v_church is null then raise exception 'Nothing to decide here' using errcode = 'P0002'; end if;

  -- Open network acting for this church, for this transaction only.
  perform set_config('gsquad.network_acting', v_church::text, true);
  if app.network_acting_church() is distinct from v_church then
    perform set_config('gsquad.network_acting', '', true);
    raise exception 'The Network Pastor decides only for a church in their network that has no Resident Pastor' using errcode = '42501';
  end if;

  if p_kind = 'time_off' then
    -- decide_absence checks the route (can_decide_absence), emails and logs.
    perform public.decide_absence(p_id, p_approve, v_note);
  elsif p_kind = 'sunday' then
    if not p_approve then
      perform set_config('gsquad.network_acting', '', true);
      raise exception 'A Sunday run of show is approved; changes go to the Operations Lead' using errcode = '22023';
    end if;
    update public.service_grids set status = 'approved' where id = p_id and status = 'finalised';   -- Q04
  elsif p_kind = 'project' then
    if not p_approve and v_note is null then
      perform set_config('gsquad.network_acting', '', true);
      raise exception 'Say why it is sent back' using errcode = '22023';
    end if;
    update public.projects
       set status = case when p_approve then 'approved'::public.project_status else 'draft'::public.project_status end,
           decision_note = case when p_approve then decision_note else v_note end
     where id = p_id and status = 'submitted';
  elsif p_kind = 'goal' then
    if not p_approve and v_note is null then
      perform set_config('gsquad.network_acting', '', true);
      raise exception 'Say why it is sent back' using errcode = '22023';
    end if;
    update public.goals
       set status = case when p_approve then 'approved'::public.goal_status else 'draft'::public.goal_status end,
           decision_note = case when p_approve then decision_note else v_note end
     -- Q03: approve a submitted goal (or a church goal in draft); send back only a submitted one.
     where id = p_id
       and (status = 'submitted' or (p_approve and status = 'draft' and unit_id is null));
  else
    perform set_config('gsquad.network_acting', '', true);
    raise exception 'Unknown kind of decision' using errcode = '22023';
  end if;
  get diagnostics v_n = row_count;

  -- Network audit (migration 65) as well as the church's own log (log_acting, in the triggers).
  perform app.network_audit(app.current_network_id(), 'network_decision', 'churches', v_church,
    jsonb_build_object('kind', p_kind, 'item', p_id, 'approved', p_approve, 'note_given', v_note is not null));
  perform set_config('gsquad.network_acting', '', true);
  if p_kind <> 'time_off' and v_n = 0 then
    raise exception 'This is no longer waiting for a decision' using errcode = '22023';
  end if;
end $$;

revoke all on function app.network_acting_church(), public.network_waiting_decisions(),
  public.network_decide(text, uuid, boolean, text) from public, anon;
grant execute on function app.network_acting_church(), public.network_waiting_decisions(),
  public.network_decide(text, uuid, boolean, text) to authenticated, service_role;
