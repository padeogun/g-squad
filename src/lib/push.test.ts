// Checks the parts of phone notifications that need no browser permission: what a message may
// say and where it may be sent (shared with the send-push function), and spotting iPhones.
import { readFileSync } from 'node:fs';
import { describe, expect, it, vi } from 'vitest';
import { allowedEndpoint, isGone, pushPayload } from '../../supabase/functions/_shared/push';
import { isAppleMobile, keyBytes } from './push';

vi.mock('./supabase', () => ({ supabase: {} }));

describe('allowedEndpoint', () => {
  it.each([
    'https://fcm.googleapis.com/fcm/send/abc',
    'https://web.push.apple.com/abc',
    'https://updates.push.services.mozilla.com/wpush/v2/abc',
    'https://wns2-by3p.notify.windows.com/w/?token=abc',
  ])('sends to %s', (url) => expect(allowedEndpoint(url)).toBe(true));
  it.each([
    'http://fcm.googleapis.com/x',
    'https://fcm.googleapis.com.evil.example/x',
    'https://evilpush.apple.com.example/x',
    'https://evil-push.apple.com@evil.example/x',
    'https://fcm.googleapis.com:8443/x',
    'https://169.254.169.254/latest',
    'https://notify.windows.com.evil.example/',
    'not a url',
  ])('refuses %s', (url) => expect(allowedEndpoint(url)).toBe(false));
});

describe('messages', () => {
  it('are fixed words with a page of the app to open', () => {
    for (const kind of ['team_roles', 'test']) {
      const m = JSON.parse(pushPayload(kind)!);
      expect(m.path).toMatch(/^\/[a-z-]+$/);
      expect(m.tag).toBe(kind);
    }
    expect(pushPayload('anything else')).toBeNull();
  });
  it('forgets a device only when it has gone', () => {
    expect([404, 410].every(isGone)).toBe(true);
    expect([200, 201, 401, 429, 500].some(isGone)).toBe(false);
  });
});

describe('this device', () => {
  it('knows an iPhone, an iPad and a Mac apart', () => {
    expect(isAppleMobile('Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)', 5)).toBe(true);
    expect(isAppleMobile('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)', 5)).toBe(true);
    expect(isAppleMobile('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)', 0)).toBe(false);
    expect(isAppleMobile('Mozilla/5.0 (Linux; Android 15)', 5)).toBe(false);
  });
  it('turns the key into bytes', () => expect([...keyBytes('_-8A')]).toEqual([255, 239, 0]));
});

// The worker outlives a visit, so it must never cache leaders' data or answer page requests.
it('the notification worker keeps nothing and serves nothing', () => {
  const sw = readFileSync('public/sw.js', 'utf8');
  expect(sw).not.toMatch(/addEventListener\('fetch'|caches\.|indexedDB|importScripts/);
});
