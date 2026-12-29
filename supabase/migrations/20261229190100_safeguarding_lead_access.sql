-- =====================================================================================
-- G-Squad Planner: 92. What the Safeguarding Lead may do (Paul, 29 Dec 2026)
--
-- "Add a Safeguarding role that can be assigned to the relevant leader." The Safeguarding
-- Lead reads the safeguarding notes on every event plan of their church, through the same
-- logged function as everyone else. They do NOT write them, and the role opens no pastoral
-- notes, faith details, check-ins or member records.
--
-- Because it opens restricted notes church-wide it is a senior role, like the Pastoral Lead:
-- given and removed by the Resident Pastor or G-Squad Coordinator only, and its holder's
-- account and sign-in email are protected in the same way (sections 2 to 4). More than one
-- leader may hold it (for example a deputy). Nobody is given it here.
--
-- Their time off is decided by the G-Squad Coordinator, unless another role they hold says
-- otherwise (app.absence_route, unchanged). Someone covering for them does not get the notes.
--
-- Each function below is the current one with only the new role added.
-- =====================================================================================

-- 1. Who reads the notes.
create or replace function app.can_see_safeguarding(p_project uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.projects p
    where p.id = p_project and p.church_id = app.current_church_id()
      and (app.can_manage_project(p.id)
           or app.is_project_approver(p.level, p.unit_id)
           or app.has_any_role(array['resident_pastor','pastoral_lead','safeguarding_lead']::public.app_role[])))
$function$;

-- 2. Who gives and removes the role.
create or replace function app.role_assignment_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_me uuid := (select auth.uid());
  v_restricted public.app_role[] := array['resident_pastor','gsquad_coordinator','teci_coordinator','pastoral_lead','safeguarding_lead']::public.app_role[];
