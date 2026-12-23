// Tests for the newsletter page helpers: which months can be started, the approval steps,
// which buttons each leader is offered (a courtesy; the database decides), and input parsing.
import { describe, expect, it } from 'vitest';
import {
  approvalSteps,
  heldForSendNow,
  isSending,
  issueActions,
  linkWords,
  londonInstant,
  parseTestList,
  startableMonths,
  toggleExcluded,
  addCard,
  addableSections,
  moveCard,
  newsletterPhotoPath,
  removeCard,
} from './newsletter';

describe('startableMonths', () => {
  it('offers this month and the next 12, skipping months that have an issue, across a year end', () => {
    const m = startableMonths('2026-11-20', ['2026-12-01']);
    expect(m[0]).toBe('2026-11-01');
    expect(m).not.toContain('2026-12-01');
    expect(m).toContain('2027-01-01');
    expect(m.at(-1)).toBe('2027-11-01');
    expect(m).toHaveLength(12);
  });
});

describe('approvalSteps', () => {
  it('marks where the issue is', () => {
    expect(approvalSteps('draft').map((s) => s.state)).toEqual(['current', 'todo', 'todo', 'todo']);
    expect(approvalSteps('awaiting_pastor').map((s) => s.state)).toEqual(['done', 'done', 'current', 'todo']);
    expect(approvalSteps('sent').map((s) => s.state)).toEqual(['done', 'done', 'done', 'done']);
  });
});

describe('issueActions', () => {
  const draft = { status: 'draft' as const, send_started_at: null, send_now_at: null, send_attempts: 0 };
  it('lets editors write and submit, not approve', () => {
    const a = issueActions(draft, ['newsletter_editor'], false);
    expect(a.edit && a.submit).toBe(true);
    expect(a.coordinatorApprove || a.pastorApprove || a.sendNow).toBe(false);
  });
  it('follows the approval order (R17)', () => {
    expect(issueActions({ ...draft, status: 'awaiting_coordinator' }, ['gsquad_coordinator'], false).coordinatorApprove).toBe(true);
    expect(issueActions({ ...draft, status: 'awaiting_coordinator' }, ['resident_pastor'], false).pastorApprove).toBe(false);
    expect(issueActions({ ...draft, status: 'awaiting_pastor' }, ['resident_pastor'], false).pastorApprove).toBe(true);
    expect(issueActions({ ...draft, status: 'approved' }, ['gsquad_coordinator'], false).sendNow).toBe(true);
    expect(issueActions({ ...draft, status: 'approved' }, ['newsletter_editor'], false).sendNow).toBe(false);
  });
  // SECURITY REVIEW 18 (Y08): "Try sending again" once sending has given up, for the two roles.
  it('offers Try again only after 5 failed attempts, to the Coordinator only', () => {
    const pressed = { ...draft, status: 'approved' as const, send_now_at: '2026-11-01T09:00:00Z' };
    expect(issueActions({ ...pressed, send_attempts: 2 }, ['gsquad_coordinator'], false)).toMatchObject({ sendNow: false, retry: false });
    // Migration 41: only the Coordinator tries again; the Resident Pastor approves only.
    expect(issueActions({ ...pressed, send_attempts: 5 }, ['gsquad_coordinator'], false).retry).toBe(true);
    expect(issueActions({ ...pressed, send_attempts: 5 }, ['resident_pastor'], false).retry).toBe(false);
    expect(issueActions({ ...pressed, send_attempts: 5 }, ['newsletter_editor'], false).retry).toBe(false);
  });
  it('offers nothing to change while sending or once sent', () => {
    const a = issueActions({ ...draft, status: 'approved' }, ['newsletter_editor', 'gsquad_coordinator'], true);
    expect(a.edit || a.sendNow || a.sendBack).toBe(false);
    expect(issueActions({ ...draft, status: 'sent' }, ['newsletter_editor'], false).test).toBe(false);
  });
});

describe('isSending', () => {
  it('holds for 15 minutes after the job starts', () => {
    const now = Date.parse('2026-11-01T09:10:00Z');
    expect(isSending('2026-11-01T09:00:00Z', now)).toBe(true);
    expect(isSending('2026-11-01T08:50:00Z', now)).toBe(false);
    expect(isSending(null, now)).toBe(false);
  });
});

