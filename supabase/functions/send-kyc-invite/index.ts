// -------------------------------------------------------------------------------------
// Edge Function: send-kyc-invite (migration 46)
//
// Sends a KYC (Know Your Church) session invitation via email and/or WhatsApp.
//   POST { "kyc_invitation_id": "<uuid>" }
//   Authorization: Bearer <signed-in user's access token>
//
// Channels are taken from the invitation row (not the request), so the caller cannot
// pick or change them at send time. The service-role key updates status/sent_at after
// sending; RLS allows only the TECi Coordinator and Operations Lead to insert rows.
//
// Function secrets (Supabase > Edge Functions > Secrets):
//   RESEND_API_KEY       Resend API key (email channel)
//   KYC_FROM             "Name <addr@domain>" — sender for KYC invite emails; falls back
//                        to NEWSLETTER_FROM if absent
//   WHATSAPP_TOKEN       Meta Cloud API bearer token (WhatsApp channel)
//   WHATSAPP_PHONE_ID    Meta Cloud API phone number ID
//   WHATSAPP_TEMPLATE_ID Optional: approved template name; plain text is used without it
//   WHATSAPP_TEMPLATE_LANG Optional: BCP-47 language code for the template (default: en)
//   ALLOWED_ORIGINS      Optional; comma-separated allowed browser origins
// -------------------------------------------------------------------------------------
import { createClient } from 'npm:@supabase/supabase-js@2.119.2';
import { corsHeaders, defaultOrigins, parseOrigins } from '../invite-leader/logic.ts';
import { readLimited, validFrom } from '../_shared/newsletter.ts';

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const ANON_KEY    = Deno.env.get('SUPABASE_ANON_KEY')!;
const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const RESEND_KEY  = Deno.env.get('RESEND_API_KEY') ?? '';
const FROM        = validFrom(Deno.env.get('KYC_FROM') ?? Deno.env.get('NEWSLETTER_FROM'));
const WA_TOKEN    = Deno.env.get('WHATSAPP_TOKEN') ?? '';
const WA_PHONE_ID = Deno.env.get('WHATSAPP_PHONE_ID') ?? '';
const ALLOWED     = parseOrigins(Deno.env.get('ALLOWED_ORIGINS'), defaultOrigins(SUPABASE_URL));

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(status: number, body: unknown, cors: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

function esc(s: unknown): string {
  return String(s ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// Formats a date string (ISO or date-only) as "Saturday 14 June 2026" in London time.
function dateLabel(raw: string | null | undefined): string {
  if (!raw) return '';
  const d = new Date(raw);
  if (Number.isNaN(d.getTime())) return '';
  return d.toLocaleDateString('en-GB', {
    timeZone: 'Europe/London',
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    year: 'numeric',
  });
}

// --- Email via Resend ----------------------------------------------------------------

async function sendEmail(
  to: string,
  name: string,
  projectName: string,
  projectStartsAt: string | null,
): Promise<string | null> {
  const C = { blue: '#1B4F93', lime: '#BFD000', ink: '#0E1E3A', muted: '#4A5B73', line: '#D9E3EF', page: '#F3F6FA' };
  const FONT = "Inter,'Segoe UI',Helvetica,Arial,sans-serif";
  const HEAD = "Lexend,'Segoe UI',Helvetica,Arial,sans-serif";
  const when = dateLabel(projectStartsAt);
  const subject = `You're invited to ${projectName} — Know Your Church`;

  const html = `<!doctype html>
<html lang="en-GB"><head><meta charset="utf-8"><title>${esc(subject)}</title></head>
<body style="margin:0;padding:0;background:${C.page};">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:${C.page};"><tr><td align="center" style="padding:24px 12px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border:1px solid ${C.line};border-radius:16px;overflow:hidden;">
<tr><td style="padding:28px 32px;background:${C.blue};">
  <p style="margin:0;font:700 12px ${HEAD};letter-spacing:.18em;color:${C.lime};">THE ELEVATION CHURCH MANCHESTER</p>
  <p style="margin:6px 0 0 0;font:600 13px ${FONT};color:#DCE7F5;">Know Your Church</p>
</td></tr>
<tr><td style="padding:28px 32px;">
  <p style="margin:0 0 14px 0;font:400 15px/1.6 ${FONT};color:${C.ink};">Hi ${esc(name)},</p>
  <p style="margin:0 0 14px 0;font:400 15px/1.6 ${FONT};color:${C.ink};">You are invited to <strong>${esc(projectName)}</strong>${when ? ` on <strong>${esc(when)}</strong>` : ''}.</p>
  <p style="margin:0 0 14px 0;font:400 15px/1.6 ${FONT};color:${C.ink};">Know Your Church is a session for people who are new to or exploring the G-Squad family, where you will find out more about who we are and how we serve together.</p>
  <p style="margin:0 0 24px 0;font:400 15px/1.6 ${FONT};color:${C.ink};">We look forward to seeing you there. If you have any questions, please reply to this email.</p>
  <p style="margin:0;font:400 14px/1.6 ${FONT};color:${C.muted};">With love,<br>The TEC Manchester G-Squad team</p>
</td></tr>
</table></td></tr></table></body></html>`;

  const text = [
    `Hi ${name},`,
    '',
    `You are invited to ${projectName}${when ? ` on ${when}` : ''}.`,
    '',
    'Know Your Church is a session for people who are new to or exploring the G-Squad family, where you will find out more about who we are and how we serve together.',
    '',
    'We look forward to seeing you there. If you have any questions, please reply to this email.',
    '',
    'With love,',
    'The TEC Manchester G-Squad team',
  ].join('\n');

  let res: Response;
  try {
    res = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${RESEND_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ from: FROM, to: [to], subject, html, text }),
      signal: AbortSignal.timeout(20_000),
    });
  } catch {
    return 'The email service could not be reached';
  }
  if (res.status === 429) return 'The email service rate limit was reached; try again later';
  if (!res.ok) {
    console.error('kyc email send failed', res.status); // no address in logs
    return `Email service error (${res.status})`;
  }
  return null;
}

