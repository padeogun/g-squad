// -------------------------------------------------------------------------------------
// Home page: the Church Dashboard for the leadership group (slice 3); for other leaders
// (e.g. newsletter editors, finance, TECi coordinators), a role-aware welcome with quick
// links to the sections available to their roles, time off, and the ASHLIE core values.
// Access is still enforced in Postgres (RLS); navFor is a courtesy menu only.
// -------------------------------------------------------------------------------------
import { Link } from 'react-router-dom';
import { TEC } from '../design-system';
import { hasRole, useMe } from '../auth/useMe';
import { DASHBOARD_ROLES } from '../data/dashboards';
import { navFor } from '../app/navigation';
import { ChurchDashboard } from './dashboard/ChurchDashboard';
import { LoadingState } from '../components/LoadingState';
import { AbsenceCard } from './dashboard/AbsenceCard';

const { SectionHeading, Card, ValuesStrip } = TEC;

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

  return (
    <>
      <SectionHeading eyebrow="G-Squad Planner" title={firstName ? `Welcome, ${firstName}` : 'Welcome'} rule>
        Quick access to your teams, events and tools.
      </SectionHeading>

      {groups.length > 0 && (
        <Card title="Your sections">
          <div className="app-quick-grid">
            {groups.flatMap((g) =>
              g.items.map((item) => (
                <Link key={item.path} to={item.path} className="app-quick-tile">
                  <span className="app-quick-group">{g.label}</span>
                  <span className="app-quick-label">{item.label}</span>
                  <span className="app-quick-arrow" aria-hidden="true">→</span>
                </Link>
              )),
            )}
          </div>
        </Card>
      )}

      {/* Migration 50: time off is for every leader, dashboard or not. */}
      <AbsenceCard />

      <Card title="Our core values">
        <ValuesStrip />
      </Card>
    </>
  );
}
