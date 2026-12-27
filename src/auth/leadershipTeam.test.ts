// Tests for migration 58: the Resident Pastor leads the Leadership team by role, and the
// team is never offered where serving units are chosen.
import { describe, expect, it } from 'vitest';
import { ledUnitIds, purposeUnitIds, viewedUnitIds, type Me } from './useMe';
import { isServingUnit } from '../data/reference';

const base: Me = { id: 'u', displayName: 'A', churchId: 'c', roles: [], leadershipUnitId: 'lt' };

describe('ledUnitIds and the Leadership team', () => {
  it('adds the Leadership team for the Resident Pastor', () => {
    const me: Me = { ...base, roles: [{ role: 'resident_pastor', unit_id: null, purpose_id: null }] };
    expect(ledUnitIds(me)).toEqual(['lt']);
    expect(viewedUnitIds(me)).toEqual(['lt']);
  });

  it('keeps teams a Resident Pastor also leads, before the Leadership team', () => {
    const me: Me = {
      ...base,
      roles: [
        { role: 'resident_pastor', unit_id: null, purpose_id: null },
        { role: 'unit_lead', unit_id: 'u1', purpose_id: null },
      ],
    };
    expect(ledUnitIds(me)).toEqual(['u1', 'lt']);
  });

  it('never adds it for other leaders, or when the church has none yet', () => {
    expect(ledUnitIds({ ...base, roles: [{ role: 'gsquad_coordinator', unit_id: null, purpose_id: null }] })).toEqual([]);
    expect(ledUnitIds({ ...base, roles: [{ role: 'unit_lead', unit_id: 'u1', purpose_id: null }] })).toEqual(['u1']);
    expect(
      ledUnitIds({ ...base, leadershipUnitId: null, roles: [{ role: 'resident_pastor', unit_id: null, purpose_id: null }] }),
    ).toEqual([]);
  });
});

describe('isServingUnit', () => {
  it('offers active serving units only', () => {
    expect(isServingUnit({ is_active: true, is_leadership: false })).toBe(true);
    expect(isServingUnit({ is_active: false, is_leadership: false })).toBe(false);
    expect(isServingUnit({ is_active: true, is_leadership: true })).toBe(false);
  });
});

describe('purposeUnitIds', () => {
  const u = (id: string, purpose_id: string | null, is_active = true, is_leadership = false) => ({ id, purpose_id, is_active, is_leadership });
  const units = [u('a', 'p1'), u('b', 'p1', false), u('c', 'p2'), u('d', null), u('lt', 'p1', true, true)];

  it('gives a Purpose Head the active teams of their own purpose only', () => {
    const me: Me = { ...base, roles: [{ role: 'purpose_head', unit_id: null, purpose_id: 'p1' }] };
    expect(purposeUnitIds(me, units)).toEqual(['a']);
    // They view these teams; they do not lead them.
    expect(ledUnitIds(me)).toEqual([]);
  });

  it('gives other leaders none, and a purpose-less role never matches a purpose-less team', () => {
    expect(purposeUnitIds({ ...base, roles: [{ role: 'operations_lead', unit_id: null, purpose_id: null }] }, units)).toEqual([]);
    expect(purposeUnitIds({ ...base, roles: [{ role: 'purpose_head', unit_id: null, purpose_id: null }] }, units)).toEqual([]);
  });
});