// --- WhatsApp via Meta Cloud API ----------------------------------------------------
// When WHATSAPP_TEMPLATE_ID is set, sends an approved template message (required for
// contacts outside the 24-hour session window). Without it, falls back to a plain text
// message (works within the 24-hour window after the contact last messaged the number).

async function sendWhatsApp(
  to: string,
  name: string,
  projectName: string,
): Promise<string | null> {
  const templateId   = Deno.env.get('WHATSAPP_TEMPLATE_ID') ?? '';
  const templateLang = Deno.env.get('WHATSAPP_TEMPLATE_LANG') ?? 'en';
  const toDigits     = to.replace(/\D/g, '');

  const message: Record<string, unknown> = templateId
    ? {
        type: 'template',
        template: {
          name: templateId,
          language: { code: templateLang },
          components: [
            {
              type: 'body',
              parameters: [
                { type: 'text', text: name },
                { type: 'text', text: projectName },
              ],
            },
          ],
        },
      }
    : {
        type: 'text',
        text: {
          body: `Hi ${name}, you're invited to ${projectName} — Know Your Church at TEC Manchester. We look forward to seeing you!`,
        },
      };

  let res: Response;
  try {
    res = await fetch(`https://graph.facebook.com/v19.0/${WA_PHONE_ID}/messages`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${WA_TOKEN}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ messaging_product: 'whatsapp', to: toDigits, ...message }),
      signal: AbortSignal.timeout(20_000),
    });
  } catch {
    return 'The WhatsApp service could not be reached';
  }
  if (res.status === 429) return 'The WhatsApp service rate limit was reached; try again later';
  if (!res.ok) {
    console.error('kyc whatsapp send failed', res.status); // no phone number in logs
    return `WhatsApp service error (${res.status})`;
  }
  return null;
}

// ------------------------------------------------------------------------------------

