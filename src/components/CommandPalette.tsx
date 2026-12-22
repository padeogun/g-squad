// -------------------------------------------------------------------------------------
// CommandPalette (Cmd+K / Ctrl+K): instant keyboard jump across every section visible
// to the signed-in leader (from navFor, plus My profile). Never shows routes outside
// the leader's navigation; Postgres RLS still enforces all data access.
// -------------------------------------------------------------------------------------
import { useEffect, useMemo, useRef, useState, type KeyboardEvent } from 'react';
import { useNavigate } from 'react-router-dom';

export interface CommandItem {
  label: string;
  group: string;
  href: string;
  current?: boolean;
}

export function CommandPalette({
  open,
  onClose,
  items,
}: {
  open: boolean;
  onClose: () => void;
  items: readonly CommandItem[];
}) {
  const navigate = useNavigate();
  const dialogRef = useRef<HTMLDialogElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const returnFocusRef = useRef<HTMLElement | null>(null);
  const [query, setQuery] = useState('');
  const [selected, setSelected] = useState(0);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return items;
    return items.filter(
      (it) =>
        it.label.toLowerCase().includes(q) ||
        it.group.toLowerCase().includes(q) ||
        it.href.toLowerCase().includes(q),
    );
  }, [items, query]);

  const activeIndex = filtered.length === 0 ? -1 : Math.min(selected, filtered.length - 1);

  useEffect(() => {
    const el = dialogRef.current;
    if (!el) return;
    if (open) {
      returnFocusRef.current = document.activeElement as HTMLElement | null;
      if (typeof el.showModal === 'function') {
        if (!el.open) el.showModal();
      } else {
        el.setAttribute('open', '');
      }
      inputRef.current?.focus();
    } else {
      if (typeof el.close === 'function' && el.open) el.close();
      else el.removeAttribute('open');
      returnFocusRef.current?.focus();
      returnFocusRef.current = null;
    }
  }, [open]);

  function handleClose() {
    setQuery('');
    setSelected(0);
    onClose();
  }

  function choose(href: string) {
    handleClose();
    navigate(href);
  }

  function onInputKeyDown(e: KeyboardEvent<HTMLInputElement>) {
    if (e.key === 'ArrowDown') {
      e.preventDefault();
      if (filtered.length > 0) setSelected((i) => (i + 1) % filtered.length);
    } else if (e.key === 'ArrowUp') {
      e.preventDefault();
      if (filtered.length > 0) setSelected((i) => (i - 1 + filtered.length) % filtered.length);
    } else if (e.key === 'Enter' && activeIndex >= 0) {
      e.preventDefault();
      choose(filtered[activeIndex].href);
    }
  }

  return (
    <dialog
      ref={dialogRef}
      className="bento-cmdk"
      aria-label="Quick jump to any page"
      onCancel={(e) => {
        e.preventDefault();
        handleClose();
      }}
      onClick={(e) => {
        if (e.target === dialogRef.current) handleClose();
      }}
    >
      {open && (
        <div className="bento-cmdk-box">
          <div className="bento-cmdk-head">
            <svg
              className="bento-cmdk-icon"
              width={18}
              height={18}
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth={2}
              strokeLinecap="round"
              strokeLinejoin="round"
              aria-hidden="true"
            >
              <circle cx="11" cy="11" r="7" />
              <path d="M20 20l-3.5-3.5" />
            </svg>
            <input
              ref={inputRef}
              type="search"
              className="bento-cmdk-input"
              placeholder="Jump to any screen, team, or tool…"
              aria-label="Search screens"
              value={query}
              onChange={(e) => {
                setQuery(e.target.value);
                setSelected(0);
              }}
              onKeyDown={onInputKeyDown}
            />
            <button type="button" className="bento-cmdk-esc" onClick={handleClose}>
              Esc
            </button>
          </div>
          <ul className="bento-cmdk-list" role="listbox" aria-label="Matching screens">
            {filtered.length === 0 ? (
              <li className="bento-cmdk-empty">No matching screen for &ldquo;{query}&rdquo;.</li>
            ) : (
              filtered.map((item, idx) => (
                <li key={item.href} role="option" aria-selected={idx === activeIndex}>
                  <button
                    type="button"
                    className={`bento-cmdk-item${idx === activeIndex ? ' is-selected' : ''}`}
                    onMouseEnter={() => setSelected(idx)}
                    onClick={() => choose(item.href)}
                  >
                    <span className="bento-cmdk-item-main">
                      <span className="bento-cmdk-item-label">{item.label}</span>
                      <span className="bento-cmdk-item-group">{item.group}</span>
                    </span>
                    <span className="bento-cmdk-item-right">
                      {item.current && <span className="bento-cmdk-here">Here</span>}
                      <span aria-hidden="true">→</span>
                    </span>
                  </button>
                </li>
              ))
            )}
          </ul>
          <div className="bento-cmdk-foot type-caption">
            <span>↑↓ move · ↵ open · Esc close</span>
          </div>
        </div>
      )}
    </dialog>
  );
}
