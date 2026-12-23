// Migration 73: the Super-Admin's leader list filter.
import { describe, expect, it } from 'vitest';
import { filterTargets } from './support';

const list = [
  { user_id: '1', display_name: 'Ada Obi', roles: ['unit_lead'], kind: 'church' as const, place: 'TEC Manchester' },
  { user_id: '2', display_name: 'Ben Ade', roles: [], kind: 'church' as const, place: 'TEC Manchester' },
  { user_id: '3', display_name: 'Cy Eze', roles: ['network_pastor'], kind: 'network' as const, place: 'TEC Network' },
];

describe('filterTargets', () => {
  it('matches part of a name, any case', () => {
    expect(filterTargets(list, ' ADE ').map((t) => t.user_id)).toEqual(['2']);
    expect(filterTargets(list, 'obi').map((t) => t.user_id)).toEqual(['1']);
  });
  it('also matches the church or network name (migration 75)', () => {
    expect(filterTargets(list, 'network').map((t) => t.user_id)).toEqual(['3']);
  });
  it('shows everyone when nothing is typed', () => {
    expect(filterTargets(list, '')).toHaveLength(3);
  });
});