Deno.serve(async (req) => {
  const origin = req.headers.get('Origin');
  const cors   = corsHeaders(origin, ALLOWED);

  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (req.method !== 'POST')    return json(405, { error: 'Method not allowed' }, cors);
  if (!origin || !ALLOWED.includes(origin)) return json(403, { error: 'Not allowed from this site' }, cors);

  const authHeader = req.headers.get('Authorization') ?? '';
  if (!authHeader.startsWith('Bearer ')) return json(401, { error: 'Sign in first' }, cors);

  const raw = await readLimited(req, 200);
  if (raw === null) return json(413, { error: 'Request too large' }, cors);
  let body: unknown;
  try { body = JSON.parse(raw); } catch { return json(400, { error: 'Body must be JSON' }, cors); }
  if (typeof body !== 'object' || body === null) return json(400, { error: 'Body must be a JSON object' }, cors);
  const b = body as Record<string, unknown>;
  const invId = typeof b.kyc_invitation_id === 'string' ? b.kyc_invitation_id.trim().toLowerCase() : '';
  if (!UUID.test(invId)) return json(400, { error: 'Give a valid kyc_invitation_id' }, cors);

  // Verify sign-in and role before touching any invitation data.
  const asCaller = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await asCaller.auth.getUser();
  if (userError || !userData.user) return json(401, { error: 'Sign in first' }, cors);

  const { data: myRoles, error: rolesError } = await asCaller
    .from('role_assignments')
    .select('role')
    .eq('user_id', userData.user.id)
    .eq('is_active', true);
  if (rolesError) return json(500, { error: 'Could not check your roles' }, cors);
  const canSend = (myRoles ?? []).some(
    (r) => r.role === 'teci_coordinator' || r.role === 'operations_lead',
  );
  if (!canSend) {
    return json(403, { error: 'Only the TECi Coordinator or Operations Lead can send KYC invitations' }, cors);
  }

  // Load the invitation and its project AS THE CALLER, so the database's read rule decides
  // (own church, an active TECi Coordinator or Operations Lead account). Review 51, K06:
  // loading with the service key let a known id from another church, or a switched-off
  // account, through. The service key is used only for the status update at the end,
  // which the browser-side rules deliberately do not allow.
  const { data: inv, error: invErr } = await asCaller
    .from('kyc_invitations')
    .select('id, church_id, project_id, invitee_name, invitee_email, invitee_phone, channels, channels_sent, status')
    .eq('id', invId)
    .maybeSingle();
  if (invErr || !inv) return json(404, { error: 'Invitation not found' }, cors);
  if (inv.status === 'sent') return json(200, { already_sent: true }, cors);

  const admin = createClient(SUPABASE_URL, SERVICE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // Claim it in the database (migration 49) before sending anything. In one step this
  // refuses a second send at the same time, enforces "one resend only", works out which
  // channels are still to send (a resend repeats only what failed) and, until the Resident
  // Pastor switches KYC sending on, keeps only leaders' own addresses and numbers.
  const { data: claimData, error: claimErr } = await admin.rpc('kyc_claim_send', { p_invitation_id: invId });
  if (claimErr) return json(500, { error: 'Could not start sending' }, cors);
  const claim = (claimData ?? {}) as { ok?: boolean; reason?: string; channels?: string[]; held?: string[] };
  if (!claim.ok) {
    const why: Record<string, [number, string]> = {
      already_sent:    [200, 'Already sent'],
      in_progress:     [409, 'This invitation is being sent now'],
      no_resends_left: [409, 'This invitation has already been resent once'],
      test_mode:       [409, 'Not sent: KYC sending is in test mode until the Resident Pastor switches it on (only leaders\' own addresses and numbers receive messages)'],
      nothing_to_send: [409, 'Nothing left to send'],
      not_found:       [404, 'Invitation not found'],
    };
    const [code, message] = why[claim.reason ?? ''] ?? [409, 'Not sent'];
    if (claim.reason === 'already_sent') return json(200, { already_sent: true }, cors);
    return json(code, { error: message, reason: claim.reason }, cors);
  }

  const { data: project } = await asCaller
    .from('projects')
    .select('name, starts_at')
    .eq('id', inv.project_id)
    .maybeSingle();

  const projectName    = (project as { name?: string } | null)?.name ?? 'Know Your Church';
  const projectStartsAt: string | null = (project as { starts_at?: string } | null)?.starts_at ?? null;
  // Only the channels the claim allowed; channels held back in test mode are not attempted.
  const channels: string[] = Array.isArray(claim.channels) ? claim.channels : [];
  const held: string[] = Array.isArray(claim.held) ? claim.held : [];
  const alreadySent: string[] = Array.isArray(inv.channels_sent) ? inv.channels_sent : [];
  const errors: string[] = [];
  const sentNow: string[] = [];

  if (channels.includes('email')) {
    const err = (!RESEND_KEY || !FROM)
      ? 'Email service is not configured on this server'
      : !inv.invitee_email
      ? 'No email address on this invitation'
      : await sendEmail(inv.invitee_email, inv.invitee_name, projectName, projectStartsAt);
    if (err) errors.push(`email: ${err}`); else sentNow.push('email');
  }

  if (channels.includes('whatsapp')) {
    const err = (!WA_TOKEN || !WA_PHONE_ID)
      ? 'WhatsApp service is not configured on this server'
      : !inv.invitee_phone
      ? 'No phone number on this invitation'
      : await sendWhatsApp(inv.invitee_phone, inv.invitee_name, projectName);
    if (err) errors.push(`whatsapp: ${err}`); else sentNow.push('whatsapp');
  }
  for (const h of held) errors.push(`${h}: held back (test mode)`);

  // Overall state across all the invitation's channels, counting what went earlier.
  const allSent = [...new Set([...alreadySent, ...sentNow])];
  const wanted  = Array.isArray(inv.channels) ? inv.channels : [];
  const status  = allSent.length === 0 ? 'failed' : wanted.every((c) => allSent.includes(c)) ? 'sent' : 'partial';

  await admin.from('kyc_invitations').update({
    status,
    channels_sent: allSent,
    claimed_at:    null,
    sent_at:       sentNow.length ? new Date().toISOString() : undefined,
    error_detail:  errors.length ? errors.join('; ').slice(0, 500) : null,
  }).eq('id', invId);

  if (status === 'failed') return json(502, { error: errors.join('; ') }, cors);
  return json(200, { status }, cors);
});
