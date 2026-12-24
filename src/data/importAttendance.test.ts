// Tests for reading a past-attendance file (migrations 45, 83 and 84).
import { describe, expect, it } from 'vitest';
import { buildAttendanceImport } from './importAttendance';
import { sectionName } from './serviceAttendance';

const HEAD = ['Service Date', 'Section', 'Males', 'Females', 'Male Teachers', 'Female Teachers', 'Instagram Viewers'];
const OWN = [
  { section: 'junior_church' as const, name: 'Junior Church - Seeds' },
  { section: 'teenz_nation' as const, name: '412 Nation' },
  { section: 'communications' as const, name: 'Communications & Media' },
];
const kids = (name: string) => ['2026-12-20', name, '3', '4', '0', '2', ''];

describe('section names in an attendance file', () => {
  it("accepts the church's own names", () => {
    const b = buildAttendanceImport(
      [HEAD, kids('Junior Church - Seeds'), kids('412 nation'), ['2026-12-20', 'Communications & Media', '', '', '', '', '44']],
      OWN,
    );
    expect(b.problems).toEqual([]);
    expect(b.rows.map((r) => r.section)).toEqual(['junior_church', 'teenz_nation', 'communications']);
  });
  it('still accepts the names used before the sections were renamed', () => {
    const b = buildAttendanceImport([HEAD, kids('Junior Church'), kids('Teenz Nation')], OWN);
    expect(b.rows.map((r) => r.section)).toEqual(['junior_church', 'teenz_nation']);
  });
  it('treats the old and new name as the same section for one date', () => {
    const b = buildAttendanceImport([HEAD, kids('Teenz Nation'), kids('412 Nation')], OWN);
    expect(b.problems).toHaveLength(1);
  });
  it('refuses an unknown name and lists the ones in use', () => {
    const b = buildAttendanceImport([HEAD, kids('Ushers')], OWN);
    expect(b.rows).toEqual([]);
    expect(b.problems[0].messages[0]).toContain('412 Nation');
    // SECURITY REVIEW 104 G3: a word every JavaScript object knows is still only a wrong name.
    expect(buildAttendanceImport([HEAD, kids('constructor')], OWN).problems).toHaveLength(1);
  });
});

describe('sectionName', () => {
  it("uses the church's name, or the form's own until it has loaded", () => {
    expect(sectionName(OWN, 'teenz_nation')).toBe('412 Nation');
    expect(sectionName(undefined, 'teenz_nation')).toBe('Teenz Nation');
  });
});
