// -------------------------------------------------------------------------------------
// Service attendance (migration 44, Paul's request of 2 Dec 2026): the weekly report that
// replaces the Microsoft Form "Combined Service Attendance v1.0".
//   * Pick a service date (the most recent Sunday by default).
//   * Six sections, each filled by its own team's Team Lead or Deputy (Admin > Reference forms >
//     Service report sections says which team); the Operations Lead or Coordinator can fill or
//     correct any section. Teams have 7 days; later corrections are the Operations Lead's or
//     Coordinator's, and every correction is logged.
//   * Every leader reads every figure: counts only, never names.
//   * The week's totals, and the last twelve weeks side by side.
// The database (service_attendance's row-level security and guard) decides who may enter what;
// this page only offers the form to those it will accept.
// -------------------------------------------------------------------------------------
import { type CSSProperties, useState } from 'react';
import { Link } from 'react-router-dom';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import type { Database } from '../../lib/database.types';
import { friendlyError } from '../../data/errors';
import { useMe } from '../../auth/useMe';
import { byId, useUnits } from '../../data/reference';
import { parseFigure } from '../../data/programmes';
import {
  SECTION_FIGURES,
  canFill,
  daysSince,
  lastSunday,
  londonToday,
  totals,
  useAttendance,
  useAttendanceDate,
  useReportSections,
  type AttendanceRow,
  type Figure,
  type Section,
  type ServiceTotals,
  type SectionRow,
} from '../../data/serviceAttendance';
import { LoadingState } from '../../components/LoadingState';
import { BoundedList } from '../../components/BoundedList';
import { BentoRing } from '../../components/BentoRing';
import { hasRole } from '../../auth/useMe';
import { changeWords, hoursMinutes, timingWeeks, useSaveTiming, useServiceTimings } from '../../data/serviceTiming';

type FiguresPatch = Database['public']['Tables']['service_attendance']['Update'];

const { Card, Button, TextField, Notice, Chip, StatTile, Checkbox } = TEC;

const dateLabel = (iso: string) =>
  new Date(`${iso}T12:00:00Z`).toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' });
const show = (v: number | null) => (v === null ? '—' : v.toLocaleString('en-GB'));

