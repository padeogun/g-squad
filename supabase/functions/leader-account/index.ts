// -------------------------------------------------------------------------------------
// leader-account (migration 54, Paul 4 Dec 2026): the two leader-account steps that need
// Supabase Auth's admin API, so they run here with the service key and never in the browser.
//
//   POST { action: 'approve_signin_change', request_id }
//     The Deputy Resident Pastor (Operations Lead; migration 55) approves a sign-in email
//     change the G-Squad Coordinator asked for (public.request_signin_email_change; review 57
//     T01). The request is claimed AS THE CALLER (public.claim_signin_email_change checks the
//     Operations Lead and that the leader is still not senior); the Resident Pastor is told. The old address is told first (T07: if that fails nothing is
//     sent), then Supabase's confirmation link goes to the new address; the change takes
//     effect only when it is used. A failure gives the request back.
//
//   POST { action: 'approve_leader_deletion', request_id }
//     The Operations Lead approves a leader deletion. The decision is made AS THE CALLER
//     (public.decide_deletion checks the role). Then, with the service key: sign-in is
//     blocked, and public.finish_leader_deletion ends their roles, switches the account off
//     and tells the Resident Pastor. Blocking first means a failure part-way leaves the
//     request 'approved', and calling again finishes it.
//
// Secrets: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (set by Supabase);
//   RESEND_API_KEY and ACCOUNT_FROM (or NEWSLETTER_FROM) for the emails; APP_URL for the
//   confirmation link's return page; ALLOWED_ORIGINS. No address is ever logged.
// -------------------------------------------------------------------------------------
import { createClient } from 'npm:@supabase/supabase-js@2.119.2';
import { corsHeaders, defaultOrigins, parseOrigins } from '../invite-leader/logic.ts';
import { readLimited, validFrom } from '../_shared/http.ts';
import { esc, validEmail } from '../_shared/account.ts';

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const ANON_KEY = Deno.env.get('SUPABASE_ANON_KEY')!;
const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const RESEND_KEY = Deno.env.get('RESEND_API_KEY') ?? '';
const FROM = validFrom(Deno.env.get('ACCOUNT_FROM') ?? Deno.env.get('NEWSLETTER_FROM'));
const ALLOWED = parseOrigins(Deno.env.get('ALLOWED_ORIGINS'), defaultOrigins(SUPABASE_URL));
const APP_URL = parseOrigins(Deno.env.get('APP_URL'), ALLOWED)[0];
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
// About 100 years: Supabase Auth's way of blocking sign-in for good.
const BLOCK_SIGN_IN = '876000h';

// T08: only the database's own refusals (our rule messages) reach the browser; anything
// else becomes a plain sentence.
function safeMessage(e: { code?: string; message?: string } | null): string {
  const own = ['42501', '22023', '23514', '23505', 'P0002'];
  return e && own.includes(e.code ?? '') && e.message ? e.message.slice(0, 200) : 'Not allowed';
}

function json(status: number, body: unknown, cors: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

// One plain email through Resend. Returns null when accepted.
async function mail(to: string, subject: string, lines: string[], link?: string): Promise<string | null> {
  if (!RESEND_KEY || !FROM) return 'Email service is not configured on this server';
  const html =
    `<!doctype html><html lang="en-GB"><body style="font:15px/1.6 Inter,'Segoe UI',Arial,sans-serif;color:#0E1E3A">` +
    lines.map((l) => `<p>${esc(l)}</p>`).join('') +
    (link ? `<p><a href="${esc(link)}">Confirm the new sign-in email</a></p>` : '') +
    `<p style="color:#4A5B73">The Elevation Church Manchester · G-Squad Planner</p></body></html>`;
  const text = [...lines, ...(link ? ['', `Confirm the new sign-in email: ${link}`] : [])].join('\n');
  try {
    const res = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${RESEND_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ from: FROM, to: [to], subject, html, text }),
      signal: AbortSignal.timeout(20_000),
    });
    if (!res.ok) {
      console.error('leader-account email failed', res.status); // no address in logs
      return `Email service error (${res.status})`;
    }
    return null;
  } catch {
    return 'The email service could not be reached';
  }
}

