// Tests for team needs through the year (migration 59): the form's checks and the month's figures.
import { describe, expect, it } from 'vitest';
import { checkSeason, monthRange, monthsBetween, needsFor, toSeasonRow, type Season, type SeasonInput } from './teamSeasons';

const xmas: Season = {
  id: 's1',
  unit_id: 'u1',
  label: 'Christmas',
  starts_month: '2026-12-01',
  ends_month: '2027-01-01',
  monthly_need: 12,
  target_headcount: 15,
};
const good: SeasonInput = { unit_id: 'u1', label: ' Summer ', from: '2027-07', to: '2027-08', monthly_need: '4', target_headcount: '' };

describe('monthsBetween', () => {
  it('counts whole months, across a year end', () => {
    expect(monthsBetween('2026-12', '2027-01')).toBe(1);
    expect(monthsBetween('2027-01', '2027-01')).toBe(0);
    expect(monthsBetween('2027-02', '2027-01')).toBe(-1);
    expect(monthsBetween('2027-13', '2027-01')).toBeNaN();
  });
});

describe('checkSeason', () => {
  it('accepts a good season', () => {
    expect(checkSeason(good, [xmas])).toEqual({});
  });
  it('needs a team, a name, both months and a slot count', () => {
    const e = checkSeason({ unit_id: '', label: ' ', from: '', to: '', monthly_need: '', target_headcount: '' }, []);
    expect(Object.keys(e).sort()).toEqual(['from', 'label', 'monthly_need', 'to', 'unit_id']);
  });
  it('refuses a last month before the first, and more than 12 months', () => {
    expect(checkSeason({ ...good, from: '2027-08', to: '2027-07' }, []).to).toMatch(/before the first/);
    expect(checkSeason({ ...good, from: '2027-01', to: '2027-12' }, [])).toEqual({});
    expect(checkSeason({ ...good, from: '2027-01', to: '2028-01' }, []).to).toMatch(/at most 12 months/);
  });
  it('refuses numbers the database would refuse', () => {
    expect(checkSeason({ ...good, monthly_need: '501' }, []).monthly_need).toBeDefined();
    expect(checkSeason({ ...good, monthly_need: '2.5' }, []).monthly_need).toBeDefined();
    expect(checkSeason({ ...good, monthly_need: '-1' }, []).monthly_need).toBeDefined();
    expect(checkSeason({ ...good, target_headcount: 'ten' }, []).target_headcount).toBeDefined();
  });
  it('refuses an overlap with the same team only', () => {
    expect(checkSeason({ ...good, from: '2027-01', to: '2027-02' }, [xmas]).from).toMatch(/Overlaps "Christmas"/);
    expect(checkSeason({ ...good, unit_id: 'u2', from: '2027-01', to: '2027-02' }, [xmas])).toEqual({});
    expect(checkSeason({ ...good, from: '2027-02', to: '2027-03' }, [xmas])).toEqual({});
  });
});

describe('toSeasonRow', () => {
  it('sends first-of-month dates, a trimmed name and an empty target as null', () => {
    expect(toSeasonRow(good)).toEqual({
      unit_id: 'u1',
      label: 'Summer',
      starts_month: '2027-07-01',
      ends_month: '2027-08-01',
      monthly_need: 4,
      target_headcount: null,
    });
  });
});

describe('needsFor', () => {
  const unit = { id: 'u1', regular_monthly_need: 8, target_headcount: 10 };
  it('uses the season in its months, both ends included', () => {
    expect(needsFor(unit, [xmas], '2026-12-25')).toMatchObject({ monthly_need: 12, target_headcount: 15 });
    expect(needsFor(unit, [xmas], '2027-01-31')).toMatchObject({ monthly_need: 12, target_headcount: 15 });
  });
  it('uses the usual figures outside it, and for other teams', () => {
    expect(needsFor(unit, [xmas], '2027-02-01')).toEqual({ monthly_need: 8, target_headcount: 10, season: null });
    expect(needsFor({ ...unit, id: 'u2' }, [xmas], '2026-12-25').monthly_need).toBe(8);
  });
  it('keeps the usual target when the season gives none', () => {
    expect(needsFor(unit, [{ ...xmas, target_headcount: null }], '2026-12-25')).toMatchObject({ monthly_need: 12, target_headcount: 10 });
  });
});

describe('monthRange', () => {
  it('reads as months', () => {
    expect(monthRange(xmas)).toBe('Dec 2026 to Jan 2027');
    expect(monthRange({ starts_month: '2027-07-01', ends_month: '2027-07-01' })).toBe('Jul 2027');
  });
});
