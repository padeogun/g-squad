// -------------------------------------------------------------------------------------
// Church Dashboard: the leadership group's view of G-Squad as a whole. Totals only: no
// names or personal details beyond each leader's own scope (spec). Figures come from
// public.church_dashboard() (counts), the capacity calendar (shortfalls) and the outstanding
// project inputs list. Leaders without a dashboard role see the welcome page instead.
// Layout (bounded cards, Paul 4 Dec 2026): one 12-column grid; six stat tiles of two columns
// each; cards side by side share one height; lists show four rows and say how many there are.
// -------------------------------------------------------------------------------------
import { useState, type CSSProperties } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { CAPACITY_ROLES, DASHBOARD_ROLES, shortfalls, useCapacity, useChurchDashboard, useOutstandingInputs } from '../../data/dashboards';
import { longDate, shortDate } from '../../data/sundays';
import { hasRole, useMe } from '../../auth/useMe';
// Bounded cards (Paul, 4 Dec 2026): the six "needs attention" cards became one inbox.
import { AttentionInbox } from './AttentionInbox';
import { BoundedFoot, BoundedList, CARD_ROWS } from '../../components/BoundedList';
import { GridStatus } from '../sunday/GridStatus';
import { EngagementBar } from './EngagementBar';
import { ShortfallsCard } from './Shortfalls';
import { FairShareCard, ServingRulesCard } from './FairShare';
import { FocusSummaryCard } from './FocusSummary';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { LoadingState } from '../../components/LoadingState';

