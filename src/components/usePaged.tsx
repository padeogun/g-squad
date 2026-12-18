// -------------------------------------------------------------------------------------
// usePaged: splits a long list into pages and returns the Pager to show under it (Paul,
// 17 Dec 2026). Kept apart from Pager.tsx so that file exports components only.
//
// Why these choices:
//   * The rows-per-page choice is one preference for the whole app, kept on this device
//     (localStorage "gsq.rowsPerPage"), so a leader who likes 50 rows sets it once. It holds
//     only a number, never any member data.
//   * A list no longer than the smallest page size (10) shows no pager at all, so short
//     lists and the four-row cards look exactly as before.
//   * When the list shrinks (a search, a filter) the page is pulled back into range instead
//     of showing an empty page.
// -------------------------------------------------------------------------------------
import { useState, type ReactNode } from 'react';
import { Pager } from './Pager';
import { PAGE_SIZES } from './pageSizes';

const STORE_KEY = 'gsq.rowsPerPage';
const DEFAULT_SIZE = 25;

// Reads the saved choice, accepting only one of the offered sizes (a hand-edited or stale
// value falls back to the default rather than producing odd pages).
function savedSize(): number {
  try {
    const n = Number(window.localStorage.getItem(STORE_KEY));
    return (PAGE_SIZES as readonly number[]).includes(n) ? n : DEFAULT_SIZE;
  } catch {
    // Storage can be blocked (private windows, strict settings): use the default.
    return DEFAULT_SIZE;
  }
}

export function usePaged<T>(items: T[], opts: { label?: string; enabled?: boolean } = {}): { rows: T[]; pager: ReactNode } {
  const [size, setSize] = useState(savedSize);
  const [page, setPage] = useState(0);
  const enabled = opts.enabled !== false && items.length > PAGE_SIZES[0];
  if (!enabled) return { rows: items, pager: null };

  const pages = Math.max(1, Math.ceil(items.length / size));
  // Clamp rather than store: a shrinking list never leaves us past the last page.
  const current = Math.min(page, pages - 1);
  const rows = items.slice(current * size, (current + 1) * size);

  const changeSize = (s: number) => {
    // Keep the first row on screen in view: work out which page now holds it.
    const firstRow = current * size;
    setSize(s);
    setPage(Math.floor(firstRow / s));
    try {
      window.localStorage.setItem(STORE_KEY, String(s));
    } catch {
      // Not saved; the choice still applies until the page is left.
    }
  };

  return {
    rows,
    pager: (
      <Pager page={current} pages={pages} size={size} total={items.length} onPage={setPage} onSize={changeSize} label={opts.label} />
    ),
  };
}
