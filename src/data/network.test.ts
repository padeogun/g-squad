// Unit tests for the network screens' pure helpers (migration 74). The access rules
// themselves are tested in the database (supabase/tests/10_access_and_rules.sql).
import { describe, expect, it } from 'vitest';
import {
  decisionNeedsNote,
  finishedMonths,
  hasNetworkRole,
  latestPerMonth,
  logActionLabel,
  monthLabel,
  showFigure,
  slugFromName,
  type NetworkStatus,
} from './network';
import { networkNavFor } from '../pages/network/networkNav';

const status = (roles: NetworkStatus['roles']): NetworkStatus => ({
  is_network_user: true,
  display_name: 'Test',
  network_name: 'TEC Network',
  roles,
  has_two_step: true,
  has_church_account: false,
  can_decide_for_churches: false,
});

describe('slugFromName', () => {
  it('makes a web-address name', () => {
    expect(slugFromName('TEC Leeds')).toBe('tec-leeds');
    expect(slugFromName('  Église  Saint-Jean! ')).toBe('eglise-saint-jean');
    expect(slugFromName('')).toBe('');
    expect(slugFromName('x'.repeat(80))).toHaveLength(60);
  });
});

describe('showFigure', () => {
  it('shows numbers, hidden small numbers and missing values', () => {
    expect(showFigure(1234, 5)).toBe('1,234');
    expect(showFigure(0, 5)).toBe('0');
    expect(showFigure(null, 5)).toBe('fewer than 5');
    expect(showFigure(undefined, 5)).toBe('–');
  });
});

describe('months', () => {
  it('labels a month', () => {
    expect(monthLabel('2026-11-01')).toBe('November 2026');
  });
  it('lists finished months only, newest first, across a year end', () => {
    const m = finishedMonths(new Date(2027, 0, 15), 3);
    expect(m).toEqual(['2026-12-01', '2026-11-01', '2026-10-01']);
  });
});

describe('latestPerMonth', () => {
  it('keeps the newest version of each month, newest month first', () => {
    const packs = [
      { period: '2026-10-01', version: 1 },
      { period: '2026-11-01', version: 1 },
      { period: '2026-11-01', version: 2 },
    ];
    expect(latestPerMonth(packs)).toEqual([
      { period: '2026-11-01', version: 2 },
      { period: '2026-10-01', version: 1 },
    ]);
  });
});

describe('decisions and log', () => {
  it('asks for a reason when sending back, except a Sunday', () => {
    expect(decisionNeedsNote('goal', false)).toBe(true);
    expect(decisionNeedsNote('goal', true)).toBe(false);
    expect(decisionNeedsNote('sunday', false)).toBe(false);
  });
  it('labels log actions, falling back to the raw words', () => {
    expect(logActionLabel('figures_pack_received')).not.toBe('figures_pack_received');
    expect(logActionLabel('something_new')).toMatch(/something new/i);
  });
});

describe('network menu', () => {
  it('shows each role only its items', () => {
    const paths = (s: NetworkStatus) => networkNavFor(s).flatMap((g) => g.items.map((i) => i.path));
    expect(paths(status(['network_portfolio']))).toEqual(['/network', '/network/figures', '/network/leaders', '/network/team']);
    expect(paths(status(['network_admin']))).toContain('/network/churches');
    expect(paths(status(['network_admin']))).not.toContain('/network/figures');
    expect(paths(status(['network_admin']))).not.toContain('/network/decisions');
    expect(paths(status(['network_pastor']))).toContain('/network/decisions');
    expect(hasNetworkRole(undefined, 'network_admin')).toBe(false);
  });
});
