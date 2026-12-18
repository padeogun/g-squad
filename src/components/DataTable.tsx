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
//
// 17 Dec 2026 (Paul: "lists shouldn't just run endlessly"): a table longer than ten rows
// pages itself, with a rows-per-page choice (usePaged), and can group its rows under
// headings (groupBy), so long lists stay short and scannable without each page adding it.
// -------------------------------------------------------------------------------------
import { Fragment, type ReactNode } from 'react';
import type { DataTableProps } from '../design-system';
import { usePaged } from './usePaged';

export interface AppDataTableProps extends DataTableProps {
  // Opt out of the phone card layout for tables that read as a grid of figures
  // (e.g. months across, teams down), where sideways scrolling is clearer.
  stack?: boolean;
  // Page rows longer than ten (default). false for tables that must show every row at once,
  // such as a grid of figures read across.
  paginate?: boolean;
  // A row key holding a group name (a string). Rows are shown under a heading row per group,
  // in the order given, so sort the rows by group first. The key is not shown as a column.
  groupBy?: string;
  // Names the table's pager for screen readers ("Members pages").
  label?: string;
}

export function DataTable({ columns, rows, caption, stack = true, paginate = true, groupBy, label }: AppDataTableProps) {
  const paged = usePaged(rows, { enabled: paginate, label: label ?? caption });
  return (
    <>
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
          {paged.rows.map((r, i) => {
            // A heading row starts each group (and the top of each page, so a page never
            // opens with rows whose group is out of sight).
            const group = groupBy ? String(r[groupBy] ?? '') : null;
            const prev = groupBy && i > 0 ? String(paged.rows[i - 1][groupBy] ?? '') : null;
            const heading = group !== null && group !== prev;
            return (
            <Fragment key={r.id ?? i}>
            {heading && (
              <tr role="row" className="app-group-row">
                <th role="columnheader" scope="colgroup" colSpan={columns.length}>
                  {group || 'Other'}
                </th>
              </tr>
            )}
            <tr role="row">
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
            </Fragment>
            );
          })}
        </tbody>
      </table>
    </div>
    {paged.pager}
    </>
  );
}
