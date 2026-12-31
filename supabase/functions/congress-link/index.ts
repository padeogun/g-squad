// -------------------------------------------------------------------------------------
// Edge Function: congress-link (migration 95)
//
// Members' Congress companion pages (/c/<token> in the app). Members do not sign in, so the
// link's random token is the only proof; the database stores only its SHA-256 hash and decides
// what the link may do today.
//
//   POST { "token": "…", "action": "see", "data": {} }   answers with what the page shows.
//
// Every request is a POST from the app's own pages, so a program that only opens links (a
// message preview, a mail scanner) changes nothing. The service-role key is used for one
// database function, public.congress_member, which accepts the service role alone. Nothing is
// written to the function's log: neither tokens nor answers.
// -------------------------------------------------------------------------------------
import { createClient } from 'npm:@supabase/supabase-js@2.120.1';
import { corsHeaders, defaultOrigins, parseOrigins } from '../invite-leader/logic.ts';
import { readLimited } from '../_shared/http.ts';
import { readAsk } from './logic.ts';

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const ALLOWED = parseOrigins(Deno.env.get('ALLOWED_ORIGINS'), defaultOrigins(SUPABASE_URL));
const admin = createClient(SUPABASE_URL, SERVICE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });

function json(status: number, body: unknown, cors: Record<string, string>): Response {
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
  if (!origin || !ALLOWED.includes(origin)) return json(403, { error: 'Not allowed from this site' }, cors);

  // Room for three answers of 600 letters in any alphabet, and no more.
  const raw = await readLimited(req, 12_000);
  if (raw === null) return json(413, { error: 'Request too large' }, cors);
  let body: unknown;
  try {
    body = JSON.parse(raw);
  } catch {
    return json(400, { error: 'Body must be JSON' }, cors);
  }
  const ask = readAsk(body);
  if (ask === null) return json(400, { error: 'Bad request' }, cors);
  if (ask === 'invalid') return json(200, { state: 'invalid' }, cors);

  const { data, error } = await admin.rpc('congress_member', { p_token: ask.token, p_action: ask.action, p_data: ask.data });
  return error ? json(500, { error: 'Try again later' }, cors) : json(200, data, cors);
});
