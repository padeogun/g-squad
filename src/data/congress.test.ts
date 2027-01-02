// The Congress companion's rules on the screens' side (migration 95).
import { beforeEach, describe, expect, it } from 'vitest';
import { inviteText, linkUrl, minutesFrom, nextStage } from './congress';
import { NO_NOTES, STEPS, cardTime, checkEvery, clearNotes, readNotes, stepsFor, writeNotes } from './congressVisit';

describe('times follow the event', () => {
  it('counts from its start, in London time, winter and summer', () => {
    expect(cardTime('2027-03-13T11:00:00Z', 40)).toBe('11:40');
    expect(cardTime('2027-03-13T11:00:00Z', -15)).toBe('10:45');
    expect(cardTime('2027-06-12T10:00:00Z', 0)).toBe('11:00');
    expect(cardTime('2027-03-13T11:00:00Z', null)).toBe('');
  });
  it('turns a typed time back into minutes', () => {
    expect(minutesFrom('11:00', '13:50')).toBe(170);
    expect(minutesFrom('11:00', '10:45')).toBe(-15);
    expect(minutesFrom('11:00', '')).toBeNull();
  });
});

describe('checkEvery', () => {
  it('is quick around the event, slow for the rest of the day, and off otherwise', () => {
    const v = { event_day: true, starts_at: '2027-03-13T11:00:00Z', ends_at: '2027-03-13T15:00:00Z' };
    expect(checkEvery(v, Date.parse('2027-03-13T12:00:00Z'))).toBe(15_000);
    expect(checkEvery(v, Date.parse('2027-03-13T07:00:00Z'))).toBe(300_000);
    expect(checkEvery({ ...v, event_day: false })).toBe(false);
  });
});

describe('stepsFor', () => {
  it('puts the step for the chosen area first and always offers all six', () => {
    expect(stepsFor('new', '')[0]).toBe('kyc');
    expect(stepsFor('new', 'work')[0]).toBe('one');
    for (const part of ['new', 'serving', 'leading', null] as const) expect([...stepsFor(part, 'sup')].sort()).toEqual(Object.keys(STEPS).sort());
  });
});

describe('nextStage', () => {
  it('goes card by card, and stops at the end and at phones away', () => {
    expect(nextStage('before')).toBe('door');
    expect(nextStage('declare')).toBe('after');
    expect(nextStage('after')).toBeNull();
    expect(nextStage('pause')).toBeNull();
  });
});

describe('the invitation', () => {
  it('names the member, the event, the place and their own link', () => {
    const text = inviteText({ first_name: 'Ada', token: 'ab' }, { name: 'Congress', starts_at: '2027-03-13T11:00:00Z', ends_at: '2027-03-13T15:00:00Z' }, 'Main hall', 'https://x.test');
    expect(text).toContain('Hi Ada');
    expect(text).toContain('Saturday 13 March 2027, 11:00 – 15:00, Main hall');
    expect(text).toContain(linkUrl('ab', 'https://x.test'));
  });
});

describe('notes on the phone', () => {
  const now = Date.parse('2027-03-13T12:00:00Z');
  const ends = '2027-03-13T15:00:00Z';
  beforeEach(() => localStorage.clear());
  it('come back for the same member only', () => {
    writeNotes('a', { ...NO_NOTES, note: 'mine', area: 'work', page: 2 }, ends);
    expect(readNotes('a', now)).toMatchObject({ note: 'mine', area: 'work', page: 2 });
    expect(readNotes('b', now)).toEqual(NO_NOTES);
  });
  it('are removed from the phone once the links have ended', () => {
    writeNotes('a', { ...NO_NOTES, note: 'mine' }, ends);
    readNotes('b', now + 46 * 86_400_000);
    expect(localStorage.length).toBe(0);
  });
  it('can be cleared, leaving everything else alone', () => {
    localStorage.setItem('gsq.skin', 'mist');
    writeNotes('a', { ...NO_NOTES, note: 'mine' }, ends);
    clearNotes('a');
    expect(Object.keys(localStorage)).toEqual(['gsq.skin']);
  });
  it('ignore anything of the wrong kind', () => {
    localStorage.setItem('gsquad.congress.a', JSON.stringify({ until: now + 1000, notes: { area: 'constructor', step: 'toString', page: 99, note: 5, values: 'x' } }));
    expect(readNotes('a', now)).toEqual(NO_NOTES);
  });
});
