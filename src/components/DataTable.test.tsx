// Checks the app's DataTable keeps the TEC table markup and adds what the phone card layout
// needs: a data-label per cell, ARIA roles that survive display:block, and is-empty markers.
import { render, screen } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import { DataTable } from './DataTable';

describe('DataTable', () => {
  const columns = [
    { key: 'name', label: 'Project' },
    { key: 'when', label: 'When' },
    { key: 'n', label: 'People', align: 'right' as const },
    { key: 'open', label: '' },
  ];

  it('labels each cell with its column and keeps table roles', () => {
    render(<DataTable columns={columns} rows={[{ id: 'a', name: 'Carol service', when: 'Sun 20 Dec 2026', n: 4, open: '' }]} />);
    const cell = screen.getByText('Sun 20 Dec 2026');
    expect(cell).toHaveAttribute('data-label', 'When');
    expect(cell).toHaveAttribute('role', 'cell');
    expect(screen.getByText('4')).toHaveClass('num');
    expect(screen.getAllByRole('row')).toHaveLength(2);
    // Empty values are marked so the phone layout can hide them.
    expect(document.querySelector('td[data-label=""]')).toHaveClass('is-empty');
    expect(document.querySelector('.tec-table-wrap')).toHaveClass('app-stack');
  });

  it('can opt out of the phone card layout', () => {
    render(<DataTable stack={false} columns={columns} rows={[]} />);
    expect(document.querySelector('.tec-table-wrap')).not.toHaveClass('app-stack');
  });
});
