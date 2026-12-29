// Finance is given only by the Resident Pastor, and only to a Purpose Head (migration 51). The
// database refuses anything else; these check the Leaders page doesn't offer it (29 Dec 2026).
import { describe, expect, it } from 'vitest';
import { canHoldFinance, grantableRoles, type AppRole, type Me } from './useMe';

const me = (...roles: AppRole[]): Me => ({
  id: 'u', displayName: 'A leader', churchId: 'c', leadershipUnitId: null, roles: roles.map((role) => ({ role, unit_id: null, purpose_id: null })),
});

describe('the Finance role', () => {
  it('is offered by the Resident Pastor only', () => {
    expect(grantableRoles(me('resident_pastor'))).toContain('finance');
    expect(grantableRoles(me('gsquad_coordinator'))).not.toContain('finance');
    expect(grantableRoles(me('operations_lead'))).not.toContain('finance');
  });
  it('leaves the other roles they may give as they were', () => {
    expect(grantableRoles(me('operations_lead'))).toEqual(['unit_lead', 'deputy_unit_lead', 'newsletter_editor', 'operations_lead']);
  });
  it('is offered for a Purpose Head only', () => {
    expect(canHoldFinance(['purpose_head', 'unit_lead'])).toBe(true);
    expect(canHoldFinance(['unit_lead'])).toBe(false);
  });
});
