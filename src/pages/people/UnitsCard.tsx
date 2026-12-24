// -------------------------------------------------------------------------------------
// The Units card on a member's record: the teams they are in, "Remove" beside each (Paul,
// 24 Dec 2026) and "Add to another team". Team roles are changed on My Unit.
// Removing goes through public.end_team_place (migration 82), which decides who may do it:
// the G-Squad Coordinator, the Operations Lead, or that team's Team Lead. The buttons here
// only follow those rules. The place is ended, not deleted, so they can be added again.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { useConfirm } from '../../components/ConfirmDialog';
import { useBoundedRows } from '../../components/useBoundedRows';
import { friendlyError } from '../../data/errors';
import { fullName, useEndTeamPlace, useMemberships, type Membership, type Person } from '../../data/people';
import { byId, useChurchRoles, useUnits } from '../../data/reference';
import { isSeniorOnlyRole } from '../../data/teamRoles';
import { shortDate } from '../../data/sundays';
import { hasRole, ledUnitIds, useMe } from '../../auth/useMe';
import { AddToTeam } from './AddToTeam';

const { Card, Chip, Notice } = TEC;

export function UnitsCard({ person }: { person: Person }) {
  const me = useMe();
  const confirm = useConfirm();
  const unitMap = byId(useUnits().data);
  const roleMap = byId(useChurchRoles().data);
  const memberships = useMemberships();
  const end = useEndTeamPlace();
  const [removed, setRemoved] = useState<{ team: string; ownTeam: boolean; upcoming: string[]; stillLeads: boolean } | null>(null);

  const isCoordinator = hasRole(me.data, 'gsquad_coordinator');
  const isOps = hasRole(me.data, 'operations_lead');
  const led = ledUnitIds(me.data);
  // One more team for an existing member: the two roles memberships_write lets add anyone. Not
  // for someone who has left G-Squad.
  const canAdd = person.status !== 'left' && (isOps || isCoordinator);
  const theirs = (memberships.data ?? []).filter((m) => m.person_id === person.id);
  // Four rows, then 'Show all' (cards across the app, 4 Dec 2026).
  const bUnits = useBoundedRows(theirs);
  const teamName = (m: Membership) => unitMap.get(m.unit_id)?.name ?? 'Unit';

  function canRemove(m: Membership) {
    // The Leadership team follows leaders' roles, so nobody edits it (migration 58).
    if (m.status === 'ended' || unitMap.get(m.unit_id)?.is_leadership) return false;
    // The Coordinator declines a waiting place with the other approvals instead.
    if (m.status === 'pending_approval' && isCoordinator) return false;
    if (isCoordinator || isOps) return true;
    // A place with a leadership role is ended by those who give that role (migration 70).
    const role = m.church_role_id ? roleMap.get(m.church_role_id) : undefined;
    return led.includes(m.unit_id) && !m.is_team_leader && !(role && isSeniorOnlyRole(role));
  }

  async function onRemove(m: Membership) {
    const team = teamName(m);
    const last = theirs.filter((x) => x.status !== 'ended').length === 1;
    const ok = await confirm({
      title: `Take ${fullName(person)} out of ${team}?`,
      message:
        `The leaders of ${team} will no longer see this member's record unless another role lets them. ` +
        (last ? 'This is their only team, so they will not be in any team. ' : 'Their other teams stay as they are. ') +
        'The Coordinator or Operations Lead can add them again.',
      confirmLabel: 'Take out of team',
      tone: 'danger',
    });
    if (!ok) return;
    setRemoved(null);
    end.mutate(m.id, { onSuccess: (r) => setRemoved({ team, ownTeam: led.includes(m.unit_id), ...r }) });
  }

  return (
    <Card title="Units">
      {theirs.length === 0 ? (
        <p>Not in a unit you can see.</p>
      ) : (
        <DataTable
          columns={[
            { key: 'unit', label: 'Unit' },
            { key: 'role', label: 'Team role' },
            { key: 'status', label: 'Status' },
          ]}
          rows={bUnits.shown.map((m) => ({
            id: m.id,
            unit: teamName(m),
            role: m.church_role_id ? roleMap.get(m.church_role_id)?.name ?? '' : '',
            // SECURITY REVIEW FIX M04: an ended membership was shown as "Awaiting approval",
            // suggesting the person was still joining a unit they had left.
            status: (
              // Remove sits under the status: a fourth column does not fit the side card.
              <span style={{ display: 'grid', justifyItems: 'start', gap: 'var(--space-1)' }}>
                {m.status === 'active' ? <Chip tone="ok">Active</Chip>
                  : m.status === 'ended' ? <Chip tone="neutral">Ended</Chip>
                  : <Chip tone="warn">Awaiting approval</Chip>}
                {canRemove(m) && (
                  <button
                    type="button"
                    className="app-link-button"
                    disabled={end.isPending}
                    aria-label={`Remove from ${teamName(m)}`}
                    onClick={() => void onRemove(m)}
                  >
                    Remove
                  </button>
                )}
              </span>
            ),
          }))}
        />
      )}
      {bUnits.foot}
      {end.isError && (
        <Notice tone="danger" title="Not removed">
          {friendlyError(end.error)}
        </Notice>
      )}
      {/* role="status" so a screen reader hears the result once the row has gone. */}
      <div role="status">
        {removed && (
          <Notice tone={removed.upcoming.length > 0 || removed.stillLeads ? 'warn' : 'ok'} title={`Taken out of ${removed.team}`}>
            {/* Review 102 N1: each leader is told only what they can do themselves. The rota is
                changed by the Operations Lead and the team's lead; roles by Leaders' readers. */}
            {removed.upcoming.length > 0 && (
              <>
                They are still booked with this team on {removed.upcoming.map(shortDate).join(', ')}.{' '}
                {isOps || removed.ownTeam ? (
                  <>
                    Change this on the <Link to="/rota">rota</Link>.
                  </>
                ) : (
                  'Ask the Team Lead or Operations Lead to change the rota.'
                )}{' '}
              </>
            )}
            {removed.stillLeads && (
              <>
                Their sign-in still leads or deputises for this team.{' '}
                {isOps || isCoordinator ? (
                  <>
                    End that role on <Link to="/admin/leaders">Leaders</Link>.
                  </>
                ) : (
                  'Ask the Operations Lead to end that role.'
                )}
              </>
            )}
            {removed.upcoming.length === 0 && !removed.stillLeads && 'They have no coming bookings with this team.'}
          </Notice>
        )}
      </div>
      {/* Only once their places are loaded, so a team they are in is never offered. */}
      {canAdd && memberships.data && <AddToTeam person={person} memberships={memberships.data} />}
      <p className="type-caption" style={{ margin: 0 }}>Team roles are changed by the Team Lead on My Unit.</p>
    </Card>
  );
}
