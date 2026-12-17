// Tests for the fair-share panel helpers (migration 30) and the redesigned dashboard cards
// (17 Dec 2026): the shortfall heat strips and the words a due date reads as.
import { describe, expect, it } from 'vitest';
import { approvalSubject, bandWidth, dueWords, HOUR_BANDS, servingRulesPatch, shortfallStrips } from './dashboards';

describe('fair share bands', () => {
  const bands = { none: 10, up_to_3: 40, three_to_6: 30, six_to_9: 12, over_9: 4 };
  it('sizes each bar against the largest band', () => {
    expect(bandWidth(40, bands)).toBe(100);
    expect(bandWidth(10, bands)).toBe(25);
    expect(bandWidth(0, { none: 0, up_to_3: 0, three_to_6: 0, six_to_9: 0, over_9: 0 })).toBe(0);
  });
  it('lists every band once, from not serving to over the default limit', () => {
    expect(HOUR_BANDS.map((b) => b.key)).toEqual(['none', 'up_to_3', 'three_to_6', 'six_to_9', 'over_9']);
  });
});

// SECURITY REVIEW 20 (F03): a cleared or out-of-range box is refused, not saved as 0, and only
// changed rules are sent.
describe('servingRulesPatch', () => {
  const current = { serving_limit_per_month: 3, hours_per_slot: 3, sundays_off_per_month: 1, leader_roles_max: 2, projects_before_approval: 2, committees_max: 2 };
  it('refuses a cleared box instead of saving 0 Sundays off', () => {
    expect(servingRulesPatch({ sundays_off_per_month: '' }, current).error).toMatch(/Sundays off/);
    expect(servingRulesPatch({ sundays_off_per_month: '4' }, current).error).toBeTruthy();
    expect(servingRulesPatch({ hours_per_slot: '2.7' }, current).error).toMatch(/half-hours/);
    expect(servingRulesPatch({ serving_limit_per_month: '2.5' }, current).error).toMatch(/whole number/);
  });
  it('sends only what changed', () => {
    expect(servingRulesPatch({ hours_per_slot: '2.5', sundays_off_per_month: '1' }, current)).toEqual({ patch: { hours_per_slot: 2.5 } });
    expect(servingRulesPatch({ sundays_off_per_month: '0' }, current)).toEqual({ patch: { sundays_off_per_month: 0 } });
  });
});

// Migration 32: serving approvals and the overlapping-events setting.
describe('approvalSubject', () => {
  it('says what a team request is for', () => {
    expect(approvalSubject({ kind: 'team', unit_name: 'Ushers', project_name: null, overlapping: null })).toBe(
      'Join Ushers (more teams than the church allows)',
    );
  });
  it('says what a project request is for, with how many it overlaps', () => {
    expect(approvalSubject({ kind: 'project', unit_name: 'Hospitality', project_name: 'Fun day', overlapping: 2 })).toBe(
      'Serve at Fun day for Hospitality (already on 2 events at the same time)',
    );
    expect(approvalSubject({ kind: 'project', unit_name: 'Hospitality', project_name: 'Fun day', overlapping: 1 })).toMatch(/1 event at/);
  });
});

describe('servingRulesPatch: overlapping events', () => {
  const current = { serving_limit_per_month: 3, hours_per_slot: 3, sundays_off_per_month: 1, leader_roles_max: 2, projects_before_approval: 2, committees_max: 2 };
  it('accepts 1 to 10 and refuses 0', () => {
    expect(servingRulesPatch({ projects_before_approval: '3' }, current).patch).toEqual({ projects_before_approval: 3 });
    expect(servingRulesPatch({ projects_before_approval: '0' }, current).error).toMatch(/Overlapping events before approval/);
  });
});

// One capacity row as public.capacity_calendar() returns it.
const row = (unit_id: string, unit_name: string, month: number, spare: number) => ({
  unit_id,
  unit_name,
  month: `2027-${String(month).padStart(2, '0')}-01`,
  spare,
});

describe('shortfallStrips', () => {
  it('keeps only units short in some month, most months short first', () => {
    const strips = shortfallStrips([
      row('a', 'Care', 1, -2),
      row('a', 'Care', 2, -1),
      row('b', 'Jewels', 1, -5),
      row('c', 'Media', 1, 3),
    ]);
    expect(strips.map((s) => s.unit)).toEqual(['Care', 'Jewels']);
    expect(strips[0].shortMonths).toBe(2);
    expect(strips[0].deficit).toBe(3);
  });

  it('breaks a tie on months short by the larger total gap, then by name', () => {
    const strips = shortfallStrips([row('a', 'Alpha', 3, -1), row('b', 'Beta', 3, -4), row('c', 'Cedar', 3, -1)]);
    expect(strips.map((s) => s.unit)).toEqual(['Beta', 'Alpha', 'Cedar']);
  });

  it('marks each month short, tight (under 2 spare), ok or none', () => {
    const [s] = shortfallStrips([row('a', 'Care', 1, -1), row('a', 'Care', 2, 1.5), row('a', 'Care', 3, 2)]);
    expect(s.months.slice(0, 4).map((m) => m.state)).toEqual(['short', 'tight', 'ok', 'none']);
    expect(s.months).toHaveLength(12);
  });

  it('keeps two units that share a name apart', () => {
    const strips = shortfallStrips([row('a', 'Care', 1, -1), row('b', 'Care', 1, -1)]);
    expect(strips).toHaveLength(2);
  });
});

describe('dueWords', () => {
  it('reads past dates as days late', () => {
    expect(dueWords('2026-12-03', '2026-12-17')).toEqual({ text: '14 days late', late: true });
    expect(dueWords('2026-12-16', '2026-12-17')).toEqual({ text: '1 day late', late: true });
  });

  it('reads today, tomorrow and later dates', () => {
    expect(dueWords('2026-12-17', '2026-12-17').text).toBe('Due today');
    expect(dueWords('2026-12-18', '2026-12-17').text).toBe('Due tomorrow');
    expect(dueWords('2026-12-20', '2026-12-17')).toEqual({ text: 'Due in 3 days', late: false });
  });

  it('counts whole days across a clock change and a year end, and keeps a bad date as it is', () => {
    expect(dueWords('2027-03-29', '2027-03-27').text).toBe('Due in 2 days');
    expect(dueWords('2026-12-31', '2027-01-01')).toEqual({ text: '1 day late', late: true });
    expect(dueWords('not a date', '2026-12-17')).toEqual({ text: 'not a date', late: false });
  });
});
