// Route matching for the sidebar: keeps parent nav items highlighted on detail and edit screens
// while letting more specific sibling paths win.
import { describe, expect, it } from 'vitest';
import { isNavCurrent, NAV } from './navigation';

const ALL_PATHS = NAV.flatMap((g) => g.items.map((i) => i.path));

describe('isNavCurrent', () => {
  it('matches exact routes', () => {
    expect(isNavCurrent('/', '/', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/members', '/members', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/admin', '/admin', ALL_PATHS)).toBe(true);
  });

  it('keeps parent section active on detail and edit sub-routes', () => {
    expect(isNavCurrent('/members', '/members/123', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/members', '/members/new', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/projects', '/projects/abc', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/sundays', '/sundays/grid-1', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/one-to-ones', '/one-to-ones/questions', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/newsletter', '/newsletter/issue-1', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/resources', '/resources/res-1', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/admin', '/admin/forms/units', ALL_PATHS)).toBe(true);
  });

  it('lets a more specific sibling nav item win over a shorter prefix', () => {
    expect(isNavCurrent('/admin/leaders', '/admin/leaders', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/admin', '/admin/leaders', ALL_PATHS)).toBe(false);
    expect(isNavCurrent('/admin/church', '/admin/church', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/admin', '/admin/church', ALL_PATHS)).toBe(false);
    expect(isNavCurrent('/teci/invite', '/teci/invite', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/teci', '/teci/invite', ALL_PATHS)).toBe(false);
    expect(isNavCurrent('/attendance/import', '/attendance/import', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/attendance', '/attendance/import', ALL_PATHS)).toBe(false);
  });

  it('maps alias sub-routes to their owning sidebar item', () => {
    expect(isNavCurrent('/projects', '/run-of-show/grid-9', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/', '/attention', ALL_PATHS)).toBe(true);
    expect(isNavCurrent('/admin', '/admin/team-needs', ALL_PATHS)).toBe(true);
  });

  it('never matches the root dashboard on unrelated routes', () => {
    expect(isNavCurrent('/', '/members', ALL_PATHS)).toBe(false);
    expect(isNavCurrent('/', '/projects/123', ALL_PATHS)).toBe(false);
  });
});
