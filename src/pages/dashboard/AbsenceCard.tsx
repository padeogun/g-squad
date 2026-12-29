// -------------------------------------------------------------------------------------
// Time off on the Dashboard (migration 50): how many leaders are away today, how many have
// approved time off starting in the next 14 days, and how many requests wait for the
// signed-in leader. Links to /absences for purpose / team, person
// and period. Every leader sees it (Paul, 3 Dec 2026: all leaders see all absences).
// Migration 66 (Paul, 8 Dec 2026): also how many leaders have taken time off this year
// (distinct leaders whose approved time off has started since 1 January).
// -------------------------------------------------------------------------------------
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { useAbsenceCounts, useActingFor } from '../../data/absences';

const { Card, Notice, StatTile } = TEC;

export function AbsenceCard() {
  const counts = useAbsenceCounts();
  const acting = useActingFor();
  const c = counts.data;
  return (
    <Card title="Time off" action={<Link to="/absences">Open Time off</Link>}>
      {counts.isError && <Notice tone="danger">{friendlyError(counts.error)}</Notice>}
      {c && (
        <div className="tec-stats">
          <StatTile label="Away today" value={c.away_today} note="leaders on approved time off" tone={c.away_today ? 'brand' : 'default'} />
          <StatTile label="Starting soon" value={c.starting_soon} note="approved, in the next 14 days" />
          <StatTile label="Waiting for you" value={c.waiting_for_me} note="requests to approve" tone={c.waiting_for_me ? 'danger' : 'default'} />
          <StatTile label="Taken this year" value={c.taken_this_year} note="leaders who have had time off since 1 January" />
        </div>
      )}
      {(acting.data ?? []).map((a) => (
        <Notice key={a.user_id} tone="info" title={`You are covering for ${a.display_name}`}>
          You can approve what they normally approve, except time off, until they are back. <Link to="/absences">Time off</Link>
        </Notice>
      ))}
    </Card>
  );
}
