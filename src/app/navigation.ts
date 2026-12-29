// -------------------------------------------------------------------------------------
// The app's sections, in sidebar order. Each entry says which build slice delivers it, so
// screens not yet built show a "coming in slice N" page instead of a broken link.
// Slice numbers follow the G-Squad Planner Build Plan.
// -------------------------------------------------------------------------------------

import type { AppRole } from '../auth/useMe';

export interface NavItem {
  label: string;
  path: string;
  slice: number;
  // Shown only to these roles (a courtesy: the database decides what each can read or change).
  // Omitted = shown to every signed-in leader.
  roles?: AppRole[];
  // True once the screen exists; until then the route shows a "coming in slice N" page.
  built?: boolean;
}

export interface NavGroup {
  label: string;
  items: NavItem[];
}

export const NAV: NavGroup[] = [
  {
    label: 'Overview',
    items: [
      { label: 'Dashboard', path: '/', slice: 3, built: true },
      {
        label: 'Capacity calendar',
        path: '/capacity',
        slice: 3,
        built: true,
        roles: ['resident_pastor', 'purpose_head', 'gsquad_coordinator', 'unit_lead', 'deputy_unit_lead', 'operations_lead'],
      },
      { label: 'My Unit', path: '/my-unit', slice: 1, built: true },
      // Migration 50: every leader books time off and sees who is away.
      { label: 'Time off', path: '/absences', slice: 1, built: true },
      // Migration 35: counts only, for the roles that read the monthly report.
      {
        label: 'Maturity report',
        path: '/maturity',
        slice: 7,
        built: true,
        roles: ['gsquad_coordinator', 'resident_pastor', 'purpose_head', 'operations_lead', 'pastoral_lead'],
      },
      // Migration 38: church and team goals; every project serves one. Read by every leader.
      { label: 'Goals', path: '/goals', slice: 7, built: true },
      // Migration 37: monthly reports of teams' reporting programmes (the team's own leaders too).
      {
        label: 'Programme reports',
        path: '/programme-reports',
        slice: 7,
        built: true,
        roles: ['gsquad_coordinator', 'resident_pastor', 'purpose_head', 'operations_lead', 'pastoral_lead', 'unit_lead', 'deputy_unit_lead'],
      },
      // Migration 74: the monthly counts sent to the network (sent by the RP or the interim).
      {
        label: 'Network figures',
        path: '/network-figures',
        slice: 7,
        built: true,
        roles: ['resident_pastor', 'operations_lead', 'gsquad_coordinator'],
      },
    ],
  },
  {
    label: 'People and Teams',
    items: [
      { label: 'Members', path: '/members', slice: 1, built: true },
      // The TECi Coordinator's list: who is in or through TECi, and stage verification.
      {
        label: 'TECi',
        path: '/teci',
        slice: 3,
        built: true,
        roles: ['teci_coordinator', 'gsquad_coordinator', 'resident_pastor', 'operations_lead'],
      },
      // Migration 46: send WhatsApp / email invites to KYC sessions.
      {
        label: 'KYC invites',
        path: '/teci/invite',
        slice: 3,
        built: true,
        // The Resident Pastor sees only the switch for real sending (migration 49).
        roles: ['teci_coordinator', 'operations_lead', 'resident_pastor'] as const,
      },
      // Team Leads hold them; the Purpose Head, Coordinator and Resident Pastor read them.
      {
        label: 'One-to-ones',
        path: '/one-to-ones',
        slice: 5,
        built: true,
        roles: ['unit_lead', 'purpose_head', 'gsquad_coordinator', 'resident_pastor'],
      },
      // Migration 89 (Paul, 29 Dec 2026): check-ins to hold, and pastoral notes.
      {
        label: 'Pastoral care',
        path: '/pastoral-care',
        slice: 5,
        built: true,
        roles: ['pastoral_lead', 'resident_pastor', 'gsquad_coordinator'],
      },
    ],
  },
  {
    label: 'Sundays and events',
    items: [
      { label: 'Sunday Operations', path: '/sundays', slice: 2, built: true },
      { label: 'Rota', path: '/rota', slice: 2, built: true },
      { label: 'Sunday check-in', path: '/check-in', slice: 2, built: true, roles: ['unit_lead', 'operations_lead'] },
      // Migration 44: the weekly attendance report (replaces the Microsoft Form); every leader reads it.
      { label: 'Service attendance', path: '/attendance', slice: 2, built: true },
      // Migration 45: bulk import of historic attendance records (Ops Lead / Coordinator only).
      {
        label: 'Import past attendance',
        path: '/attendance/import',
        slice: 2,
        built: true,
        roles: ['operations_lead', 'gsquad_coordinator'] as const,
      },
      { label: 'Projects and events', path: '/projects', slice: 4, built: true },
      // Migration 37: the year's projects together, as the leadership approves them.
      { label: 'Year plan', path: '/year-plan', slice: 4, built: true },
      { label: 'Calendar', path: '/calendar', slice: 4, built: true },
    ],
  },
  {
    label: 'Communication',
    items: [
      {
        label: 'The Greatness Brief',
        path: '/newsletter',
        slice: 6,
        built: true,
        roles: ['newsletter_editor', 'gsquad_coordinator', 'resident_pastor', 'operations_lead'],
      },
    ],
  },
  // Migration 63 (Paul, 7 Dec 2026): tools for leaders to grow, and the documents, SOPs and
  // templates teams need. Every leader reads; the database decides what each one sees.
  {
    label: 'Leader resources',
    items: [{ label: 'Leader resources', path: '/resources', slice: 7, built: true }],
  },
  {
    label: 'Admin',
    items: [
      {
        label: 'Leaders',
        path: '/admin/leaders',
        slice: 1,
        built: true,
        roles: ['operations_lead', 'gsquad_coordinator', 'resident_pastor'],
      },
      { label: 'Reference forms', path: '/admin', slice: 1, built: true },
      // Migration 45: backup and restore of service attendance data.
      {
        label: 'Backup and restore',
        path: '/admin/backup',
        slice: 2,
        built: true,
        // Migration 53: the Resident Pastor approves restores here.
        roles: ['operations_lead', 'gsquad_coordinator', 'resident_pastor'] as const,
      },
      // Migration 46: in-app feedback review.
      {
        label: 'App feedback',
        path: '/admin/feedback',
        slice: 2,
        built: true,
        roles: ['operations_lead', 'gsquad_coordinator'] as const,
      },
      // Migration 74: church public profile (name, address, service times, website, socials).
      {
        label: 'Church details',
        path: '/admin/church',
        slice: 7,
        built: true,
        roles: ['gsquad_coordinator'] as const,
      },
      // Migration 59 (Paul, 5 Dec 2026): load or remove sample data, and the go-live reset.
      {
        label: 'Sample data and go-live',
        path: '/admin/data',
        slice: 7,
        built: true,
        roles: ['gsquad_coordinator'] as const,
      },
    ],
  },
];

