// Tests for WhatsApp sending (supabase/functions/_shared/whatsapp.ts): configuration, number
// format and the Meta Cloud API request (Meta only since 18 Dec 2026). No network is used.
import { describe, expect, it } from 'vitest';
import { GRAPH_VERSION, metaRequest, plainText, templateValue, toE164, whatsAppConfig } from '../../supabase/functions/_shared/whatsapp';

const env = (vals: Record<string, string>) => (k: string) => vals[k];

describe('whatsAppConfig', () => {
  it('is configured only with both the Meta token and phone ID', () => {
    expect(whatsAppConfig(env({ WHATSAPP_TOKEN: 'm', WHATSAPP_PHONE_ID: '1' })).configured).toBe(true);
    expect(whatsAppConfig(env({ WHATSAPP_TOKEN: 'm' })).configured).toBe(false);
    expect(whatsAppConfig(env({ WHATSAPP_TOKEN: ' ', WHATSAPP_PHONE_ID: '1' })).configured).toBe(false);
  });
  it('refuses a phone ID that is not digits (review 92 W03)', () => {
    for (const id of ['..', '.', '1/../x', '123?a=b', '+447700900123']) {
      expect(whatsAppConfig(env({ WHATSAPP_TOKEN: 'm', WHATSAPP_PHONE_ID: id })).configured).toBe(false);
    }
  });
  it('ignores Twilio secrets, which are no longer used', () => {
    expect(whatsAppConfig(env({ TWILIO_ACCOUNT_SID: 'AC1', TWILIO_AUTH_TOKEN: 't', TWILIO_WHATSAPP_FROM: '+441610000000' })).configured).toBe(false);
  });
  it('defaults the template language to en_GB', () => {
    expect(whatsAppConfig(env({})).lang).toBe('en_GB');
    expect(whatsAppConfig(env({ WHATSAPP_TEMPLATE_LANG: 'en' })).lang).toBe('en');
  });
});

describe('toE164', () => {
  it('reads UK and international numbers', () => {
    expect(toE164('+44 7700 900123')).toBe('+447700900123');
    expect(toE164('0044 7700 900123')).toBe('+447700900123');
    expect(toE164('+234 803 123 4567')).toBe('+2348031234567');
  });
  it('refuses numbers without a country it can be sure of', () => {
    expect(toE164('8031234567')).toBeNull();
    // Review 56 S09: only UK mobiles (071-079) are converted; other local forms are not guessed.
    expect(toE164('07700 900123')).toBe('+447700900123');
    expect(toE164('07031234567')).toBeNull(); // Nigerian 070x
    expect(toE164('08031234567')).toBeNull(); // Nigerian 080x
    expect(toE164('01612345678')).toBeNull(); // UK landline: no WhatsApp guess
    expect(toE164('')).toBeNull();
    expect(toE164('+12')).toBeNull();
  });
});

describe('requests', () => {
  const m = { name: 'Ada', session: 'KYC December', date: 'Saturday 12 December 2026' };
  it('uses a current Graph API version, not the retired v19.0', () => {
    expect(GRAPH_VERSION).not.toBe('v19.0');
    expect(Number(GRAPH_VERSION.slice(1))).toBeGreaterThanOrEqual(25);
  });
  it('sends the template with name, session and date', () => {
    const c = whatsAppConfig(env({ WHATSAPP_TOKEN: 'm', WHATSAPP_PHONE_ID: '123', WHATSAPP_TEMPLATE_ID: 'kyc_invite' }));
    const { url, init } = metaRequest(c, '+447700900123', m);
    expect(url).toBe(`https://graph.facebook.com/${GRAPH_VERSION}/123/messages`);
    expect((init.headers as Record<string, string>).Authorization).toBe('Bearer m');
    const body = JSON.parse(String(init.body));
    expect(body.to).toBe('447700900123');
    expect(body.template.name).toBe('kyc_invite');
    expect(body.template.language.code).toBe('en_GB');
    expect(body.template.components[0].parameters.map((p: { text: string }) => p.text))
      .toEqual(['Ada', 'KYC December', 'Saturday 12 December 2026']);
  });
  it('fills an empty date with "soon" and flattens values Meta would refuse', () => {
    const c = whatsAppConfig(env({ WHATSAPP_TOKEN: 'm', WHATSAPP_PHONE_ID: '123', WHATSAPP_TEMPLATE_ID: 'kyc_invite' }));
    const body = JSON.parse(String(metaRequest(c, '+447700900123', { name: 'Ada\nB', session: 'KYC    Jan', date: '' }).init.body));
    expect(body.template.components[0].parameters.map((p: { text: string }) => p.text)).toEqual(['Ada B', 'KYC Jan', 'soon']);
  });
  it('sends plain text without a template', () => {
    const c = whatsAppConfig(env({ WHATSAPP_TOKEN: 'm', WHATSAPP_PHONE_ID: '123' }));
    const body = JSON.parse(String(metaRequest(c, '+447700900123', m).init.body));
    expect(body.type).toBe('text');
    expect(body.text.body).toBe(plainText(m));
  });
  it('keeps the phone ID inside the path', () => {
    const c = whatsAppConfig(env({ WHATSAPP_TOKEN: 'm', WHATSAPP_PHONE_ID: '1/../x?y' }));
    expect(metaRequest(c, '+447700900123', m).url).toBe(`https://graph.facebook.com/${GRAPH_VERSION}/1%2F..%2Fx%3Fy/messages`);
  });
});

describe('templateValue', () => {
  it('caps long values and falls back when empty', () => {
    expect(templateValue('x'.repeat(300), 'f')).toHaveLength(100);
    expect(templateValue('  \t ', 'f')).toBe('f');
  });
  it('flattens every kind of line break and white space (review 92 W02)', () => {
    expect(templateValue('a\u2028b\u2029c\vd\fe\u00a0\u00a0\u00a0\u00a0f\u0000g', 'x')).toBe('a b c d e f g');
  });
  it('never cuts an emoji in half (review 92 W01)', () => {
    const v = templateValue('x'.repeat(99) + '😀😀', 'f');
    expect(Array.from(v)).toHaveLength(100);
    expect(v.endsWith('😀')).toBe(true);
    expect(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])/.test(v)).toBe(false);
  });
});

// Network platform (migration 67): each church sends the KYC invitation in its own name.
describe('plainText church name', () => {
  it('uses the church named on the message', () => {
    expect(plainText({ name: 'Ada', session: 'KYC', date: '', church: 'TEC Leeds' })).toContain('Know Your Church at TEC Leeds.');
  });
  it('falls back to TEC Manchester when no church is given', () => {
    expect(plainText({ name: 'Ada', session: 'KYC', date: '' })).toContain('Know Your Church at TEC Manchester.');
  });
});