const { SectionHeading, Card, Notice, StatTile, Chip, Button } = TEC;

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
  const [allUnits, setAllUnits] = useState(false);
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

  // Units with the most unfilled places first, so the four shown are the ones to act on.
  const unitRows = [...d.units_table].sort((a, b) => b.open_8_weeks - a.open_8_weeks || a.name.localeCompare(b.name));
  const unitsShown = allUnits ? unitRows : unitRows.slice(0, CARD_ROWS);
  // Overdue inputs first, then by due date.
  const inputRows = [...(inputs.data ?? [])].sort(
    (a, b) => Number(b.display_status === 'overdue') - Number(a.display_status === 'overdue') || (a.due_on ?? '').localeCompare(b.due_on ?? ''),
  );
  const showRhythm = !!projectsByDow.data && projectsByDow.data.some((n) => n > 0);

  return (
    <>
      <SectionHeading eyebrow={longDate(d.as_of)} title="Church Dashboard" rule>
        Leadership group view: totals only, plus the requests and notices that are yours to act on.
      </SectionHeading>

      {/* Six tiles, each two of the twelve columns ("Units" now sits in the Volunteers note). */}
      <div className="tec-stats app-stats6">
        <StatTile label="Volunteers" value={d.volunteers} note={`across ${d.units} units`} tone="brand" />
        <StatTile label="Team places" value={d.team_places} note={`${d.multi_unit} serve in 2+ units`} />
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

      <h2 className="type-caption app-zone-label">Needs attention</h2>
      <AttentionInbox />

      <h2 className="type-caption app-zone-label">Overview</h2>
      <div className="app-grid12">
        {/* Migration 33: the four focus areas this quarter (counts only). */}
        <div className="app-span-12">
          <FocusSummaryCard />
        </div>

        <div className={showRhythm ? 'app-span-6' : 'app-span-12'}>
          <Card className="app-bounded" title="Engagement mix">
            <EngagementBar mix={d.engagement} />
          </Card>
        </div>
        {/* Rhythm chart: left out if no projects have a start date yet. */}
        {showRhythm && (
          <div className="app-span-6">
            <Card className="app-bounded" title="Project start days">
              <EventRhythm counts={projectsByDow.data!} />
            </Card>
          </div>
        )}

        {/* Steps 3 to 5 (migration 30): fair share, rest and leaders' load. */}
        <div className="app-span-6">
          <FairShareCard month={d.as_of.slice(0, 7) + '-01'} />
        </div>
        {/* Decision of 25 Oct 2026: volunteer shortfalls are always shown on the dashboard. */}
        <div className="app-span-6">
          <ShortfallsCard />
        </div>

        <div className={d.next_sunday ? 'app-span-8' : 'app-span-12'}>
          <Card className="app-bounded" title="Units" action={unitRows.some((u) => u.open_8_weeks) ? <Chip tone="warn">{`${unitRows.filter((u) => u.open_8_weeks).length} with gaps`}</Chip> : undefined}>
            {d.units_table.length === 0 ? (
              <p>
                No units yet. Add them under <Link to="/admin/forms/units">Reference forms</Link>.
              </p>
            ) : (
              <>
                <DataTable
                  columns={[
                    { key: 'unit', label: 'Unit' },
                    { key: 'purpose', label: 'Purpose' },
                    { key: 'head', label: 'Headcount', align: 'right' },
                    { key: 'active', label: 'Active', align: 'right' },
                    { key: 'open', label: 'Next 8 weeks' },
                    { key: 'oto', label: 'One-to-ones this quarter', align: 'right' },
                  ]}
                  rows={unitsShown.map((u) => ({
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
                <BoundedFoot shown={unitsShown.length} total={unitRows.length}>
                  {unitRows.length > CARD_ROWS && (
                    <Button size="sm" variant="quiet" aria-expanded={allUnits} onClick={() => setAllUnits(!allUnits)}>
                      {allUnits ? 'Show fewer' : `Show all ${unitRows.length} units`}
                    </Button>
                  )}
                </BoundedFoot>
              </>
            )}
          </Card>
        </div>
        {d.next_sunday && (
          <div className="app-span-4">
            <Card className="app-bounded" title={`Next Sunday · ${shortDate(d.next_sunday.service_date)}`}>
              <GridStatus grid={d.next_sunday} />
              <p style={{ margin: 0 }}>
                {d.next_sunday.units_needed} unit{d.next_sunday.units_needed === 1 ? '' : 's'} on the rota;{' '}
                {d.next_sunday.open_slots ? `${d.next_sunday.open_slots} slot${d.next_sunday.open_slots === 1 ? '' : 's'} still open.` : 'every slot filled.'}
              </p>
              <div className="app-bounded-foot">
                <span className="type-caption">Service grid</span>
                <Link to={`/sundays/${d.next_sunday.grid_id}`}>Open the grid →</Link>
              </div>
            </Card>
          </div>
        )}

        <div className={seesCapacity ? 'app-span-6' : 'app-span-12'}>
          <Card className="app-bounded" title="Outstanding project inputs" action={d.inputs_overdue ? <Chip tone="danger">{`${d.inputs_overdue} overdue`}</Chip> : undefined}>
            {inputs.isPending && <LoadingState />}
            {inputs.error && <Notice tone="danger">{friendlyError(inputs.error)}</Notice>}
            {inputs.data && inputs.data.length === 0 && <p style={{ margin: 0 }}>Nothing outstanding.</p>}
            {inputRows.length > 0 && (
              <BoundedList
                label="Outstanding project inputs"
                items={inputRows}
                keyOf={(i) => i.id!}
                render={(i) => (
                  <>
                    <span>
                      <strong>{i.project}</strong> · {i.title}
                      <span className="type-caption"> owed by {i.owedBy}, due {shortDate(i.due_on!)}</span>
                    </span>
                    {i.display_status === 'overdue' ? <Chip tone="danger">Overdue</Chip> : <Chip tone="neutral">Requested</Chip>}
                  </>
                )}
              />
            )}
          </Card>
        </div>
        {seesCapacity && (
          <div className="app-span-6">
            <Card className="app-bounded" title={`${year + 1} shortfalls`}>
              {capacity.isPending && <LoadingState />}
              {capacity.error && <Notice tone="danger">{friendlyError(capacity.error)}</Notice>}
              {capacity.data && gaps.size === 0 && <p style={{ margin: 0 }}>No unit is short in any month of {year + 1} on current plans.</p>}
              {gaps.size > 0 && (
                <BoundedList
                  label={`Units short in ${year + 1}`}
                  items={[...gaps]}
                  keyOf={([unit]) => unit}
                  to="/capacity"
                  linkLabel="Capacity calendar"
                  render={([unit, months]) => (
                    <>
                      <strong>{unit}</strong>
                      <span>{months.join(', ')}</span>
                    </>
                  )}
                />
              )}
            </Card>
          </div>
        )}

        <div className="app-span-12">
          <ServingRulesCard folded />
        </div>
      </div>
    </>
  );
}
