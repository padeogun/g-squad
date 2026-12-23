// Migration 73: the support view record kept in this tab, and the header it adds.
import { describe, expect, it } from 'vitest';
import { parseSupportView, withSupportHeader, type SupportView } from './supportView';

const id = '0c8a72f6-5f77-4309-9a3e-8cfae5e734eb';
const later = new Date(Date.now() + 30 * 60_000).toISOString();
const view: SupportView = { sessionId: id, targetId: id, targetName: 'Ada', expiresAt: later, kind: 'church' };

describe('parseSupportView', () => {
  it('reads a well-formed, unexpired record', () => {
    expect(parseSupportView(JSON.stringify(view))).toEqual(view);
  });
  it('keeps a network view, and treats an older record without a kind as a church view', () => {
    expect(parseSupportView(JSON.stringify({ ...view, kind: 'network' }))?.kind).toBe('network');
    const { kind: _drop, ...old } = view;
    expect(parseSupportView(JSON.stringify(old))?.kind).toBe('church');
    expect(parseSupportView(JSON.stringify({ ...view, kind: 'admin' }))?.kind).toBe('church');
  });
  it('drops anything else: nothing, junk, bad ids, expired', () => {
    expect(parseSupportView(null)).toBeNull();
    expect(parseSupportView('{not json')).toBeNull();
    expect(parseSupportView(JSON.stringify({ ...view, sessionId: 'x' }))).toBeNull();
    expect(parseSupportView(JSON.stringify({ ...view, targetId: 'robert"); drop' }))).toBeNull();
    expect(parseSupportView(JSON.stringify({ ...view, expiresAt: new Date(Date.now() - 1000).toISOString() }))).toBeNull();
    expect(parseSupportView(JSON.stringify({ ...view, expiresAt: 'soon' }))).toBeNull();
  });
});

describe('withSupportHeader', () => {
  it('adds the session id to database requests only', () => {
    const init = withSupportHeader('https://x.supabase.co/rest/v1/units?select=*', { headers: { apikey: 'k' } }, view);
    const h = new Headers(init?.headers);
    expect(h.get('x-support-session')).toBe(id);
    expect(h.get('apikey')).toBe('k');
  });
  it('leaves sign-in, storage and functions alone, and everything when no view is on', () => {
    expect(withSupportHeader('https://x.supabase.co/auth/v1/token', undefined, view)).toBeUndefined();
    expect(withSupportHeader('https://x.supabase.co/functions/v1/invite-leader', undefined, view)).toBeUndefined();
    const init = { headers: { a: 'b' } };
    expect(withSupportHeader('https://x.supabase.co/rest/v1/units', init, null)).toBe(init);
  });
});
