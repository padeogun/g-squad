// -------------------------------------------------------------------------------------
// Volunteer shortfalls (decision of 25 Oct 2026): every coming project whose volunteers needed
// from a unit in a month exceed that unit's spare capacity, always shown, not only when the
// project is approved. On the Church Dashboard for all units, on My Unit for one unit.
// Figures come from public.volunteer_shortfalls (migration 25); no names of people.
// -------------------------------------------------------------------------------------
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { STATUS_LABEL, useShortfalls } from '../../data/projects';
import { CAPACITY_ROLES } from '../../data/dashboards';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';
import { BoundedList } from '../../components/BoundedList';

const { Card, Notice, Chip } = TEC;

const monthName = (iso: string) =>
  new Date(`${iso.slice(0, 10)}T12:00:00Z`).toLocaleDateString('en-GB', { month: 'long', year: 'numeric', timeZone: 'UTC' });

export function ShortfallsCard({ unitId = null, enabled = true }: { unitId?: string | null; enabled?: boolean }) {
  const me = useMe();
  const list = useShortfalls(unitId, enabled);
  // The calendar link only for those who may open it (the Pastoral Lead sees this card but
  // not the capacity calendar; security review 16).
  const seesCalendar = hasRole(me.data, ...CAPACITY_ROLES);
  return (
    <Card className="app-bounded" title="Volunteer shortfalls" action={list.data?.length ? <Chip tone="warn">{`${list.data.length} short`}</Chip> : undefined}>
      {list.isPending && <LoadingState />}
      {list.error && <Notice tone="danger">{friendlyError(list.error)}</Notice>}
      {list.data && list.data.length === 0 && (
        <p style={{ margin: 0 }}>{unitId ? 'No coming project is short of volunteers from this team.' : 'No coming project is short of volunteers.'}</p>
      )}
      {/* Four rows at most (bounded cards, 4 Dec 2026); the rest are on the capacity calendar. */}
      {list.data && list.data.length > 0 && (
        <BoundedList
          label="Projects short of volunteers"
          items={list.data}
          keyOf={(s) => `${s.project_id}-${s.unit_id}-${s.month}`}
          to={seesCalendar ? '/capacity' : undefined}
          linkLabel="Capacity calendar"
          render={(s) => {
            const short = Math.max(1, Math.ceil(s.slots_needed - Math.max(0, Number(s.spare))));
            const to = s.is_sunday_service ? (s.grid_id ? `/sundays/${s.grid_id}` : '/sundays') : `/projects/${s.project_id}`;
            return (
              <>
                <span>
                  <Link to={to}>{s.project_name}</Link>
                  <span className="type-caption">
                    {' '}
                    · {unitId ? '' : `${s.unit_name}, `}
                    {monthName(s.month)} · {STATUS_LABEL[s.project_status]}
                  </span>
                </span>
                <Chip tone="danger">{`Short by ${short}`}</Chip>
              </>
            );
          }}
        />
      )}
    </Card>
  );
}
