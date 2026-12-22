// -------------------------------------------------------------------------------------
// The signed-in layout: the navy sidebar (CollapsibleNav, styled as the design system's
// SideNav) with the signed-in leader pinned at its foot, a compact mobile top bar with
// slide-over drawer, and the current page inside DialogProvider.
// SideNav renders plain <a href> links; clicks on them are routed inside the app (no full
// page reload) by onNavClick below.
// -------------------------------------------------------------------------------------
import { useEffect, useState, type MouseEvent } from 'react';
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
import { DialogProvider } from '../components/ConfirmDialog';
import { useNetworkStatus } from '../data/network';

const { Button, Notice, Card } = TEC;

function userInitials(name: string | undefined): string {
  if (!name) return '?';
  const parts = name.trim().split(/[\s-]+/).filter(Boolean);
  if (parts.length === 0) return '?';
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
}

export function AppShell() {
  const { session, signOut } = useAuth();
  const me = useMe();
  const location = useLocation();
  const navigate = useNavigate();

  // Sidebar items this leader can use, with the current page (or its parent section) marked.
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
  if (network.data?.is_network_user && network.data.roles.length > 0 && me.data) {
    groups.push({ label: 'Network', items: [{ label: 'Network screens', href: '/network', current: false }] });
  }

  // The signed-in leader's roles in plain words, most senior first, for the account footer.
  const units = useUnits();
  const purposes = usePurposes();
  const myRoles = roleLines(me.data?.roles, byId(units.data), byId(purposes.data));

  // Phones: the sidebar slides over behind a Menu button (always shown on desktop).
  const [menuOpen, setMenuOpen] = useState(false);

  // Close the phone drawer on Escape.
  useEffect(() => {
    if (!menuOpen) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setMenuOpen(false);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [menuOpen]);

  // Migration 73: a Super-Admin's "view as a leader" (read-only; the database enforces it).
  const supportView = getSupportView();
  // A sign-in with no leader account may be a Super-Admin (asked only then).
  const supportAdmin = useMySupportAdmin(me.data === null && !supportView);

  // Signed in to Supabase, but no active G-Squad account: never invited here, or switched off.
  // The database already shows such a person nothing; this just explains why.
  if (me.data === null && !supportView && supportAdmin.isPending) return <LoadingState variant="page" />;
  if (me.data === null && !supportView && supportAdmin.data) return <SupportStart admin={supportAdmin.data} />;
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

  // Route same-origin link clicks through the router; leave modified clicks
  // (new tab, new window) and external links to the browser.
  function onNavClick(e: MouseEvent<HTMLElement>) {
    const link = (e.target as HTMLElement).closest('a');
    if (!link || e.defaultPrevented || e.button !== 0) return;
    if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    const url = new URL(link.href, window.location.href);
    if (url.origin !== window.location.origin) return;
    e.preventDefault();
    setMenuOpen(false); // close the phone drawer once a page is chosen
    navigate(url.pathname);
  }

  const displayName = me.data?.displayName ?? session?.user.email ?? 'Leader';
  // SECURITY REVIEW 36 Q01: only once the account has loaded, so a slow or failed
  // load never claims "No role yet" for a leader who has roles.
  const roleLine = me.data ? roleSummary(myRoles) : '';
  const initials = userInitials(me.data?.displayName ?? session?.user.email);

  const accountFooter = (
    <div className="app-nav-account">
      {/* Who is signed in, and as what (request of 1 Dec 2026). Links to My profile. */}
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
      <div className="app-shell">
        <a className="skip-link" href="#main">
          Skip to content
        </a>
        {/* Phone-only bar: brand, quick profile avatar, and Menu button (hidden on desktop by CSS). */}
        <div className="app-phonebar">
          <a className="app-phonebar-brand" href="/" onClick={onNavClick}>
            <img src={tecMark} alt="" width={32} height={32} />
            <span className="app-phonebar-title">G-Squad Planner</span>
          </a>
          <a
            className="app-phonebar-avatar"
            href="/profile"
            aria-label={`My profile (${displayName})`}
            onClick={onNavClick}
          >
            {initials}
          </a>
          <button
            type="button"
            className="app-menu-button"
            aria-expanded={menuOpen}
            aria-controls="app-nav"
            onClick={() => setMenuOpen((open) => !open)}
          >
            <svg width={16} height={16} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2.2} strokeLinecap="round" aria-hidden="true">
              {menuOpen ? (
                <path d="M6 6l12 12M18 6L6 18" />
              ) : (
                <path d="M4 7h16M4 12h16M4 17h16" />
              )}
            </svg>
            <span>{menuOpen ? 'Close' : 'Menu'}</span>
          </button>
        </div>

        {/* Backdrop behind the phone slide-over drawer. */}
        {menuOpen && (
          <div
            className="app-nav-backdrop"
            aria-hidden="true"
            onClick={() => setMenuOpen(false)}
          />
        )}

        <div id="app-nav" className="app-nav" data-open={menuOpen} onClick={onNavClick}>
          {/* Sub-menus fold under their main menu (4 Dec 2026); same look as the design system's SideNav. */}
          <CollapsibleNav logo={tecMark} groups={groups} footer={accountFooter} />
        </div>

        <div className="app-main">
          {/* Feedback button is available to every signed-in leader (migration 46). */}
          <FeedbackButton />
          <main className="app-content" id="main" tabIndex={-1}>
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
            <Outlet />
          </main>
        </div>
      </div>
    </DialogProvider>
  );
}
