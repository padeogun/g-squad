// -------------------------------------------------------------------------------------
// WhatsApp sending for Edge Functions: Meta's WhatsApp Cloud API only.
//
// Paul decided on 18 Dec 2026 to send through Meta directly, with no Twilio or other
// provider, so there is one sending route to set up, review and secure. Sending is
// switched on only by the secrets (Supabase > Edge Functions > Secrets), so nothing in the
// browser chooses it:
//
//   WHATSAPP_TOKEN          Permanent system-user access token (never a temporary one)
//   WHATSAPP_PHONE_ID       The Phone number ID from WhatsApp > API Setup (not the number)
//   WHATSAPP_TEMPLATE_ID    Name of the approved template, e.g. kyc_invite. Its body has
//                           three variables: {{1}} name, {{2}} session, {{3}} date.
//                           Without it a plain message is sent, which WhatsApp delivers
//                           only within 24 hours of the person last messaging the number.
//   WHATSAPP_TEMPLATE_LANG  The template's language code, matched exactly (default en_GB)
//
// Set-up guide: the "WhatsApp set-up guide for KYC invitations" doc in the project.
// The pure helpers (number format, request building) are unit-tested from src/lib.
// No phone number, token or message text is ever logged.
// -------------------------------------------------------------------------------------

// Graph API version. Meta retires each version about two years after release (v19.0, used
// before, expired on 21 May 2026), so raise this when Meta announces the next expiry.
export const GRAPH_VERSION = 'v26.0';

export interface WhatsAppConfig {
  configured: boolean;
  token?: string;
  phoneId?: string;
  template?: string;
  lang: string;
}

// Reads the secrets once. Sending is configured only when both the token and phone ID are set.
// Review 92 W03: Meta's phone number IDs are digits only. Anything else (for example "." or
// "..", which encodeURIComponent leaves as they are) could move the request, with the token,
// to another Graph API path, so such a value counts as not configured.
export function whatsAppConfig(env: (k: string) => string | undefined): WhatsAppConfig {
  const v = (k: string) => (env(k) ?? '').trim();
  const token = v('WHATSAPP_TOKEN');
  const phoneId = v('WHATSAPP_PHONE_ID');
  return {
    configured: Boolean(token && /^\d{1,30}$/.test(phoneId)),
    token,
    phoneId,
    template: v('WHATSAPP_TEMPLATE_ID'),
    // en_GB matches the guide's template; an exact match is required by Meta.
    lang: v('WHATSAPP_TEMPLATE_LANG') || 'en_GB',
  };
}

// A phone number in international (E.164) form, or null if it cannot be made one.
// Review 56 S09: a local number is converted only when it can be nobody else's: UK mobiles
// (11 digits, 071-079) become +44. Nigerian mobiles in that range all start 070, and other
// local forms (0803..., 01..., 070...) are refused rather than guessed, since a wrong guess
// sends the invite to a stranger. Anything else needs + or 00 and its country code.
export function toE164(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const s = raw.trim().replace(/^whatsapp:/i, '');
  let digits = s.replace(/\D/g, '');
  if (s.startsWith('+')) {
    // already international
  } else if (digits.startsWith('00')) {
    digits = digits.slice(2);
  } else if (/^07[1-9]\d{8}$/.test(digits)) {
    digits = '44' + digits.slice(1); // UK mobile
  } else {
    return null; // no country code we can be sure of
  }
  if (digits.length < 8 || digits.length > 15 || digits.startsWith('0')) return null;
  return '+' + digits;
}

export interface KycMessage {
  name: string;
  session: string;
  date: string; // e.g. "Saturday 14 June 2026", may be ''
  church?: string; // the church's own name (network platform: each church sends as itself)
}

// Template variables must not be empty (Meta refuses the message) and must not carry new
// lines, tabs or runs of 4+ spaces (Meta refuses those too), so values are flattened and
// capped. The cap also keeps a long session name from pushing the body past Meta's limit.
// Review 92 W01/W02: every kind of white space and control character is flattened (not only
// \r \n \t: also U+2028/2029, vertical tab, no-break spaces), and the cap counts whole
// characters, so an emoji at the cut is never split into half a surrogate pair.
export function templateValue(raw: string, fallback: string): string {
  const flat = Array.from(raw.replace(/[\s\p{Cc}]+/gu, ' ').trim()).slice(0, 100).join('').trim();
  return flat || fallback;
}

// The plain text used when no approved template is set.
export function plainText(m: KycMessage): string {
  const when = m.date ? ` on ${m.date}` : '';
  // Each church in the network sends in its own name; TEC Manchester's short name otherwise.
  return `Hi ${m.name}, you're invited to ${m.session}${when}: Know Your Church at ${m.church || 'TEC Manchester'}. We look forward to seeing you!`;
}

// The Cloud API request. With a template, the body variables are {{1}} name, {{2}} session
// and {{3}} date ("soon" when the session has no date yet), matching the email's content.
export function metaRequest(cfg: WhatsAppConfig, to: string, m: KycMessage): { url: string; init: RequestInit } {
  const message: Record<string, unknown> = cfg.template
    ? {
        type: 'template',
        template: {
          name: cfg.template,
          language: { code: cfg.lang },
          components: [{
            type: 'body',
            parameters: [
              { type: 'text', text: templateValue(m.name, 'there') },
              { type: 'text', text: templateValue(m.session, 'Know Your Church') },
              { type: 'text', text: templateValue(m.date, 'soon') },
            ],
          }],
        },
      }
    : { type: 'text', text: { body: plainText(m) } };
  return {
    url: `https://graph.facebook.com/${GRAPH_VERSION}/${encodeURIComponent(cfg.phoneId!)}/messages`,
    init: {
      method: 'POST',
      headers: { Authorization: `Bearer ${cfg.token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ messaging_product: 'whatsapp', to: to.replace(/\D/g, ''), ...message }),
    },
  };
}

// Sends one message. Returns null when accepted, otherwise a short reason for the screen.
export async function sendWhatsApp(cfg: WhatsAppConfig, phone: string | null, m: KycMessage): Promise<string | null> {
  if (!cfg.configured) return 'WhatsApp service is not configured on this server';
  const to = toE164(phone);
  if (!to) return 'The phone number needs a country code (for example +44 7...)';
  const { url, init } = metaRequest(cfg, to, m);
  let res: Response;
  try {
    res = await fetch(url, { ...init, signal: AbortSignal.timeout(20_000) });
  } catch {
    return 'The WhatsApp service could not be reached';
  }
  if (res.status === 429) return 'The WhatsApp service rate limit was reached; try again later';
  if (!res.ok) {
    console.error('kyc whatsapp send failed', res.status); // no number, token or text in logs
    return `WhatsApp service error (${res.status})`;
  }
  return null;
}
