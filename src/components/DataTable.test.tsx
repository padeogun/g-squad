// Checks the app's DataTable keeps the TEC table markup and adds what the phone card layout
// needs: a data-label per cell, ARIA roles that survive display:block, and is-empty markers.
import { fireEvent, render, screen } from '@testing-library/react';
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

  // 17 Dec 2026: long tables page themselves; short ones show no pager.
  const many = (n: number, group?: (i: number) => string) =>
    Array.from({ length: n }, (_, i) => ({ id: `r${i}`, name: `Row ${i + 1}`, when: '', n: i, open: '', ...(group ? { g: group(i) } : {}) }));

  it('shows no pager for ten rows or fewer', () => {
    render(<DataTable columns={columns} rows={many(10)} />);
    expect(screen.queryByRole('navigation')).toBeNull();
    expect(screen.getByText('Row 10')).toBeInTheDocument();
  });

  it('pages a long table and remembers the rows-per-page choice', () => {
    window.localStorage.removeItem('gsq.rowsPerPage');
    render(<DataTable columns={columns} rows={many(60)} label="Members" />);
    // Default 25 rows: Row 25 shown, Row 26 on the next page.
    expect(screen.getByText('Row 25')).toBeInTheDocument();
    expect(screen.queryByText('Row 26')).toBeNull();
    expect(screen.getByText('1–25 of 60')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Next' }));
    expect(screen.getByText('Row 26')).toBeInTheDocument();
    expect(screen.getByText('Page 2 of 3')).toBeInTheDocument();
    // Choosing 50 keeps the first row on screen in view (row 26 is on page 1 of 50) and is saved.
    fireEvent.change(screen.getByLabelText('Rows per page'), { target: { value: '50' } });
    expect(screen.getByText('1–50 of 60')).toBeInTheDocument();
    expect(window.localStorage.getItem('gsq.rowsPerPage')).toBe('50');
  });

  it('ignores a stored rows-per-page value that is not offered', () => {
    window.localStorage.setItem('gsq.rowsPerPage', '7');
    render(<DataTable columns={columns} rows={many(30)} />);
    expect(screen.getByText('1–25 of 30')).toBeInTheDocument();
  });

  it('can turn paging off', () => {
    render(<DataTable columns={columns} rows={many(30)} paginate={false} />);
    expect(screen.getByText('Row 30')).toBeInTheDocument();
    expect(screen.queryByRole('navigation')).toBeNull();
  });

  // SECURITY REVIEW 88 P01: two pagers on one page each label their own select.
  it('gives each pager its own rows-per-page select', () => {
    render(
      <>
        <DataTable columns={columns} rows={many(20)} />
        <DataTable columns={columns} rows={many(20)} />
      </>,
    );
    const selects = screen.getAllByLabelText('Rows per page');
    expect(selects).toHaveLength(2);
    expect(selects[0].id).not.toBe(selects[1].id);
  });

  it('puts a heading row above each group', () => {
    render(<DataTable columns={columns} rows={many(4, (i) => (i < 2 ? 'Choir' : 'Media'))} groupBy="g" />);
    const headings = screen.getAllByRole('columnheader').filter((h) => h.getAttribute('scope') === 'colgroup');
    expect(headings.map((h) => h.textContent)).toEqual(['Choir', 'Media']);
    // The group key is not shown as a column.
    expect(document.querySelectorAll('thead th')).toHaveLength(columns.length);
  });
});
