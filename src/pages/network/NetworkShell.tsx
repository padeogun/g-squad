// -------------------------------------------------------------------------------------
// The network leaders' layout (migration 74, Paul 22 Dec 2026): its own sidebar, apart from
// the church app, because a network sign-in has no church (it sees no members, teams or
// notes). Steps before any network page:
//   1. a network sign-in at all (my_network_status), else a short explanation;
//   2. the two-step code (network rights need JWT aal2 in the database), set up here the
//      first time;
//   3. the pages, with menu items shown by network role (a courtesy: the database decides).
// A church leader who also holds a network role reaches this from "Network" in the church
// sidebar, and can go back with "Switch to Church" (migration 77: the one-sign-in switch).
// Migration 75: a network Super-Admin viewing as a network leader sees these screens too,
// read-only, with a banner and "End view" in place of "Sign out" (the database enforces it).
// -------------------------------------------------------------------------------------
import { useState, type MouseEvent } from 'react';
import { Outlet, useLocation, useNavigate, useOutletContext } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import { TEC, tecMark } from '../../design-system';
import { useAuth } from '../../auth/AuthProvider';
import { CollapsibleNav } from '../../app/CollapsibleNav';
import { isNavCurrent } from '../../app/navigation';
import { DialogProvider } from '../../components/ConfirmDialog';
import { LoadingState } from '../../components/LoadingState';
import { SaveBanner } from '../../components/SaveBanner';
import { UpdateNote } from '../../components/UpdateNote';
import { TwoStep } from '../../components/TwoStep';
import { friendlyError } from '../../data/errors';
import { supabase } from '../../lib/supabase';
import { NETWORK_ROLE_LABELS, useNetworkStatus, type NetworkStatus } from '../../data/network';
import { networkNavFor } from './networkNav';
import { getSupportView } from '../../lib/supportView';
import { endSupportView, useMySupportAdmin } from '../../data/support';

const { Card, Notice, Button, SectionHeading } = TEC;

