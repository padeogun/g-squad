// Tests for the role pickers' rules (migration 70): teams see only their own team roles, and a
// Team Lead is offered Deputy Team Lead but no other leadership role.
import { describe, expect, it } from 'vitest';
import { isSeniorOnlyRole, membershipRoleChoices, teamNeedRoles, type PickRole } from './teamRoles';

const role = (id: string, over: Partial<PickRole> = {}): PickRole => ({
  id, name: id, unit_id: null, is_active: true, permanence: 'operational', default_key: null, role_kind: 'team', ...over,
});
const roles: PickRole[] = [
  role('lead', { default_key: 'team_lead', role_kind: 'leadership' }),
  role('deputy', { default_key: 'deputy_team_lead', role_kind: 'leadership' }),
  role('member', { default_key: 'member' }),
  role('welfare', { default_key: 'welfare_pastoral' }),
  role('elder', { role_kind: 'leadership' }),
  role('sound', { unit_id: 'A' }),
  role('camera', { unit_id: 'B' }),
  role('steward', { unit_id: 'A', permanence: 'project' }),
  role('old', { unit_id: 'A', is_active: false }),
];
const ids = (rs: PickRole[]) => rs.map((r) => r.id).sort();

describe('membershipRoleChoices', () => {
  it('offers a Team Lead their team roles, the shared defaults and Deputy Team Lead only', () => {
    expect(ids(membershipRoleChoices(roles, 'A', { givesLeadership: false, leadTaken: false }))).toEqual(['deputy', 'member', 'sound', 'welfare']);
  });
  it('offers the Operations Lead the leadership roles too', () => {
    expect(ids(membershipRoleChoices(roles, 'A', { givesLeadership: true, leadTaken: false }))).toEqual(['deputy', 'elder', 'lead', 'member', 'sound', 'welfare']);
  });
  it('leaves Team Lead out while the team has one', () => {
    expect(ids(membershipRoleChoices(roles, 'A', { givesLeadership: true, leadTaken: true }))).not.toContain('lead');
  });
  it('never offers another team\'s roles', () => {
    expect(ids(membershipRoleChoices(roles, 'B', { givesLeadership: true, leadTaken: false }))).toContain('camera');
    expect(ids(membershipRoleChoices(roles, 'B', { givesLeadership: true, leadTaken: false }))).not.toContain('sound');
  });
});

describe('teamNeedRoles', () => {
  it('lists only the team\'s team roles (no leadership roles)', () => {
    expect(ids(teamNeedRoles(roles, 'A'))).toEqual(['member', 'sound', 'steward', 'welfare']);
  });
});

describe('isSeniorOnlyRole', () => {
  it('is true for leadership roles other than Deputy Team Lead', () => {
    expect(isSeniorOnlyRole(roles[0]!)).toBe(true);
    expect(isSeniorOnlyRole(roles[1]!)).toBe(false);
    expect(isSeniorOnlyRole(roles[4]!)).toBe(true);
    expect(isSeniorOnlyRole(roles[2]!)).toBe(false);
  });
});