begin
  -- Service role / SQL editor / scheduled jobs: not limited (bootstrapping the first admin).
  if app.is_system() then return coalesce(new, old); end if;

  -- Purpose Heads count as senior while they may read pastoral notes (church setting).
  if exists (select 1 from public.church_settings s
             where s.church_id = coalesce(new.church_id, old.church_id) and s.purpose_heads_read_pastoral) then
    v_restricted := v_restricted || 'purpose_head'::public.app_role;
  end if;

  -- Nobody creates, changes or removes their own role assignments.
  if (tg_op <> 'DELETE' and new.user_id = v_me) or (tg_op <> 'INSERT' and old.user_id = v_me) then
    raise exception 'You cannot change your own role assignments' using errcode = '42501';
  end if;

  -- Safeguard: the Resident Pastor role is the Resident Pastor's alone to give or remove.
  if ((tg_op <> 'DELETE' and new.role = 'resident_pastor') or (tg_op <> 'INSERT' and old.role = 'resident_pastor'))
     and not app.has_role('resident_pastor') then
    raise exception 'Only the Resident Pastor can assign or remove the Resident Pastor role' using errcode = '42501';
  end if;

  -- Other senior roles: Resident Pastor or G-Squad Coordinator.
  if ((tg_op <> 'DELETE' and new.role = any (v_restricted)) or (tg_op <> 'INSERT' and old.role = any (v_restricted)))
     and not app.has_any_role(array['resident_pastor','gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Resident Pastor or G-Squad Coordinator can assign or remove this role' using errcode = '42501';
  end if;

  -- The Operations Lead role: Resident Pastor, an Operations Lead, or the G-Squad Coordinator.
  if ((tg_op <> 'DELETE' and new.role = 'operations_lead') or (tg_op <> 'INSERT' and old.role = 'operations_lead'))
     and not app.has_any_role(array['resident_pastor','operations_lead','gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Resident Pastor, an Operations Lead or the G-Squad Coordinator can assign or remove the Operations Lead role'
      using errcode = '42501';
  end if;

  return coalesce(new, old);
end $function$;

-- 3. Who switches the holder's account off or on.
create or replace function app.app_user_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_me uuid := (select auth.uid());
  v_protected boolean;
  v_is_rp boolean;
  v_senior public.app_role[] := array['resident_pastor','gsquad_coordinator','teci_coordinator',
                                      'pastoral_lead','safeguarding_lead','operations_lead']::public.app_role[];
begin
  if app.is_system() then return coalesce(new, old); end if;

  -- The account's church and id never change (they tie it to Supabase Auth and its data).
  if tg_op = 'UPDATE' and (new.id <> old.id or new.church_id <> old.church_id) then
    raise exception 'An account''s id and church cannot be changed' using errcode = '42501';
  end if;

  -- K04: your own link to a G-Squad record is set by another admin.
  if tg_op = 'UPDATE' and old.id = v_me and new.person_id is distinct from old.person_id then
    raise exception 'You cannot change the G-Squad record linked to your own account' using errcode = '42501';
  end if;

  -- Only switching off, switching on (K02) and deleting are protected; renames are not.
  if tg_op = 'UPDATE' and new.is_active = old.is_active then
    return new;
  end if;

  -- Nobody switches their own account off or on, or deletes it (ask another admin).
  if old.id = v_me then
    raise exception 'You cannot switch your own account off or on' using errcode = '42501';
  end if;

  -- K03: Purpose Heads are senior while they may read pastoral notes.
  if exists (select 1 from public.church_settings s
             where s.church_id = old.church_id and s.purpose_heads_read_pastoral) then
    v_senior := v_senior || 'purpose_head'::public.app_role;
  end if;

  -- Does the account hold a senior role, and is it a Resident Pastor's (still on its role rows)?
  select exists (select 1 from public.role_assignments ra
                 where ra.user_id = old.id and ra.is_active and ra.role = any (v_senior)),
         exists (select 1 from public.role_assignments ra
                 where ra.user_id = old.id and ra.is_active and ra.role = 'resident_pastor')
    into v_protected, v_is_rp;

  if v_is_rp and not app.has_role('resident_pastor') then
    raise exception 'Only the Resident Pastor can switch this account off or on' using errcode = '42501';
  end if;
  if v_protected and not app.has_any_role(array['resident_pastor','gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Resident Pastor or G-Squad Coordinator can switch this account off or on' using errcode = '42501';
  end if;
  return coalesce(new, old);
end $function$;

-- 4. The holder changes their own sign-in email: whoever controls the address controls the
-- account, and so the notes.
create or replace function public.can_change_signin_email(p_user uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select app.has_role('gsquad_coordinator')
     and p_user <> (select auth.uid())
     and exists (select 1 from public.app_users u where u.id = p_user and u.church_id = app.current_church_id())
     and not exists (select 1 from public.role_assignments ra where ra.user_id = p_user and ra.is_active
                     and ra.role in ('resident_pastor','gsquad_coordinator','operations_lead','pastoral_lead','safeguarding_lead','teci_coordinator'))
$function$;

create or replace function public.claim_signin_email_change(p_id uuid)
 RETURNS TABLE(user_id uuid, new_email text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rq public.signin_email_requests;
begin
  -- Migration 55: the Deputy Resident Pastor (Operations Lead) approves.
  if not app.has_role('operations_lead') then
    raise exception 'The Deputy Resident Pastor (Operations Lead) approves sign-in email changes' using errcode = '42501';
  end if;
  select * into rq from public.signin_email_requests where id = p_id and church_id = app.current_church_id() for update;
  if not found or rq.status <> 'pending' then raise exception 'This request is no longer waiting' using errcode = '22023'; end if;
  if rq.user_id = (select auth.uid()) or rq.requested_by = (select auth.uid()) then
    raise exception 'Someone else approves this' using errcode = '42501';
  end if;
  if rq.created_at < now() - interval '7 days' then
    update public.signin_email_requests set status = 'expired', new_email = null where id = p_id;
    raise exception 'This request has lapsed (7 days)' using errcode = '22023';
  end if;
  if exists (select 1 from public.role_assignments ra where ra.user_id = rq.user_id and ra.is_active
             and ra.role in ('resident_pastor','gsquad_coordinator','operations_lead','pastoral_lead','safeguarding_lead','teci_coordinator')) then
    update public.signin_email_requests set status = 'declined', new_email = null, decided_by = (select auth.uid()), decided_at = now() where id = p_id;
    raise exception 'They now hold a senior role: they change their own sign-in email' using errcode = '42501';
  end if;
  update public.signin_email_requests set status = 'sending', decided_by = (select auth.uid()), decided_at = now() where id = p_id;
  return query select rq.user_id, rq.new_email;
end $function$;
