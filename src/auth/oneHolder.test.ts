// Migration 56 (4 Dec 2026): one G-Squad Coordinator and one Operations Lead at a time.
// The database enforces it; these check the screens don't offer a role someone else holds,
// and that a refusal reads as the rule rather than "that name is already in use".
import { describe, expect, it } from 'vitest';
import { heldBySomeoneElse } from './useMe';
import { friendlyError } from '../data/errors';

const active = [
  { user_id: 'a', role: 'gsquad_coordinator' as const },
  { user_id: 'b', role: 'operations_lead' as const },
  { user_id: 'c', role: 'purpose_head' as const },
];

describe('one holder at a time', () => {
  it('hides the Coordinator and Operations Lead roles from everyone but their holder', () => {
    expect(heldBySomeoneElse(active, 'c', 'gsquad_coordinator')).toBe(true);
    expect(heldBySomeoneElse(active, 'c', 'operations_lead')).toBe(true);
    // The holder themselves is not "someone else".
    expect(heldBySomeoneElse(active, 'a', 'gsquad_coordinator')).toBe(false);
  });
  it('offers them again once nobody holds them', () => {
    expect(heldBySomeoneElse([], 'c', 'gsquad_coordinator')).toBe(false);
  });
  it('never limits roles that many people may hold', () => {
    expect(heldBySomeoneElse(active, 'a', 'purpose_head')).toBe(false);
  });
  it('explains a refusal from the unique index (two grants at once)', () => {
    const msg = friendlyError({
      code: '23505',
      message: 'duplicate key value violates unique constraint "role_assignments_one_coordinator"',
    });
    expect(msg).toMatch(/Only one person can hold it/);
    // Other duplicates keep their usual message.
    expect(friendlyError({ code: '23505', message: 'units_name_key' })).toMatch(/name is already in use/);
  });
  it("passes the database's own explanation through", () => {
    const m = 'There is already a G-Squad Coordinator — end their role first, then give it to someone else';
    expect(friendlyError({ code: '23514', message: m })).toBe(m);
  });
});