export function NetworkShell() {
  const { session, signOut } = useAuth();
  const status = useNetworkStatus(!!session);
  const qc = useQueryClient();
  const location = useLocation();
  const navigate = useNavigate();
  const [menuOpen, setMenuOpen] = useState(false);
  // A Super-Admin's read-only view (migration 75): only a network view reaches this shell.
  const supportView = getSupportView();
  const leave = () => void (supportView ? endSupportView() : signOut());
  const leaveLabel = supportView ? 'End view' : 'Sign out';
  // Migration 76: a network leader who is also a Super-Admin can go back to the start page
  // to view as someone (never asked inside a view, where it answers for the person viewed).
  const supportAdmin = useMySupportAdmin(!!session && !supportView);

  if (status.isPending) return <LoadingState variant="page" />;
  if (status.isError) {
    return (
      <main className="auth-page" id="main">
        <div className="auth-card">
          <Notice tone="danger">{friendlyError(status.error)}</Notice>
        </div>
      </main>
    );
  }
  const st = status.data;

  // Not a network sign-in: say so, and offer the church app if they have one.
  if (!st.is_network_user || st.roles.length === 0) {
    return (
      <main className="auth-page" id="main">
        <div className="auth-card">
          <Card title="No network access">
            <Notice tone="warn" title="This sign-in has no network role">
              {session?.user.email} is not set up as a network leader. The Network Admin invites portfolio leaders and
              marks a Resident Pastor as Network Pastor; the Network Admin is appointed by TEC Manchester.
            </Notice>
            <div style={{ display: 'flex', gap: 'var(--space-2)' }}>
              {st.has_church_account && !supportView && (
                <Button variant="secondary" onClick={() => navigate('/')}>
                  Switch to Church
                </Button>
              )}
              <Button variant="secondary" onClick={leave}>
                {leaveLabel}
              </Button>
            </div>
          </Card>
        </div>
      </main>
    );
  }

  // Network rights need the two-step code (the database checks aal2 on every call).
  if (!st.has_two_step) {
    return (
      <main className="auth-page" id="main">
        <div className="auth-card">
          <SectionHeading eyebrow={st.network_name ?? 'Network'} title="Network sign-in" rule>
            Network pages need a code from an authenticator app as well as your password, because they cover every church.
          </SectionHeading>
          <TwoStep
            onDone={async () => {
              // The new token (aal2) is in place; ask again so every network call uses it.
              await supabase.auth.refreshSession();
              void qc.invalidateQueries({ queryKey: ['network'] });
            }}
          />
          <Button variant="quiet" onClick={() => void signOut()}>
            Sign out
          </Button>
        </div>
      </main>
    );
  }

  const raw = networkNavFor(st);
  const allPaths = raw.flatMap((g) => g.items.map((i) => i.path));
  const groups = raw.map((g) => ({
    label: g.label,
    items: g.items.map((i) => ({
      label: i.label,
      href: i.path,
      // The overview is exact; other items also cover their sub-pages.
      current: i.path === '/network' ? location.pathname === '/network' : isNavCurrent(i.path, location.pathname, allPaths),
    })),
  }));

  // Route same-origin link clicks through the router (as AppShell does).
  function onNavClick(e: MouseEvent<HTMLElement>) {
    const link = (e.target as HTMLElement).closest('a');
    if (!link || e.defaultPrevented || e.button !== 0) return;
    if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    const url = new URL(link.href, window.location.href);
    if (url.origin !== window.location.origin) return;
    e.preventDefault();
    setMenuOpen(false);
    navigate(url.pathname);
  }

  const roleLine = st.roles.map((r) => NETWORK_ROLE_LABELS[r]).join(', ');
  const footer = (
    <div className="app-nav-account">
      <span className="app-nav-profile">
        <span className="app-nav-profile-text">
          <span className="app-nav-profile-name">{st.display_name}</span>
          <span className="app-nav-profile-role">{roleLine}</span>
        </span>
      </span>
      {st.has_church_account && !supportView && (
        <a className="app-nav-signout" href="/">
          Switch to Church
        </a>
      )}
      {!supportView && supportAdmin.data && (
        <a className="app-nav-signout" href="/">
          Super-Admin view as
        </a>
      )}
      <button type="button" className="app-nav-signout" onClick={leave}>
        {leaveLabel}
      </button>
    </div>
  );

  return (
    <DialogProvider>
      <div className="app-shell">
        <a className="skip-link" href="#main">
          Skip to content
        </a>
        <div className="app-phonebar">
          <a className="app-phonebar-brand" href="/network" onClick={onNavClick}>
            <img src={tecMark} alt="" width={32} height={32} />
            <span className="app-phonebar-title">{st.network_name ?? 'Network'}</span>
          </a>
          <button
            type="button"
            className="app-menu-button"
            aria-expanded={menuOpen}
            aria-controls="app-nav"
            onClick={() => setMenuOpen((open) => !open)}
          >
            <span>{menuOpen ? 'Close' : 'Menu'}</span>
          </button>
        </div>
        {menuOpen && <div className="app-nav-backdrop" aria-hidden="true" onClick={() => setMenuOpen(false)} />}
        <div id="app-nav" className="app-nav" data-open={menuOpen} onClick={onNavClick}>
          <CollapsibleNav logo={tecMark} groups={groups} footer={footer} />
        </div>
        <div className="app-main">
          <SaveBanner />
          <UpdateNote />
          <main className="app-content" id="main" tabIndex={-1}>
            {supportView && (
              // Always on screen in a view, so nobody mistakes it for the leader's own session.
              <Notice tone="warn" title={`Support view: seeing the network screens as ${supportView.targetName}`}>
                Read-only: nothing can be changed, approved or sent. The network log and first Resident Pastor requests are
                hidden. The view ends at{' '}
                {new Date(supportView.expiresAt).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })}.{' '}
                <Button size="sm" variant="secondary" onClick={() => void endSupportView()}>
                  End view
                </Button>
              </Notice>
            )}
            <Outlet context={st} />
          </main>
        </div>
      </div>
    </DialogProvider>
  );
}

// The signed-in network leader's status, for pages inside the shell.
// oxlint-disable-next-line react/only-export-components -- belongs with the shell that provides it
export function useNetworkContext(): NetworkStatus {
  return useOutletContext<NetworkStatus>();
}
