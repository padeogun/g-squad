// The quarterly scorecard (migration 87): saving one box of a quarter must send back the others
// as they were, and only the goal's keeper gets the form.
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import '../../design-system';
import type { Goal, GoalProgress } from '../../data/goals';

const saved = vi.hoisted(() => ({ update: vi.fn(), eq: vi.fn(), insert: vi.fn(), rows: [{ id: 'p1' }] as { id: string }[] }));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: () => ({
      update: (row: unknown) => {
        saved.update(row);
        const chain = { eq: (c: string, v: string) => (saved.eq(c, v), chain), select: async () => ({ data: saved.rows, error: null }) };
        return chain;
      },
      insert: (row: unknown) => {
        saved.insert(row);
        return { select: async () => ({ data: saved.rows, error: null }) };
      },
      select: () => ({ order: async () => ({ data: [], error: null }) }),
    }),
  },
}));

import { GoalScorecard } from './GoalScorecard';

const g = {
  id: 'g', goal_year: 2027, unit_id: null, status: 'approved', statement: 'Grow GCs', measure: 'groups', baseline: 6, target: 23,
  q1_target: 10, q2_target: 14, q3_target: 18, lead_user_id: null, lead_role: null, network_priority: null,
} as Goal;
const q1 = { id: 'p1', goal_id: 'g', quarter: '2027-01-01', value: 9, status: 'at_risk', wins: 'Two launched', challenges: null, adjustments: null, updated_at: '2027-03-30' } as GoalProgress;

const show = (canKeep: boolean) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <GoalScorecard g={g} rows={[q1]} canKeep={canKeep} today="2027-05-10" />
    </QueryClientProvider>,
  );

describe('GoalScorecard', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    saved.rows = [{ id: 'p1' }];
  });

  it('keeps what a quarter already holds when one box is changed', async () => {
    show(true);
    // Opens on the quarter under way (Q2); go back to Q1, which is recorded.
    fireEvent.change(screen.getByLabelText(/^Quarter/), { target: { value: '2027-01-01' } });
    fireEvent.change(screen.getByLabelText(/^Challenges/), { target: { value: 'Few leaders' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save the quarter' }));
    await waitFor(() => expect(saved.update).toHaveBeenCalledTimes(1));
    expect(saved.eq).toHaveBeenCalledWith('updated_at', '2027-03-30');
    expect(saved.update).toHaveBeenCalledWith({
      value: 9, status: 'at_risk', wins: 'Two launched', challenges: 'Few leaders', adjustments: null,
    });
  });

  it('asks for a figure or a status before saving', () => {
    show(true);
    fireEvent.change(screen.getByLabelText(/^Wins/), { target: { value: 'Only words' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save the quarter' }));
    expect(screen.getByText('Give a figure or a status')).toBeInTheDocument();
    expect(saved.insert).not.toHaveBeenCalled();
  });

  it('refuses, and keeps what was typed, when someone else changed the quarter (review 108, K03)', async () => {
    saved.rows = []; // the version on screen no longer exists, so the update matches nothing
    show(true);
    fireEvent.change(screen.getByLabelText(/^Quarter/), { target: { value: '2027-01-01' } });
    fireEvent.change(screen.getByLabelText(/^Challenges/), { target: { value: 'Mine' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save the quarter' }));
    expect(await screen.findByText(/Someone else changed this/)).toBeInTheDocument();
    expect(screen.getByLabelText(/^Challenges/)).toHaveValue('Mine');
  });

  it('shows other leaders the scorecard without the form', () => {
    show(false);
    expect(screen.getByText('Two launched')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Save the quarter' })).toBeNull();
  });
});
