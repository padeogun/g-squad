// The Safeguarding Lead (migrations 91-92) opens restricted notes church-wide, so only the
// Resident Pastor and the G-Squad Coordinator give it. The database refuses anyone else; this
// checks the Leaders page doesn't offer it to them.
import { describe, expect, it } from 'vitest';
import { FAITH_READERS, grantableRoles, ROLE_LABELS, type AppRole, type Me } from './useMe';
import { PASTORAL_ROLES } from '../data/pastoral';

const me = (role: AppRole): Me => ({
  id: 'u', displayName: 'A leader', churchId: 'c', leadershipUnitId: null, roles: [{ role, unit_id: null, purpose_id: null }],
});

describe('the Safeguarding Lead role', () => {
  it('is offered by the Resident Pastor and the G-Squad Coordinator only', () => {
    expect(ROLE_LABELS.safeguarding_lead).toBe('Safeguarding Lead');
    expect(grantableRoles(me('resident_pastor'))).toContain('safeguarding_lead');
    expect(grantableRoles(me('gsquad_coordinator'))).toContain('safeguarding_lead');
    expect(grantableRoles(me('operations_lead'))).not.toContain('safeguarding_lead');
  });
  it('opens no pastoral or faith screens', () => {
    expect(PASTORAL_ROLES).not.toContain('safeguarding_lead');
    expect(FAITH_READERS).not.toContain('safeguarding_lead');
  });
});
