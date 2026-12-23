// -------------------------------------------------------------------------------------
// Home page: the Church Dashboard for the leadership group (slice 3); for other leaders
// (e.g. newsletter editors, finance, TECi coordinators), a Bento Command welcome hero
// beside their Time off card, the Four focus areas, quick-access tiles for their permitted sections, and the
// ASHLIE core values. Access is still enforced in Postgres (RLS).
// -------------------------------------------------------------------------------------
import { Link } from 'react-router-dom';
import { TEC } from '../design-system';
import { hasRole, useMe } from '../auth/useMe';
import { DASHBOARD_ROLES } from '../data/dashboards';
import { navFor } from '../app/navigation';
import { ChurchDashboard } from './dashboard/ChurchDashboard';
import { LoadingState } from '../components/LoadingState';
import { FocusSummaryCard } from './dashboard/FocusSummary';
import { AbsenceCard } from './dashboard/AbsenceCard';

const { Card, ValuesStrip } = TEC;

export function Home() {
  const me = useMe();
  // Wait for the roles, so a leader doesn't see the welcome page flash first.
  if (me.isPending) return <LoadingState variant="page" />;
  // The dashboard roles see the Church Dashboard as their home page.
  if (hasRole(me.data, ...DASHBOARD_ROLES)) return <ChurchDashboard />;
  return <Welcome displayName={me.data?.displayName ?? ''} roles={(me.data?.roles ?? []).map((r) => r.role)} />;
}

function Welcome({ displayName, roles }: { displayName: string; roles: Parameters<typeof navFor>[0] }) {
  const firstName = displayName.trim().split(/\s+/)[0];
  const groups = navFor(roles)
    .map((g) => ({ label: g.label, items: g.items.filter((i) => i.path !== '/') }))
    .filter((g) => g.items.length > 0);
  const allLinks = groups.flatMap((g) => g.items.map((item) => ({ ...item, group: g.label })));
  const primary = allLinks[0];

  return (
    <>
      <section className="bento-hero-grid" aria-label="Welcome">
        <div className="bento-hero-card">
          <div className="bento-hero-copy">
            <span className="bento-hero-eyebrow">G-Squad Planner · TEC Manchester</span>
            <h1 className="bento-hero-title">{firstName ? `Welcome, ${firstName}` : 'Welcome'}</h1>
            <p className="bento-hero-sub">
              Quick access to the tools, people and events for your role. Press ⌘K or Ctrl+K any time to jump straight to a screen.
            </p>
          </div>
          <dl className="bento-hero-metrics">
            <div>
              <dt>Your sections</dt>
              <dd>{allLinks.length}</dd>
              <span>ready to open</span>
            </div>
            <div>
              <dt>Roles</dt>
              <dd>{roles.length}</dd>
              <span>active on account</span>
            </div>
            <div>
              <dt>Core values</dt>
              <dd>6</dd>
              <span>ASHLIE</span>
            </div>
          </dl>
          <div className="bento-hero-actions">
            {primary && (
              <Link to={primary.path} className="tec-btn tec-btn-lime tec-btn-sm">
                Open {primary.label} →
              </Link>
            )}
            <Link to="/profile" className="bento-hero-ghost">
              My profile &amp; Look
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          {/* Migration 50: time off is for every leader, dashboard or not. */}
          <AbsenceCard />
        </div>
      </section>

      {/* Migration 80: every leader sees the four focus areas, dashboard or not. */}
      <FocusSummaryCard />

      {allLinks.length > 0 && (
        <Card title="Your sections">
          <div className="app-quick-grid">
            {allLinks.map((item) => (
              <Link key={item.path} to={item.path} className="app-quick-tile">
                <span className="app-quick-group">{item.group}</span>
                <span className="app-quick-label">{item.label}</span>
                <span className="app-quick-arrow" aria-hidden="true">→</span>
              </Link>
            ))}
          </div>
        </Card>
      )}

      <Card title="Our core values">
        <ValuesStrip />
      </Card>
    </>
  );
}
