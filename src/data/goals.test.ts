// Unit tests for the goals helpers (migration 38): which projects need a goal, which goals fit
// a project (as app.goal_fits_project), progress towards a target, the quarters.
import { describe, expect, it } from 'vitest';
import { begunQuarters, goalsForProject, needsGoal, parseCount, progressPercent, projectYears, quartersOf, quarterTarget } from './goals';

describe('needsGoal', () => {
  it('asks events and goal-based projects, not Sundays or routine activities', () => {
    expect(needsGoal({ is_event: true, is_goal: false, is_sunday_service: false })).toBe(true);
    expect(needsGoal({ is_event: false, is_goal: true, is_sunday_service: false })).toBe(true);
    expect(needsGoal({ is_event: true, is_goal: false, is_sunday_service: true })).toBe(false);
    expect(needsGoal({ is_event: false, is_goal: false, is_sunday_service: false })).toBe(false);
  });
});

describe('goalsForProject', () => {
  const goals = [
    { id: 'church27', status: 'approved' as const, goal_year: 2027, unit_id: null },
    { id: 'teamA27', status: 'approved' as const, goal_year: 2027, unit_id: 'A' },
    { id: 'teamB27', status: 'approved' as const, goal_year: 2027, unit_id: 'B' },
    { id: 'draft27', status: 'draft' as const, goal_year: 2027, unit_id: null },
    { id: 'church28', status: 'approved' as const, goal_year: 2028, unit_id: null },
  ];
  it('gives a team project church goals and its own team goals of its year', () => {
    const p = { level: 'unit', unit_id: 'A', starts_at: '2027-03-01T10:00:00Z', ends_at: '2027-03-01T12:00:00Z' };
    expect(goalsForProject(goals, p).map((g) => g.id)).toEqual(['church27', 'teamA27']);
  });
  it('gives a church project church goals only, for every year it runs in', () => {
    const p = { level: 'church', unit_id: null, starts_at: '2027-11-01T10:00:00Z', ends_at: '2028-02-01T12:00:00Z' };
    expect(goalsForProject(goals, p).map((g) => g.id)).toEqual(['church27', 'church28']);
  });
  it('reads years in London time', () => {
    expect(projectYears('2026-12-31T23:30:00Z', '2026-12-31T23:45:00Z')).toEqual([2026]);
    expect(projectYears('2027-06-30T23:30:00Z', '2027-07-01T01:00:00Z')).toEqual([2027]);
  });
});

describe('progressPercent', () => {
  it('measures from the baseline to the target, kept between 0 and 100', () => {
    expect(progressPercent({ baseline: 6, target: 10 }, 8)).toBe(50);
    expect(progressPercent({ baseline: null, target: 4 }, 1)).toBe(25);
    expect(progressPercent({ baseline: 6, target: 10 }, 12)).toBe(100);
    expect(progressPercent({ baseline: 6, target: 10 }, 2)).toBe(0);
  });
  it('has nothing to show without a target or a value', () => {
    expect(progressPercent({ baseline: null, target: null }, 3)).toBeNull();
    expect(progressPercent({ baseline: 1, target: 5 }, undefined)).toBeNull();
  });
});

describe('quarters (migration 87)', () => {
  it('opens each quarter on its first day, and none before the year begins', () => {
    expect(begunQuarters(2027, '2026-12-31')).toEqual([]);
    expect(begunQuarters(2027, '2027-04-01')).toEqual(['2027-01-01', '2027-04-01']);
    // Q4 is usually written up in January, so an ended year stays open.
    expect(begunQuarters(2027, '2028-01-10')).toEqual(quartersOf(2027));
  });
  it('uses the year-end target for Q4', () => {
    const g = { q1_target: 10, q2_target: null, q3_target: 0, target: 23 };
    expect([0, 1, 2, 3].map((i) => quarterTarget(g, i))).toEqual([10, null, 0, 23]);
  });
});

describe('parseCount', () => {
  it('tells an empty box from a bad number', () => {
    expect(parseCount(' ')).toBeNull();
    expect(parseCount(' 12 ')).toBe(12);
    for (const bad of ['1.5', '-1', '1e3', '1000001', 'ten']) expect(parseCount(bad)).toBeUndefined();
  });
});