Deno.serve(async (req) => {
  const origin = req.headers.get('Origin');
  const cors = corsHeaders(origin, ALLOWED);
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (req.method !== 'POST') return json(405, { error: 'Method not allowed' }, cors);
  if (!origin || !ALLOWED.includes(origin)) return json(403, { error: 'Not allowed from this site' }, cors);
  const authHeader = req.headers.get('Authorization') ?? '';
  if (!authHeader.startsWith('Bearer ')) return json(401, { error: 'Sign in first' }, cors);

  const raw = await readLimited(req, 600);
  if (raw === null) return json(413, { error: 'Request too large' }, cors);
  let b: Record<string, unknown>;
  try {
    const parsed = JSON.parse(raw);
    if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) throw new Error();
    b = parsed as Record<string, unknown>;
  } catch {
    return json(400, { error: 'Body must be a JSON object' }, cors);
  }

  const asCaller = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: me, error: meErr } = await asCaller.auth.getUser();
  if (meErr || !me.user) return json(401, { error: 'Sign in first' }, cors);
  const admin = createClient(SUPABASE_URL, SERVICE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });

  // ---- approve a sign-in email change (Deputy Resident Pastor) -------------------------
  if (b.action === 'approve_signin_change') {
    const reqId = typeof b.request_id === 'string' ? b.request_id.trim().toLowerCase() : '';
    if (!UUID.test(reqId)) return json(400, { error: 'Give a valid request' }, cors);

    // The database decides, as the caller, and hands over the address only on success.
    const { data: claimed, error: claimErr } = await asCaller.rpc('claim_signin_email_change', { p_id: reqId });
    if (claimErr) return json(403, { error: safeMessage(claimErr) }, cors);
    const row = Array.isArray(claimed) ? claimed[0] : null;
    const userId = row?.user_id as string | undefined;
    const email = String(row?.new_email ?? '').toLowerCase();
    const giveBack = () => asCaller.rpc('finish_signin_email_change', { p_id: reqId, p_sent: false });
    if (!userId || !validEmail(email)) { await giveBack(); return json(409, { error: 'This request cannot be sent' }, cors); }

    const { data: target, error: targetErr } = await admin.auth.admin.getUserById(userId);
    const oldEmail = target?.user?.email?.toLowerCase();
    if (targetErr || !oldEmail) { await giveBack(); return json(404, { error: 'Leader not found' }, cors); }
    if (oldEmail === email) { await giveBack(); return json(400, { error: 'That is already their sign-in email' }, cors); }

    // T07: the current address is told first; if it cannot be, nothing is sent.
    const errOld = await mail(oldEmail, 'Your G-Squad Planner sign-in email is being changed', [
      'The Deputy Resident Pastor has approved a change of your G-Squad Planner sign-in email to a new address, asked for by the G-Squad Coordinator.',
      'It changes only once the new address confirms. If this is not what you expected, contact the Resident Pastor straight away.',
    ]);
    if (errOld) { await giveBack(); return json(502, { error: errOld }, cors); }

    const { data: link, error: linkErr } = await admin.auth.admin.generateLink({
      type: 'email_change_new',
      email: oldEmail,
      newEmail: email,
      options: { redirectTo: APP_URL },
    });
    // T07: one message for every failure, so whether an address has a login is not revealed.
    if (linkErr || !link.properties?.action_link) { await giveBack(); return json(409, { error: 'Could not prepare the change' }, cors); }
    const errNew = await mail(email, 'Confirm your new G-Squad Planner sign-in email', [
      'Your G-Squad Planner sign-in email is being changed to this address.',
      'It changes only when you confirm with the link below. If you did not expect this, ignore this email.',
    ], link.properties.action_link);
    if (errNew) { await giveBack(); return json(502, { error: errNew }, cors); }
    const { error: doneErr } = await asCaller.rpc('finish_signin_email_change', { p_id: reqId, p_sent: true });
    if (doneErr) return json(500, { error: 'Sent, but the request could not be closed' }, cors);
    return json(200, { status: 'confirmation_sent' }, cors);
  }

  // ---- approve and finish a leader deletion -------------------------------------------
  if (b.action === 'approve_leader_deletion') {
    const reqId = typeof b.request_id === 'string' ? b.request_id.trim().toLowerCase() : '';
    if (!UUID.test(reqId)) return json(400, { error: 'Give a valid request' }, cors);

    // Read it as the caller (the read rule decides), and decide it as the caller if waiting.
    const { data: rq, error: rqErr } = await asCaller
      .from('deletion_requests').select('id, kind, user_id, status, decided_by').eq('id', reqId).maybeSingle();
    if (rqErr || !rq || rq.kind !== 'leader') return json(404, { error: 'Request not found' }, cors);
    if (rq.status === 'pending') {
      const { data: outcome, error: decErr } = await asCaller.rpc('decide_deletion', { p_id: reqId, p_approve: true });
      if (decErr) return json(403, { error: safeMessage(decErr) }, cors);
      if (outcome !== 'approved') return json(409, { error: `Not approved (${String(outcome)})` }, cors);
    } else if (!(rq.status === 'approved' && rq.decided_by === me.user.id)) {
      // Finishing one already approved: only by the Operations Lead who approved it.
      return json(409, { error: 'This request is not waiting for you' }, cors);
    }

    // Block sign-in first, then end roles and switch the account off.
    const { error: banErr } = await admin.auth.admin.updateUserById(rq.user_id as string, { ban_duration: BLOCK_SIGN_IN });
    if (banErr) return json(502, { error: 'Approved, but sign-in could not be blocked yet; try again' }, cors);
    const { error: finErr } = await admin.rpc('finish_leader_deletion', { p_id: reqId });
    if (finErr) return json(500, { error: 'Approved and sign-in blocked, but roles could not be ended yet; try again' }, cors);
    return json(200, { status: 'applied' }, cors);
  }

  return json(400, { error: 'Unknown action' }, cors);
});
