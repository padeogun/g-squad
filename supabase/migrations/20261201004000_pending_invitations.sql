-- =====================================================================================
-- Migration 40: invitations not yet accepted (Paul's request of 1 Dec 2026).
--
-- Why: an invitation link works for one hour. A leader who opens it later is stuck: Supabase
-- treats an address that never accepted as a NEW sign-up, sign-ups are off, so the sign-in
-- page sends no code. The Leaders page now marks these leaders and offers "Resend invitation"
-- (the invite-leader Edge Function, resend mode).
--
-- Whether someone accepted lives in auth.users, which the browser cannot read. This function
-- returns only what the Leaders page needs (who, and when last invited) and only to a leader
-- who may invite (Operations Lead, G-Squad Coordinator, Resident Pastor), for their own church.
-- Everyone else gets no rows. No email addresses are returned.
-- =====================================================================================

create or replace function public.pending_invitations()
returns table (user_id uuid, invited_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select u.id, au.invited_at
  from public.app_users u
  join auth.users au on au.id = u.id
  where u.church_id = app.current_church_id()
    -- Never accepted: no confirmed email and never signed in.
    and au.email_confirmed_at is null
    and au.last_sign_in_at is null
    and (app.has_role('operations_lead') or app.has_role('gsquad_coordinator') or app.has_role('resident_pastor'))
$$;

comment on function public.pending_invitations() is
  'Leaders of the caller''s church who have not accepted their invitation (id, last invited). Inviters only; others get no rows.';

-- Signed-in leaders only; never the public (anon) key.
revoke all on function public.pending_invitations() from public, anon;
grant execute on function public.pending_invitations() to authenticated;

-- -------------------------------------------------------------------------------------
-- SECURITY REVIEW 37 X01: one email budget per church for invitations, resends included.
-- The hourly limit (review 6, K08) counted only NEW accounts, and a resend makes none, so a
-- loop over the unaccepted leaders (a script, a stolen inviter session) could send one email
-- per leader per minute without end and use up the project's email allowance, which also
-- stops every leader's sign-in emails. The invite-leader function now claims each invitation
-- email here before sending it: new invitations with p_user null, resends with the leader's id.
-- Each claim is an audit row ('invitation_email', no personal details), so the count lasts
-- and the Operations Lead and Resident Pastor can see who sent what and when.
-- SECURITY REVIEW 37 X02: claims for one church are taken one at a time (advisory lock held
-- until the claim commits), so two requests at the same moment can't both pass the limits,
-- and the per-leader gap is checked here as well as against Supabase's invited_at.
-- Returns 'ok', or why not: 'not_allowed', 'not_pending', 'too_soon', 'church_limit'.
-- -------------------------------------------------------------------------------------
create or replace function public.claim_invitation_email(p_user uuid, p_limit integer)
returns text
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid := app.current_church_id();
  -- Same bounds as INVITES_PER_HOUR in the function. A caller who passes a bigger number
  -- straight to this function gains nothing: claiming sends no email.
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 200);
begin
  if v_church is null
     or not (app.has_role('operations_lead') or app.has_role('gsquad_coordinator') or app.has_role('resident_pastor')) then
    return 'not_allowed';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('invitation_email:' || v_church::text, 0));

  if p_user is not null then
    -- Checked again here, inside the lock: own church, switched on, never accepted.
    if not exists (
      select 1
      from public.app_users u
      join auth.users au on au.id = u.id
      where u.id = p_user and u.church_id = v_church and u.is_active
        and au.email_confirmed_at is null and au.last_sign_in_at is null
    ) then
      return 'not_pending';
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

comment on function public.claim_invitation_email(uuid, integer) is
  'Claims one invitation email from the church''s hourly budget (invite-leader only). Inviters only.';

revoke all on function public.claim_invitation_email(uuid, integer) from public, anon;
grant execute on function public.claim_invitation_email(uuid, integer) to authenticated;
