// -------------------------------------------------------------------------------------
// Church Dashboard (Bento Command layout): asymmetric hero bento pairing the obsidian-
// emerald Sunday & volunteer readiness pillar with live risk signals and the Attention
// Inbox right above the fold, followed by tabbed Health & focus / Operations bento grids.
// Totals only: no names or personal details beyond each leader's own scope (spec).
// Figures come from public.church_dashboard(), capacity_calendar (R04), and v_project_inputs.
// -------------------------------------------------------------------------------------
import { useState, type CSSProperties } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { CAPACITY_ROLES, DASHBOARD_ROLES, useChurchDashboard } from '../../data/dashboards';
import { longDate, shortDate } from '../../data/sundays';
import { hasRole, useMe } from '../../auth/useMe';
import { AttentionInbox } from './AttentionInbox';
import { BoundedFoot, CARD_ROWS } from '../../components/BoundedList';
import { GridStatus } from '../sunday/GridStatus';
import { EngagementBar } from './EngagementBar';
import { ShortfallsCard } from './Shortfalls';
import { OutstandingInputsCard, YearShortfallsCard } from './DashboardActionCards';
import { FairShareCard, ServingRulesCard } from './FairShare';
import { FocusSummaryCard } from './FocusSummary';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { LoadingState } from '../../components/LoadingState';
import { Tabs, type TabItem } from '../../components/Tabs';

const { Card, Notice, StatTile, Chip, Button } = TEC;

type DashboardView = 'operations' | 'health' | 'all';
// Health & focus leads: it is the view that opens (Paul, 22 Dec 2026), so it is also the first tab.
const DASHBOARD_TABS: readonly TabItem<DashboardView>[] = [
  { id: 'health', label: 'Health & focus' },
  { id: 'operations', label: 'Operations' },
  { id: 'all', label: 'All' },
];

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

