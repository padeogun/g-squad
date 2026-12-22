// -------------------------------------------------------------------------------------
// The sidebar, with each main menu's sub-menu folding away under it (Paul, 4 Dec 2026).
// The design system's SideNav has no folding, so this renders the same markup and classes
// (tec-nav, tec-nav-group, tec-nav-label) and adds:
//   * one toggle per group, with a subtle 2px-stroke icon and chevron;
//   * the group holding the current page is always open, so you can see where you are;
//   * other groups open and close by their heading, remembered in localStorage (try/catch);
//   * an optional footer slot pinned to the foot of the sidebar for the signed-in leader.
// Links stay plain <a href>, so AppShell's onNavClick still routes them inside the app.
// -------------------------------------------------------------------------------------
import { useState, type ReactNode } from 'react';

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

// 16px icons drawn on a 24px grid with 2px round strokes, matching TEC.Icon.
// Decorative only: each group label names the section.
function GroupIcon({ label }: { label: string }) {
  const paths: Record<string, ReactNode> = {
    Overview: (
      <>
        <rect x="3" y="3" width="7" height="7" rx="1.5" />
        <rect x="14" y="3" width="7" height="7" rx="1.5" />
        <rect x="3" y="14" width="7" height="7" rx="1.5" />
        <rect x="14" y="14" width="7" height="7" rx="1.5" />
      </>
    ),
    'People and Teams': (
      <>
        <circle cx="9" cy="8" r="3.5" />
        <path d="M2.5 20a6.5 6.5 0 0 1 13 0M16 4.5a3.5 3.5 0 0 1 0 7M18 14.5a6.5 6.5 0 0 1 3.5 5.5" />
      </>
    ),
    'Sundays and events': (
      <>
        <rect x="3" y="4" width="18" height="17" rx="2" />
        <path d="M3 10h18M8 2v4M16 2v4" />
      </>
    ),
    Communication: (
      <>
        <rect x="3" y="5" width="18" height="14" rx="2" />
        <path d="M3 7l9 6 9-6" />
      </>
    ),
    'Leader resources': (
      <>
        <path d="M4 19.5A2.5 2.5 0 0 1 6.5 17H20" />
        <path d="M6.5 2H20v20H6.5A2.5 2.5 0 0 1 4 19.5v-15A2.5 2.5 0 0 1 6.5 2z" />
      </>
    ),
    Admin: (
      <>
        <path d="M4 7h16M4 12h16M4 17h16" />
        <circle cx="9" cy="7" r="2" fill="currentColor" />
        <circle cx="15" cy="12" r="2" fill="currentColor" />
        <circle cx="11" cy="17" r="2" fill="currentColor" />
      </>
    ),
  };
  const body = paths[label] ?? <circle cx="12" cy="12" r="4" />;
  return (
    <svg
      className="app-nav-icon"
      width={15}
      height={15}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={2}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {body}
    </svg>
  );
}

export function CollapsibleNav({
  logo,
  groups,
  footer,
}: {
  logo: string;
  groups: Group[];
  footer?: ReactNode;
}) {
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
      <div className="app-nav-groups">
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
                <span className="app-nav-toggle-label">
                  <GroupIcon label={g.label} />
                  <span>{g.label}</span>
                </span>
                <svg
                  className={`app-nav-chevron${isOpen ? ' is-open' : ''}`}
                  width={14}
                  height={14}
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth={2.2}
                  strokeLinecap="round"
                  strokeLinejoin="round"
                  aria-hidden="true"
                >
                  <path d="M9 6l6 6-6 6" />
                </svg>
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
      </div>
      {footer && <div className="app-nav-footer">{footer}</div>}
    </nav>
  );
}
