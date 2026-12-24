// Taking a member out of a team (Paul, 24 Dec 2026): who sees Remove beside which place, that
// nothing happens before the leader confirms, and what is left to tidy afterwards. Who may do
// it is the database's rule, checked in supabase/tests/10_access_and_rules.sql.
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import '../../design-system';
import type { Person } from '../../data/people';

const { rpc, confirm, me } = vi.hoisted(() => ({
  rpc: vi.fn(),
  confirm: vi.fn(),
  me: { roles: [] as { role: string; unit_id: string | null }[] },
}));
// Only rpc is used: the lists are seeded, and a refetch after a change never answers.
vi.mock('../../lib/supabase', () => ({
  supabase: { rpc, from: () => ({ select: () => ({ neq: () => new Promise(() => {}) }) }) },
}));
vi.mock('../../components/ConfirmDialog', () => ({ useConfirm: () => confirm }));
vi.mock('../../auth/useMe', async (original) => ({
  ...(await original<typeof import('../../auth/useMe')>()),
  useMe: () => ({ data: me }),
}));

import { UnitsCard } from './UnitsCard';

const unit = (id: string, name: string, is_leadership = false) => ({ id, name, is_active: true, is_leadership });
const place = (unit_id: string, more = {}) => ({
  id: `m-${unit_id}`, person_id: 'p1', unit_id, status: 'active', is_team_leader: false, church_role_id: null, ...more,
});

function show(as: { role: string; unit_id: string | null }[], places = [place('ushers'), place('choir', { status: 'pending_approval' }), place('lead')]) {
  me.roles = as;
  const client = new QueryClient({ defaultOptions: { queries: { staleTime: Infinity } } });
  client.setQueryData(['ref', 'units'], [unit('ushers', 'Ushers'), unit('choir', 'Choir'), unit('lead', 'Leadership', true)]);
  client.setQueryData(['ref', 'church_roles'], []);
  client.setQueryData(['memberships'], places);
  render(
    <QueryClientProvider client={client}>
      <MemoryRouter>
        <UnitsCard person={{ id: 'p1', first_name: 'Ada', surname: 'Obi', status: 'active' } as Person} />
      </MemoryRouter>
    </QueryClientProvider>,
  );
}
const removable = () => screen.queryAllByRole('button', { name: /^Remove from/ }).map((b) => b.getAttribute('aria-label'));

describe('UnitsCard', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    confirm.mockResolvedValue(true);
    rpc.mockResolvedValue({ data: { upcoming: [], still_leads: false }, error: null });
  });

  it('offers Remove by role, never for the Leadership team', () => {
    show([{ role: 'gsquad_coordinator', unit_id: null }]);
    expect(removable()).toEqual(['Remove from Ushers']); // a waiting place is declined with the approvals
  });
  it('lets the Operations Lead withdraw a waiting place too', () => {
    show([{ role: 'operations_lead', unit_id: null }]);
    expect(removable()).toEqual(['Remove from Ushers', 'Remove from Choir']);
  });
  it('gives a Team Lead their own team only, and not the Team Lead place', () => {
    show([{ role: 'unit_lead', unit_id: 'ushers' }], [place('ushers', { is_team_leader: true }), place('choir')]);
    expect(removable()).toEqual([]);
  });
  it('gives others nothing', () => {
    show([{ role: 'deputy_unit_lead', unit_id: 'ushers' }]);
    expect(removable()).toEqual([]);
    expect(screen.queryByRole('button', { name: /^Add to/ })).toBeNull();
  });

  it('acts only after confirming, and says what is left to tidy', async () => {
    rpc.mockResolvedValue({ data: { upcoming: ['2027-01-03', '2027-01-10'], still_leads: true }, error: null });
    show([{ role: 'unit_lead', unit_id: 'ushers' }]);
    confirm.mockResolvedValueOnce(false);
    await userEvent.click(screen.getByRole('button', { name: 'Remove from Ushers' }));
    expect(rpc).not.toHaveBeenCalled();
    await userEvent.click(screen.getByRole('button', { name: 'Remove from Ushers' }));
    expect(await screen.findByText('Taken out of Ushers')).toBeInTheDocument();
    expect(rpc).toHaveBeenCalledExactlyOnceWith('end_team_place', { p_place: 'm-ushers' });
    expect(screen.getByRole('link', { name: 'rota' })).toBeInTheDocument();
    expect(screen.getByText(/Ask the Operations Lead to end that role/)).toBeInTheDocument();
  });

  it('does not send the Coordinator to a rota they cannot change', async () => {
    rpc.mockResolvedValue({ data: { upcoming: ['2027-01-03'], still_leads: true }, error: null });
    show([{ role: 'gsquad_coordinator', unit_id: null }]);
    await userEvent.click(screen.getByRole('button', { name: 'Remove from Ushers' }));
    expect(await screen.findByText(/Ask the Team Lead or Operations Lead to change the rota/)).toBeInTheDocument();
    expect(screen.queryByRole('link', { name: 'rota' })).toBeNull();
    expect(screen.getByRole('link', { name: 'Leaders' })).toBeInTheDocument();
  });
});
