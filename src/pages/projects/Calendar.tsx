// -------------------------------------------------------------------------------------
// Calendar: a monthly view of all projects and events, with starts_at as the anchor date.
// Sunday services (is_sunday_service) are excluded; they live in Sunday Operations.
// Each day shows up to 3 event chips; clicking a day opens a detail list that links to
// each project. Navigation is prev / next month only — no jump-to-date picker.
// Access follows the same query as Projects: the database returns only what this leader
// may read (RLS on projects, migration 7).
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { isoToLondon, STATUS_TONE, STATUS_LABEL, useProjects, type Project } from '../../data/projects';
import { LoadingState } from '../../components/LoadingState';

const { Card, Notice, Chip, Button } = TEC;

const DOW = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
// ISO weekday: Mon=1 … Sun=7; JS getDay: Sun=0 … Sat=6.
function isoDay(d: Date): number { return d.getDay() === 0 ? 7 : d.getDay(); }

interface CalDay {
  iso: string;      // yyyy-mm-dd
  day: number;      // day of month
  thisMonth: boolean;
  isToday: boolean;
  projects: Project[];
}

function buildMonth(year: number, month: number, projects: Project[], today: string): CalDay[] {
  const first = new Date(year, month - 1, 1);
  const last  = new Date(year, month, 0);
  // Pad start of grid with days from the previous month.
  const startPad = isoDay(first) - 1;
  const cells: CalDay[] = [];

  for (let i = startPad; i > 0; i--) {
    const d = new Date(year, month - 1, 1 - i);
    const iso = d.toISOString().slice(0, 10);
    cells.push({ iso, day: d.getDate(), thisMonth: false, isToday: iso === today, projects: [] });
  }
  for (let d = 1; d <= last.getDate(); d++) {
    const date = new Date(year, month - 1, d);
    const iso  = date.toISOString().slice(0, 10);
    cells.push({
      iso,
      day: d,
      thisMonth: true,
      isToday: iso === today,
      projects: projects.filter((p) => p.starts_at.slice(0, 10) === iso),
    });
  }
  // Pad end so the grid is a full set of 7-column rows.
  const remaining = 7 - (cells.length % 7);
  if (remaining < 7) {
    for (let i = 1; i <= remaining; i++) {
      const d = new Date(year, month, i);
      const iso = d.toISOString().slice(0, 10);
      cells.push({ iso, day: d.getDate(), thisMonth: false, isToday: iso === today, projects: [] });
    }
  }
  return cells;
}

function monthLabel(year: number, month: number): string {
  return new Date(year, month - 1, 1).toLocaleString('en-GB', { month: 'long', year: 'numeric' });
}

