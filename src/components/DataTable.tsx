// -------------------------------------------------------------------------------------
// DataTable: the TEC Design System table, made to fit every screen (Paul, 8 Dec 2026).
//
// Why this exists: on a phone the design system's table squeezed five columns into 360px,
// so dates, names and "Whole church" broke a few letters per line and status chips were
// cut off. This keeps the same props and the same TEC classes (tec-table-wrap, tec-table,
// num), so tablets and desktops look exactly as before, and adds two things:
//   1. data-label on every cell, so CSS (app.css, "Responsive tables") can show each row
//      as a stacked card under 640px: the first column becomes the card's title and the
//      others become "Label  value" lines.
//   2. Explicit ARIA table roles. Browsers drop a table's meaning for screen readers once
//      its rows are display:block, so the roles keep "row 2, When: …" announced on phones.
// The design-system bundle itself is left untouched (it is a copy of the shared TEC kit).
// -------------------------------------------------------------------------------------
import type { ReactNode } from 'react';
import type { DataTableProps } from '../design-system';

export interface AppDataTableProps extends DataTableProps {
  // Opt out of the phone card layout for tables that read as a grid of figures
  // (e.g. months across, teams down), where sideways scrolling is clearer.
  stack?: boolean;
}

export function DataTable({ columns, rows, caption, stack = true }: AppDataTableProps) {
  return (
    <div className={stack ? 'tec-table-wrap app-stack' : 'tec-table-wrap'}>
      <table className="tec-table" role="table">
        {caption ? <caption>{caption}</caption> : null}
        <thead role="rowgroup">
          <tr role="row">
            {columns.map((c) => (
              <th key={c.key} scope="col" role="columnheader" className={c.align === 'right' ? 'num' : undefined}>
                {c.label}
              </th>
            ))}
          </tr>
        </thead>
        <tbody role="rowgroup">
          {rows.map((r, i) => (
            <tr key={r.id ?? i} role="row">
              {columns.map((c) => {
                const value: ReactNode = r[c.key];
                // An empty cell adds nothing to a card; is-empty hides it on phones only.
                const empty = value === null || value === undefined || value === '' || value === false;
                return (
                  <td
                    key={c.key}
                    role="cell"
                    // The column name, shown before the value in the phone card layout.
                    data-label={c.label}
                    className={[c.align === 'right' ? 'num' : '', empty ? 'is-empty' : ''].filter(Boolean).join(' ') || undefined}
                  >
                    {value}
                  </td>
                );
              })}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
