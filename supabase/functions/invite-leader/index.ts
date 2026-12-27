// -------------------------------------------------------------------------------------
// Edge Function: invite-leader
//
// Invites a leader by email and gives them their G-Squad roles in one step.
//   POST { email, display_name, roles: [{ role, unit_id?, purpose_id? }], person_id }
//        person_id (migration 53): their G-Squad member record, linked to the new login.
//   POST { resend_user_id }   (migration 40: a fresh link for a leader who hasn't accepted)
//   Migration 72: in the go-live set-up window a new invitation is HELD: the sign-in, account
//   and roles are made, but no email goes until the Coordinator hands over (data-controls).
//   Authorization: Bearer <the signed-in inviter's access token>
//
// Why a server function: sending a Supabase Auth invite needs the secret (service-role) key,
// which must never reach the browser. The secret key is used for EXACTLY these things here:
// sending the invite, and deleting that brand-new auth user again if the next step fails
// (after checking, with one read of app_users, that no other request has given it an account).
// In resend mode it reads that one leader's sign-in state and email, and re-sends the invite.
// The leader's account row and roles are inserted with the CALLER's token, so the database's
// row-level security and role-grant guard decide what is allowed, exactly as in the app.
// -------------------------------------------------------------------------------------
import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import {
  bodyTooLarge,
  canResend,
  checkGrants,
  claimRefusal,
  corsHeaders,
  defaultOrigins,
  HELD_ACCOUNTS_PER_HOUR,
  inviteMode,
  invitesPerHour,
  isFreshUser,
  isResend,
  MAX_BODY_BYTES,
  parseOrigins,
  resendTooSoon,
  safeDbMessage,
  validateInvite,
  validateResend,
  type AppRole,
} from './logic.ts';

// Web addresses allowed to call this function from a browser, and to receive the invite link.
// Set ALLOWED_ORIGINS (comma-separated) as a function secret to change them.
const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
// SECURITY REVIEW FIX K07: localhost is allowed only when running on a local Supabase stack.
const ALLOWED = parseOrigins(Deno.env.get('ALLOWED_ORIGINS'), defaultOrigins(SUPABASE_URL));
const PER_HOUR = invitesPerHour(Deno.env.get('INVITES_PER_HOUR'));
const ANON_KEY = Deno.env.get('SUPABASE_ANON_KEY')!;
const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;

