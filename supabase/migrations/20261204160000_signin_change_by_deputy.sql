-- -------------------------------------------------------------------------------------
-- Migration 55 (Paul, 4 Dec 2026): another leader's sign-in email change, asked for by the
-- G-Squad Coordinator, is approved by the Deputy Resident Pastor (the Operations Lead), not
-- the Resident Pastor. The Resident Pastor is told when it is asked for and when it is
-- approved and sent. The Operations Lead never approves a change to their own sign-in (a
-- senior leader's is never changed this way anyway) or one they asked for.
-- The four functions are re-created from migration 54; changes are marked "Migration 55".
--
-- Security review 58 (fixed before first applied; Paul's decisions, 4 Dec 2026):
--   U01 only the Resident Pastor appoints or removes the Operations Lead (Deputy Resident
--       Pastor), so the Coordinator cannot appoint an approver for their own requests.
--   U03 with "Secure email change" on, no admin link is sent any more: once approved, the
--       leader is emailed at their CURRENT address and asked to make the change themselves
--       on My profile, where Supabase confirms both addresses. Nobody changes a leader's
--       sign-in without them.
--   U02 "approved and sent" is recorded only for a request that was being sent.
--   U04 the Resident Pastor may also decline (a veto).
--   U05 a request given back keeps no approver; the screen never offers Approve to the asker.
-- -------------------------------------------------------------------------------------

-- U01: the Deputy Resident Pastor is the Resident Pastor's appointment.
create or replace function app.ops_lead_by_rp() returns trigger
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if app.is_system() then return coalesce(new, old); end if;
  if ((tg_op <> 'DELETE' and new.role = 'operations_lead') or (tg_op <> 'INSERT' and old.role = 'operations_lead'))
     and not app.has_role('resident_pastor') then
    raise exception 'Only the Resident Pastor appoints or removes the Operations Lead (Deputy Resident Pastor)' using errcode = '42501';
  end if;
  return coalesce(new, old);
end $$;
revoke all on function app.ops_lead_by_rp() from public, anon, authenticated;
-- Fires after role_assignment_guard and the senior-role checks (name order).
drop trigger if exists z0_ops_lead_by_rp on public.role_assignments;
create trigger z0_ops_lead_by_rp before insert or update or delete on public.role_assignments
  for each row execute function app.ops_lead_by_rp();

create or replace function public.request_signin_email_change(p_user uuid, p_email text) returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare v_id uuid; v_email text := lower(btrim(coalesce(p_email, '')));
begin
  if not public.can_change_signin_email(p_user) then
    raise exception 'Only the G-Squad Coordinator asks to change another leader''s sign-in email, and never a senior leader''s' using errcode = '42501';
  end if;
  -- T07: at most two asks for one leader in seven days.
  if (select count(*) from public.signin_email_requests where user_id = p_user and created_at > now() - interval '7 days') >= 2 then
    raise exception 'Their sign-in email has been asked to change twice this week already' using errcode = '22023';
  end if;
  insert into public.signin_email_requests (church_id, user_id, new_email, requested_by)
  values (app.current_church_id(), p_user, v_email, (select auth.uid()))
  returning id into v_id;
  -- Migration 55: the Deputy Resident Pastor (Operations Lead) approves; the Resident Pastor is told.
  perform app.write_leader_notice(app.current_church_id(), a, 'signin_email_requested', p_user,
                                  jsonb_build_object('request', v_id))
    from unnest(array['operations_lead','resident_pastor']::public.app_role[]) a;
  return v_id;
exception when unique_violation then
  raise exception 'A change of their sign-in email is already waiting' using errcode = '23505';
end $$;

create or replace function public.claim_signin_email_change(p_id uuid)
returns table (user_id uuid, new_email text)
language plpgsql volatile security definer set search_path = ''
as $$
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
             and ra.role in ('resident_pastor','gsquad_coordinator','operations_lead','pastoral_lead','teci_coordinator')) then
    update public.signin_email_requests set status = 'declined', new_email = null, decided_by = (select auth.uid()), decided_at = now() where id = p_id;
    raise exception 'They now hold a senior role: they change their own sign-in email' using errcode = '42501';
  end if;
  update public.signin_email_requests set status = 'sending', decided_by = (select auth.uid()), decided_at = now() where id = p_id;
  return query select rq.user_id, rq.new_email;
end $$;

create or replace function public.finish_signin_email_change(p_id uuid, p_sent boolean) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app.has_role('operations_lead') then raise exception 'Not allowed' using errcode = '42501'; end if;
  update public.signin_email_requests
     set status = case when p_sent then 'sent' else 'pending' end,
         new_email = case when p_sent then null else new_email end,
         -- U05: a request given back keeps no approver.
         decided_by = case when p_sent then decided_by end,
         decided_at = case when p_sent then decided_at end
   where id = p_id and church_id = app.current_church_id() and status = 'sending';
  -- U02: nothing is recorded or told unless this request was being sent.
  if not found then raise exception 'This request is not being sent' using errcode = '22023'; end if;
  if p_sent then
    perform app.audit('signin_email_change_sent', 'app_users', (select user_id from public.signin_email_requests where id = p_id));
    -- Migration 55: the Resident Pastor is told it was approved and the leader asked.
    perform app.write_leader_notice(app.current_church_id(), 'resident_pastor', 'signin_email_changed',
                                    (select user_id from public.signin_email_requests where id = p_id),
                                    jsonb_build_object('request', p_id));
  end if;
end $$;

create or replace function public.decline_signin_email_change(p_id uuid) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  -- U04: the Resident Pastor may decline too (a veto); only the Deputy approves.
  if not app.has_any_role(array['operations_lead','resident_pastor']::public.app_role[]) then
    raise exception 'The Deputy Resident Pastor or the Resident Pastor declines sign-in email changes' using errcode = '42501';
  end if;
  update public.signin_email_requests set status = 'declined', new_email = null, decided_by = (select auth.uid()), decided_at = now()
   where id = p_id and church_id = app.current_church_id() and status = 'pending';
  if not found then raise exception 'This request is no longer waiting' using errcode = '22023'; end if;
end $$;

-- The approver (Operations Lead), the Resident Pastor and the Coordinator see the requests
-- (never the new address).
drop policy if exists signin_email_requests_read on public.signin_email_requests;
create policy signin_email_requests_read on public.signin_email_requests for select to authenticated
  using (church_id = (select app.current_church_id())
         and app.has_any_role(array['operations_lead','resident_pastor','gsquad_coordinator']::public.app_role[]));