export function Calendar() {
  const projects = useProjects();
  const [today] = useState(() => isoToLondon(new Date().toISOString()).date);
  const [year,  setYear]  = useState(() => parseInt(today.slice(0, 4)));
  const [month, setMonth] = useState(() => parseInt(today.slice(5, 7)));
  const [selected, setSelected] = useState<string | null>(null);

  function prevMonth() {
    if (month === 1) { setYear(y => y - 1); setMonth(12); }
    else setMonth(m => m - 1);
    setSelected(null);
  }
  function nextMonth() {
    if (month === 12) { setYear(y => y + 1); setMonth(1); }
    else setMonth(m => m + 1);
    setSelected(null);
  }

  const data = projects.data ?? [];
  const cells = buildMonth(year, month, data, today);
  const selectedDay = selected ? cells.find((c) => c.iso === selected) : null;
  const monthCells = cells.filter((c) => c.thisMonth);
  const monthEvents = monthCells.reduce((n, c) => n + c.projects.length, 0);
  const busyDays = monthCells.filter((c) => c.projects.length > 0).length;
  const eventsOnly = monthCells.reduce((n, c) => n + c.projects.filter((p) => p.is_event).length, 0);
  const highlights = monthCells.flatMap((c) => c.projects.map((p) => ({ iso: c.iso, day: c.day, project: p }))).slice(0, 4);

  return (
    <>
      <section className="bento-hero-grid" aria-label={`Calendar · ${monthLabel(year, month)}`}>
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">Projects and events</span>
              <h1 className="bento-hero-title">{monthLabel(year, month)}</h1>
              <p className="bento-hero-sub">
                Monthly view of project and event start dates. Select a highlighted day to inspect its schedule.
              </p>
            </div>
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>Scheduled</dt>
              <dd>{monthEvents}</dd>
              <span>this month</span>
            </div>
            <div>
              <dt>Active days</dt>
              <dd>{busyDays}</dd>
              <span>with dates</span>
            </div>
            <div>
              <dt>Events</dt>
              <dd>{eventsOnly}</dd>
              <span>vs {monthEvents - eventsOnly} projects</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            <button type="button" className="bento-hero-ghost" onClick={prevMonth} aria-label="Previous month">
              ‹ Previous
            </button>
            <button type="button" className="bento-hero-ghost" onClick={nextMonth} aria-label="Next month">
              Next ›
            </button>
            <Link to="/projects/new" className="tec-btn tec-btn-lime tec-btn-sm">
              + New project
            </Link>
            <Link to="/projects" className="bento-hero-ghost">
              All projects
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <Card
            title={
              selectedDay
                ? new Date(selectedDay.iso + 'T12:00:00').toLocaleDateString('en-GB', {
                    weekday: 'short',
                    day: 'numeric',
                    month: 'short',
                  })
                : `In ${monthLabel(year, month)}`
            }
          >
            {selectedDay && selectedDay.projects.length > 0 ? (
              <ul className="app-bounded-rows">
                {selectedDay.projects.map((p) => (
                  <li key={p.id}>
                    <Link to={`/projects/${p.id}`}>{p.name}</Link>
                    <Chip tone={STATUS_TONE[p.status]}>{STATUS_LABEL[p.status]}</Chip>
                  </li>
                ))}
              </ul>
            ) : highlights.length > 0 ? (
              <ul className="app-bounded-rows">
                {highlights.map(({ day, project }) => (
                  <li key={project.id}>
                    <span>
                      <strong style={{ marginRight: 8 }}>{day}</strong>
                      <Link to={`/projects/${project.id}`}>{project.name}</Link>
                    </span>
                    <Chip tone={STATUS_TONE[project.status]}>{STATUS_LABEL[project.status]}</Chip>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="type-caption" style={{ margin: 0 }}>
                No projects or events start in {monthLabel(year, month)}.
              </p>
            )}
          </Card>
        </div>
      </section>

      {projects.isPending && <LoadingState variant="card" />}
      {projects.error && <Notice tone="danger">{friendlyError(projects.error)}</Notice>}

      {projects.data && (
        <Card>
          <div className="app-cal">
            {/* Month navigation */}
            <div className="app-cal-nav">
              <Button variant="quiet" onClick={prevMonth} aria-label="Previous month">‹</Button>
              <h2 style={{ margin: 0, font: '700 18px/24px var(--font-display)', color: 'var(--ink)' }}>{monthLabel(year, month)}</h2>
              <Button variant="quiet" onClick={nextMonth} aria-label="Next month">›</Button>
            </div>

            {/* 7-column grid */}
            <div className="app-cal-grid" role="grid" aria-label={monthLabel(year, month)}>
              {/* Day-of-week headers */}
              {DOW.map((d) => (
                <div key={d} className="app-cal-dow" role="columnheader">{d}</div>
              ))}

              {/* Day cells */}
              {cells.map((cell) => {
                const isSelected = cell.iso === selected;
                const visible = cell.projects.slice(0, 3);
                const overflow = cell.projects.length - visible.length;
                return (
                  <div
                    key={cell.iso}
                    role="gridcell"
                    className={[
                      'app-cal-cell',
                      !cell.thisMonth ? 'is-other-month' : '',
                      cell.isToday ? 'is-today' : '',
                      isSelected ? 'is-selected' : '',
                      cell.projects.length > 0 ? 'has-events' : '',
                    ].join(' ')}
                    aria-label={`${cell.iso}${cell.projects.length ? `, ${cell.projects.length} event${cell.projects.length > 1 ? 's' : ''}` : ''}`}
                    aria-pressed={isSelected ? 'true' : undefined}
                    tabIndex={cell.projects.length > 0 ? 0 : -1}
                    onClick={() => cell.projects.length > 0 && setSelected(isSelected ? null : cell.iso)}
                    onKeyDown={(e) => { if ((e.key === 'Enter' || e.key === ' ') && cell.projects.length > 0) { e.preventDefault(); setSelected(isSelected ? null : cell.iso); } }}
                  >
                    <span className="app-cal-day">{cell.day}</span>
                    {visible.length > 0 && (
                      <div className="app-cal-events" aria-hidden="true">
                        {visible.map((p) => (
                          <span key={p.id} className={`app-cal-event${p.is_event ? ' is-event' : ''}`} title={p.name}>
                            {p.name}
                          </span>
                        ))}
                        {overflow > 0 && <span className="app-cal-more">+{overflow} more</span>}
                      </div>
                    )}
                  </div>
                );
              })}
            </div>

            {/* Detail panel for selected day */}
            {selectedDay && selectedDay.projects.length > 0 && (
              <div className="app-cal-detail" role="region" aria-label={`Events on ${selectedDay.iso}`}>
                <p className="app-cal-detail-head">
                  {new Date(selectedDay.iso + 'T12:00:00').toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })}
                </p>
                <ul className="app-cal-detail-list">
                  {selectedDay.projects.map((p) => (
                    <li key={p.id}>
                      <Link to={`/projects/${p.id}`} style={{ fontWeight: 600 }}>
                        {p.name}
                      </Link>
                      <div style={{ display: 'flex', gap: 'var(--space-2)', alignItems: 'center', flexWrap: 'wrap' }}>
                        <Chip tone={STATUS_TONE[p.status]}>{STATUS_LABEL[p.status]}</Chip>
                        {p.is_event && <Chip tone="info">Event</Chip>}
                      </div>
                    </li>
                  ))}
                </ul>
              </div>
            )}
          </div>
        </Card>
      )}
    </>
  );
}
