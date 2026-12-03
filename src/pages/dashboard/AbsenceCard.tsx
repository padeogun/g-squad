// -------------------------------------------------------------------------------------
// Time off on the Dashboard (migration 50): how many leaders are away today, how many have
// approved time off starting in the next 14 days, and how many requests wait for the
// signed-in leader (or a leader they cover). Links to /absences for purpose / team, person
// and period. Every leader sees it (Paul, 3 Dec 2026: all leaders see all absences).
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
    <Card title="Time off" action={<Link to="/absences">See who is away</Link>}>
      {counts.isError && <Notice tone="danger">{friendlyError(counts.error)}</Notice>}
      {c && (
        <div className="tec-stats">
          <StatTile label="Away today" value={c.away_today} note="leaders on approved time off" tone={c.away_today ? 'brand' : 'default'} />
          <StatTile label="Starting soon" value={c.starting_soon} note="approved, in the next 14 days" />
          <StatTile label="Waiting for you" value={c.waiting_for_me} note="requests to approve" tone={c.waiting_for_me ? 'danger' : 'default'} />
        </div>
      )}
      {(acting.data ?? []).map((a) => (
        <Notice key={a.user_id} tone="info" title={`You are covering for ${a.display_name}`}>
          You can make their decisions until their time off ends. <Link to="/absences">Time off</Link>
        </Notice>
      ))}
    </Card>
  );
}
