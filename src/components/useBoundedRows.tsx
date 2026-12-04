// -------------------------------------------------------------------------------------
// The row-bounding hook for cards across the app (Paul, 4 Dec 2026: four rows per card). Kept
// apart from BoundedList.tsx so that file exports components only.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../design-system';
import { BoundedFoot, CARD_ROWS } from './BoundedList';

const { Button } = TEC;

// For a card whose rows are a table or a custom list: the first four, and the footer to show
// under them. The footer appears only when rows are hidden (or there is a page to link to), so
// a short list carries no "Showing 2 of 2" (cards across the app, Paul 4 Dec 2026).
export function useBoundedRows<T>(items: T[], opts: { to?: string; linkLabel?: string; noun?: string } = {}) {
  const [open, setOpen] = useState(false);
  const shown = open ? items : items.slice(0, CARD_ROWS);
  const hidden = items.length > CARD_ROWS;
  const foot =
    hidden || opts.to ? (
      <BoundedFoot shown={shown.length} total={items.length}>
        {opts.to ? (
          <Link to={opts.to}>{opts.linkLabel ?? 'See all'} →</Link>
        ) : (
          <Button size="sm" variant="quiet" aria-expanded={open} onClick={() => setOpen(!open)}>
            {open ? 'Show fewer' : `Show all ${items.length}${opts.noun ? ` ${opts.noun}` : ''}`}
          </Button>
        )}
      </BoundedFoot>
    ) : null;
  return { shown, foot };
}
