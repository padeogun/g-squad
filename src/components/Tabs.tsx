// -------------------------------------------------------------------------------------
// Accessible tab bar (ARIA tablist/tab) styled with TEC tokens. Supports arrow-key
// navigation across tabs and optional badge counts.
// -------------------------------------------------------------------------------------
import type { KeyboardEvent } from 'react';

export interface TabItem<T extends string> {
  id: T;
  label: string;
  count?: number | string;
}

export function Tabs<T extends string>({
  label,
  items,
  value,
  onChange,
  idPrefix,
}: {
  label: string;
  items: readonly TabItem<T>[];
  value: T;
  onChange: (next: T) => void;
  idPrefix: string;
}) {
  function onKeyDown(e: KeyboardEvent<HTMLButtonElement>, index: number) {
    let next = -1;
    if (e.key === 'ArrowRight') next = (index + 1) % items.length;
    else if (e.key === 'ArrowLeft') next = (index - 1 + items.length) % items.length;
    else if (e.key === 'Home') next = 0;
    else if (e.key === 'End') next = items.length - 1;
    if (next === -1) return;
    e.preventDefault();
    const item = items[next];
    onChange(item.id);
    document.getElementById(`${idPrefix}-tab-${item.id}`)?.focus();
  }

  return (
    <div className="app-tabs" role="tablist" aria-label={label}>
      {items.map((item, i) => {
        const selected = item.id === value;
        return (
          <button
            key={item.id}
            id={`${idPrefix}-tab-${item.id}`}
            type="button"
            role="tab"
            className="app-tab"
            aria-selected={selected}
            aria-controls={`${idPrefix}-panel-${item.id}`}
            tabIndex={selected ? 0 : -1}
            onClick={() => onChange(item.id)}
            onKeyDown={(e) => onKeyDown(e, i)}
          >
            <span>{item.label}</span>
            {item.count !== undefined && <span className="app-tab-count">{item.count}</span>}
          </button>
        );
      })}
    </div>
  );
}
