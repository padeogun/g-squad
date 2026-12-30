// -------------------------------------------------------------------------------------
// Bento Command AppShell: full-bleed canvas with a Floating Glass Top Island on desktop
// (grouped dropdown spaces + Cmd+K quick-jump palette + account orb) and a compact top
// bar + slide-over CollapsibleNav drawer on phones.
// All navigation links are still filtered by navFor(roles) as a courtesy; Postgres RLS
// remains the sole authority for data access.
// -------------------------------------------------------------------------------------
import { useEffect, useMemo, useRef, useState, type MouseEvent } from 'react';
import { Navigate, Outlet, useLocation, useNavigate } from 'react-router-dom';
import { TEC, tecMark } from '../design-system';
import { useAuth } from '../auth/AuthProvider';
import { useMe } from '../auth/useMe';
import { isNavCurrent, navFor } from './navigation';
import { byId, usePurposes, useUnits } from '../data/reference';
import { roleLines, roleSummary } from '../data/profile';
import { FeedbackButton } from '../components/FeedbackButton';
import { CollapsibleNav } from './CollapsibleNav';
import { getSupportView } from '../lib/supportView';
import { endSupportView, useMySupportAdmin } from '../data/support';
import { SupportStart } from '../pages/admin/SupportStart';
import { LoadingState } from '../components/LoadingState';
import { SaveBanner } from '../components/SaveBanner';
import { UpdateNote } from '../components/UpdateNote';
import { RoleReminderNote } from '../components/RoleReminderNote';
import { DialogProvider } from '../components/ConfirmDialog';
import { CommandPalette, type CommandItem } from '../components/CommandPalette';
import { useNetworkStatus } from '../data/network';

const { Button, Notice, Card } = TEC;

function userInitials(name: string | undefined): string {
  if (!name) return '?';
  const parts = name.trim().split(/[\s-]+/).filter(Boolean);
  if (parts.length === 0) return '?';
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
}

// Shorter desktop top-bar labels for multi-word groups while keeping full names inside menus.
const ISLAND_LABEL: Record<string, string> = {
  Overview: 'Overview',
  'People and Teams': 'People',
  'Sundays and events': 'Sundays & events',
  Communication: 'Brief',
  'Leader resources': 'Resources',
  Admin: 'Admin',
};

