// Migration 86: the Leaders page offers a senior role only while the leader is within the
// church's limit. The database enforces it; these check what the screen offers.
import { describe, expect, it } from 'vitest';
import { clashesWithHeld } from './useMe';

describe('senior roles at once', () => {
  it('allows one unless the limit is raised', () => {
    expect(clashesWithHeld(['purpose_head'], 'operations_lead')).toBe(false);
    expect(clashesWithHeld(['resident_pastor'], 'operations_lead')).toBe(true);
  });
  it('follows a raised limit', () => {
    expect(clashesWithHeld(['resident_pastor'], 'operations_lead', 2)).toBe(false);
    expect(clashesWithHeld(['resident_pastor', 'gsquad_coordinator'], 'operations_lead', 2)).toBe(true);
    expect(clashesWithHeld(['resident_pastor', 'gsquad_coordinator'], 'operations_lead', 3)).toBe(false);
  });
  it('never limits team roles', () => {
    expect(clashesWithHeld(['resident_pastor', 'gsquad_coordinator'], 'unit_lead')).toBe(false);
  });
});
