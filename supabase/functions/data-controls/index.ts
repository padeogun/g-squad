// -------------------------------------------------------------------------------------
// data-controls (migration 59, Paul 5 Dec 2026): the G-Squad Coordinator's buttons to load
// and remove the sample data, and to reset all data ready for go-live.
//
//   POST { action: 'load_sample' | 'remove_sample' | 'go_live_reset', phrase }
//   POST { action: 'hand_over', phrase }   (migration 72: ends the go-live set-up window and
//        emails every invitation held during it)
//   POST { action: 'send_held' }           (migration 72: after hand-over, emails any held
//        invitations an email limit stopped)
//
// Why a function and not a plain database call: the load and the reset must run as a system
// change (no signed-in user), as the "Sample data" workflow does, or the guards written for
// leaders would refuse half of it. So this function:
//   1. checks the request came from the app's own site and carries a signed-in leader's token,
//   2. asks Supabase Auth who that leader is (the token is verified, never trusted as sent),
//   3. calls public.run_data_action with the service key, naming that leader.
// The database then decides everything: that the leader holds the G-Squad Coordinator role,
// that the typed phrase is right, and that the church has not gone live. Only its own
// refusal messages reach the browser.
//
// Secrets: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (set by Supabase);
//   ALLOWED_ORIGINS. Nothing personal is logged.
// -------------------------------------------------------------------------------------
import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import { corsHeaders, defaultOrigins, invitesPerHour, parseOrigins } from '../invite-leader/logic.ts';
import { readLimited } from '../_shared/http.ts';

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const ANON_KEY = Deno.env.get('SUPABASE_ANON_KEY')!;
const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const ALLOWED = parseOrigins(Deno.env.get('ALLOWED_ORIGINS'), defaultOrigins(SUPABASE_URL));
// Migration 72 / review 90 G05: hand-over emails share the church's hourly invitation budget.
const PER_HOUR = invitesPerHour(Deno.env.get('INVITES_PER_HOUR'));
// A fixed list: nothing else is passed on to the database.
const ACTIONS = new Set(['load_sample', 'remove_sample', 'go_live_reset', 'hand_over', 'send_held']);
// Migration 72: at most this many invitation emails per request, so one press stays well
// inside the function's time limit; the page offers "Send the remaining invitations".
const SEND_PER_CALL = 25; // the database picks at most this many too

// Only the database's own refusals (our rule messages) reach the browser; anything else
// becomes a plain sentence, so no internal detail leaks.
function safeMessage(e: { code?: string; message?: string } | null): string {
  const own = ['42501', '22023'];
  return e && own.includes(e.code ?? '') && e.message ? e.message.slice(0, 200) : 'That did not work. Nothing was changed.';
}

function json(status: number, body: unknown, cors: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

Deno.serve(async (req) => {
  const origin = req.headers.get('Origin');
  const cors = corsHeaders(origin, ALLOWED);
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (req.method !== 'POST') return json(405, { error: 'Method not allowed' }, cors);
  // Only from the app's own site (a page elsewhere cannot borrow a leader's session).
  if (!origin || !ALLOWED.includes(origin)) return json(403, { error: 'Not allowed from this site' }, cors);
  const authHeader = req.headers.get('Authorization') ?? '';
  if (!authHeader.startsWith('Bearer ')) return json(401, { error: 'Sign in first' }, cors);

  // Small bodies only: an action name and a short phrase.
  const raw = await readLimited(req, 300);
  if (raw === null) return json(413, { error: 'Request too large' }, cors);
  let b: Record<string, unknown>;
  try {
    const parsed = JSON.parse(raw);
    if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) throw new Error();
    b = parsed as Record<string, unknown>;
  } catch {
    return json(400, { error: 'Body must be a JSON object' }, cors);
  }
  const action = typeof b.action === 'string' ? b.action : '';
  const phrase = typeof b.phrase === 'string' ? b.phrase.slice(0, 100) : '';
  if (!ACTIONS.has(action)) return json(400, { error: 'Unknown action' }, cors);

  // Who is asking: verified by Supabase Auth from the token, not read from the body.
  const asCaller = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: me, error: meErr } = await asCaller.auth.getUser();
  if (meErr || !me.user) return json(401, { error: 'Sign in first' }, cors);

  // The service key is used for this one call only; the database checks the caller's role.
  const admin = createClient(SUPABASE_URL, SERVICE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });

  if (action === 'hand_over' || action === 'send_held') {
    return handOver(admin, me.user.id, action === 'hand_over' ? phrase : null, origin, cors);
  }
  const { data, error } = await admin.rpc('run_data_action', { p_actor: me.user.id, p_action: action, p_phrase: phrase });
  if (error) {
    // The action name and error code only (no names, no phrase) so a failure can be traced.
    console.error('data-controls refused', action, error.code ?? 'unknown');
    return json(error.code === '42501' ? 403 : 400, { error: safeMessage(error) }, cors);
  }
  return json(200, { status: 'done', result: data }, cors);
});

