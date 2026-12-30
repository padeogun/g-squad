// -------------------------------------------------------------------------------------
// Edge Function: send-push (migration 94, Paul 30 Dec 2026)
//
//   POST { "action": "tick" }   sends the phone notifications the database has queued, each
//                               once. From the hourly job, and from the app after "Send a test".
//   POST { "action": "key" }    the public signing key, which a browser needs to turn
//                               notifications on. Public by design.
//
// Neither needs a sign-in, as send-absence-emails: a caller can't choose who gets what or what
// it says, and the answer to a tick reveals nothing.
//
// No secrets to set: the signing keys are made here the first time and kept in the database,
// where only the server reads them. ALLOWED_ORIGINS and APP_URL are optional, as elsewhere.
// No device address is ever logged.
// -------------------------------------------------------------------------------------
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2.120.1';
// @deno-types="npm:@types/web-push@3.6.4"
import { generateRequestDetails, generateVAPIDKeys } from 'npm:web-push@4.0.0';
import { corsHeaders, defaultOrigins, parseOrigins, PRODUCTION_ORIGINS } from '../invite-leader/logic.ts';
import { readLimited } from '../_shared/http.ts';
import { allowedEndpoint, isGone, pushPayload, type PushRow } from '../_shared/push.ts';

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const ALLOWED = parseOrigins(Deno.env.get('ALLOWED_ORIGINS'), defaultOrigins(SUPABASE_URL));
// Push services ask who is sending: the app's own address, no personal email.
const SUBJECT = parseOrigins(Deno.env.get('APP_URL'), PRODUCTION_ORIGINS)[0];
const PER_RUN = 400;
const AT_ONCE = 20;
const RUN_BUDGET_MS = 90_000;

interface Keys {
  public_key: string;
  private_key: string;
}

function json(status: number, body: unknown, cors: Record<string, string>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

// Reads the keys; makes them the first time. The database keeps the first pair it is given.
async function keys(admin: SupabaseClient): Promise<Keys | null> {
  const read = await admin.rpc('push_keys_get');
  if (read.error) return null;
  if (read.data?.[0]) return read.data[0] as Keys;
  const made = generateVAPIDKeys();
  const kept = await admin.rpc('push_keys_get', { p_public: made.publicKey, p_private: made.privateKey });
  return (kept.data?.[0] as Keys | undefined) ?? null;
}

async function send(admin: SupabaseClient, row: PushRow, k: Keys): Promise<void> {
  const finish = (error: string | null, gone = false) => admin.rpc('push_finish', { p_id: row.id, p_error: error, p_gone: gone });
  const payload = pushPayload(row.kind);
  if (!payload || !allowedEndpoint(row.endpoint)) return void (await finish('Not a message this app sends'));
  try {
    // The library encrypts for this one device and signs; fetch sends, so a redirect is never followed.
    const r = generateRequestDetails({ endpoint: row.endpoint, keys: { p256dh: row.p256dh, auth: row.auth } }, payload, {
      vapidDetails: { subject: SUBJECT, publicKey: k.public_key, privateKey: k.private_key },
      TTL: 24 * 60 * 60, // a phone that is off for a day misses it, rather than getting it late
      topic: row.kind, // a newer one replaces one still waiting
    });
    const { 'Content-Length': _length, ...headers } = r.headers as Record<string, string>; // fetch sets it
    const res = await fetch(r.endpoint, {
      method: 'POST',
      headers: Object.fromEntries(Object.entries(headers).map(([name, v]) => [name, String(v)])),
      body: new Uint8Array(r.body ?? []),
      redirect: 'manual',
      signal: AbortSignal.timeout(15_000),
    });
    await res.body?.cancel();
    if (!res.ok) console.error('push refused', res.status); // no address in logs
    await finish(res.ok ? null : `The push service refused it (${res.status})`, isGone(res.status));
  } catch {
    await finish('The push service could not be reached');
  }
}

async function tick(admin: SupabaseClient): Promise<boolean> {
  const started = Date.now();
  const k = await keys(admin);
  if (!k) return false;
  // Taken a few at a time, so when time runs out nothing is left marked but unsent (P11).
  for (let n = 0; n < PER_RUN && Date.now() - started < RUN_BUDGET_MS; n += AT_ONCE) {
    const { data, error } = await admin.rpc('push_claim', { p_limit: AT_ONCE });
    if (error) return false;
    const rows = (data ?? []) as PushRow[];
    await Promise.all(rows.map((row) => send(admin, row, k)));
    if (rows.length < AT_ONCE) break;
  }
  return true;
}

Deno.serve(async (req) => {
  const cors = corsHeaders(req.headers.get('Origin'), ALLOWED);
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (req.method !== 'POST') return json(405, { error: 'Method not allowed' }, cors);
  const raw = await readLimited(req, 200);
  if (raw === null) return json(413, { error: 'Request too large' }, cors);
  let action: unknown;
  try {
    action = JSON.parse(raw || '{}')?.action;
  } catch {
    return json(400, { error: 'Body must be JSON' }, cors);
  }
  const admin = createClient(SUPABASE_URL, SERVICE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
  if (action === 'key') {
    const k = await keys(admin);
    return k ? json(200, { key: k.public_key }, cors) : json(503, { error: 'Notifications are not ready yet' }, cors);
  }
  if (action === 'tick') return (await tick(admin)) ? json(200, { ok: true }, cors) : json(500, { error: 'Could not send' }, cors);
  return json(400, { error: 'Unknown action' }, cors);
});