export function AppShell() {
  const { session, signOut } = useAuth();
  const me = useMe();
  const location = useLocation();
  const navigate = useNavigate();

  // Navigation items this leader can use, with the current page (or its parent section) marked.
  const rawGroups = navFor((me.data?.roles ?? []).map((r) => r.role));
  const allPaths = rawGroups.flatMap((g) => g.items.map((i) => i.path));
  const groups = rawGroups.map((g) => ({
    label: g.label,
    items: g.items.map((i) => ({
      label: i.label,
      href: i.path,
      current: isNavCurrent(i.path, location.pathname, allPaths),
    })),
  }));

  // Migration 74: does this sign-in also hold a network role? Not asked while a Super-Admin
  // views as a leader (network roles are off then). Answers about the caller only.
  const supportViewOn = !!getSupportView();
  const network = useNetworkStatus(!supportViewOn);
  // Migration 77 (Paul: "a single sign-in with a 'Church / Network' switch"): a leader who also
  // holds a network role, such as a Resident Pastor who is the Network Pastor, switches sides
  // here and in the footer; the network screens offer "Switch to Church" back.
  const hasNetworkSide = !!(network.data?.is_network_user && network.data.roles.length > 0 && me.data);
  if (hasNetworkSide) {
    groups.push({ label: 'Network', items: [{ label: 'Switch to Network', href: '/network', current: false }] });
  }

  // Flat list for Cmd+K quick jump (only the leader's visible nav items + My profile).
  const commandItems = useMemo<CommandItem[]>(
    () => [
      ...groups.flatMap((g) =>
        g.items.map((it) => ({
          label: it.label,
          group: g.label,
          href: it.href,
          current: it.current,
        })),
      ),
      {
        label: 'My profile & Look',
        group: 'Account',
        href: '/profile',
        current: location.pathname === '/profile',
      },
    ],
    [groups, location.pathname],
  );

  // The signed-in leader's roles in plain words, most senior first.
  const units = useUnits();
  const purposes = usePurposes();
  const myRoles = roleLines(me.data?.roles, byId(units.data), byId(purposes.data));

  // Interactive shell menus: desktop island dropdown, account popover, phone drawer, Cmd+K palette.
  const [openGroup, setOpenGroup] = useState<string | null>(null);
  const [accountOpen, setAccountOpen] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);
  const [cmdOpen, setCmdOpen] = useState(false);
  const islandRef = useRef<HTMLDivElement>(null);

  // Global Cmd+K / Ctrl+K shortcut and Escape dismissal for open menus.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        setOpenGroup(null);
        setAccountOpen(false);
        setMenuOpen(false);
        setCmdOpen((cur) => !cur);
      } else if (e.key === 'Escape') {
        setOpenGroup(null);
        setAccountOpen(false);
        setMenuOpen(false);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);

  // Close floating island dropdowns when clicking outside the island.
  useEffect(() => {
    if (!openGroup && !accountOpen) return;
    const onPointer = (e: globalThis.MouseEvent) => {
      if (islandRef.current && !islandRef.current.contains(e.target as Node)) {
        setOpenGroup(null);
        setAccountOpen(false);
      }
    };
    document.addEventListener('mousedown', onPointer);
    return () => document.removeEventListener('mousedown', onPointer);
  }, [openGroup, accountOpen]);

  // Migration 73: a Super-Admin's "view as a leader" (read-only; the database enforces it).
  const supportView = getSupportView();
  const supportAdmin = useMySupportAdmin(me.data === null && !supportView);

  if (me.data === null && !supportView && supportAdmin.isPending) return <LoadingState variant="page" />;
  if (me.data === null && !supportView && supportAdmin.data) return <SupportStart admin={supportAdmin.data} />;
  // Migration 75: a Super-Admin viewing as a network leader belongs on the network screens.
  if (supportView?.kind === 'network') return <Navigate to="/network" replace />;
  // A network-only sign-in (no church account) belongs on the network screens.
  if (me.data === null && !supportView && network.isPending) return <LoadingState variant="page" />;
  if (me.data === null && !supportView && network.data?.is_network_user) return <Navigate to="/network" replace />;
  if (me.data === null) {
    return (
      <main className="auth-page" id="main">
        <div className="auth-card">
          <Card title="No G-Squad account">
            <Notice tone="warn" title="This sign-in has no access">
              {session?.user.email} isn't set up as a G-Squad leader, or the account has been switched off. Ask the
              Operations Lead or the G-Squad Coordinator.
            </Notice>
            <Button variant="secondary" onClick={() => void signOut()}>
              Sign out
            </Button>
          </Card>
        </div>
      </main>
    );
  }

  // Route same-origin link clicks through the router; leave modified clicks and external links alone.
  function onNavClick(e: MouseEvent<HTMLElement>) {
    const link = (e.target as HTMLElement).closest('a');
    if (!link || e.defaultPrevented || e.button !== 0) return;
    if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    const url = new URL(link.href, window.location.href);
    if (url.origin !== window.location.origin) return;
    e.preventDefault();
    setMenuOpen(false);
    setOpenGroup(null);
    setAccountOpen(false);
    navigate(url.pathname);
  }

  const displayName = me.data?.displayName ?? session?.user.email ?? 'Leader';
  // SECURITY REVIEW 36 Q01: only once the account has loaded, so a slow or failed
  // load never claims "No role yet" for a leader who has roles.
  const roleLine = me.data ? roleSummary(myRoles) : '';
  const initials = userInitials(me.data?.displayName ?? session?.user.email);

  const drawerFooter = (
    <div className="app-nav-account">
      <a
        className="app-nav-profile"
        href="/profile"
        aria-current={location.pathname === '/profile' ? 'page' : undefined}
      >
        <span className="app-nav-avatar" aria-hidden="true">
          {initials}
        </span>
        <span className="app-nav-profile-text">
          <span className="app-nav-profile-name">{displayName}</span>
          {roleLine && <span className="app-nav-profile-role">{roleLine}</span>}
        </span>
      </a>
      {hasNetworkSide && (
        <a className="app-nav-signout" href="/network">
          Switch to Network
        </a>
      )}
      <button
        type="button"
        className="app-nav-signout"
        onClick={() => {
          setMenuOpen(false);
          void signOut();
        }}
      >
        Sign out
      </button>
    </div>
  );

  return (
    <DialogProvider>
      <div className="bento-shell">
        <a className="skip-link" href="#main">
          Skip to content
        </a>

        {/* Desktop Floating Glass Top Island + Mobile compact top bar */}
        <header className="bento-island-wrap">
          <div ref={islandRef} className="bento-island" onClick={onNavClick}>
            <a className="bento-brand" href="/">
              <img src={tecMark} alt="" width={30} height={30} />
              <span className="bento-brand-text">
                <span className="bento-brand-name">G-Squad</span>
                <span className="bento-brand-sub">TEC Manchester</span>
              </span>
            </a>

            {/* Desktop Space Pills (hidden below 960px in favour of slide-over drawer) */}
            <nav className="bento-spaces" aria-label="Main">
              {groups.map((g) => {
                const isGroupCurrent = g.items.some((it) => it.current);
                if (g.items.length === 1) {
                  const only = g.items[0];
                  return (
                    <a
                      key={g.label}
                      href={only.href}
                      className={`bento-space-pill${only.current ? ' is-current' : ''}`}
                      aria-current={only.current ? 'page' : undefined}
                    >
                      {ISLAND_LABEL[g.label] ?? only.label}
                    </a>
                  );
                }
                const expanded = openGroup === g.label;
                return (
                  <div key={g.label} className="bento-space-wrap">
                    <button
                      type="button"
                      className={`bento-space-pill${isGroupCurrent ? ' is-current' : ''}`}
                      aria-expanded={expanded}
                      aria-haspopup="menu"
                      onClick={() => {
                        setAccountOpen(false);
                        setOpenGroup(expanded ? null : g.label);
                      }}
                    >
                      {isGroupCurrent && <span className="bento-space-dot" aria-hidden="true" />}
                      <span>{ISLAND_LABEL[g.label] ?? g.label}</span>
                      <svg
                        className={`bento-space-caret${expanded ? ' is-open' : ''}`}
                        width={12}
                        height={12}
                        viewBox="0 0 24 24"
                        fill="none"
                        stroke="currentColor"
                        strokeWidth={2.4}
                        strokeLinecap="round"
                        strokeLinejoin="round"
                        aria-hidden="true"
                      >
                        <path d="M6 9l6 6 6-6" />
                      </svg>
                    </button>
                    {expanded && (
                      <div className="bento-popover" role="menu" aria-label={g.label}>
                        <div className="bento-popover-label">{g.label}</div>
                        {g.items.map((it) => (
                          <a
                            key={it.href}
                            href={it.href}
                            role="menuitem"
                            className={`bento-popover-item${it.current ? ' is-current' : ''}`}
                            aria-current={it.current ? 'page' : undefined}
                          >
                            <span>{it.label}</span>
                            {it.current && <span className="bento-popover-check" aria-hidden="true">●</span>}
                          </a>
                        ))}
                      </div>
                    )}
                  </div>
                );
              })}
            </nav>

            {/* Right utilities: Cmd+K trigger, Profile orb, and mobile Menu button */}
            <div className="bento-island-utils">
              <button
                type="button"
                className="bento-cmd-trigger"
                aria-label="Quick jump (Ctrl+K)"
                onClick={() => {
                  setOpenGroup(null);
                  setAccountOpen(false);
                  setCmdOpen(true);
                }}
              >
                <svg width={15} height={15} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2.2} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                  <circle cx="11" cy="11" r="7" />
                  <path d="M20 20l-3.5-3.5" />
                </svg>
                <span className="bento-cmd-label">Jump…</span>
                <kbd className="bento-cmd-kbd">⌘K</kbd>
              </button>

              <div className="bento-account-wrap">
                <button
                  type="button"
                  className={`bento-avatar-btn${location.pathname === '/profile' ? ' is-current' : ''}`}
                  aria-label={`Account menu (${displayName})`}
                  aria-expanded={accountOpen}
                  aria-haspopup="menu"
                  onClick={() => {
                    setOpenGroup(null);
                    setAccountOpen((cur) => !cur);
                  }}
                >
                  {initials}
                </button>
                {accountOpen && (
                  <div className="bento-popover bento-popover-right" role="menu" aria-label="Account">
                    <div className="bento-account-head">
                      <span className="bento-account-name">{displayName}</span>
                      {roleLine && <span className="bento-account-role">{roleLine}</span>}
                    </div>
                    <a
                      href="/profile"
                      role="menuitem"
                      className={`bento-popover-item${location.pathname === '/profile' ? ' is-current' : ''}`}
                    >
                      <span>My profile &amp; Look</span>
                    </a>
                    <button
                      type="button"
                      role="menuitem"
                      className="bento-popover-item bento-popover-signout"
                      onClick={() => {
                        setAccountOpen(false);
                        void signOut();
                      }}
                    >
                      Sign out
                    </button>
                  </div>
                )}
              </div>

              <button
                type="button"
                className="bento-mobile-menu"
                aria-expanded={menuOpen}
                aria-controls="app-nav"
                onClick={() => setMenuOpen((open) => !open)}
              >
                <svg width={16} height={16} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2.2} strokeLinecap="round" aria-hidden="true">
                  {menuOpen ? <path d="M6 6l12 12M18 6L6 18" /> : <path d="M4 7h16M4 12h16M4 17h16" />}
                </svg>
                <span>{menuOpen ? 'Close' : 'Menu'}</span>
              </button>
            </div>
          </div>
          {/* "Changes saved" / "Changes not saved", just under the island on every page. */}
          <SaveBanner />
        </header>

        {/* Mobile slide-over drawer (hidden on desktop where the Floating Island owns navigation) */}
        {menuOpen && (
          <div className="app-nav-backdrop bento-drawer-backdrop" aria-hidden="true" onClick={() => setMenuOpen(false)} />
        )}
        <div id="app-nav" className="bento-drawer" data-open={menuOpen} onClick={onNavClick}>
          <CollapsibleNav logo={tecMark} groups={groups} footer={drawerFooter} />
        </div>

        <div className="app-main">
          {/* Feedback button is available to every signed-in leader (migration 46). */}
          <FeedbackButton />
          <UpdateNote />
          <main className="app-content bento-content" id="main" tabIndex={-1}>
            {supportView && (
              // Always on screen during a support view, so nobody mistakes it for the leader's own session.
              <Notice tone="warn" title={`Support view: seeing the app as ${supportView.targetName}`}>
                Read-only: nothing can be changed, approved or given. Restricted content is hidden. The view ends at{' '}
                {new Date(supportView.expiresAt).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })}.{' '}
                <Button size="sm" variant="secondary" onClick={() => void endSupportView()}>
                  End view
                </Button>
              </Notice>
            )}
            {/* Migration 93: the note about a team's two roles, at first sign-in and then weekly. */}
            <RoleReminderNote enabled={!!me.data && !supportView} />
            <Outlet />
          </main>
        </div>

        <CommandPalette open={cmdOpen} onClose={() => setCmdOpen(false)} items={commandItems} />
      </div>
    </DialogProvider>
  );
}
