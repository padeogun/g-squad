// -------------------------------------------------------------------------------------
// The sidebar, with each main menu's sub-menu folding away under it (Paul, 4 Dec 2026).
// The design system's SideNav has no folding, so this renders the same markup and classes
// (tec-nav, tec-nav-group, tec-nav-label) and adds one toggle per group:
//   * the group holding the current page is always open, so you can see where you are;
//   * other groups open and close by their heading, and are remembered on this browser
//     (localStorage, wrapped in try/catch: it can be unavailable);
//   * the toggle is a real <button> with aria-expanded / aria-controls; no animation (TEC
//     motion rule: instant).
// Links stay plain <a href>, so AppShell's onNavClick still routes them inside the app.
// -------------------------------------------------------------------------------------
import { useState } from 'react';

interface Item { label: string; href: string; current: boolean }
interface Group { label: string; items: Item[] }

const KEY = 'gsquad.nav.open';

function readOpen(): Record<string, boolean> {
  try {
    const v = JSON.parse(window.localStorage.getItem(KEY) ?? '{}');
    return v && typeof v === 'object' ? (v as Record<string, boolean>) : {};
  } catch {
    return {};
  }
}

export function CollapsibleNav({ logo, groups }: { logo: string; groups: Group[] }) {
  const [open, setOpen] = useState<Record<string, boolean>>(readOpen);

  const toggle = (label: string, isOpen: boolean) => {
    const next = { ...open, [label]: !isOpen };
    setOpen(next);
    try {
      window.localStorage.setItem(KEY, JSON.stringify(next));
    } catch {
      /* storage unavailable: the choice lasts until the page reloads */
    }
  };

  return (
    <nav className="tec-nav" aria-label="Main">
      <div className="tec-nav-brand">
        <img className="tec-logo" src={logo} alt="The Elevation Church" width={40} height={40} />
        <span className="tec-nav-church">The Elevation Church · Manchester</span>
        <span className="tec-nav-app">G-Squad Planner</span>
        <span className="tec-rule" aria-hidden="true" />
      </div>
      {groups.map((g, i) => {
        const holdsCurrent = g.items.some((it) => it.current);
        // Open by default for the first group (Overview) and the one you are in.
        const isOpen = holdsCurrent || (open[g.label] ?? i === 0);
        const id = `nav-group-${i}`;
        return (
          <div className="tec-nav-group" key={g.label}>
            <button
              type="button"
              className="tec-nav-label app-nav-toggle"
              aria-expanded={isOpen}
              aria-controls={id}
              // The current page's group cannot be folded away.
              disabled={holdsCurrent}
              onClick={() => toggle(g.label, isOpen)}
            >
              <span>{g.label}</span>
              <span className="app-nav-chevron" aria-hidden="true">{isOpen ? '−' : '+'}</span>
            </button>
            <div id={id} className="app-nav-items" hidden={!isOpen}>
              {g.items.map((it) => (
                <a key={it.label} href={it.href} aria-current={it.current ? 'page' : undefined}>
                  {it.label}
                </a>
              ))}
            </div>
          </div>
        );
      })}
    </nav>
  );
}