// Screens not built yet (the dashboard has its own home page meanwhile).
export const PLACEHOLDER_ITEMS: NavItem[] = NAV.flatMap((g) => g.items).filter((i) => i.path !== '/' && !i.built);

// The sidebar for one leader: items they can use, and no empty groups.
export function navFor(roles: AppRole[]): NavGroup[] {
  return NAV.map((g) => ({ ...g, items: g.items.filter((i) => !i.roles || i.roles.some((r) => roles.includes(r))) })).filter(
    (g) => g.items.length > 0,
  );
}

// Sub-routes whose URL prefix differs from the sidebar item they belong to.
const ROUTE_ALIASES: Array<[prefix: string, navPath: string]> = [
  ['/run-of-show/', '/projects'],
  ['/attention', '/'],
  ['/admin/team-needs', '/admin'],
];

// Which sidebar item should be marked active for a given pathname. Keeps the sidebar
// highlighted on detail/edit screens (/projects/:id, /members/:id, /sundays/:gridId, etc.)
// while never lighting up a shorter parent (/admin) when a specific child (/admin/leaders) matches.
export function isNavCurrent(itemPath: string, pathname: string, allPaths: readonly string[]): boolean {
  if (itemPath === pathname) return true;
  for (const [prefix, target] of ROUTE_ALIASES) {
    if (pathname === prefix || pathname.startsWith(prefix)) return itemPath === target;
  }
  if (itemPath === '/') return false;
  if (!pathname.startsWith(`${itemPath}/`)) return false;
  // Yield to a more specific sidebar item if one matches this pathname.
  return !allPaths.some(
    (other) =>
      other !== itemPath &&
      other.length > itemPath.length &&
      (other === pathname || pathname.startsWith(`${other}/`)),
  );
}
