// -------------------------------------------------------------------------------------
// Edge Function: network-admin (migration 67, network platform slice 2)
//
// Network Admin actions that need the server (secret) key:
//   POST { action: 'add_church', name, slug }
//   POST { action: 'invite_leader', email, display_name, role, portfolio? }
//   POST { action: 'send_first_pastor', request_id }   (only once a second leader approved it)
//   Authorization: Bearer <the signed-in Network Admin's access token>
//
// Pattern (as invite-leader and data-controls): every request is first checked BY THE
// DATABASE AS THE CALLER (Network Admin role, two-step sign-in, own network). Only then is
// the secret key used, for exactly: adding the church (its starting rows are system rows),
// sending a Supabase Auth invitation, finding an existing sign-in by email, and the
// server_* database functions, which check the named actor again.
// Network roles are given AS THE CALLER (grant_network_role), so the database's rule that
// nobody gives themselves a role applies.
// -------------------------------------------------------------------------------------
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2.120.1';
import {
  bodyTooLarge,
  corsHeaders,
  defaultOrigins,
  isFreshUser,
  MAX_BODY_BYTES,
  parseOrigins,
  safeDbMessage,
} from '../invite-leader/logic.ts';
import { validateNetworkRequest } from './logic.ts';

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const ALLOWED = parseOrigins(Deno.env.get('ALLOWED_ORIGINS'), defaultOrigins(SUPABASE_URL));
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
  // When this request started: tells a sign-in created now from one that already existed.
  const startedAt = Date.now();
  const origin = req.headers.get('Origin');
  const cors = corsHeaders(origin, ALLOWED);

  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (req.method !== 'POST') return json(405, { error: 'Method not allowed' }, cors);
  // The origin becomes the invitation link's return address, so it must be one of ours.
  if (!origin || !ALLOWED.includes(origin)) return json(403, { error: 'Not allowed from this site' }, cors);

  const authHeader = req.headers.get('Authorization') ?? '';
  if (!authHeader.startsWith('Bearer ')) return json(401, { error: 'Sign in first' }, cors);

  // Small bodies only; declared size first, real size after reading.
  if (bodyTooLarge(req.headers.get('Content-Length'))) return json(413, { error: 'Request too large' }, cors);
  const raw = await req.text();
  if (new TextEncoder().encode(raw).length > MAX_BODY_BYTES) return json(413, { error: 'Request too large' }, cors);
  let body: unknown;
  try {
    body = JSON.parse(raw);
  } catch {
    return json(400, { error: 'Body must be JSON' }, cors);
  }
  const parsed = validateNetworkRequest(body);
  if (!parsed.ok) return json(400, { error: parsed.error }, cors);
  const request = parsed.value;

  // Acts as the signed-in caller: every query is subject to row-level security, and the
  // network checks read the caller's two-step sign-in from their token.
  const asCaller = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await asCaller.auth.getUser();
  if (userError || !userData.user) return json(401, { error: 'Sign in first' }, cors);
  const actor = userData.user.id;

  // Review 96 F1 (migration 76): a Super-Admin can also be the Network Admin. While one of
  // their read-only support views is open, nothing is done with their own rights here, so a
  // form submitted inside a view can never act. They end the view first.
  const { data: viewOpen, error: viewError } = await asCaller.rpc('my_support_view_open');
  if (viewError) return json(500, { error: 'Could not check the support view' }, cors);
  if (viewOpen === true) return json(409, { error: 'End the support view first' }, cors);

  // Secret-key client: only for the steps listed at the top of this file.
  const admin = createClient(SUPABASE_URL, SERVICE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  if (request.action === 'add_church') {
    const { error: mayError } = await asCaller.rpc('can_add_church');
    if (mayError) return json(403, { error: safeDbMessage(mayError, 'You cannot add a church') }, cors);
    const { data: churchId, error } = await admin.rpc('server_create_church', {
      p_actor: actor,
      p_name: request.name,
      p_slug: request.slug,
    });
    if (error) return json(409, { error: safeDbMessage(error, 'The church could not be added') }, cors);
    return json(200, { church_id: churchId }, cors);
  }

  if (request.action === 'invite_leader') {
    const { error: mayError } = await asCaller.rpc('can_invite_network_leader');
    if (mayError) return json(403, { error: safeDbMessage(mayError, 'You cannot invite network leaders') }, cors);

    // A leader who already has a sign-in (for example a church leader with a network
    // portfolio) keeps it: no email is sent, network access is added to that login.
    const { data: existing, error: findError } = await admin.rpc('server_user_id_by_email', { p_email: request.email });
    if (findError) return json(500, { error: 'Could not check the email address' }, cors);
    let userId = existing as string | null;
    let created = false;
    if (!userId) {
      const sent = await invite(admin, request.email, origin, startedAt);
      if ('error' in sent) return json(sent.status, { error: sent.error }, cors);
      userId = sent.id;
      created = true;
    }

    const { error: addError } = await admin.rpc('server_add_network_user', {
      p_actor: actor,
      p_user: userId,
      p_name: request.display_name,
    });
    if (addError) {
      if (created) await admin.auth.admin.deleteUser(userId); // no half-made sign-in is left behind
      return json(409, { error: safeDbMessage(addError, 'The leader could not be added') }, cors);
    }
    // The role, AS THE CALLER: the database refuses a role for oneself or another network.
    const { error: roleError } = await asCaller.rpc('grant_network_role', {
      p_user: userId,
      p_role: request.role,
      p_portfolio: request.portfolio,
    });
    if (roleError) {
      // SECURITY REVIEW P04: a sign-in this request created is removed again (its network
      // sign-in row goes with it), so no role-less network account with a live invitation
      // is left behind. An existing login is left as it was found, apart from network access.
      if (created) await admin.auth.admin.deleteUser(userId);
      // `partial`: an existing login has kept its network sign-in row; a created one was undone.
      return json(409, { error: safeDbMessage(roleError, 'The sign-in was added but the role could not be given'), partial: !created }, cors);
    }
    return json(200, { user_id: userId, invited: created }, cors);
  }

  // send_first_pastor: the database says, as the caller, whether it is approved and theirs.
  const { data: rows, error: sendError } = await asCaller.rpc('first_pastor_to_send', { p_request: request.request_id });
  if (sendError) return json(403, { error: safeDbMessage(sendError, 'You cannot send this invitation') }, cors);
  const approved = (rows ?? [])[0] as { email: string } | undefined;
  if (!approved) return json(409, { error: 'This request is not approved, or not in your network' }, cors);

  // The first Resident Pastor gets a new sign-in: an address that already has one is refused
  // (they would join a second church; the database also refuses it).
  const sent = await invite(admin, approved.email, origin, startedAt);
  if ('error' in sent) return json(sent.status, { error: sent.error }, cors);
  const { error: doneError } = await admin.rpc('server_complete_first_pastor', {
    p_actor: actor,
    p_request: request.request_id,
    p_user: sent.id,
  });
  if (doneError) {
    await admin.auth.admin.deleteUser(sent.id); // only the sign-in this request created
    return json(409, { error: safeDbMessage(doneError, 'The Resident Pastor could not be added') }, cors);
  }
  return json(200, { user_id: sent.id }, cors);
});

// Sends a Supabase Auth invitation and returns the NEW sign-in's id. An address that already
// has a sign-in or a pending invitation is refused, and nothing is changed (as invite-leader K01).
async function invite(
  admin: SupabaseClient,
  email: string,
  origin: string,
  startedAt: number,
): Promise<{ id: string } | { status: number; error: string }> {
  const { data, error } = await admin.auth.admin.inviteUserByEmail(email, { redirectTo: origin + '/' });
  if (error || !data.user) {
    if (error?.status === 422 || /already/i.test(error?.message ?? '')) {
      return { status: 409, error: 'This email address already has an account' };
    }
    if (error?.status === 429) return { status: 429, error: 'Too many emails sent. Try again later' };
    console.error('network invite failed', error?.status); // no email address in logs
    return { status: 502, error: 'The invitation email could not be sent' };
  }
  if (!isFreshUser(data.user.created_at, startedAt)) {
    return { status: 409, error: 'This email address already has an account or a pending invitation' };
  }
  return { id: data.user.id };
}
