// -------------------------------------------------------------------------------------
// The whole "Needs your attention" list (bounded cards, Paul 4 Dec 2026). The dashboard shows
// four rows and links here for the rest. Below it, what the old cards also kept: notices
// already seen, serving approvals decided in the last 90 days and every deletion request.
// Each section reads only what row-level security lets this leader see, and hides itself
// when there is nothing.
// -------------------------------------------------------------------------------------
import { Navigate } from 'react-router-dom';
import { TEC } from '../design-system';
import { hasRole, useMe } from '../auth/useMe';
import { DASHBOARD_ROLES } from '../data/dashboards';
import { AttentionInbox } from './dashboard/AttentionInbox';
import { AppointmentsCard } from './dashboard/AppointmentsCard';
import { LeaderNoticesCard } from './dashboard/LeaderNoticesCard';
import { ServingApprovalsCard } from './dashboard/ServingApprovals';
import { DeletionRequests } from './admin/DeletionRequests';

const { SectionHeading } = TEC;

export function Attention() {
  // Review 60 W03: part of the Church Dashboard, so the same roles; others go Home (time off
  // to decide is on the Time off page for everyone).
  const me = useMe();
  if (me.isPending) return null;
  if (!hasRole(me.data, ...DASHBOARD_ROLES)) return <Navigate to="/" replace />;
  return (
    <>
      <SectionHeading eyebrow="Church Dashboard" title="Needs your attention" rule>
        Everything waiting for you, decisions oldest first. Your dashboard shows the first four.
      </SectionHeading>
      <AttentionInbox full />
      <h2 className="type-caption app-zone-label">History</h2>
      <AppointmentsCard history />
      <LeaderNoticesCard history />
      <ServingApprovalsCard history />
      <DeletionRequests />
    </>
  );
}