// Small JSON response helper with the CORS headers for this request.
function json(status: number, body: unknown, cors: Record<string, string>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

Deno.serve(async (req) => {
  // When this request started: tells a user created now from one that already existed (K01).
  const startedAt = Date.now();
  const origin = req.headers.get('Origin');
  const cors = corsHeaders(origin, ALLOWED);

  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (req.method !== 'POST') return json(405, { error: 'Method not allowed' }, cors);
  // Browsers always send Origin on a cross-site POST; refuse unknown sites outright. The
  // origin also becomes the invite link's return address, so it must be one of ours.
  if (!origin || !ALLOWED.includes(origin)) return json(403, { error: 'Not allowed from this site' }, cors);

  const authHeader = req.headers.get('Authorization') ?? '';
  if (!authHeader.startsWith('Bearer ')) return json(401, { error: 'Sign in first' }, cors);

  // Small bodies only: a name, an email and up to five roles.
  // SECURITY REVIEW FIX K06: check the declared size before reading, and the real size in bytes after.
  if (bodyTooLarge(req.headers.get('Content-Length'))) return json(413, { error: 'Request too large' }, cors);
  const raw = await req.text();
  if (new TextEncoder().encode(raw).length > MAX_BODY_BYTES) return json(413, { error: 'Request too large' }, cors);
  let body: unknown;
  try {
    body = JSON.parse(raw);
  } catch {
    return json(400, { error: 'Body must be JSON' }, cors);
  }
  // Resend mode is handled on its own path; it never creates an account or gives a role.
  if (isResend(body)) return resend(body, authHeader, origin, cors);
  const parsed = validateInvite(body);
  if (!parsed.ok) return json(400, { error: parsed.errors.join('. ') }, cors);
  const invite = parsed.value;

  // A client that acts as the signed-in caller: every query is subject to row-level security.
  const asCaller = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await asCaller.auth.getUser();
  if (userError || !userData.user) return json(401, { error: 'Sign in first' }, cors);
  const callerId = userData.user.id;

  // The caller's own active roles (RLS lets everyone read their own).
  const { data: myRoles, error: rolesError } = await asCaller
    .from('role_assignments')
    .select('role')
    .eq('user_id', callerId)
    .eq('is_active', true);
  if (rolesError) return json(500, { error: 'Could not check your roles' }, cors);
  // Migration 86: the church's limit on senior roles. If it can't be read, the strictest (1)
  // applies; the database checks again when the roles are saved.
  const { data: limits } = await asCaller.from('church_settings').select('senior_roles_max').maybeSingle();
  const refusal = checkGrants((myRoles ?? []).map((r) => r.role as AppRole), invite.roles, limits?.senior_roles_max ?? 1);
  if (refusal) return json(403, { error: refusal }, cors);

  // Migration 72: in the go-live set-up window the account is made now and the invitation is
  // HELD (no email) until the Coordinator hands over. The database answers, as the caller; the
  // account insert below is marked held by the database itself whatever happens here.
  const { data: modeAnswer, error: modeError } = await asCaller.rpc('leader_invite_mode');
  const mode = modeError ? null : inviteMode(modeAnswer);
  if (!mode) return json(403, { error: 'You are not allowed to add leaders' }, cors);

  // SECURITY REVIEW FIX K08: a per-church hourly limit on new accounts (RLS: the caller sees
  // only their own church's accounts), checked before any email is sent.
  const since = new Date(startedAt - 3600_000).toISOString();
  const { count: recent, error: countError } = await asCaller
    .from('app_users')
    .select('id', { count: 'exact', head: true })
    .gte('created_at', since);
  if (countError) return json(500, { error: 'Could not check recent invitations' }, cors);
  const accountCap = mode === 'hold' ? HELD_ACCOUNTS_PER_HOUR : PER_HOUR;
  if ((recent ?? 0) >= accountCap) return json(429, { error: 'Too many invitations this hour. Try again later' }, cors);
  // SECURITY REVIEW 37 X01: the count above sees new accounts only. Inviting an address that
  // is still pending makes Supabase send it a fresh link without making an account (K01 then
  // stops with 409), and resends make none either, so every email is also claimed from the
  // church's hourly budget, which counts them all. Claimed before sending, as the caller.
  // A held invitation sends no email now, so it claims nothing; the hand-over sends them.
  if (mode === 'send') {
    const { data: claim, error: claimError } = await asCaller.rpc('claim_invitation_email', { p_user: null, p_limit: PER_HOUR });
    const claimRefused = claimError ? { status: 500, error: 'Could not check recent invitations' } : claimRefusal(claim);
    if (claimRefused) return json(claimRefused.status, { error: claimRefused.error }, cors);
  }

  // Secret-key client: used only for the invite (or held account) and its rollback below.
  const admin = createClient(SUPABASE_URL, SERVICE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // 'send': Supabase makes the sign-in and emails the invitation. 'hold' (migration 72): the
  // sign-in is made unconfirmed with no password and no email, so nobody can sign in to it
  // until the hand-over emails the invitation (Supabase refuses a sign-in code for an address
  // that never accepted, see the leader-invites notes).
  const { data: invited, error: inviteError } = mode === 'send'
    ? await admin.auth.admin.inviteUserByEmail(invite.email, { redirectTo: origin + '/' })
    : await admin.auth.admin.createUser({ email: invite.email, email_confirm: false });
  if (inviteError || !invited.user) {
    // 422 = the address already has an account. Only admins reach this point, so saying so is fine.
    if (inviteError?.status === 422 || /already/i.test(inviteError?.message ?? '')) {
      return json(409, { error: 'This email address already has an account' }, cors);
    }
    if (inviteError?.status === 429) {
      return json(429, { error: 'Too many emails sent. Try again later' }, cors);
    }
    console.error('invite failed', inviteError?.status); // no email address in logs
    return json(502, { error: 'The invitation email could not be sent' }, cors);
  }
  const newId = invited.user.id;

  // SECURITY REVIEW FIX K01: an address with a pending (not yet accepted) invitation comes back
  // as that EXISTING user, possibly with an account and roles here or in another church. Before,
  // the account insert then failed and the "rollback" deleted that person's login, account and
  // roles with the secret key (no guard applies to the secret key). Now: stop, change nothing.
  if (!isFreshUser(invited.user.created_at, startedAt)) {
    return json(409, { error: 'This email address already has an account or a pending invitation' }, cors);
  }

  // Undo the invite if the account or roles can't be saved, so no half-made account is left.
  // Only ever for the user this request created (above); and if an account row exists that this
  // request did not make (a second, simultaneous invite of the same address), leave it alone.
  async function rollback(withAccountRow: boolean) {
    if (withAccountRow) {
      await asCaller.from('app_users').delete().eq('id', newId);
    } else {
      const { data: other, error: otherError } = await admin.from('app_users').select('id').eq('id', newId).maybeSingle();
      if (otherError || other) return;
    }
    await admin.auth.admin.deleteUser(newId);
  }

  // The leader's account row, as the caller: joins the caller's church automatically.
  // Migration 53: linked to their member record as it is created (every leader is a member).
  const { error: accountError } = await asCaller
    .from('app_users')
    .insert({ id: newId, display_name: invite.display_name, person_id: invite.person_id ?? null });
  if (accountError) {
    await rollback(false);
    // The member record is already another login's, or not an active member (our own messages).
    if (/member/i.test(accountError.message ?? '') || /one_login_per_person/.test(accountError.message ?? '')) {
      return json(409, { error: /active/i.test(accountError.message ?? '') ? 'Choose an active G-Squad member' : 'That member is already linked to another login' }, cors);
    }
    if (accountError.code === '23505') {
      return json(409, { error: 'This email address already has an account or a pending invitation' }, cors);
    }
    return json(403, { error: 'You are not allowed to add leaders' }, cors);
  }

  // Their roles, as the caller: the database guard has the final say.
  const { error: roleError } = await asCaller.from('role_assignments').insert(
    invite.roles.map((r) => ({ user_id: newId, role: r.role, unit_id: r.unit_id ?? null, purpose_id: r.purpose_id ?? null })),
  );
  if (roleError) {
    await rollback(true);
    // SECURITY REVIEW FIX K05: only our own rule messages are passed on, not raw database errors.
    return json(403, { error: safeDbMessage(roleError, 'These roles could not be given') }, cors);
  }

  // SECURITY REVIEW 90 G06: the database decided the hold when the account was saved. If the
  // Coordinator handed over between the mode check and the save, the account is not held but
  // no email went: send it now, so the leader isn't left uninvited. (The other way round, an
  // email already sent and the account held, only means a second invitation at hand-over.)
  let held = mode === 'hold';
  if (held) {
    const { data: saved } = await asCaller.from('app_users').select('invite_held').eq('id', newId).maybeSingle();
    if (saved && saved.invite_held === false) {
      const { error: lateError } = await admin.auth.admin.inviteUserByEmail(invite.email, { redirectTo: origin + '/' });
      if (lateError) console.error('late invite failed', lateError.status); // resend from Leaders works
      held = false;
    }
  }
  return json(200, { id: newId, held }, cors);
});

// -------------------------------------------------------------------------------------
// Resend mode (migration 40). Checks, in order, before any email is sent:
//   1. the caller is signed in and may invite (Operations Lead, Coordinator, Resident Pastor);
//   2. the database lists the leader as not yet accepted, in the caller's own church
//      (public.pending_invitations, run AS THE CALLER, so the database decides);
//   3. Supabase Auth agrees the address never accepted, and it wasn't invited in the last minute;
//   4. (SECURITY REVIEW 37 X01) the email is claimed from the church's hourly invitation budget.
// The email address comes from Supabase Auth, never from the request. Nothing is ever deleted.
// -------------------------------------------------------------------------------------
async function resend(body: unknown, authHeader: string, origin: string, cors: Record<string, string>): Promise<Response> {
  const parsed = validateResend(body);
  if (!parsed.ok) return json(400, { error: parsed.error }, cors);
  const userId = parsed.userId;

  const asCaller = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await asCaller.auth.getUser();
  if (userError || !userData.user) return json(401, { error: 'Sign in first' }, cors);

  // 1. The caller's own active roles (RLS lets everyone read their own).
  const { data: myRoles, error: rolesError } = await asCaller
    .from('role_assignments')
    .select('role')
    .eq('user_id', userData.user.id)
    .eq('is_active', true);
  if (rolesError) return json(500, { error: 'Could not check your roles' }, cors);
  if (!canResend((myRoles ?? []).map((r) => r.role as AppRole))) {
    return json(403, { error: 'Only the Operations Lead, the G-Squad Coordinator or the Resident Pastor can resend invitations' }, cors);
  }

  // 2. The database's own list: own church, inviters only, not yet accepted.
  const { data: pending, error: pendingError } = await asCaller.rpc('pending_invitations');
  if (pendingError) return json(500, { error: 'Could not check the invitation' }, cors);
  const row = (pending ?? []).find((p: { user_id: string }) => p.user_id === userId) as { invite_held?: boolean } | undefined;
  if (!row) {
    return json(409, { error: 'This leader has already accepted, or is not one of your church\'s leaders' }, cors);
  }
  // Migration 72: a held invitation goes at hand-over, not by hand (the claim below refuses too).
  if (row.invite_held) return json(409, { error: claimRefusal('held')!.error }, cors);

  // A switched-off account is not invited again (switch it on first).
  const { data: account, error: accountError } = await asCaller.from('app_users').select('is_active').eq('id', userId).maybeSingle();
  if (accountError || !account) return json(500, { error: 'Could not check the account' }, cors);
  if (!account.is_active) return json(409, { error: 'Switch this account on before resending the invitation' }, cors);

  // 3. Secret-key client: used only to read this one sign-in and resend its invitation.
  const admin = createClient(SUPABASE_URL, SERVICE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: found, error: findError } = await admin.auth.admin.getUserById(userId);
  if (findError || !found.user?.email) return json(500, { error: 'Could not find this sign-in' }, cors);
  const target = found.user;
  if (target.email_confirmed_at || target.last_sign_in_at) {
    return json(409, { error: 'This leader has already accepted. They sign in with their email address' }, cors);
  }
  if (resendTooSoon(target.invited_at, Date.now())) {
    return json(429, { error: 'An invitation was sent less than a minute ago. Wait a minute and try again' }, cors);
  }
  // SECURITY REVIEW 37 X01/X02: claim this email from the church's hourly budget (shared with
  // new invitations), last, so refused requests spend nothing. The database checks again,
  // one request at a time, that the leader is ours, switched on and pending, and that no
  // resend went to them in the last minute (two clicks at once can't both pass).
  const { data: claim, error: claimError } = await asCaller.rpc('claim_invitation_email', { p_user: userId, p_limit: PER_HOUR });
  const claimRefused = claimError ? { status: 500, error: 'Could not check recent invitations' } : claimRefusal(claim);
  if (claimRefused) return json(claimRefused.status, { error: claimRefused.error }, cors);

  const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(target.email!, {
    redirectTo: origin + '/',
  });
  if (inviteError || !invited.user) {
    if (inviteError?.status === 422 || /already/i.test(inviteError?.message ?? '')) {
      return json(409, { error: 'This leader has already accepted. They sign in with their email address' }, cors);
    }
    if (inviteError?.status === 429) return json(429, { error: 'Too many emails sent. Try again later' }, cors);
    console.error('resend failed', inviteError?.status); // no email address in logs
    return json(502, { error: 'The invitation email could not be sent' }, cors);
  }
  // Supabase must have re-sent to the SAME account. If not, say so; never delete anything.
  if (invited.user.id !== userId) {
    console.error('resend returned a different user');
    return json(500, { error: 'The invitation could not be resent' }, cors);
  }
  return json(200, { resent: true }, cors);
}
