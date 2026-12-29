// -------------------------------------------------------------------------------------
// "Who am I signed in as?" (request of 1 Dec 2026): plain-English labels for the signed-in
// leader's roles, used by the top bar and the My profile page. Display only: what a leader
// may see or change is still decided by row-level security in the database.
// -------------------------------------------------------------------------------------
import { ROLE_LABELS, type AppRole, type Me } from '../auth/useMe';

// Most senior first, so the top bar's short summary leads with the role that matters most.
const SENIORITY: AppRole[] = [
  'resident_pastor',
  'operations_lead',
  'gsquad_coordinator',
  'purpose_head',
  'pastoral_lead',
  'safeguarding_lead',
  'teci_coordinator',
  'unit_lead',
  'deputy_unit_lead',
  'newsletter_editor',
  'finance',
];

export interface RoleLine {
  key: string;
  role: AppRole;
  label: string; // e.g. "Team Lead"
  scope: string | null; // e.g. "Ushering" (team) or "Connect" (purpose); null for church-wide roles
}

// One line per active role, most senior first. Names of teams and purposes come from the
// lookup maps; a missing name (not yet loaded, or not readable) shows as null, never an id.
export function roleLines(
  roles: Me['roles'] | undefined,
  unitNames: Map<string, { name: string }>,
  purposeNames: Map<string, { name: string }>,
): RoleLine[] {
  return [...(roles ?? [])]
    .sort((a, b) => SENIORITY.indexOf(a.role) - SENIORITY.indexOf(b.role))
    .map((r) => ({
      key: `${r.role}|${r.unit_id ?? ''}|${r.purpose_id ?? ''}`,
      role: r.role,
      label: ROLE_LABELS[r.role],
      scope:
        (r.unit_id ? unitNames.get(r.unit_id)?.name : undefined) ??
        (r.purpose_id ? purposeNames.get(r.purpose_id)?.name : undefined) ??
        null,
    }));
}

// Short form for the top bar: the most senior role, plus how many others ("+2 more").
export function roleSummary(lines: RoleLine[]): string {
  if (lines.length === 0) return 'No role yet';
  const first = lines[0].scope ? `${lines[0].label}, ${lines[0].scope}` : lines[0].label;
  return lines.length === 1 ? first : `${first} +${lines.length - 1} more`;
}
