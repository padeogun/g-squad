// The dashboard opens on Health & focus, and All puts it above Operations (Paul, 22 Dec 2026).
// The cards have their own tests and queries, so they are stand-ins here: only which cards
// show, and in what order, is under test.
import { fireEvent, render, screen } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import '../../design-system';

vi.mock('../../auth/useMe', async (original) => ({
  ...(await original<typeof import('../../auth/useMe')>()),
  useMe: () => ({ data: { roles: [{ role: 'operations_lead', unit_id: null, purpose_id: null }] } }),
}));
vi.mock('../../data/dashboards', async (original) => ({
  ...(await original<typeof import('../../data/dashboards')>()),
  useChurchDashboard: () => ({
    isPending: false,
    error: null,
    data: {
      as_of: '2026-12-22', volunteers: 0, team_places: 0, multi_unit: 0, units: 0, purposes: 0,
      engagement: { active: 0, occasional: 0, new: 0, inactive: 0, paused: 0, unmeasured: 0 },
      over_limit: 0, checkins_open: 0, inputs_outstanding: 0, inputs_overdue: 0, units_table: [], next_sunday: null,
    },
  }),
}));
vi.mock('./AttentionInbox', () => ({ AttentionInbox: () => null }));
vi.mock('./FocusSummary', () => ({ FocusSummaryCard: () => <p>Focus card</p> }));
vi.mock('./FairShare', () => ({ FairShareCard: () => null, ServingRulesCard: () => <p>Rules card</p> }));
vi.mock('./Shortfalls', () => ({ ShortfallsCard: () => <p>Shortfalls card</p> }));
vi.mock('./DashboardActionCards', () => ({ OutstandingInputsCard: () => null, YearShortfallsCard: () => null }));

import { ChurchDashboard } from './ChurchDashboard';

describe('ChurchDashboard sections', () => {
  beforeEach(() => {
    // Seeded so the start-days query makes no network call.
    const client = new QueryClient();
    client.setQueryData(['projects_by_dow'], [0, 0, 0, 0, 0, 0, 0]);
    render(
      <QueryClientProvider client={client}>
        <MemoryRouter>
          <ChurchDashboard />
        </MemoryRouter>
      </QueryClientProvider>,
    );
  });

  it('opens on Health & focus, the first tab', () => {
    const tabs = screen.getAllByRole('tab');
    expect(tabs.map((t) => t.textContent)).toEqual(['Health & focus', 'Operations', 'All']);
    expect(tabs[0]).toHaveAttribute('aria-selected', 'true');
    expect(screen.getByText('Focus card')).toBeInTheDocument();
    expect(screen.queryByText('Shortfalls card')).toBeNull();
  });

  it('puts all of Health & focus above Operations under All', () => {
    fireEvent.click(screen.getByRole('tab', { name: 'All' }));
    const order = screen.getByRole('tabpanel').textContent!;
    expect(order.indexOf('Focus card')).toBeGreaterThanOrEqual(0);
    expect(order.indexOf('Focus card')).toBeLessThan(order.indexOf('Rules card'));
    expect(order.indexOf('Rules card')).toBeLessThan(order.indexOf('Shortfalls card'));
  });

  it('shows only Operations on its own tab', () => {
    fireEvent.click(screen.getByRole('tab', { name: 'Operations' }));
    expect(screen.getByText('Shortfalls card')).toBeInTheDocument();
    expect(screen.queryByText('Focus card')).toBeNull();
  });
});
