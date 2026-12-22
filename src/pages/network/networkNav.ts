// -------------------------------------------------------------------------------------
// The network sidebar's items, by network role (migration 74). A courtesy only: the
// database refuses what a role may not do, whatever the menu shows.
// -------------------------------------------------------------------------------------
import { hasNetworkRole, type NetworkRole, type NetworkStatus } from '../../data/network';

export interface NetworkNavItem {
  label: string;
  path: string;
  roles?: NetworkRole[]; // omitted = every network leader
}

// Menu items by network role (mirrors the database's rules; it refuses the rest anyway).
export const NETWORK_NAV: { label: string; items: NetworkNavItem[] }[] = [
  {
    label: 'Network',
    items: [
      { label: 'Overview', path: '/network' },
      { label: 'Decisions waiting', path: '/network/decisions', roles: ['network_pastor'] },
      { label: 'Churches', path: '/network/churches', roles: ['network_admin', 'network_pastor'] },
      // Review 94: the Network Admin sets things up and sees no church figures (migration 65).
      { label: 'Figures', path: '/network/figures', roles: ['network_pastor', 'network_portfolio'] },
      { label: 'Leaders', path: '/network/leaders' },
      { label: 'Network team', path: '/network/team' },
      { label: 'Log', path: '/network/log', roles: ['network_admin', 'network_pastor'] },
    ],
  },
];

export function networkNavFor(status: NetworkStatus | undefined) {
  return NETWORK_NAV.map((g) => ({
    label: g.label,
    items: g.items.filter((i) => !i.roles || hasNetworkRole(status, ...i.roles)),
  })).filter((g) => g.items.length > 0);
}

