// Adding an existing member to one more team (Paul, 24 Dec 2026): which teams are offered,
// that nothing is saved before the leader confirms, and what they are told afterwards.
// Who may do it is the database's rule, checked in supabase/tests/10_access_and_rules.sql.
import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import '../../design-system';
import type { Membership, Person } from '../../data/people';

const { insert, single, confirm } = vi.hoisted(() => ({ insert: vi.fn(), single: vi.fn(), confirm: vi.fn() }));
vi.mock('../../lib/supabase', () => ({
  supabase: { from: () => ({ insert: (row: unknown) => { insert(row); return { select: () => ({ single }) }; } }) },
}));
vi.mock('../../components/ConfirmDialog', () => ({ useConfirm: () => confirm }));

import { AddToTeam } from './AddToTeam';

const unit = (id: string, name: string, more = {}) => ({ id, name, is_active: true, is_leadership: false, ...more });
const role = (id: string, name: string, more = {}) => ({
  id, name, unit_id: null, is_active: true, permanence: 'operational', default_key: null, role_kind: 'team', ...more,
});
const person = { id: 'p1', first_name: 'Ada', surname: 'Obi' } as Person;
const place = (unit_id: string, more = {}) =>
  ({ id: `m-${unit_id}`, person_id: 'p1', unit_id, status: 'active', is_team_leader: false, ...more }) as Membership;

function show(memberships: Membership[]) {
  // Seeded and never stale, so the lookups make no network call.
  const client = new QueryClient({ defaultOptions: { queries: { staleTime: Infinity } } });
  client.setQueryData(['ref', 'units'], [
    unit('ushers', 'Ushers'),
    unit('choir', 'Choir'),
    unit('media', 'Media'),
    unit('old', 'Old team', { is_active: false }),
    unit('lead', 'Leadership', { is_leadership: true }),
  ]);
  client.setQueryData(['ref', 'church_roles'], [
    role('member', 'Member', { default_key: 'member' }),
    role('tl', 'Team Lead', { default_key: 'team_lead', role_kind: 'leadership' }),
    role('alto', 'Alto', { unit_id: 'choir' }),
    role('camera', 'Camera', { unit_id: 'media' }),
  ]);
  render(
    <QueryClientProvider client={client}>
      <AddToTeam person={person} memberships={memberships} />
    </QueryClientProvider>,
  );
}
const labels = (name: RegExp) => [...(screen.getByLabelText(name) as HTMLSelectElement).options].map((o) => o.textContent);

describe('AddToTeam', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    confirm.mockResolvedValue(true);
    single.mockResolvedValue({ data: { id: 'new', status: 'active' }, error: null });
  });

  it('offers only serving teams they are not in, and that team\'s roles', async () => {
    // Someone else already leads the choir, so Team Lead is not offered there.
    show([place('ushers'), place('choir', { person_id: 'p2', is_team_leader: true })]);
    await userEvent.click(screen.getByRole('button', { name: 'Add to another team' }));
    expect(labels(/^Team(?! role)/)).toEqual(['Choose a team', 'Choir', 'Media']);
    await userEvent.selectOptions(screen.getByLabelText(/^Team(?! role)/), 'choir');
    expect(labels(/^Team role/)).toEqual(['None yet', 'Member', 'Alto']);
    await userEvent.selectOptions(screen.getByLabelText(/^Team(?! role)/), 'media');
    expect(labels(/^Team role/)).toEqual(['None yet', 'Member', 'Team Lead', 'Camera']);
  });

  it('saves only after the leader confirms, and sends no status', async () => {
    show([place('ushers')]);
    await userEvent.click(screen.getByRole('button', { name: 'Add to another team' }));
    await userEvent.selectOptions(screen.getByLabelText(/^Team(?! role)/), 'choir');
    await userEvent.selectOptions(screen.getByLabelText(/^Team role/), 'alto');
    confirm.mockResolvedValueOnce(false);
    await userEvent.click(screen.getByRole('button', { name: 'Add to team' }));
    expect(insert).not.toHaveBeenCalled();
    await userEvent.click(screen.getByRole('button', { name: 'Add to team' }));
    await waitFor(() => expect(screen.getByText('Added to Choir')).toBeInTheDocument());
    expect(insert).toHaveBeenCalledExactlyOnceWith({ person_id: 'p1', unit_id: 'choir', church_role_id: 'alto' });
  });

  it('says when the place waits for approval', async () => {
    single.mockResolvedValue({ data: { id: 'new', status: 'pending_approval' }, error: null });
    show([place('ushers'), place('choir')]);
    await userEvent.click(screen.getByRole('button', { name: 'Add to another team' }));
    await userEvent.selectOptions(screen.getByLabelText(/^Team(?! role)/), 'media');
    await userEvent.click(screen.getByRole('button', { name: 'Add to team' }));
    expect(await screen.findByText('Waiting for approval')).toBeInTheDocument();
  });

  it('keeps the form and explains a refusal', async () => {
    single.mockResolvedValue({
      data: null,
      error: { code: '23505', message: 'duplicate key value violates unique constraint "unit_memberships_live"' },
    });
    show([]);
    await userEvent.click(screen.getByRole('button', { name: 'Add to a team' }));
    await userEvent.selectOptions(screen.getByLabelText(/^Team(?! role)/), 'choir');
    await userEvent.click(screen.getByRole('button', { name: 'Add to team' }));
    expect(await screen.findByText('They already have a place in that team.')).toBeInTheDocument();
    expect(screen.getByLabelText(/^Team(?! role)/)).toHaveValue('choir');
  });
});
