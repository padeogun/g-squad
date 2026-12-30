// -------------------------------------------------------------------------------------
// The first sign-in note and weekly reminder to fill a team's two roles (see roleReminder.ts).
// Sits at the top of every page, so it is seen wherever a leader lands, and stays until they
// close it. Never shown in a Super-Admin's support view: it is the leader's own to close.
// -------------------------------------------------------------------------------------
import { Link, useLocation } from 'react-router-dom';
import { TEC } from '../design-system';
import { friendlyError } from '../data/errors';
import { usePushState } from '../data/push';
import { missingCount, teamLine, useCloseRoleReminder, useRoleReminder } from '../data/roleReminder';

const { Notice, Button } = TEC;

export function RoleReminderNote({ enabled }: { enabled: boolean }) {
  const reminder = useRoleReminder(enabled);
  const close = useCloseRoleReminder();
  const { pathname } = useLocation();
  // Migration 94: offered here because this is where leaders meet the reminder. Asked on every
  // visit, as it also clears a device still set up for whoever used it before (review 113, P02).
  const push = usePushState(enabled);

  // While loading, or if it fails, nothing: a reminder must never get in the way of the page.
  if (!enabled || !reminder.data?.due) return null;
  const { first, teams } = reminder.data;
  const gaps = teams.filter((t) => missingCount(t) > 0);
  const leads = gaps.some((t) => t.part === 'lead');

  return (
    <Notice
      tone={gaps.length ? 'warn' : 'info'}
      title={first ? 'Every team needs three leaders' : 'Weekly reminder: team roles to fill'}
    >
      {first && <p>A Team Lead, a Deputy Team Lead and a Welfare and Pastoral Coordinator, each a different person.</p>}
      {gaps.length > 0 && (
        <ul className="app-role-note-teams">
          {gaps.map((t) => (
            <li key={t.unit_id}>{teamLine(t)}</li>
          ))}
        </ul>
      )}
      {leads && <p>In My Unit, choose each person’s role in the Team role column.</p>}
      {first && teams.length > 0 && gaps.length === 0 && <p>Your {teams.length === 1 ? 'team has its' : 'teams have their'} Deputy Team Lead and Welfare and Pastoral Coordinator.</p>}
      {close.isError && <p role="alert">{friendlyError(close.error)}</p>}
      <div className="app-role-note-actions">
        {gaps.length > 0 && pathname !== '/my-unit' && (
          <Link to="/my-unit" className="tec-btn tec-btn-primary tec-btn-sm">
            Open My Unit
          </Link>
        )}
        {gaps.length > 0 && (push.data === 'off' || push.data === 'install') && pathname !== '/profile' && (
          <Link to="/profile" className="tec-btn tec-btn-secondary tec-btn-sm">
            Get this on your phone
          </Link>
        )}
        <Button size="sm" variant="secondary" disabled={close.isPending} onClick={() => close.mutate()}>
          {gaps.length > 0 ? 'Remind me in a week' : 'Got it'}
        </Button>
      </div>
    </Notice>
  );
}
