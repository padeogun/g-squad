// Unit tests for the Four focus areas card model: the seven-row layout depends on every
// card having the same sections, short one-line labels and worded (not colour-only) states.
import { describe, expect, it } from 'vitest';
import { buildFocusCards, ratedChip } from './focusCard';
import type { FocusSummary } from './focus';

const area = (key: FocusSummary['areas'][number]['area'], over: Partial<FocusSummary['areas'][number]> = {}) => ({
  area: key,
  events_aimed: 0,
  events_primary: 0,
  events_rated: 0,
  rating_counts: [0, 0, 0, 0, 0],
  members_growing: 0,
  teams_talked: 0,
  ...over,
});

// A summary like the test site's on 1 Dec 2026: one member, in TECi, nothing else yet.
const summary = (over: Partial<FocusSummary['gsquad']> = {}, outcomes: Partial<FocusSummary['outcomes']> = {}): FocusSummary =>
  ({
    quarter_start: '2026-10-01',
    quarter_end: '2026-12-31',
    areas: [area('discipleship'), area('assimilation'), area('pastoral_care'), area('soul_winning')],
    outcomes: new Proxy({ ...outcomes }, { get: (t, k) => (t as Record<string, number>)[k as string] ?? 0 }),
    gsquad: new Proxy(
      { members: 1, in_teci: 1, celebrations_opted_in: 1, new_members: 1, ...over },
      { get: (t, k) => (t as Record<string, number>)[k as string] ?? 0 },
    ),
  }) as unknown as FocusSummary;

describe('ratedChip', () => {
  it('says none rated yet when no event has been reviewed', () => {
    expect(ratedChip([0, 0, 0, 0, 0])).toEqual({ text: 'None rated yet', tone: 'neutral' });
  });
  it('counts mostly and fully together, in words', () => {
    expect(ratedChip([1, 0, 1, 2, 1])).toEqual({ text: '3 of 5 rated mostly or fully', tone: 'ok' });
  });
  it('stays neutral in tone when none reached mostly', () => {
    expect(ratedChip([2, 1, 0, 0, 0]).tone).toBe('info');
  });
});

describe('buildFocusCards', () => {
  const cards = buildFocusCards(summary());

  it('returns the four areas in TEC order, numbered', () => {
    expect(cards.map((c) => [c.number, c.key])).toEqual([
      [1, 'discipleship'],
      [2, 'assimilation'],
      [3, 'pastoral_care'],
      [4, 'soul_winning'],
    ]);
  });

  it('turns "x of y" into progress bars', () => {
    expect(cards[0].measures).toEqual([{ label: 'Members in TECi', value: 1, max: 1 }]);
    expect(cards[2].measures).toEqual([{ label: 'Members with a one-to-one', value: 0, max: 1 }]);
  });

  it('says so in words, not with an empty bar, when there is nothing to measure against', () => {
    const none = buildFocusCards(summary({ members: 0, in_teci: 0, new_members: 0 }));
    expect(none[0].measures).toEqual([]);
    expect(none[0].rows).toContainEqual({ label: 'Members in TECi', value: 'No members yet', muted: true });
    expect(none[1].rows).toContainEqual({ label: 'Guests reached in 48 hours', value: 'None yet', muted: true });
  });

  it('shows guests reached in 48 hours as x of y once there are guests', () => {
    const c = buildFocusCards(summary({}, { first_time_guests: 4, guests_contacted_48h: 3 }));
    expect(c[1].rows[0]).toEqual({ label: 'Guests reached in 48 hours', value: '3 of 4', muted: false });
  });

  it('mutes zeros and not other counts', () => {
    expect(cards[2].rows.find((r) => r.label === 'Birthdays and anniversaries')).toEqual({ label: 'Birthdays and anniversaries', value: '1', muted: false });
    expect(cards[3].rows.every((r) => r.muted)).toBe(true);
  });

  it('keeps every row label short enough for one line in a card column', () => {
    for (const c of cards) for (const r of [...c.rows, ...c.measures]) expect(r.label.length).toBeLessThanOrEqual(32);
  });

  it('never carries names: only labels, numbers and fixed words', () => {
    for (const c of cards) for (const r of c.rows) expect(r.value).toMatch(/^(\d+( of \d+| and \d+)?|None yet|No members yet|No new members)$/);
  });
});
