// -------------------------------------------------------------------------------------
// Which roles a picker offers for a team (migration 70, Paul 13 Dec 2026).
//   * Team roles belong to one team; the shared defaults (Member, Welfare and Pastoral
//     Coordinator) are team roles every team has. A team sees only its own team roles.
//   * Leadership roles are church-wide. A Team Lead gives only Deputy Team Lead; the
//     Operations Lead, G-Squad Coordinator and Resident Pastor give any of them.
// This only decides what is SHOWN: the database (app.membership_leadership_role_guard) refuses
// anything else whatever the screen offers.
// -------------------------------------------------------------------------------------
import type { Database } from '../lib/database.types';

export type RoleKind = Database['public']['Enums']['church_role_kind'];

export interface PickRole {
  id: string;
  name: string;
  unit_id: string | null;
  is_active: boolean;
  permanence: string;
  default_key: string | null;
  role_kind: RoleKind;
  is_rota_role?: boolean;
}

// Roles that belong to this team: its own team roles and the shared team defaults.
export const isTeamRoleOf = (r: PickRole, unitId: string) =>
  r.role_kind === 'team' && (r.unit_id === unitId || (r.unit_id === null && r.default_key !== null));

// A leadership role that only the Operations Lead, Coordinator or Resident Pastor give.
export const isSeniorOnlyRole = (r: Pick<PickRole, 'role_kind' | 'default_key'>) =>
  r.role_kind === 'leadership' && r.default_key !== 'deputy_team_lead';

// The roles offered for a standing team membership: active, operational (project roles are for
// project teams), this team's team roles, Deputy Team Lead, and other leadership roles only for
// those who give them. Team Lead is left out while someone else in the team holds it.
export function membershipRoleChoices<R extends PickRole>(
  roles: R[] | undefined,
  unitId: string,
  opts: { givesLeadership: boolean; leadTaken: boolean },
): R[] {
  return (roles ?? []).filter(
    (r) =>
      r.is_active &&
      r.permanence === 'operational' &&
      (isTeamRoleOf(r, unitId) || r.default_key === 'deputy_team_lead' || (opts.givesLeadership && r.role_kind === 'leadership')) &&
      (r.default_key !== 'team_lead' || !opts.leadTaken),
  );
}

// Roles a team's rota or event needs can ask for: only that team's team roles.
export const teamNeedRoles = <R extends PickRole>(roles: R[] | undefined, unitId: string): R[] =>
  (roles ?? []).filter((r) => r.is_active && isTeamRoleOf(r, unitId));
