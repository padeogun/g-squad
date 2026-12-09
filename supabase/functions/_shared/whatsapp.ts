// -------------------------------------------------------------------------------------
// WhatsApp sending for Edge Functions (Paul, 4 Dec 2026): Twilio first, Meta Cloud API as the
// fallback. Which one is used depends only on which secrets are set (Supabase > Edge
// Functions > Secrets), so nothing in the browser chooses it.
//
//   Twilio (preferred):
//     TWILIO_ACCOUNT_SID      Account SID (starts AC)
//     TWILIO_AUTH_TOKEN       Auth token
//     TWILIO_WHATSAPP_FROM    The WhatsApp sender, e.g. +441612345678 (or whatsapp:+44...)
//     TWILIO_KYC_CONTENT_SID  Optional: approved WhatsApp template (Content SID, starts HX),
//                             variables {{1}} name, {{2}} session, {{3}} date. Without it a
//                             plain message is sent, which WhatsApp delivers only within 24
//                             hours of the person last messaging the number.
//   Meta Cloud API (fallback): WHATSAPP_TOKEN, WHATSAPP_PHONE_ID, optional
//     WHATSAPP_TEMPLATE_ID and WHATSAPP_TEMPLATE_LANG (as before).
//
// The pure helpers (number format, request building) are unit-tested from src/lib.
// No phone number or message text is ever logged.
// -------------------------------------------------------------------------------------

export interface WhatsAppConfig {
  provider: 'twilio' | 'meta' | null;
  twilioSid?: string;
  twilioToken?: string;
  twilioFrom?: string;
  twilioContentSid?: string;
  metaToken?: string;
  metaPhoneId?: string;
  metaTemplate?: string;
  metaLang?: string;
}

// Reads the secrets once. Twilio wins when its three required secrets are all set.
export function whatsAppConfig(env: (k: string) => string | undefined): WhatsAppConfig {
  const v = (k: string) => (env(k) ?? '').trim();
  const cfg: WhatsAppConfig = {
    provider: null,
    twilioSid: v('TWILIO_ACCOUNT_SID'),
    twilioToken: v('TWILIO_AUTH_TOKEN'),
    twilioFrom: v('TWILIO_WHATSAPP_FROM'),
    twilioContentSid: v('TWILIO_KYC_CONTENT_SID'),
    metaToken: v('WHATSAPP_TOKEN'),
    metaPhoneId: v('WHATSAPP_PHONE_ID'),
    metaTemplate: v('WHATSAPP_TEMPLATE_ID'),
    metaLang: v('WHATSAPP_TEMPLATE_LANG') || 'en',
  };
  if (cfg.twilioSid && cfg.twilioToken && cfg.twilioFrom) cfg.provider = 'twilio';
  else if (cfg.metaToken && cfg.metaPhoneId) cfg.provider = 'meta';
  return cfg;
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

// The plain text used when no approved template is set.
export function plainText(m: KycMessage): string {
  const when = m.date ? ` on ${m.date}` : '';
  // Each church in the network sends in its own name; TEC Manchester's short name otherwise.
  return `Hi ${m.name}, you're invited to ${m.session}${when}: Know Your Church at ${m.church || 'TEC Manchester'}. We look forward to seeing you!`;
}

// The Twilio Messages API request (form-encoded, Basic auth).
export function twilioRequest(cfg: WhatsAppConfig, to: string, m: KycMessage): { url: string; init: RequestInit } {
  // Review 56 S09: the prefix is matched in any case.
  const from = /^whatsapp:/i.test(cfg.twilioFrom!) ? `whatsapp:${cfg.twilioFrom!.slice(9)}` : `whatsapp:${cfg.twilioFrom}`;
  const form = new URLSearchParams({ From: from, To: `whatsapp:${to}` });
  if (cfg.twilioContentSid) {
    form.set('ContentSid', cfg.twilioContentSid);
    form.set('ContentVariables', JSON.stringify({ '1': m.name, '2': m.session, '3': m.date || 'soon' }));
  } else {
    form.set('Body', plainText(m));
  }
  return {
    url: `https://api.twilio.com/2010-04-01/Accounts/${encodeURIComponent(cfg.twilioSid!)}/Messages.json`,
    init: {
      method: 'POST',
      headers: {
        Authorization: 'Basic ' + btoa(`${cfg.twilioSid}:${cfg.twilioToken}`),
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: form.toString(),
    },
  };
}

// The Meta Cloud API request (unchanged behaviour from migration 46).
export function metaRequest(cfg: WhatsAppConfig, to: string, m: KycMessage): { url: string; init: RequestInit } {
  const message: Record<string, unknown> = cfg.metaTemplate
    ? {
        type: 'template',
        template: {
          name: cfg.metaTemplate,
          language: { code: cfg.metaLang },
          components: [{ type: 'body', parameters: [{ type: 'text', text: m.name }, { type: 'text', text: m.session }] }],
        },
      }
    : { type: 'text', text: { body: plainText(m) } };
  return {
    url: `https://graph.facebook.com/v19.0/${encodeURIComponent(cfg.metaPhoneId!)}/messages`,
    init: {
      method: 'POST',
      headers: { Authorization: `Bearer ${cfg.metaToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ messaging_product: 'whatsapp', to: to.replace(/\D/g, ''), ...message }),
    },
  };
}

// Sends one message. Returns null when accepted, otherwise a short reason for the screen.
export async function sendWhatsApp(cfg: WhatsAppConfig, phone: string | null, m: KycMessage): Promise<string | null> {
  if (!cfg.provider) return 'WhatsApp service is not configured on this server';
  const to = toE164(phone);
  if (!to) return 'The phone number needs a country code (for example +44 7...)';
  const { url, init } = cfg.provider === 'twilio' ? twilioRequest(cfg, to, m) : metaRequest(cfg, to, m);
  let res: Response;
  try {
    res = await fetch(url, { ...init, signal: AbortSignal.timeout(20_000) });
  } catch {
    return 'The WhatsApp service could not be reached';
  }
  if (res.status === 429) return 'The WhatsApp service rate limit was reached; try again later';
  if (!res.ok) {
    console.error(`kyc whatsapp send failed (${cfg.provider})`, res.status); // no number or text in logs
    return `WhatsApp service error (${res.status})`;
  }
  return null;
}
