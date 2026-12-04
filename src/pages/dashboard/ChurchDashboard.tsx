// -------------------------------------------------------------------------------------
// Church Dashboard: the leadership group's view of G-Squad as a whole. Totals only: no
// names or personal details beyond each leader's own scope (spec). Figures come from
// public.church_dashboard() (counts), the capacity calendar (shortfalls) and the outstanding
// project inputs list. Leaders without a dashboard role see the welcome page instead.
// -------------------------------------------------------------------------------------
import { useState, type CSSProperties } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { CAPACITY_ROLES, DASHBOARD_ROLES, shortfalls, useCapacity, useChurchDashboard, useOutstandingInputs } from '../../data/dashboards';
import { longDate, shortDate } from '../../data/sundays';
import { hasRole, useMe } from '../../auth/useMe';
import { AppointmentsCard } from './AppointmentsCard';
import { AbsenceCard } from './AbsenceCard';
import { LeaderNoticesCard } from './LeaderNoticesCard';
import { DeletionRequests } from '../admin/DeletionRequests';
import { SigninRequests } from '../admin/SigninRequests';
import { GridStatus } from '../sunday/GridStatus';
import { EngagementBar } from './EngagementBar';
import { ShortfallsCard } from './Shortfalls';
import { FairShareCard, ServingRulesCard } from './FairShare';
import { ServingApprovalsCard } from './ServingApprovals';
import { FocusSummaryCard } from './FocusSummary';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { LoadingState } from '../../components/LoadingState';

const { SectionHeading, Card, Notice, StatTile, DataTable, Chip } = TEC;

// Day-of-week labels in ISO week order (Monday-first).
const DOW_LABELS = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'] as const;

// Rhythm chart: 7 animated bars proportional to the max count — no raw totals of people shown.
function EventRhythm({ counts }: { counts: readonly number[] }) {
  const max = Math.max(...counts, 1);
  return (
    <div>
      <div className="app-rhythm" aria-hidden="true">
        {counts.map((n, i) => (
          <div key={DOW_LABELS[i]} className="app-rhythm-col">
            <div
              className="app-rhythm-bar"
              // 60px is the drawable height within the 72px .app-rhythm container.
              style={{ '--h': `${Math.round((n / max) * 60)}px` } as unknown as CSSProperties}
            />
            <span className="app-rhythm-lbl">{DOW_LABELS[i]}</span>
          </div>
        ))}
      </div>
      <p className="type-caption" style={{ margin: 'var(--space-2) 0 0' }}>
        Projects and events by start day of the week. Counts only — no personal details.
      </p>
    </div>
  );
}

