// -------------------------------------------------------------------------------------
// Edge Function: send-absence-emails (migration 65, Paul 8 Dec 2026)
//
//   POST { "action": "tick" }
//     From the database's pg_cron job every 5 minutes, and from the app straight after a
//     leader books, decides, cancels or ends time off (so emails go out at once). Needs no
//     sign-in: it only sends what the database has queued (public.absence_email_claim, which
//     only the service role may call), each email once. SECURITY REVIEW 76 (C04): the answer
//     says nothing (no counts), so polling it reveals nothing about time-off activity.
//
// Who gets which email is decided in the database, in the same transaction as the change.
// What each says is in ../_shared/absence.ts; emails never carry the leader's reason.
//
// Function secrets (Supabase > Edge Functions > Secrets):
//   RESEND_API_KEY        the Resend API key (never in the app or the repository)
//   ABSENCE_FROM          e.g. "G-Squad Planner <planner@tecmanchester.org>"; falls back to
//                         ACCOUNT_FROM, then NEWSLETTER_FROM
//   APP_URL               optional; the app's address for links (defaults to the live app)
//   ALLOWED_ORIGINS       optional; as invite-leader
// No address is ever logged.
// -------------------------------------------------------------------------------------
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2.119.2';
import { corsHeaders, defaultOrigins, parseOrigins, PRODUCTION_ORIGINS } from '../invite-leader/logic.ts';
import { readLimited, validFrom } from '../_shared/http.ts';
import { validEmail } from '../_shared/account.ts';
import { renderAbsenceEmail, undeliverable, type AbsenceEmailRow } from '../_shared/absence.ts';

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const RESEND_KEY = Deno.env.get('RESEND_API_KEY') ?? '';
const FROM = validFrom(Deno.env.get('ABSENCE_FROM') ?? Deno.env.get('ACCOUNT_FROM') ?? Deno.env.get('NEWSLETTER_FROM'));
const ALLOWED = parseOrigins(Deno.env.get('ALLOWED_ORIGINS'), defaultOrigins(SUPABASE_URL));
// Links in emails go to the app; only an allowed origin may be used for them.
const APP_URL = parseOrigins(Deno.env.get('APP_URL'), PRODUCTION_ORIGINS)[0];
// Emails per run: well inside the function's time limit; the next run carries on.
const PER_RUN = 40;
// C07: stop starting new sends after this long, well inside the function's time limit.
const RUN_BUDGET_MS = 90_000;

function json(status: number, body: unknown, cors: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

// One email through Resend. The queue row's id is the idempotency key, so a run that dies
// after sending and before recording can never send the same email twice. Returns null when
// accepted (or already accepted), otherwise a short reason that is safe to store.
async function send(row: AbsenceEmailRow): Promise<string | null> {
  const mail = renderAbsenceEmail(row, APP_URL);
  let res: Response;
  try {
    res = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${RESEND_KEY}`,
        'Content-Type': 'application/json',
        'Idempotency-Key': `gsquad-absence-${row.id}`,
      },
      body: JSON.stringify({ from: FROM, to: [row.to_email], subject: mail.subject, html: mail.html, text: mail.text }),
      signal: AbortSignal.timeout(20_000),
    });
  } catch {
    return 'The email service could not be reached';
  }
  if (res.ok || res.status === 409) return null;
  console.error('absence email failed', res.status); // no address in logs
  return res.status === 429 ? 'The email service limit was reached; tried again later' : `The email service refused it (${res.status})`;
}

async function tick(admin: SupabaseClient): Promise<Response> {
  const started = Date.now();
  const { data, error } = await admin.rpc('absence_email_claim', { p_limit: PER_RUN });
  if (error) return json(500, { error: 'Could not read the queue' });
  for (const row of (data ?? []) as AbsenceEmailRow[]) {
    // Rows left claimed are tried again by a later run (after 15 minutes).
    if (Date.now() - started > RUN_BUDGET_MS) break;
    // An address that can never receive email is closed for good, not retried.
    if (!validEmail(row.to_email ?? '') || undeliverable(row.to_email)) {
      await admin.rpc('absence_email_finish', { p_id: row.id, p_error: 'No deliverable address', p_final: true });
      continue;
    }
    const failure = await send(row);
    await admin.rpc('absence_email_finish', { p_id: row.id, p_error: failure });
  }
  return json(200, { ok: true });
}

Deno.serve(async (req) => {
  const origin = req.headers.get('Origin');
  const cors = corsHeaders(origin, ALLOWED);
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (req.method !== 'POST') return json(405, { error: 'Method not allowed' }, cors);
  if (!RESEND_KEY || !FROM) return json(503, { error: 'The email service is not set up yet' }, cors);

  const raw = await readLimited(req, 200);
  if (raw === null) return json(413, { error: 'Request too large' }, cors);
  let body: { action?: unknown };
  try {
    body = JSON.parse(raw || '{}');
  } catch {
    return json(400, { error: 'Body must be JSON' }, cors);
  }
  if (body.action !== 'tick') return json(400, { error: 'Unknown action' }, cors);

  const admin = createClient(SUPABASE_URL, SERVICE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
  const r = await tick(admin);
  // The app calls tick after a change: let it read the answer.
  for (const [k, v] of Object.entries(cors)) r.headers.set(k, v);
  return r;
});
