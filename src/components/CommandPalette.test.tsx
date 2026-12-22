// Tests for the Cmd+K CommandPalette: filtering, keyboard navigation, and selection.
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { MemoryRouter, useLocation } from 'react-router-dom';
import { describe, expect, it, vi } from 'vitest';
import { CommandPalette, type CommandItem } from './CommandPalette';

const ITEMS: CommandItem[] = [
  { label: 'Dashboard', group: 'Overview', href: '/', current: true },
  { label: 'Sunday Operations', group: 'Sundays and events', href: '/sundays' },
  { label: 'Members', group: 'People and Teams', href: '/members' },
  { label: 'My profile', group: 'Account', href: '/profile' },
];

function PathProbe() {
  const { pathname } = useLocation();
  return <span data-testid="path">{pathname}</span>;
}

describe('CommandPalette', () => {
  it('filters screens by query and navigates on Enter', async () => {
    const onClose = vi.fn();
    render(
      <MemoryRouter initialEntries={['/']}>
        <CommandPalette open onClose={onClose} items={ITEMS} />
        <PathProbe />
      </MemoryRouter>,
    );
    const input = screen.getByLabelText('Search screens');
    await userEvent.type(input, 'sunday');
    expect(screen.getByText('Sunday Operations')).toBeInTheDocument();
    expect(screen.queryByText('Members')).toBeNull();

    await userEvent.keyboard('{Enter}');
    expect(onClose).toHaveBeenCalled();
    expect(screen.getByTestId('path')).toHaveTextContent('/sundays');
  });

  it('shows a helpful empty message when nothing matches', async () => {
    render(
      <MemoryRouter>
        <CommandPalette open onClose={vi.fn()} items={ITEMS} />
      </MemoryRouter>,
    );
    await userEvent.type(screen.getByLabelText('Search screens'), 'zzzz');
    expect(screen.getByText(/No matching screen/i)).toBeInTheDocument();
  });
});
