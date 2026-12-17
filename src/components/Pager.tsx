// -------------------------------------------------------------------------------------
// Pager: the footer under a long list (Paul, 17 Dec 2026: "lists shouldn't just run
// endlessly; add pagination and an option to determine rows per page").
//
// Why it looks like this: one line, laid out on a three-part grid (rows-per-page on the left,
// "21–40 of 132" in the middle, Previous / Next on the right) so every list in the app has its
// controls in the same place. Numbers use tabular figures so the counts don't jiggle as pages
// change. The state lives in usePaged.tsx; this file only draws it.
// -------------------------------------------------------------------------------------
import { useEffect, useId, useRef } from 'react';
import { TEC } from '../design-system';
import { PAGE_SIZES } from './pageSizes';

const { Button } = TEC;

export function Pager({
  page,
  pages,
  size,
  total,
  onPage,
  onSize,
  label,
}: {
  page: number; // 0-based
  pages: number;
  size: number;
  total: number;
  onPage: (p: number) => void;
  onSize: (s: number) => void;
  // Names the list for screen readers ("Members pages").
  label?: string;
}) {
  const from = total === 0 ? 0 : page * size + 1;
  const to = Math.min(total, (page + 1) * size);
  // SECURITY REVIEW 88 P01: the id was made from the list's name, so two pagers on one page
  // with the same name (or none: both "pager-size-list") shared an id, and the second
  // "Rows per page" label pointed at the first select. useId is unique per rendered pager.
  const selectId = `pager-size-${useId()}`;
  // SECURITY REVIEW 88 P02: Next on the next-to-last page (or Previous on the second) disables
  // the button that has keyboard focus, which drops focus to the top of the document. After
  // the page changes, focus moves to the other button, which is enabled.
  const navRef = useRef<HTMLElement>(null);
  const focusAfter = useRef<'prev' | 'next' | null>(null);
  useEffect(() => {
    if (!focusAfter.current) return;
    navRef.current?.querySelector<HTMLButtonElement>(`[data-pager="${focusAfter.current}"]`)?.focus();
    focusAfter.current = null;
  }, [page]);
  const go = (p: number) => {
    if (p <= 0) focusAfter.current = 'next';
    else if (p >= pages - 1) focusAfter.current = 'prev';
    onPage(p);
  };
  return (
    <nav ref={navRef} className="app-pager" aria-label={label ? `${label} pages` : 'Pages'}>
      <label className="app-pager-size" htmlFor={selectId}>
        <span className="type-caption">Rows per page</span>
        <select id={selectId} className="tec-select" value={size} onChange={(e) => onSize(Number(e.target.value))}>
          {PAGE_SIZES.map((s) => (
            <option key={s} value={s}>
              {s}
            </option>
          ))}
        </select>
      </label>
      {/* aria-live: a screen reader hears the new range after Previous / Next. */}
      <span className="app-pager-range type-caption" aria-live="polite">
        {from}–{to} of {total}
      </span>
      <span className="app-pager-nav">
        <Button size="sm" variant="secondary" data-pager="prev" disabled={page === 0} onClick={() => go(page - 1)}>
          Previous
        </Button>
        <span className="type-caption app-pager-page">
          Page {page + 1} of {pages}
        </span>
        <Button size="sm" variant="secondary" data-pager="next" disabled={page >= pages - 1} onClick={() => go(page + 1)}>
          Next
        </Button>
      </span>
    </nav>
  );
}
