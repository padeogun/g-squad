// Every leader sees the Four focus areas on their home page, whatever their role (Paul,
// 23 Dec 2026, migration 80). The card's own figures are stand-ins; only who gets it is tested.
import { render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import '../design-system';

const role = vi.hoisted(() => ({ roles: [] as string[] }));
vi.mock('../auth/useMe', async (original) => ({
  ...(await original<typeof import('../auth/useMe')>()),
  useMe: () => ({
    isPending: false,
    data: { displayName: 'Sample Leader', roles: role.roles.map((r) => ({ role: r, unit_id: null, purpose_id: null })) },
  }),
}));
vi.mock('../data/focus', async (original) => ({
  ...(await original<typeof import('../data/focus')>()),
  useFocusSummary: () => ({ isPending: false, error: null, data: undefined }),
}));
vi.mock('./dashboard/AbsenceCard', () => ({ AbsenceCard: () => null }));
// Dashboard roles get the card inside the dashboard (ChurchDashboard.test.tsx).
vi.mock('./dashboard/ChurchDashboard', () => ({ ChurchDashboard: () => <p>Dashboard</p> }));

import { Home } from './Home';

const show = (...roles: string[]) => {
  role.roles = roles;
  render(<MemoryRouter><Home /></MemoryRouter>);
};

describe('Home', () => {
  beforeEach(() => { role.roles = []; });

  it.each(['newsletter_editor', 'finance', 'teci_coordinator', 'safeguarding_lead'])('shows the four focus areas to %s', (r) => {
    show(r);
    expect(screen.getByText('Four focus areas')).toBeInTheDocument();
    // The Maturity report has narrower readers, so its link stays hidden.
    expect(screen.queryByText('quarterly Maturity report')).toBeNull();
  });

  it('does not show them to an account with no role', () => {
    show();
    expect(screen.queryByText('Four focus areas')).toBeNull();
  });

  it.each(['unit_lead', 'deputy_unit_lead', 'pastoral_lead'])('gives %s the Church Dashboard', (r) => {
    show(r);
    expect(screen.getByText('Dashboard')).toBeInTheDocument();
  });
});
