// Tests for team needs through the year, a value for each month (migration 60).
import { describe, expect, it } from 'vitest';
import { checkGrid, monthLabel, needsFor, toChanges, yearGrid, yearMonths, type MonthNeed } from './teamMonths';

const unit = { id: 'u1', regular_monthly_need: 8, target_headcount: 10 };
const dec: MonthNeed = { id: 'n1', unit_id: 'u1', month: '2026-12-01', monthly_need: 12, target_headcount: 15 };

describe('yearMonths and monthLabel', () => {
  it('lists the twelve months of a year', () => {
    expect(yearMonths(2027)).toHaveLength(12);
    expect(yearMonths(2027)[0]).toBe('2027-01-01');
    expect(yearMonths(2027)[11]).toBe('2027-12-01');
    expect(monthLabel('2027-01-01')).toBe('Jan 2027');
  });
});

describe('needsFor', () => {
  it("uses the month's own value, any day of it", () => {
    expect(needsFor(unit, [dec], '2026-12-25')).toEqual({ monthly_need: 12, target_headcount: 15, own: true });
  });
  it('uses the usual figures in other months, other years and for other teams', () => {
    expect(needsFor(unit, [dec], '2027-01-01')).toEqual({ monthly_need: 8, target_headcount: 10, own: false });
    expect(needsFor(unit, [dec], '2027-12-01').monthly_need).toBe(8);
    expect(needsFor({ ...unit, id: 'u2' }, [dec], '2026-12-25').monthly_need).toBe(8);
  });
  it('keeps the usual target when the month gives none', () => {
    expect(needsFor(unit, [{ ...dec, target_headcount: null }], '2026-12-25')).toMatchObject({ monthly_need: 12, target_headcount: 10 });
  });
});

describe('yearGrid', () => {
  it('fills saved months and the usual figures elsewhere', () => {
    const g = yearGrid(unit, [dec], 2026);
    expect(g[11]).toEqual({ month: '2026-12-01', monthly_need: '12', target_headcount: '15' });
    expect(g[0]).toEqual({ month: '2026-01-01', monthly_need: '8', target_headcount: '10' });
  });
});

describe('checkGrid', () => {
  it('refuses what the database would refuse', () => {
    const g = yearGrid(unit, [], 2027);
    g[0].monthly_need = '501';
    g[1].monthly_need = '2.5';
    g[2].target_headcount = 'ten';
    g[3].monthly_need = '';
    expect(Object.keys(checkGrid(g)).sort()).toEqual(['2027-01-01', '2027-02-01', '2027-03-01', '2027-04-01']);
    expect(checkGrid(yearGrid(unit, [], 2027))).toEqual({});
  });
});

describe('toChanges', () => {
  it('saves only months that differ from the usual figures', () => {
    const g = yearGrid(unit, [], 2027);
    g[6].monthly_need = '4';
    g[6].target_headcount = '';
    expect(toChanges(unit, g, [])).toEqual({
      upsert: [{ unit_id: 'u1', month: '2027-07-01', monthly_need: 4, target_headcount: null }],
      remove: [],
    });
  });
  it('removes a saved month set back to the usual figures, and leaves unchanged ones alone', () => {
    const g = yearGrid(unit, [dec], 2026);
    expect(toChanges(unit, g, [dec])).toEqual({ upsert: [], remove: [] });
    g[11].monthly_need = '8';
    g[11].target_headcount = '10';
    expect(toChanges(unit, g, [dec])).toEqual({ upsert: [], remove: ['n1'] });
  });
});