export function ChurchDashboard() {
  const me = useMe();
  const allowed = hasRole(me.data, ...DASHBOARD_ROLES);
  // The capacity calendar has a narrower audience than the dashboard (R04).
  const seesCapacity = hasRole(me.data, ...CAPACITY_ROLES);
  const dash = useChurchDashboard(allowed);
  // Read once per visit (render must not read the clock directly).
  const [year] = useState(() => new Date().getFullYear());
  const capacity = useCapacity(year + 1, seesCapacity);
  const inputs = useOutstandingInputs(allowed);
  // DOW distribution of project/event start dates (counts only; RLS on `projects` applies).
  const projectsByDow = useQuery({
    queryKey: ['projects_by_dow'],
    enabled: allowed,
    staleTime: 10 * 60_000,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('projects')
        .select('starts_at')
        .not('starts_at', 'is', null);
      if (error) throw error;
      // Convert JS getDay (Sun=0…Sat=6) to ISO week order (Mon=0…Sun=6).
      const counts = Array<number>(7).fill(0);
      for (const p of data ?? []) {
        if (!p.starts_at) continue;
        const js = new Date(p.starts_at + 'T12:00:00').getDay();
        const iso = js === 0 ? 6 : js - 1;
        counts[iso] += 1;
      }
      return counts;
    },
  });

  if (!allowed) return null; // the Home page shows the welcome instead
  if (dash.isPending) return <LoadingState />;
  if (dash.error) return <Notice tone="danger">{friendlyError(dash.error)}</Notice>;
  const d = dash.data;
  const gaps = shortfalls(capacity.data ?? []);

  return (
    <>
      <SectionHeading eyebrow={longDate(d.as_of)} title="Church Dashboard" rule>
        Leadership group view: totals only, with no personal details beyond your own scope.
      </SectionHeading>

      <div className="tec-stats">
        <StatTile label="Volunteers" value={d.volunteers} note={`across ${d.units} units`} tone="brand" />
        <StatTile label="Team places" value={d.team_places} note={`${d.multi_unit} serve in 2+ units`} />
        <StatTile label="Units" value={d.units} note={`across ${d.purposes} purposes`} />
        <StatTile label="Active members" value={d.engagement.active} note="served 2+ times in 8 weeks" />
        <StatTile label="Over limit" value={d.over_limit} note="more hours than their monthly limit, across all serving" tone={d.over_limit ? 'danger' : 'default'} />
        <StatTile label="Check-ins open" value={d.checkins_open} note="flags only, no reasons" />
        <StatTile
          label="Inputs overdue"
          value={d.inputs_overdue}
          note={`of ${d.inputs_outstanding} outstanding`}
          tone={d.inputs_overdue ? 'danger' : 'default'}
        />
      </div>

      {/* Visual zone labels (review of 1 Dec 2026): group urgent items above overview metrics. */}
      <h2 className="type-caption" style={{ margin: 0, color: 'var(--ink-muted)' }}>Needs attention</h2>
      {/* Migration 39: appointments and endings of leaders, for the Resident Pastor only. */}
      <AppointmentsCard />
      <LeaderNoticesCard />
      <DeletionRequests />
      <SigninRequests />
      <AbsenceCard />
      {/* Migration 32: what waits for the G-Squad Coordinator (others see it read-only). */}
      <ServingApprovalsCard />

      <h2 className="type-caption" style={{ margin: 0, color: 'var(--ink-muted)' }}>Overview</h2>
      {/* Migration 33: the four focus areas this quarter (counts only). */}
      <FocusSummaryCard />

      <Card title="Engagement mix">
        <EngagementBar mix={d.engagement} />
      </Card>

      {/* Rhythm chart: collapses if no projects have a start date yet. */}
      {projectsByDow.data && projectsByDow.data.some((n) => n > 0) && (
        <Card title="Project start days">
          <EventRhythm counts={projectsByDow.data} />
        </Card>
      )}

      {/* Steps 3 to 5 (migration 30): fair share, rest and leaders' load. */}
      <FairShareCard month={d.as_of.slice(0, 7) + '-01'} />

      {/* Decision of 25 Oct 2026: volunteer shortfalls are always shown on the dashboard. */}
      <ShortfallsCard />

      {d.next_sunday && (
        <Card title={`Next Sunday · ${shortDate(d.next_sunday.service_date)}`}>
          <div className="tec-row" style={{ padding: 0 }}>
            <GridStatus grid={d.next_sunday} />
            <span>
              {d.next_sunday.units_needed} unit{d.next_sunday.units_needed === 1 ? '' : 's'} on the rota;{' '}
              {d.next_sunday.open_slots ? `${d.next_sunday.open_slots} slot${d.next_sunday.open_slots === 1 ? '' : 's'} still open.` : 'every slot filled.'}
            </span>
            <Link to={`/sundays/${d.next_sunday.grid_id}`}>Open the grid</Link>
          </div>
        </Card>
      )}

      <Card title="Units">
        {d.units_table.length === 0 ? (
          <p>
            No units yet. Add them under <Link to="/admin/forms/units">Reference forms</Link>.
          </p>
        ) : (
          <DataTable
            columns={[
              { key: 'unit', label: 'Unit' },
              { key: 'purpose', label: 'Purpose' },
              { key: 'head', label: 'Headcount', align: 'right' },
              { key: 'active', label: 'Active', align: 'right' },
              { key: 'open', label: 'Next 8 weeks' },
              { key: 'oto', label: 'One-to-ones this quarter', align: 'right' },
            ]}
            rows={d.units_table.map((u) => ({
              id: u.unit_id,
              unit: u.name,
              purpose: u.purpose ?? '–',
              head: u.target ? `${u.headcount} / ${u.target}` : String(u.headcount),
              active: String(u.active),
              open: u.open_8_weeks ? <Chip tone="warn">{u.open_8_weeks} unfilled</Chip> : <Chip tone="ok">Covered</Chip>,
              // Null = not this leader's to see (R01); say so rather than show a 0.
              oto:
                u.one_to_ones_quarter === null ? (
                  <span className="type-caption">Not visible to your role</span>
                ) : (
                  `${u.one_to_ones_quarter} of ${u.headcount}`
                ),
            }))}
          />
        )}
      </Card>

      <div className="app-card-grid">
        <Card title="Outstanding project inputs">
          {inputs.isPending && <LoadingState />}
          {inputs.error && <Notice tone="danger">{friendlyError(inputs.error)}</Notice>}
          {inputs.data && inputs.data.length === 0 && <p>Nothing outstanding.</p>}
          {inputs.data && inputs.data.length > 0 && (
            <ul className="app-candidates">
              {inputs.data.map((i) => (
                <li key={i.id!}>
                  <span>
                    <strong>{i.project}</strong> · {i.title}
                    <span className="type-caption"> owed by {i.owedBy}, due {shortDate(i.due_on!)}</span>
                  </span>
                  {i.display_status === 'overdue' ? <Chip tone="danger">Overdue</Chip> : <Chip tone="neutral">Requested</Chip>}
                </li>
              ))}
            </ul>
          )}
        </Card>
        {seesCapacity && (
          <Card title={`${year + 1} shortfalls`} action={<Link to="/capacity">Capacity calendar</Link>}>
            {capacity.isPending && <LoadingState />}
            {capacity.error && <Notice tone="danger">{friendlyError(capacity.error)}</Notice>}
            {capacity.data && gaps.size === 0 && <p>No unit is short in any month of {year + 1} on current plans.</p>}
            {gaps.size > 0 && (
              <ul className="app-candidates">
                {[...gaps].map(([unit, months]) => (
                  <li key={unit}>
                    <strong>{unit}</strong>
                    <span>{months.join(', ')}</span>
                  </li>
                ))}
              </ul>
            )}
          </Card>
        )}
      </div>
      <ServingRulesCard />
    </>
  );
}