describe('parseTestList and toggleExcluded', () => {
  it('cleans the test list and reports bad addresses', () => {
    expect(parseTestList('A@Example.org, b@example.org\na@example.org')).toEqual({ list: ['a@example.org', 'b@example.org'], bad: [] });
    expect(parseTestList('not-an-email').bad).toEqual(['not-an-email']);
  });
  it('adds and removes an id', () => {
    expect(toggleExcluded(['a'], 'b')).toEqual(['a', 'b']);
    expect(toggleExcluded(['a', 'b'], 'a')).toEqual(['b']);
  });
});

describe('linkWords', () => {
  it('asks before acting, for each kind of link', () => {
    expect(linkWords({ purpose: 'rsvp', event: 'Prayer Night' }).ask).toMatch(/Prayer Night/);
    expect(linkWords({ purpose: 'react', reaction: 'pray' }).ask).toMatch(/Praying/);
    expect(linkWords({ purpose: 'unsubscribe' }).button).toBe('Stop the emails');
    expect(linkWords({ purpose: 'vote', option: 'Careers and calling' }).ask).toMatch(/Careers and calling/);
  });
});

// Migration 41: late approvals wait for the Coordinator's "Send now".
describe('heldForSendNow', () => {
  it('reads the send time in London time, summer and winter', () => {
    expect(new Date(londonInstant('2027-01-03', 9)).toISOString()).toBe('2027-01-03T09:00:00.000Z');
    expect(new Date(londonInstant('2027-07-04', 9)).toISOString()).toBe('2027-07-04T08:00:00.000Z');
  });
  const base = { status: 'approved' as const, send_on: '2027-01-03', send_now_at: null };
  it('holds an issue approved after its send time, until Send now', () => {
    expect(heldForSendNow({ ...base, pastor_approved_at: '2027-01-03T10:00:00Z' }, 9)).toBe(true);
    expect(heldForSendNow({ ...base, pastor_approved_at: '2027-01-03T08:59:00Z' }, 9)).toBe(false);
    expect(heldForSendNow({ ...base, pastor_approved_at: '2027-01-03T10:00:00Z', send_now_at: '2027-01-03T11:00:00Z' }, 9)).toBe(false);
  });
});

// Migration 61: arranging the Brief's cards.
describe('card layout', () => {
  const L = ['one_ask', 'pastor', 'gatherings', 'wins'];
  it('moves a card up, down and to any place, keeping the others in order', () => {
    expect(moveCard(L, 2, 1)).toEqual(['one_ask', 'gatherings', 'pastor', 'wins']);
    expect(moveCard(L, 0, 3)).toEqual(['pastor', 'gatherings', 'wins', 'one_ask']);
    expect(moveCard(L, 3, 99)).toEqual(L);
    expect(moveCard(L, 1, -5)).toEqual(['pastor', 'one_ask', 'gatherings', 'wins']);
    expect(moveCard(L, 9, 0)).toEqual(L);
  });
  it('removes and adds cards, once each', () => {
    expect(removeCard(L, 'pastor')).toEqual(['one_ask', 'gatherings', 'wins']);
    expect(addCard(L, 'pastor')).toEqual(L);
    expect(addCard(L, 'item:x')).toEqual([...L, 'item:x']);
  });
  it('offers the built-in sections not in the issue, in the standard order', () => {
    expect(addableSections(L)).toEqual(['teams', 'celebrations', 'baptisms', 'gallery', 'poll']);
  });
});

describe('newsletterPhotoPath', () => {
  it('builds a safe church/issue/uuid path for allowed image MIME types only', () => {
    expect(newsletterPhotoPath('c1', 'i1', 'image/jpeg', 'r1')).toBe('c1/i1/r1.jpg');
    expect(newsletterPhotoPath('c1', 'i1', 'image/png', 'r1')).toBe('c1/i1/r1.png');
    expect(newsletterPhotoPath('c1', 'i1', 'image/webp', 'r1')).toBe('c1/i1/r1.webp');
    expect(() => newsletterPhotoPath('c1', 'i1', 'image/svg+xml', 'r1')).toThrow();
  });
});
