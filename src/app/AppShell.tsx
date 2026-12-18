// -------------------------------------------------------------------------------------
// The signed-in layout: the navy sidebar (CollapsibleNav, styled as the design system's SideNav), a top bar with the user, and
// the current page. SideNav renders plain <a href> links; clicks on them are routed inside
// the app (no full page reload) by onNavClick below.
// -------------------------------------------------------------------------------------
import { useState, type MouseEvent } from 'react';
import { Outlet, useLocation, useNavigate } from 'react-router-dom';
import { TEC, tecMark } from '../design-system';
import { useAuth } from '../auth/AuthProvider';
import { useMe } from '../auth/useMe';
import { navFor } from './navigation';
import { byId, usePurposes, useUnits } from '../data/reference';
import { roleLines, roleSummary } from '../data/profile';
import { FeedbackButton } from '../components/FeedbackButton';
import { CollapsibleNav } from './CollapsibleNav';
import { getSupportView } from '../lib/supportView';
import { endSupportView, useMySupportAdmin } from '../data/support';
import { SupportStart } from '../pages/admin/SupportStart';
import { LoadingState } from '../components/LoadingState';

const { Button, Notice, Card } = TEC;

export function AppShell() {
  const { session, signOut } = useAuth();
  const me = useMe();
  const location = useLocation();
  const navigate = useNavigate();

  // Sidebar items this leader can use, with the current page marked.
  const groups = navFor((me.data?.roles ?? []).map((r) => r.role)).map((g) => ({
    label: g.label,
    items: g.items.map((i) => ({ label: i.label, href: i.path, current: i.path === location.pathname })),
  }));

  // The signed-in leader's roles in plain words, most senior first, for the top bar.
  const units = useUnits();
  const purposes = usePurposes();
  const myRoles = roleLines(me.data?.roles, byId(units.data), byId(purposes.data));

  // Phones: the sidebar is folded away behind a Menu button (always shown on desktop).
  const [menuOpen, setMenuOpen] = useState(false);

  // Migration 73: a Super-Admin's "view as a leader" (read-only; the database enforces it).
  const supportView = getSupportView();
  // A sign-in with no leader account may be a Super-Admin (asked only then).
  const supportAdmin = useMySupportAdmin(me.data === null && !supportView);

  // Signed in to Supabase, but no active G-Squad account: never invited here, or switched off.
  // The database already shows such a person nothing; this just explains why.
  if (me.data === null && !supportView && supportAdmin.isPending) return <LoadingState />;
  if (me.data === null && !supportView && supportAdmin.data) return <SupportStart admin={supportAdmin.data} />;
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
    setMenuOpen(false); // close the phone menu once a page is chosen
    navigate(url.pathname);
  }

  return (
    <div className="app-shell">
      <a className="skip-link" href="#main">
        Skip to content
      </a>
      {/* Phone-only bar: app name and the Menu button (hidden on desktop by CSS). */}
      <div className="app-phonebar">
        <img src={tecMark} alt="" width={32} height={32} />
        <span className="app-phonebar-title">G-Squad Planner</span>
        <button
          type="button"
          className="app-menu-button"
          aria-expanded={menuOpen}
          aria-controls="app-nav"
          onClick={() => setMenuOpen((open) => !open)}
        >
          {menuOpen ? 'Close' : 'Menu'}
        </button>
      </div>
      <div id="app-nav" className="app-nav" data-open={menuOpen} onClick={onNavClick}>
        {/* Sub-menus fold under their main menu (4 Dec 2026); same look as the design system's SideNav. */}
        <CollapsibleNav logo={tecMark} groups={groups} />
      </div>
      <div className="app-main">
        {/* Feedback button is available to every signed-in leader (migration 46). */}
        <FeedbackButton />
        <main className="app-content" id="main" tabIndex={-1}>
          <div className="app-topbar">
            <span />
            <div className="app-user">
              {/* Who is signed in, and as what (request of 1 Dec 2026). Links to My profile. */}
              <a className="app-user-link" href="/profile" onClick={onNavClick}>
                <span className="app-user-name">{me.data?.displayName ?? session?.user.email}</span>
                {/* SECURITY REVIEW 36 Q01: only once the account has loaded, so a slow or failed
                    load never claims "No role yet" for a leader who has roles. */}
                <span className="type-caption">{me.data ? roleSummary(myRoles) : ''}</span>
              </a>
              <Button variant="quiet" size="sm" onClick={() => void signOut()}>
                Sign out
              </Button>
            </div>
          </div>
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
  );
}
