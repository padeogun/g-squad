// Migration 72: the Super-Admin's leader list filter.
import { describe, expect, it } from 'vitest';
import { filterTargets } from './support';

const list = [
  { user_id: '1', display_name: 'Ada Obi', roles: ['unit_lead'] },
  { user_id: '2', display_name: 'Ben Ade', roles: [] },
];

describe('filterTargets', () => {
  it('matches part of a name, any case', () => {
    expect(filterTargets(list, ' ADE ').map((t) => t.user_id)).toEqual(['2']);
    expect(filterTargets(list, 'o').map((t) => t.user_id)).toEqual(['1']);
  });
  it('shows everyone when nothing is typed', () => {
    expect(filterTargets(list, '')).toHaveLength(2);
  });
});