// -------------------------------------------------------------------------------------
// Migration 72: hand over the go-live set-up and email the held invitations.
// 1. public.run_handover checks (as the database) that the caller is the Coordinator, the
//    phrase, that the church went live and (for hand_over) has not handed over yet; it marks
//    the hand-over and returns the held accounts. For send_held it only returns them, and only
//    once handed over.
// 2. For each, the email address comes from Supabase Auth (never from the request), the
//    invitation is emailed exactly as a resend is (inviteUserByEmail on the unconfirmed
//    sign-in), and public.mark_held_invite_sent clears the hold and records it.
// An email limit (429) stops the loop; what is left stays held for "send the remaining".
// -------------------------------------------------------------------------------------
// deno-lint-ignore no-explicit-any
async function handOver(admin: any, actor: string, phrase: string | null, origin: string, cors: Record<string, string>): Promise<Response> {
  const { data: held, error } = await admin.rpc('run_handover', { p_actor: actor, p_phrase: phrase, p_limit: PER_HOUR });
  if (error) {
    console.error('data-controls refused', phrase === null ? 'send_held' : 'hand_over', error.code ?? 'unknown');
    return json(error.code === '42501' ? 403 : 400, { error: safeMessage(error) }, cors);
  }
  // The rows picked for this press (each marked by the database, so a second press at the same
  // time picks others), and how many are held in all.
  const rows = (held ?? []) as { user_id: string | null; held_total: number }[];
  const ids = rows.map((r) => r.user_id).filter((id): id is string => !!id);
  const total = Number(rows[0]?.held_total ?? 0);
  let sent = 0;
  let failed = 0;
  let limited = false;
  for (const id of ids.slice(0, SEND_PER_CALL)) {
    const { data: found, error: findError } = await admin.auth.admin.getUserById(id);
    const user = found?.user;
    // Already accepted somehow, or no address: nothing to send; leave it for a person to check.
    if (findError || !user?.email || user.email_confirmed_at || user.last_sign_in_at) {
      failed++;
      continue;
    }
    const { error: inviteError } = await admin.auth.admin.inviteUserByEmail(user.email, { redirectTo: origin + '/' });
    if (inviteError) {
      if (inviteError.status === 429) {
        limited = true;
        break;
      }
      console.error('held invite failed', inviteError.status); // no email address in logs
      failed++;
      continue;
    }
    const { error: markError } = await admin.rpc('mark_held_invite_sent', { p_actor: actor, p_user: id });
    if (markError) console.error('held invite not marked', markError.code ?? 'unknown');
    sent++;
  }
  const remaining = Math.max(total - sent, 0);
  // Fewer picked than held means the hourly budget (or the per-press cap) stopped it.
  if (ids.length < total) limited = true;
  return json(200, { status: 'done', result: { action: phrase === null ? 'send_held' : 'hand_over', sent, failed, remaining, limited } }, cors);
}
