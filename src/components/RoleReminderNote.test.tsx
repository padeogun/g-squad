// Checks who is told what: the first note, the weekly one, and that it goes away when closed.
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { RoleReminder, RoleTeam } from '../data/roleReminder';
import { teamLine } from '../data/roleReminder';
import { RoleReminderNote } from './RoleReminderNote';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../lib/supabase', () => ({ supabase: { rpc } }));

const team = (over: Partial<RoleTeam> = {}): RoleTeam => ({
  unit_id: 'u1', name: 'Ushers', part: 'lead', deputy: false, welfare: false, others: 5, ...over,
});
let answer: RoleReminder;

function show(enabled = true, path = '/') {
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <MemoryRouter initialEntries={[path]}>
        <RoleReminderNote enabled={enabled} />
      </MemoryRouter>
    </QueryClientProvider>,
  );
}

beforeEach(() => {
  rpc.mockReset();
  rpc.mockImplementation(async (name: string) => {
    if (name === 'close_team_role_reminder') answer = { ...answer, first: false, due: false };
    return { data: name === 'team_role_reminder' ? answer : null, error: null };
  });
});

describe('teamLine', () => {
  it('names what is missing', () => {
    expect(teamLine(team())).toBe('Ushers needs a Deputy Team Lead and a Welfare and Pastoral Coordinator.');
    expect(teamLine(team({ deputy: true }))).toBe('Ushers needs a Welfare and Pastoral Coordinator.');
  });
  it('says to add members when the team is too small, and who chooses when it is not them', () => {
    expect(teamLine(team({ others: 1 }))).toContain('Add members to the team first.');
    expect(teamLine(team({ part: 'purpose_head', others: 0 }))).toMatch(/The Team Lead chooses\.$/);
  });
});

describe('RoleReminderNote', () => {
  it('shows the first note and closes it', async () => {
    answer = { first: true, due: true, teams: [team()] };
    show();
    expect(await screen.findByText('Every team needs three leaders')).toBeInTheDocument();
    expect(screen.getByRole('link', { name: 'Open My Unit' })).toHaveAttribute('href', '/my-unit');
    fireEvent.click(screen.getByRole('button', { name: 'Remind me in a week' }));
    await waitFor(() => expect(screen.queryByText('Every team needs three leaders')).toBeNull());
    expect(rpc).toHaveBeenCalledWith('close_team_role_reminder');
  });

  it('shows the weekly one, without a link to the page they are on', async () => {
    answer = { first: false, due: true, teams: [team(), team({ unit_id: 'u2', name: 'Choir', deputy: true, welfare: true })] };
    show(true, '/my-unit');
    expect(await screen.findByText('Weekly reminder: team roles to fill')).toBeInTheDocument();
    expect(screen.queryByText(/Choir/)).toBeNull();
    expect(screen.queryByRole('link')).toBeNull();
  });

  it('gives a leader with no team the note once, with nothing to do', async () => {
    answer = { first: true, due: true, teams: [] };
    show();
    expect(await screen.findByRole('button', { name: 'Got it' })).toBeInTheDocument();
    expect(screen.queryByRole('listitem')).toBeNull();
  });

  it('keeps the note, with the reason, when closing fails', async () => {
    answer = { first: true, due: true, teams: [team()] };
    show();
    const button = await screen.findByRole('button', { name: 'Remind me in a week' });
    rpc.mockResolvedValueOnce({ data: null, error: { code: '42501', message: 'new row violates row-level security policy' } });
    fireEvent.click(button);
    expect(await screen.findByRole('alert')).toHaveTextContent("You don't have permission to do that.");
    expect(screen.getByText('Every team needs three leaders')).toBeInTheDocument();
  });

  it('is not asked for in a support view', () => {
    show(false);
    expect(rpc).not.toHaveBeenCalled();
  });
});
