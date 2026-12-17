// -------------------------------------------------------------------------------------
// A list that shows at most four rows (Paul, 4 Dec 2026: "4 rows per card"), so a card never
// lengthens because its list did. The footer says "Showing 4 of N" and either links to the
// page that holds the whole list or, where there is no such page, offers "Show all", so a
// card only grows when someone asks it to. Rows keep the 56px rhythm of the attention inbox.
// 17 Dec 2026 (Paul: lists shouldn't run endlessly): once opened, a long list pages itself
// with a rows-per-page choice instead of growing without end.
// -------------------------------------------------------------------------------------
import { useState, type ReactNode } from 'react';
import { usePaged } from './usePaged';
import { Link } from 'react-router-dom';
import { TEC } from '../design-system';

const { Button } = TEC;

export const CARD_ROWS = 4;

export function BoundedList<T>({
  items,
  keyOf,
  render,
  to,
  linkLabel = 'See all',
  label,
  className,
}: {
  items: T[];
  keyOf: (item: T) => string;
  render: (item: T) => ReactNode;
  // The page with the whole list; without one, the card offers "Show all" instead.
  to?: string;
  linkLabel?: string;
  // Read out by screen readers as the list's name.
  label: string;
  // Extra class on the list, for cards that lay their rows out their own way (heat strips).
  className?: string;
}) {
  const [open, setOpen] = useState(false);
  const paged = usePaged(items, { enabled: open, label });
  const shown = open ? paged.rows : items.slice(0, CARD_ROWS);
  return (
    <>
      <ul className={`app-bounded-rows${open ? '' : ' is-bounded'}${className ? ` ${className}` : ''}`} aria-label={label}>
        {shown.map((i) => (
          <li key={keyOf(i)}>{render(i)}</li>
        ))}
      </ul>
      {paged.pager}
      <BoundedFoot shown={shown.length} total={items.length}>
        {/* The page with the whole list is always linked; "Show all" only when rows are hidden. */}
        {to ? (
          <Link to={to}>{linkLabel} →</Link>
        ) : (
          items.length > CARD_ROWS && (
            <Button size="sm" variant="quiet" aria-expanded={open} onClick={() => setOpen(!open)}>
              {open ? 'Show fewer' : `Show all ${items.length}`}
            </Button>
          )
        )}
      </BoundedFoot>
    </>
  );
}

// The footer line on its own, for cards whose body is not a plain list (the Units table).
export function BoundedFoot({ shown, total, children }: { shown: number; total: number; children?: ReactNode }) {
  return (
    <div className="app-bounded-foot">
      <span className="type-caption">{total === 0 ? 'None' : `Showing ${shown} of ${total}`}</span>
      {children}
    </div>
  );
}

