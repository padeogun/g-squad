// -------------------------------------------------------------------------------------
// Year plan (migration 37, decisions of 27 Nov 2026). Every project is put to the church
// leadership and approved alongside the year's other projects; extra projects can still be
// approved during the year. This page shows one year's plan in one place:
//   * goal-based projects (church, purpose or team level), decided by the Resident Pastor with
//     the leadership: waiting, approved, under way, done;
//   * events and routine activities, month by month, with their status (their approvers are
//     unchanged: the Purpose Head for team events, the Operations Lead for church events).
// Projects are read across the church (row-level security), so this page only arranges them.
// Approval itself happens on each project's page, where the database checks it.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { byId, useLeaders, usePurposes, useUnits } from '../../data/reference';
import { formatDatesShort, isoToLondon, STATUS_LABEL, STATUS_TONE, useProjects, type Project } from '../../data/projects';
import { LoadingState } from '../../components/LoadingState';
import { Tabs, type TabItem } from '../../components/Tabs';

const { Card, Notice, Chip, StatTile } = TEC;

// Does a project run in this (London) year at all?
const inYear = (p: Pick<Project, 'starts_at' | 'ends_at'>, year: number) =>
  isoToLondon(p.starts_at).date.slice(0, 4) <= String(year) && isoToLondon(p.ends_at).date.slice(0, 4) >= String(year);

export function YearPlan() {
  const projects = useProjects();
  const units = useUnits();
  const purposes = usePurposes();
  const leaders = useLeaders();
  const [thisYear] = useState(() => Number(isoToLondon(new Date().toISOString()).date.slice(0, 4)));
  // From October the leadership is planning next year (the retreat is in December), so open on it.
  const [year, setYear] = useState(() => {
    const d = isoToLondon(new Date().toISOString()).date;
    return Number(d.slice(5, 7)) >= 10 ? Number(d.slice(0, 4)) + 1 : Number(d.slice(0, 4));
  });

  const unitMap = byId(units.data);
  const purposeMap = byId(purposes.data);
  const leaderMap = byId(leaders.data);
  const all = (projects.data ?? []).filter((p) => inYear(p, year) && p.status !== 'cancelled');
  const goals = all.filter((p) => p.is_goal);
  const others = all.filter((p) => !p.is_goal);
  const where = (p: Project) =>
    p.purpose_id ? (purposeMap.get(p.purpose_id)?.name ?? 'Purpose') : p.level === 'church' ? 'Church' : (unitMap.get(p.unit_id ?? '')?.name ?? 'Team');
  const status = (p: Project) => <Chip tone={STATUS_TONE[p.status]}>{STATUS_LABEL[p.status]}</Chip>;

  // Events and activities by the month they start in.
  const byMonth = new Map<string, Project[]>();
  for (const p of others) {
    const m = isoToLondon(p.starts_at).date.slice(0, 7);
    byMonth.set(m, [...(byMonth.get(m) ?? []), p]);
  }
  const monthLabel = (m: string) => new Date(`${m}-01T12:00:00Z`).toLocaleDateString('en-GB', { month: 'long', year: 'numeric', timeZone: 'UTC' });
  const waitingCount = goals.filter((p) => p.status === 'submitted').length;
  const activeCount = goals.filter((p) => ['approved', 'in_progress'].includes(p.status)).length;
  const yearTabs: TabItem<string>[] = [thisYear - 1, thisYear, thisYear + 1, thisYear + 2].map((y) => ({
    id: String(y),
    label: String(y),
  }));

  return (
    <>
      <section className="bento-hero-grid" aria-label={`Year plan ${year}`}>
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">Projects and events</span>
              <h1 className="bento-hero-title">Year plan · {year}</h1>
              <p className="bento-hero-sub">
                Every project put to leadership alongside the year&rsquo;s other plans. Goal-based projects are decided by
                the Resident Pastor with leadership.
              </p>
            </div>
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>Goals waiting</dt>
              <dd>{waitingCount}</dd>
              <span>for approval</span>
            </div>
            <div>
              <dt>Goals active</dt>
              <dd>{activeCount}</dd>
              <span>approved / live</span>
            </div>
            <div>
              <dt>Events</dt>
              <dd>{others.length}</dd>
              <span>&amp; activities</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            <Link to="/projects/new" className="tec-btn tec-btn-lime tec-btn-sm">
              + New project
            </Link>
            <Link to="/goals" className="bento-hero-ghost">
              Goals
            </Link>
            <Link to="/projects" className="bento-hero-ghost">
              Projects
            </Link>
            <Link to="/capacity" className="bento-hero-ghost">
              Capacity
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <div className="bento-signals">
            <StatTile
              label="Goals waiting"
              value={waitingCount}
              note="for leadership"
              tone={waitingCount ? 'brand' : 'default'}
            />
            <StatTile label="Approved / live" value={activeCount} note="goal-based" />
            <StatTile label="Events & activities" value={others.length} note={`across ${byMonth.size} months`} />
          </div>
          <Card title="Planning year">
            <div className="bento-control-group">
              <span className="bento-control-label">Switch year</span>
              <Tabs
                label="Year plan"
                items={yearTabs}
                value={String(year)}
                onChange={(v) => setYear(Number(v))}
                idPrefix="yearplan-yr"
              />
            </div>
          </Card>
        </div>
      </section>

      {projects.isPending && <LoadingState variant="card" />}
      {projects.error && <Notice tone="danger">{friendlyError(projects.error)}</Notice>}
      {projects.data && (
        <>
          <Card title={`Goal-based projects (${goals.length})`}>
            {goals.length === 0 ? (
              <p style={{ margin: 0 }}>None for {year} yet.</p>
            ) : (
              <DataTable
                columns={[
                  { key: 'name', label: 'Project' },
                  { key: 'where', label: 'Level' },
                  { key: 'when', label: 'When' },
                  { key: 'owner', label: 'Owner' },
                  { key: 'status', label: 'Status' },
                ]}
                rows={goals.map((p) => ({
                  id: p.id,
                  name: <Link to={`/projects/${p.id}`}>{p.name}</Link>,
                  where: where(p),
                  // A goal-based project runs for months: its dates, not times.
                  // Readable dates instead of ISO ("2026-10-01 to 2026-12-31"), short enough for a phone.
                  when: formatDatesShort(p.starts_at, p.ends_at),
                  owner: leaderMap.get(p.owner_user_id)?.display_name ?? '',
                  status: status(p),
                }))}
              />
            )}
          </Card>
          <Card title={`Events and activities (${others.length})`}>
            {others.length === 0 && <p style={{ margin: 0 }}>None for {year} yet.</p>}
            {[...byMonth.entries()].map(([m, list]) => (
              <details key={m}>
                <summary>
                  {monthLabel(m)} ({list.length})
                </summary>
                <ul>
                  {list.map((p) => (
                    <li key={p.id}>
                      <Link to={`/projects/${p.id}`}>{p.name}</Link> · {where(p)} · {p.is_event ? 'Event' : 'Routine activity'} · {STATUS_LABEL[p.status]}
                    </li>
                  ))}
                </ul>
              </details>
            ))}
          </Card>
        </>
      )}
    </>
  );
}
