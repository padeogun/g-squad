// Tests for WhatsApp sending (supabase/functions/_shared/whatsapp.ts): provider choice,
// number format and the Twilio / Meta requests. No network is used.
import { describe, expect, it } from 'vitest';
import { metaRequest, plainText, toE164, twilioRequest, whatsAppConfig } from '../../supabase/functions/_shared/whatsapp';

const env = (vals: Record<string, string>) => (k: string) => vals[k];

describe('whatsAppConfig', () => {
  it('prefers Twilio when its secrets are set', () => {
    const c = whatsAppConfig(env({ TWILIO_ACCOUNT_SID: 'AC1', TWILIO_AUTH_TOKEN: 't', TWILIO_WHATSAPP_FROM: '+441610000000', WHATSAPP_TOKEN: 'm', WHATSAPP_PHONE_ID: '1' }));
    expect(c.provider).toBe('twilio');
  });
  it('falls back to Meta, then to none', () => {
    expect(whatsAppConfig(env({ WHATSAPP_TOKEN: 'm', WHATSAPP_PHONE_ID: '1' })).provider).toBe('meta');
    expect(whatsAppConfig(env({ TWILIO_ACCOUNT_SID: 'AC1' })).provider).toBeNull();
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
  it('builds a Twilio template message', () => {
    const c = whatsAppConfig(env({ TWILIO_ACCOUNT_SID: 'AC1', TWILIO_AUTH_TOKEN: 't', TWILIO_WHATSAPP_FROM: '+441610000000', TWILIO_KYC_CONTENT_SID: 'HX9' }));
    const { url, init } = twilioRequest(c, '+447700900123', m);
    expect(url).toBe('https://api.twilio.com/2010-04-01/Accounts/AC1/Messages.json');
    const body = new URLSearchParams(String(init.body));
    expect(body.get('From')).toBe('whatsapp:+441610000000');
    expect(body.get('To')).toBe('whatsapp:+447700900123');
    expect(body.get('ContentSid')).toBe('HX9');
    expect(JSON.parse(body.get('ContentVariables')!)).toEqual({ '1': 'Ada', '2': 'KYC December', '3': 'Saturday 12 December 2026' });
    expect(body.get('Body')).toBeNull();
  });
  it('sends plain text through Twilio without a template', () => {
    const c = whatsAppConfig(env({ TWILIO_ACCOUNT_SID: 'AC1', TWILIO_AUTH_TOKEN: 't', TWILIO_WHATSAPP_FROM: 'WhatsApp:+441610000000' }));
    const body = new URLSearchParams(String(twilioRequest(c, '+447700900123', m).init.body));
    expect(body.get('From')).toBe('whatsapp:+441610000000');
    expect(body.get('Body')).toBe(plainText(m));
  });
  it('keeps the Meta request as before', () => {
    const c = whatsAppConfig(env({ WHATSAPP_TOKEN: 'm', WHATSAPP_PHONE_ID: '123' }));
    const { url, init } = metaRequest(c, '+447700900123', m);
    expect(url).toBe('https://graph.facebook.com/v19.0/123/messages');
    expect(JSON.parse(String(init.body)).to).toBe('447700900123');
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
