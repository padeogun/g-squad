// Unit tests for the goals helpers (migration 38): which projects need a goal, which goals fit
// a project (as app.goal_fits_project), progress towards a target, quarter starts.
import { describe, expect, it } from 'vitest';
import { goalsForProject, needsGoal, progressPercent, projectYears, quarterStart } from './goals';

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
  it('finds the quarter', () => {
    expect(quarterStart('2026-11-29')).toBe('2026-10-01');
    expect(quarterStart('2027-01-05')).toBe('2027-01-01');
  });
});
