// Unit tests for the time-off helpers: the period and role wording on the Time off page,
// and "away today" (approved time off running on the day).
import { describe, expect, it } from 'vitest';
import { isAwayOn, periodLabel, roleWords } from './absences';

describe('periodLabel', () => {
  it('shows one day once, with the year', () => {
    expect(periodLabel('2026-12-08', '2026-12-08')).toBe('Tue 8 Dec 2026');
  });
  it('shows a range with the year at the end', () => {
    expect(periodLabel('2026-12-08', '2026-12-10')).toBe('Tue 8 Dec – Thu 10 Dec 2026');
  });
});

describe('isAwayOn', () => {
  const a = { starts_on: '2026-12-08', ends_on: '2026-12-10', status: 'approved' };
  it('is true on the first and last day of approved time off', () => {
    expect(isAwayOn(a, '2026-12-08')).toBe(true);
    expect(isAwayOn(a, '2026-12-10')).toBe(true);
  });
  it('is false outside it, or while it waits for approval', () => {
    expect(isAwayOn(a, '2026-12-11')).toBe(false);
    expect(isAwayOn({ ...a, status: 'pending' }, '2026-12-09')).toBe(false);
  });
});

describe('roleWords', () => {
  it('turns role keys into plain words', () => {
    expect(roleWords('unit_lead, purpose_head')).toBe('Team Lead, Purpose Head');
  });
  it('copes with no roles', () => {
    expect(roleWords(null)).toBe('');
  });
});