// Circular SVG readiness ring showing the percentage of active volunteers.
function ReadinessRing({ pct, label }: { pct: number; label: string }) {
  const clamped = Math.max(0, Math.min(100, pct));
  const r = 36;
  const circ = 2 * Math.PI * r;
  const offset = circ - (clamped / 100) * circ;
  return (
    <div className="bento-ring" role="img" aria-label={`${clamped}% ${label}`}>
      <svg viewBox="0 0 88 88" width={88} height={88} aria-hidden="true">
        <circle className="bento-ring-track" cx="44" cy="44" r={r} />
        <circle
          className="bento-ring-fill"
          cx="44"
          cy="44"
          r={r}
          strokeDasharray={circ}
          strokeDashoffset={offset}
        />
      </svg>
      <div className="bento-ring-center">
        <strong className="bento-ring-pct">{clamped}%</strong>
        <span className="bento-ring-lbl">{label}</span>
      </div>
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
  const [view, setView] = useState<DashboardView>('health');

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
  if (dash.isPending) return <LoadingState variant="page" />;
  if (dash.error) return <Notice tone="danger">{friendlyError(dash.error)}</Notice>;
  const d = dash.data;

  // Units with the most unfilled places first, so the four shown are the ones to act on.
  const unitRows = [...d.units_table].sort((a, b) => b.open_8_weeks - a.open_8_weeks || a.name.localeCompare(b.name));
  const unitsShown = allUnits ? unitRows : unitRows.slice(0, CARD_ROWS);
  const showRhythm = !!projectsByDow.data && projectsByDow.data.some((n) => n > 0);
  const activePct = d.volunteers > 0 ? Math.round((d.engagement.active / d.volunteers) * 100) : 0;

  return (
    <>
      {/* Asymmetric Bento Hero: Obsidian-Emerald Sunday & Volunteer pillar + Live Signals & Triage */}
      <section className="bento-hero-grid" aria-label="Church overview">
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">{longDate(d.as_of)}</span>
              <h1 className="bento-hero-title">Church Dashboard</h1>
              <p className="bento-hero-sub">
                Leadership totals only, plus requests and notices yours to act on.
              </p>
            </div>
            <ReadinessRing pct={activePct} label="Active" />
          </div>

          {d.next_sunday && (
            <div className="bento-hero-sunday">
              <div className="bento-hero-sunday-head">
                <span className="bento-hero-sunday-label">
                  Next Sunday · {shortDate(d.next_sunday.service_date)}
                </span>
                <GridStatus grid={d.next_sunday} />
              </div>
              <p className="bento-hero-sunday-note">
                {d.next_sunday.units_needed} unit{d.next_sunday.units_needed === 1 ? '' : 's'} on the rota ·{' '}
                {d.next_sunday.open_slots
                  ? `${d.next_sunday.open_slots} slot${d.next_sunday.open_slots === 1 ? '' : 's'} still open`
                  : 'Every slot filled'}
              </p>
            </div>
          )}

          <dl className="bento-hero-metrics">
            <div>
              <dt>Volunteers</dt>
              <dd>{d.volunteers}</dd>
              <span>across {d.units} units</span>
            </div>
            <div>
              <dt>Active</dt>
              <dd>{d.engagement.active}</dd>
              <span>2+ times / 8 wks</span>
            </div>
            <div>
              <dt>Team places</dt>
              <dd>{d.team_places}</dd>
              <span>{d.multi_unit} in 2+ units</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            {d.next_sunday ? (
              <Link to={`/sundays/${d.next_sunday.grid_id}`} className="tec-btn tec-btn-lime tec-btn-sm">
                Open Sunday grid →
              </Link>
            ) : (
              <Link to="/sundays" className="tec-btn tec-btn-lime tec-btn-sm">
                Sunday Operations →
              </Link>
            )}
            <Link to="/rota" className="bento-hero-ghost">
              Rota
            </Link>
            {seesCapacity && (
              <Link to="/capacity" className="bento-hero-ghost">
                Capacity
              </Link>
            )}
          </div>
        </div>

        <div className="bento-hero-side">
          <div className="bento-signals">
            <StatTile
              label="Over limit"
              value={d.over_limit}
              note="more hours than monthly limit"
              tone={d.over_limit ? 'danger' : 'default'}
            />
            <StatTile
              label="Check-ins open"
              value={d.checkins_open}
              note="flags only, no reasons"
            />
            <StatTile
              label="Inputs overdue"
              value={d.inputs_overdue}
              note={`of ${d.inputs_outstanding} outstanding`}
              tone={d.inputs_overdue ? 'danger' : 'default'}
            />
          </div>

          <AttentionInbox />
        </div>
      </section>

      <div className="app-zone-bar">
        <h2 className="type-caption app-zone-label">Overview</h2>
        <Tabs
          label="Dashboard sections"
          items={DASHBOARD_TABS}
          value={view}
          onChange={setView}
          idPrefix="dash"
        />
      </div>

      <div
        className="app-grid12"
        role="tabpanel"
        id={`dash-panel-${view}`}
        aria-labelledby={`dash-tab-${view}`}
      >
        {/* Health & focus comes first in the page, so it sits on top when All is chosen. */}
        {(view === 'health' || view === 'all') && (
          <>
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

            <div className="app-span-12">
              <ServingRulesCard folded />
            </div>
          </>
        )}

        {(view === 'operations' || view === 'all') && (
          <>
            <div className="app-span-8">
              <Card
                className="app-bounded"
                title="Units"
                action={
                  unitRows.some((u) => u.open_8_weeks) ? (
                    <Chip tone="warn">{`${unitRows.filter((u) => u.open_8_weeks).length} with gaps`}</Chip>
                  ) : undefined
                }
              >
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
            {/* Decision of 25 Oct 2026: volunteer shortfalls are always shown on the dashboard. */}
            <div className="app-span-4">
              <ShortfallsCard />
            </div>

            {/* Redesigned 17 Dec 2026: one-line rows with how late, and a 12-month heat strip per unit. */}
            <div className={seesCapacity ? 'app-span-6' : 'app-span-12'}>
              <OutstandingInputsCard enabled={allowed} overdue={d.inputs_overdue} />
            </div>
            {seesCapacity && (
              <div className="app-span-6">
                <YearShortfallsCard year={year + 1} enabled={seesCapacity} />
              </div>
            )}

            {/* Steps 3 to 5 (migration 30): fair share, rest and leaders' load. */}
            <div className="app-span-12">
              <FairShareCard month={d.as_of.slice(0, 7) + '-01'} />
            </div>
          </>
        )}
      </div>
    </>
  );
}
