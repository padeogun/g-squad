// Tests for the weekly service attendance totals (migration 44).
import { describe, expect, it } from 'vitest';
import { canFill, lastSunday, londonToday, totals, type AttendanceRow, type Section } from './serviceAttendance';

const ALL: Section[] = ['service_experience', 'junior_church', 'teenz_nation', 'communications', 'assimilation', 'new_believers'];
const row = (section: Section, f: Partial<AttendanceRow>) => ({ section, ...f }) as AttendanceRow;

describe('totals', () => {
  const rows = [
    row('service_experience', { males: 80, females: 95, infants: 6, cars: 40 }),
    row('junior_church', { males: 10, females: 12, male_teachers: 1, female_teachers: 2 }),
    row('teenz_nation', { males: 7, females: 9, male_teachers: 1, female_teachers: 1 }),
    row('communications', { youtube_viewers: 54, instagram_viewers: null, other_viewers: 9 }),
    row('assimilation', { males: 3, females: 4 }),
    row('new_believers', { males: 1, females: 2 }),
  ];
  it('adds up in person without counting guests and converts twice', () => {
    const t = totals(rows, ALL);
    expect(t.adults).toBe(175);
    expect(t.inPerson).toBe(175 + 6 + 25 + 18);
    expect(t.online).toBe(63);
    expect([t.guests, t.converts, t.cars]).toEqual([7, 3, 40]);
    expect(t.missing).toEqual([]);
  });
  it('shows no in-person total while a section it needs is missing', () => {
    const t = totals(rows.filter((r) => r.section !== 'junior_church'), ALL);
    expect(t.inPerson).toBeNull();
    expect(t.missing).toEqual(['junior_church']);
  });
  it('ignores a section that is switched off', () => {
    const t = totals(rows.filter((r) => r.section !== 'teenz_nation'), ALL.filter((s) => s !== 'teenz_nation'));
    expect(t.inPerson).toBe(175 + 6 + 25);
  });
  it('still counts a section switched off after it was filled (SECURITY REVIEW 44 O03)', () => {
    const t = totals(rows, ALL.filter((s) => s !== 'teenz_nation'));
    expect(t.inPerson).toBe(175 + 6 + 25 + 18);
  });
});

describe('who may fill a section', () => {
  const section = { section: 'junior_church', unit_id: 'u2', is_active: true } as never;
  const tl = { roles: [{ role: 'unit_lead', unit_id: 'u2', purpose_id: null }] } as never;
  const other = { roles: [{ role: 'unit_lead', unit_id: 'u1', purpose_id: null }] } as never;
  const ops = { roles: [{ role: 'operations_lead', unit_id: null, purpose_id: null }] } as never;
  it('lets the linked team fill it for a week, and the Operations Lead any time', () => {
    expect(canFill(tl, section, '2027-01-03', '2027-01-10')).toBe(true);
    expect(canFill(tl, section, '2027-01-03', '2027-01-11')).toBe(false);
    expect(canFill(other, section, '2027-01-03', '2027-01-04')).toBe(false);
    expect(canFill(ops, section, '2026-01-03', '2027-01-11')).toBe(true);
  });
  it('offers no one a future date or one before 2020 (SECURITY REVIEW 44 O04)', () => {
    expect(canFill(ops, section, '2027-01-12', '2027-01-11')).toBe(false);
    expect(canFill(ops, section, '2019-12-29', '2027-01-11')).toBe(false);
  });
});

describe('lastSunday', () => {
  it('finds the Sunday on or before today in London', () => {
    expect(lastSunday(new Date('2027-01-06T12:00:00Z'))).toBe('2027-01-03');
    expect(lastSunday(new Date('2027-01-03T12:00:00Z'))).toBe('2027-01-03');
  });
});

describe('londonToday (SECURITY REVIEW 44 O04)', () => {
  it('uses the London date, not the browser\'s', () => {
    expect(londonToday(new Date('2027-01-06T23:30:00Z'))).toBe('2027-01-06'); // winter: London = UTC
    expect(londonToday(new Date('2027-06-06T23:30:00Z'))).toBe('2027-06-07'); // summer: London = UTC+1
  });
});