export function AttendanceReport() {
  const me = useMe();
  const units = useUnits();
  const sections = useReportSections();
  const [today] = useState(() => londonToday());
  const [date, setDate] = useState(() => lastSunday());
  // Twelve weeks back from the chosen date (or today), for the table below.
  const from = new Date(Date.parse(`${date < today ? date : today}T12:00:00Z`) - 84 * 86_400_000).toISOString().slice(0, 10);
  const figures = useAttendance(from < date ? from : date);
  // The same date 52 weeks (364 days) back — same day of the week, one year ago.
  const lastYearDate = new Date(Date.parse(`${date}T12:00:00Z`) - 364 * 86_400_000).toISOString().slice(0, 10);
  const lastYearFigs = useAttendanceDate(lastYearDate);

  if (sections.isLoading || figures.isLoading) return <LoadingState />;
  const all = sections.data ?? [];
  const active = all.filter((s) => s.is_active);
  const activeKeys = active.map((s) => s.section);
  const rows = figures.data ?? [];
  const day = rows.filter((r) => r.service_date === date);
  const t = totals(day, activeKeys);
  const unitName = (id: string | null) => (id ? byId(units.data).get(id)?.name ?? 'A team' : null);

  // Last week is the Sunday 7 days before the chosen date.
  const lastWeekDate = new Date(Date.parse(`${date}T12:00:00Z`) - 7 * 86_400_000).toISOString().slice(0, 10);
  const lastWeekRows = rows.filter((r) => r.service_date === lastWeekDate);
  const lastYearRows = lastYearFigs.data ?? [];
  const tLast = totals(lastWeekRows, activeKeys);
  const tYear = totals(lastYearRows, activeKeys);

  // The last twelve services that have any figures, newest first.
  const dates = [...new Set(rows.map((r) => r.service_date))].sort().reverse().slice(0, 12);
  // SECURITY REVIEW 47 O03: a switched-off section that was filled for this date is still shown
  // (read only: canFill refuses a switched-off section), so its figures never vanish from view.
  const shown = all.filter((s) => s.is_active || day.some((r) => r.section === s.section));
  const totalSections = active.length;
  const enteredSections = totalSections - t.missing.length;
  const enteredPct = totalSections > 0 ? Math.round((enteredSections / totalSections) * 100) : 0;
  const canImport = hasRole(me.data, 'operations_lead', 'gsquad_coordinator');

  return (
    <>
      <section className="bento-hero-grid" aria-label="Service attendance overview">
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">Sundays and events</span>
              <h1 className="bento-hero-title">Service attendance</h1>
              <p className="bento-hero-sub">
                {dateLabel(date)} · Each team fills its section within a week of the service. Counts only, never names.
              </p>
            </div>
            {totalSections > 0 && <BentoRing pct={enteredPct} label="Filed" />}
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>In person</dt>
              <dd>{show(t.inPerson)}</dd>
              <span>all halls</span>
            </div>
            <div>
              <dt>Online</dt>
              <dd>{show(t.online)}</dd>
              <span>live channels</span>
            </div>
            <div>
              <dt>Guests</dt>
              <dd>{show(t.guests)}</dd>
              <span>among adults</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            <Link to="/sundays" className="tec-btn tec-btn-lime tec-btn-sm">
              Sunday Operations
            </Link>
            {canImport && (
              <Link to="/attendance/import" className="bento-hero-ghost">
                Import past figures
              </Link>
            )}
            <Link to="/checkin" className="bento-hero-ghost">
              Sunday check-in
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <div className="bento-signals">
            <StatTile label="Converts" value={show(t.converts)} note="among adults" />
            <StatTile label="Cars" value={show(t.cars)} note="car park count" />
            <StatTile
              label="Sections filed"
              value={`${enteredSections} / ${totalSections}`}
              note={t.missing.length ? `${t.missing.length} still open` : 'all complete'}
              tone={t.missing.length ? 'brand' : 'default'}
            />
          </div>
          <Card title="Service date">
            <div className="app-date-pick">
              <TextField
                id="sa-date"
                label="Service date"
                type="date"
                max={today}
                value={date}
                onChange={(e) => e.target.value && setDate(e.target.value)}
              />
            </div>
            {t.missing.length > 0 && (
              <p className="type-caption" style={{ margin: 0 }}>
                Not entered yet: {active.filter((s) => t.missing.includes(s.section)).map((s) => s.name).join(', ')}. Guests
                and converts are among the adults, so they are not added again.
              </p>
            )}
          </Card>
        </div>
      </section>

      {/* Migration 57: actual start and end (Operations Lead) and the overall time week on week. */}
      <ServiceTimeCard date={date} today={today} />

      {/* Visual comparison: This Week / Last Week / This Week Last Year — mirrors the Excel report. */}
      <ComparisonReport
        date={date}
        lastWeekDate={lastWeekDate}
        lastYearDate={lastYearDate}
        thisWeek={day}
        lastWeek={lastWeekRows}
        lastYear={lastYearRows}
        tThis={t}
        tLast={tLast}
        tYear={tYear}
      />

      <div className="app-card-grid">
        {shown.map((s) => (
          <SectionCard
            // SECURITY REVIEW 47 O05: keyed by date too, so an open form never carries one
            // week's figures over to another date when the date is changed.
            key={`${s.section}-${date}`}
            section={s}
            row={day.find((r) => r.section === s.section)}
            date={date}
            today={today}
            team={unitName(s.unit_id)}
            mayFill={canFill(me.data, s, date, today)}
          />
        ))}
      </div>

      <Card title="Recent weeks">
        {dates.length === 0 ? (
          <p className="type-caption" style={{ margin: 0 }}>
            No figures yet.
          </p>
        ) : (
          <div className="app-table-scroll">
            <table className="app-table app-attendance-table">
              <thead>
                <tr>
                  <th scope="col">Service</th>
                  <th scope="col">Adults</th>
                  <th scope="col">Infants</th>
                  <th scope="col">Junior Church</th>
                  <th scope="col">Teenz Nation</th>
                  <th scope="col">In person</th>
                  <th scope="col">Online</th>
                  <th scope="col">Guests</th>
                  <th scope="col">Converts</th>
                  <th scope="col">Cars</th>
                </tr>
              </thead>
              <tbody>
                {dates.map((d) => {
                  const w = totals(
                    rows.filter((r) => r.service_date === d),
                    activeKeys,
                  );
                  return (
                    <tr key={d}>
                      <th scope="row">
                        <button type="button" className="app-link-button" onClick={() => setDate(d)}>
                          {dateLabel(d)}
                        </button>
                      </th>
                      <td>{show(w.adults)}</td>
                      <td>{show(w.infants)}</td>
                      <td>{show(w.juniorChurch)}</td>
                      <td>{show(w.teenzNation)}</td>
                      <td>
                        <strong>{show(w.inPerson)}</strong>
                      </td>
                      <td>{show(w.online)}</td>
                      <td>{show(w.guests)}</td>
                      <td>{show(w.converts)}</td>
                      <td>{show(w.cars)}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
        <p className="type-caption" style={{ margin: 0 }}>
          A dash means a section was not entered, so a half-entered week never looks like a low one.
        </p>
      </Card>
    </>
  );
}

// ---------- Weekly comparison report (mirrors the Excel "Combined Service Attendance" view) ----------

// Short month+day label for date headers.
const shortDate = (iso: string) =>
  new Date(`${iso}T12:00:00Z`).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'UTC' });

// Extract one section's row from an array.
const sec = (rows: AttendanceRow[], s: Section) => rows.find((r) => r.section === s);
const n = (v: number | null | undefined) => v ?? 0;

// KPI comparison table — mirrors the Excel "Combined Service Attendance" column headers.
// 4-column grid: metric label | This Week | Last Week | This Week Last Year
function KpiGrid({
  tThis, tLast, tYear, thisDate, lastDate, yearDate,
}: {
  tThis: ServiceTotals; tLast: ServiceTotals; tYear: ServiceTotals;
  thisDate: string; lastDate: string; yearDate: string;
}) {
  const val = (v: number | null) => (v === null ? '—' : v.toLocaleString('en-GB'));
  const total = (t: ServiceTotals) =>
    t.inPerson !== null || t.online !== null ? (t.inPerson ?? 0) + (t.online ?? 0) : null;
  return (
    <div className="app-kpi-table app-attend-chart" role="table" aria-label="Attendance comparison">
      {/* Header row */}
      <div className="app-kpi-th app-kpi-th-label" role="columnheader" />
      <div className="app-kpi-th" role="columnheader">
        This Week<span className="app-kpi-th-date">{shortDate(thisDate)}</span>
      </div>
      <div className="app-kpi-th" role="columnheader">
        Last Week<span className="app-kpi-th-date">{shortDate(lastDate)}</span>
      </div>
      <div className="app-kpi-th" role="columnheader">
        This Week Last Year<span className="app-kpi-th-date">{shortDate(yearDate)}</span>
      </div>
      {/* Total Attendance */}
      <div className="app-kpi-label" role="rowheader">Total Attendance</div>
      <div className="app-kpi-td" role="cell">{val(total(tThis))}</div>
      <div className="app-kpi-td" role="cell">{val(total(tLast))}</div>
      <div className="app-kpi-td" role="cell">{val(total(tYear))}</div>
      {/* In-Church */}
      <div className="app-kpi-label" role="rowheader">In-Church</div>
      <div className="app-kpi-td" role="cell">{val(tThis.inPerson)}</div>
      <div className="app-kpi-td" role="cell">{val(tLast.inPerson)}</div>
      <div className="app-kpi-td" role="cell">{val(tYear.inPerson)}</div>
      {/* Online */}
      <div className="app-kpi-label" role="rowheader">Online</div>
      <div className="app-kpi-td" role="cell">{val(tThis.online)}</div>
      <div className="app-kpi-td" role="cell">{val(tLast.online)}</div>
      <div className="app-kpi-td" role="cell">{val(tYear.online)}</div>
    </div>
  );
}

// One horizontal bar row (label | fill bar | count).
function HBar({ label, value, max, colorClass }: { label: string; value: number; max: number; colorClass?: string }) {
  const pct = max > 0 ? Math.round((value / max) * 100) : 0;
  return (
    <div className="app-hbar-row">
      <span className="app-hbar-label">{label}</span>
      <div className="app-hbar-track" aria-hidden="true">
        {/* --w drives the grow keyframe defined in app.css */}
        <div className={`app-hbar-fill${colorClass ? ` ${colorClass}` : ''}`} style={{ '--w': `${pct}%` } as unknown as CSSProperties} />
      </div>
      <span className="app-hbar-val">{value}</span>
    </div>
  );
}

// Grouped horizontal bar chart for a section across three periods.
function HBarChart({
  title,
  periods,
  series,
}: {
  title: string;
  periods: { label: string; subLabel?: string; row: AttendanceRow | undefined }[];
  series: { key: keyof AttendanceRow; label: string; colorClass?: string }[];
}) {
  // Global max across all periods and series, for a consistent scale.
  const max = Math.max(
    1,
    ...periods.flatMap((p) => series.map((s) => n(p.row?.[s.key] as number | null))),
  );
  return (
    <div>
      <p style={{ margin: '0 0 var(--space-2)', font: '600 13px/18px var(--font-sans)', color: 'var(--ink)' }}>{title}</p>
      <div className="app-hbar app-attend-chart">
        {periods.map((p) => (
          <div key={p.label}>
            <div className="app-hbar-period">
              {p.label}
              {p.subLabel && <span className="app-hbar-period-date">{p.subLabel}</span>}
            </div>
            {series.map((s) => (
              <HBar key={String(s.key)} label={s.label} value={n(p.row?.[s.key] as number | null)} max={max} colorClass={s.colorClass} />
            ))}
          </div>
        ))}
      </div>
    </div>
  );
}

// Vertical bar chart for small counts (Guests, Converts, Cars).
// Each period gets a cluster of one or two bars.
function VBarChart({
  title,
  periods,
  series,
}: {
  title: string;
  periods: { label: string; subLabel?: string; row: AttendanceRow | undefined }[];
  series: { key: keyof AttendanceRow; colorClass?: string; legendLabel: string }[];
}) {
  const allVals = periods.flatMap((p) => series.map((s) => n(p.row?.[s.key] as number | null)));
  const max = Math.max(1, ...allVals);
  const trackH = 80; // px, matches .app-vbar-bars height in CSS
  return (
    <div>
      <p style={{ margin: '0 0 var(--space-2)', font: '600 13px/18px var(--font-sans)', color: 'var(--ink)' }}>{title}</p>
      <div className="app-vbar-wrap app-attend-chart">
        {periods.map((p) => (
          <div key={p.label} className="app-vbar-group">
            <div className="app-vbar-bars">
              {series.map((s) => {
                const val = n(p.row?.[s.key] as number | null);
                const barH = Math.max(2, Math.round((val / max) * trackH));
                return (
                  <div key={String(s.key)} className="app-vbar-col">
                    <span className="app-vbar-val">{val}</span>
                    {/* --h drives the rise keyframe defined in app.css */}
                    <div
                      className={`app-vbar-bar${s.colorClass ? ` ${s.colorClass}` : ''}`}
                      style={{ '--h': `${barH}px` } as unknown as CSSProperties}
                      aria-hidden="true"
                    />
                  </div>
                );
              })}
            </div>
            <div className="app-vbar-label">
              {p.label}
              {p.subLabel && <span className="app-vbar-label-date">{p.subLabel}</span>}
            </div>
          </div>
        ))}
      </div>
      {series.length > 1 && (
        <div className="app-chart-legend app-attend-chart">
          {series.map((s) => (
            <span key={String(s.key)} className="app-chart-legend-item">
              <span
                className="app-chart-legend-swatch"
                style={{ background: s.colorClass ? `var(--chart-${s.colorClass})` : 'var(--chart-male)' }}
              />
              {s.legendLabel}
            </span>
          ))}
        </div>
      )}
    </div>
  );
}

// The full comparison report card.
function ComparisonReport({
  date, lastWeekDate, lastYearDate,
  thisWeek, lastWeek, lastYear,
  tThis, tLast, tYear,
}: {
  date: string; lastWeekDate: string; lastYearDate: string;
  thisWeek: AttendanceRow[]; lastWeek: AttendanceRow[]; lastYear: AttendanceRow[];
  tThis: ServiceTotals; tLast: ServiceTotals; tYear: ServiceTotals;
}) {
  // Fixed dimension labels — match the Excel "Combined Service Attendance" column headings.
  const periods = (section: Section) => [
    { label: 'This Week',           subLabel: shortDate(date),         row: sec(thisWeek, section) },
    { label: 'Last Week',           subLabel: shortDate(lastWeekDate),  row: sec(lastWeek, section) },
    { label: 'This Week Last Year', subLabel: shortDate(lastYearDate),  row: sec(lastYear, section) },
  ];

  return (
    <Card title="Weekly comparison">
      <p className="type-caption" style={{ margin: '0 0 var(--space-4)' }}>
        {`This Week: ${shortDate(date)} · Last Week: ${shortDate(lastWeekDate)} · This Week Last Year: ${shortDate(lastYearDate)} (same weekday last year). A dash means the section wasn't entered.`}
      </p>

      {/* KPI summary table — mirrors the Excel header */}
      <KpiGrid tThis={tThis} tLast={tLast} tYear={tYear} thisDate={date} lastDate={lastWeekDate} yearDate={lastYearDate} />

      {/* Horizontal bar charts: Adult / Junior Church / Teens (Excel order) */}
      <div className="app-chart-row" style={{ marginTop: 'var(--space-5)' }}>
        <HBarChart
          title="Adult Church Attendance"
          periods={periods('service_experience')}
          series={[
            { key: 'males',   label: 'Men' },
            { key: 'females', label: 'Women',   colorClass: 'female' },
            { key: 'infants', label: 'Infants',  colorClass: 'infant' },
          ]}
        />
        <HBarChart
          title="Junior Church Attendance"
          periods={periods('junior_church')}
          series={[
            { key: 'males',           label: 'Boys' },
            { key: 'females',         label: 'Girls',           colorClass: 'female' },
            { key: 'male_teachers',   label: 'Male teachers',   colorClass: 'teach-m' },
            { key: 'female_teachers', label: 'Female teachers', colorClass: 'teach-f' },
          ]}
        />
        <HBarChart
          title="Teens Church Attendance"
          periods={periods('teenz_nation')}
          series={[
            { key: 'males',           label: 'Boys' },
            { key: 'females',         label: 'Girls',           colorClass: 'female' },
            { key: 'male_teachers',   label: 'Male teachers',   colorClass: 'teach-m' },
            { key: 'female_teachers', label: 'Female teachers', colorClass: 'teach-f' },
          ]}
        />
      </div>

      {/* Vertical bar charts: Guests / Converts / Cars (Excel order) */}
      <div className="app-chart-row-sm">
        <VBarChart
          title="Guest Attendance"
          periods={periods('assimilation')}
          series={[
            { key: 'males',   legendLabel: 'Male guests' },
            { key: 'females', legendLabel: 'Female guests', colorClass: 'female' },
          ]}
        />
        <VBarChart
          title="Converts"
          periods={periods('new_believers')}
          series={[
            { key: 'males',   legendLabel: 'Male converts' },
            { key: 'females', legendLabel: 'Female converts', colorClass: 'female' },
          ]}
        />
        <VBarChart
          title="Car(s)"
          periods={periods('service_experience')}
          series={[{ key: 'cars', legendLabel: 'Cars' }]}
        />
      </div>
    </Card>
  );
}

// One section: its figures, and the form for the team that fills it.
function SectionCard({
  section,
  row,
  date,
  today,
  team,
  mayFill,
}: {
  section: SectionRow;
  row: AttendanceRow | undefined;
  date: string;
  today: string;
  team: string | null;
  mayFill: boolean;
}) {
  const [editing, setEditing] = useState(false);
  const late = daysSince(date, today) > 7;
  const entered = !!row;
  return (
    <Card title={section.name}>
      <p className="type-caption" style={{ margin: 0 }}>
        {team ? `Filled by ${team}` : 'No team linked yet (Admin › Reference forms › Service report sections)'}
      </p>
      {editing && mayFill ? (
        <SectionForm section={section.section} row={row} date={date} onDone={() => setEditing(false)} />
      ) : entered ? (
        <Figures section={section.section} row={row!} />
      ) : (
        <div>
          <Chip tone={late ? 'warn' : 'neutral'}>{late ? 'Not entered' : 'Not entered yet'}</Chip>
        </div>
      )}
      {mayFill && !editing && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Button size="sm" variant={entered ? 'quiet' : 'primary'} onClick={() => setEditing(true)}>
            {entered ? 'Correct figures' : 'Enter figures'}
          </Button>
        </div>
      )}
    </Card>
  );
}

function Figures({ section, row }: { section: Section; row: AttendanceRow }) {
  const items: [string, number | string][] =
    section === 'communications'
      ? [
          ...(row.youtube_viewers !== null ? [['YouTube Live', row.youtube_viewers] as [string, number]] : []),
          ...(row.instagram_viewers !== null ? [['Instagram Live', row.instagram_viewers] as [string, number]] : []),
          ...(row.other_channel ? [[row.other_channel, row.other_viewers ?? 0] as [string, number]] : []),
        ]
      : SECTION_FIGURES[section].map((f) => [f.label, row[f.key] ?? 0] as [string, number]);
  if (items.length === 0) return <p style={{ margin: 0 }}>No channel was live.</p>;
  return (
    <dl className="app-profile">
      {items.map(([label, v]) => (
        <div key={label} style={{ display: 'contents' }}>
          <dt>{label}</dt>
          <dd>{typeof v === 'number' ? v.toLocaleString('en-GB') : v}</dd>
        </div>
      ))}
    </dl>
  );
}

// The entry form. Every figure in a section is required; for Communications, tick the channels
// that were live and give each one's viewers.
function SectionForm({ section, row, date, onDone }: { section: Section; row: AttendanceRow | undefined; date: string; onDone: () => void }) {
  const qc = useQueryClient();
  const asText = (v: number | null | undefined) => (v === null || v === undefined ? '' : String(v));
  const [v, setV] = useState<Record<string, string>>({
    males: asText(row?.males),
    females: asText(row?.females),
    infants: asText(row?.infants),
    cars: asText(row?.cars),
    male_teachers: asText(row?.male_teachers),
    female_teachers: asText(row?.female_teachers),
    youtube_viewers: asText(row?.youtube_viewers),
    instagram_viewers: asText(row?.instagram_viewers),
    other_channel: row?.other_channel ?? '',
    other_viewers: asText(row?.other_viewers),
  });
  const [live, setLive] = useState({
    youtube: row ? row.youtube_viewers !== null : false,
    instagram: row ? row.instagram_viewers !== null : false,
    other: row ? !!row.other_channel : false,
  });
  const [problem, setProblem] = useState('');

  // Builds the row to save, or says what is missing.
  function build(): FiguresPatch | string {
    const out: Record<string, number | string | null> = {};
    const need = (key: string, label: string) => {
      const p = parseFigure(v[key]);
      if (p.error) return `${label}: ${p.error.toLowerCase()}`;
      if (p.value === null) return `${label} is needed`;
      out[key] = p.value;
      return '';
    };
    if (section === 'communications') {
      for (const [on, key, label] of [
        [live.youtube, 'youtube_viewers', 'YouTube Live viewers'],
        [live.instagram, 'instagram_viewers', 'Instagram Live viewers'],
        [live.other, 'other_viewers', 'Other channel viewers'],
      ] as const) {
        if (on) {
          const e = need(key, label);
          if (e) return e;
        } else out[key] = null;
      }
      if (live.other) {
        const name = v.other_channel.trim();
        if (!name) return 'Name the other channel';
        if (name.length > 60) return 'The channel name is too long';
        out.other_channel = name;
      } else out.other_channel = null;
      return out as FiguresPatch;
    }
    for (const f of SECTION_FIGURES[section]) {
      const e = need(f.key, f.label);
      if (e) return e;
    }
    return out as FiguresPatch;
  }

  const save = useMutation({
    mutationFn: async () => {
      const built = build();
      if (typeof built === 'string') throw new Error(built);
      const { error } = row
        ? await supabase.from('service_attendance').update(built).eq('id', row.id)
        : await supabase.from('service_attendance').insert({ ...built, service_date: date, section });
      if (error) throw error;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['service_attendance'] });
      onDone();
    },
    onError: (e) => setProblem(friendlyError(e)),
  });

  const field = (key: Figure | 'youtube_viewers' | 'instagram_viewers' | 'other_viewers', label: string) => (
    <TextField
      key={key}
      id={`sa-${section}-${key}`}
      label={label}
      inputMode="numeric"
      value={v[key]}
      onChange={(e) => setV({ ...v, [key]: e.target.value })}
    />
  );

  return (
    <form
      className="app-form"
      onSubmit={(e) => {
        e.preventDefault();
        setProblem('');
        save.mutate();
      }}
    >
      {section === 'communications' ? (
        <>
          <p className="type-caption" style={{ margin: 0 }}>
            Tick each channel that was live and give its viewers.
          </p>
          <Checkbox id={`sa-yt-${date}`} label="YouTube Live" checked={live.youtube} onChange={(e) => setLive({ ...live, youtube: e.target.checked })} />
          {live.youtube && field('youtube_viewers', 'YouTube Live viewers')}
          <Checkbox id={`sa-ig-${date}`} label="Instagram Live" checked={live.instagram} onChange={(e) => setLive({ ...live, instagram: e.target.checked })} />
          {live.instagram && field('instagram_viewers', 'Instagram Live viewers')}
          <Checkbox id={`sa-ot-${date}`} label="Another channel" checked={live.other} onChange={(e) => setLive({ ...live, other: e.target.checked })} />
          {live.other && (
            <>
              <TextField id={`sa-ot-name-${date}`} label="Channel name" maxLength={60} value={v.other_channel} onChange={(e) => setV({ ...v, other_channel: e.target.value })} />
              {field('other_viewers', 'Its viewers')}
            </>
          )}
        </>
      ) : (
        SECTION_FIGURES[section].map((f) => field(f.key, f.label))
      )}
      {problem && <Notice tone="danger">{problem}</Notice>}
      <div className="tec-row" style={{ padding: 0 }}>
        <Button type="submit" size="sm" disabled={save.isPending}>
          {save.isPending ? 'Saving…' : 'Save'}
        </Button>
        <Button type="button" size="sm" variant="quiet" onClick={onDone}>
          Cancel
        </Button>
      </div>
    </form>
  );
}

// ---------- Service time (migration 57, Paul 4 Dec 2026) ----------
// The Operations Lead records when the service actually started and ended, as part of the
// service report. Everyone sees the overall time, and whether it was shorter (improved) or
// longer (poorer) than the Sunday recorded before it.
function ServiceTimeCard({ date, today }: { date: string; today: string }) {
  const me = useMe();
  const isOps = hasRole(me.data, 'operations_lead');
  const timings = useServiceTimings();
  const save = useSaveTiming();
  const weeks = timingWeeks(timings.data ?? []);
  const week = weeks.find((w) => w.service_date === date);
  const [edit, setEdit] = useState(false);
  const [start, setStart] = useState('');
  const [end, setEnd] = useState('');
  const open = () => {
    setStart(week?.actual_start.slice(0, 5) ?? '10:30');
    setEnd(week?.actual_end.slice(0, 5) ?? '');
    setEdit(true);
  };
  const tone = (v: string | null) => (v === 'improved' ? 'ok' : v === 'poorer' ? 'warn' : 'neutral');
  const verdictWord = (v: string | null) => (v === 'improved' ? 'Improved' : v === 'poorer' ? 'Poorer' : 'Same');
  return (
    <Card className="app-bounded" title="Service time" action={week?.verdict ? <Chip tone={tone(week.verdict)}>{verdictWord(week.verdict)}</Chip> : undefined}>
      {timings.isError && <Notice tone="danger">{friendlyError(timings.error)}</Notice>}
      {week ? (
        <div className="tec-stats app-attendance-stats">
          <StatTile label="Started" value={week.actual_start.slice(0, 5)} />
          <StatTile label="Ended" value={week.actual_end.slice(0, 5)} />
          <StatTile
            label="Overall"
            value={hoursMinutes(week.minutes)}
            note={week.change === null ? 'first Sunday recorded' : `${changeWords(week.change)} than the Sunday before`}
            tone="brand"
          />
        </div>
      ) : (
        <p style={{ margin: 0 }}>{isOps ? 'Not recorded yet for this Sunday.' : 'The Operations Lead has not recorded the times for this Sunday yet.'}</p>
      )}
      {isOps && date <= today && !edit && (
        <div>
          <Button size="sm" variant="secondary" icon="clock" onClick={open}>
            {week ? 'Correct the times' : 'Record start and end'}
          </Button>
        </div>
      )}
      {edit && (
        <form
          className="app-form"
          onSubmit={(e) => {
            e.preventDefault();
            save.mutate({ date, start, end }, { onSuccess: () => setEdit(false) });
          }}
        >
          <div className="tec-fields" style={{ padding: 0 }}>
            <TextField id="st-start" label="Actual start" type="time" required value={start} onChange={(e) => setStart(e.target.value)} />
            <TextField id="st-end" label="Actual end" type="time" required value={end} onChange={(e) => setEnd(e.target.value)} />
          </div>
          {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
          <div className="tec-row" style={{ padding: 0 }}>
            <Button type="submit" size="sm" variant="primary" disabled={!start || !end || save.isPending}>
              Save times
            </Button>
            <Button type="button" size="sm" variant="quiet" onClick={() => setEdit(false)}>
              Cancel
            </Button>
          </div>
        </form>
      )}
      {weeks.length > 0 && (
        <BoundedList
          label="Service time, week on week"
          items={weeks}
          keyOf={(w) => w.service_date}
          render={(w) => (
            <>
              <span>
                <strong>{dateLabel(w.service_date)}</strong>
                <span className="type-caption">
                  {' '}
                  · {w.actual_start.slice(0, 5)} – {w.actual_end.slice(0, 5)} · {hoursMinutes(w.minutes)}
                </span>
              </span>
              {w.change !== null && <Chip tone={tone(w.verdict)}>{`${verdictWord(w.verdict)}: ${changeWords(w.change).toLowerCase()}`}</Chip>}
            </>
          )}
        />
      )}
    </Card>
  );
}
