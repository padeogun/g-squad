// -------------------------------------------------------------------------------------
// Service attendance (migration 44, Paul's request of 2 Dec 2026): the weekly report that
// replaces the Microsoft Form "Combined Service Attendance v1.0".
//   * Sticky service date bar (Prev / Date / Next / Latest) + role-aware quick-entry banner
//     so Team Leads can file their unit's counts without scrolling past charts.
//   * Unified executive summary: Total attendance (WoW & YoY deltas), In-Church, Online,
//     Service Time (migration 57), plus 2x2 signals (Guests, Converts, Cars, Filing).
//   * Three tabs:
//     1. Insights & charts: 12-week interactive SVG stacked trend chart, single-scale Hall &
//        Channel Mix comparison, paired Ministry Breakdown (with Teacher:Child ratio & Online
//        channels), and Outreach & Operations 12-week sparkline cards. Unentered sections
//        never plot as zero.
//     2. Sections & entry: the 6 team section cards with inline entry/correction forms.
//     3. 12-week log & timing: proper TEC DataTable of recent weeks + Service Time log.
// The database (service_attendance's row-level security and guard) decides who may enter what;
// this page only offers forms to those it will accept. Counts only, never names.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import type { Database } from '../../lib/database.types';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { byId, useUnits } from '../../data/reference';
import { parseFigure } from '../../data/programmes';
import {
  SECTION_FIGURES,
  canFill,
  sectionName,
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
  type SectionRow,
  type ServiceTotals,
} from '../../data/serviceAttendance';
import { changeWords, hoursMinutes, timingWeeks, useSaveTiming, useServiceTimings, type TimingWeek } from '../../data/serviceTiming';
import { LoadingState } from '../../components/LoadingState';
import { BoundedList } from '../../components/BoundedList';
import { BentoRing } from '../../components/BentoRing';
import { DataTable } from '../../components/DataTable';
import { Tabs, type TabItem } from '../../components/Tabs';

type FiguresPatch = Database['public']['Tables']['service_attendance']['Update'];
type ViewTab = 'insights' | 'sections' | 'history';
type MinistryTab = 'adults' | 'junior' | 'teens' | 'online';

const { Card, Button, TextField, Notice, Chip, Checkbox, Icon } = TEC;

const dateLabel = (iso: string) =>
  new Date(`${iso}T12:00:00Z`).toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' });
const shortDate = (iso: string) =>
  new Date(`${iso}T12:00:00Z`).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'UTC' });
const shiftDays = (iso: string, days: number) =>
  new Date(Date.parse(`${iso}T12:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);
const show = (v: number | null | undefined) => (v === null || v === undefined ? '—' : v.toLocaleString('en-GB'));
const sec = (rows: AttendanceRow[], s: Section) => rows.find((r) => r.section === s);
const combinedTotal = (t: ServiceTotals): number | null =>
  t.inPerson !== null || t.online !== null ? (t.inPerson ?? 0) + (t.online ?? 0) : null;

function formatDelta(now: number | null, prev: number | null): { text: string; tone: 'ok' | 'danger' | 'neutral' } | null {
  if (now === null || prev === null) return null;
  const diff = now - prev;
  if (diff === 0) return { text: 'Same', tone: 'neutral' };
  const pct = prev > 0 ? Math.round((diff / prev) * 100) : null;
  const sign = diff > 0 ? '+' : '';
  return {
    text: `${sign}${diff.toLocaleString('en-GB')}${pct !== null ? ` (${sign}${pct}%)` : ''}`,
    tone: diff > 0 ? 'ok' : 'danger',
  };
}

export function AttendanceReport() {
  const me = useMe();
  const units = useUnits();
  const sections = useReportSections();
  const timings = useServiceTimings();
  const [today] = useState(() => londonToday());
  const [latest] = useState(() => lastSunday());
  const [date, setDate] = useState(() => lastSunday());
  const [tab, setTab] = useState<ViewTab>('insights');
  const [autoEdit, setAutoEdit] = useState<Section | null>(null);
  const [timingOpen, setTimingOpen] = useState(false);

  // Twelve weeks back from the chosen date (or today), for trend charts & history log.
  const from = shiftDays(date < today ? date : today, -84);
  const figures = useAttendance(from < date ? from : date);
  // The same weekday 52 weeks (364 days) back.
  const lastYearDate = shiftDays(date, -364);
  const lastYearFigs = useAttendanceDate(lastYearDate);

  if (sections.isLoading || figures.isLoading) return <LoadingState variant="page" />;

  const all = sections.data ?? [];
  const active = all.filter((s) => s.is_active);
  // The church's own names for the two children's sections, for the charts and the table.
  const juniorName = sectionName(all, 'junior_church');
  const teensName = sectionName(all, 'teenz_nation');
  const activeKeys = active.map((s) => s.section);
  const rows = figures.data ?? [];
  const day = rows.filter((r) => r.service_date === date);
  const t = totals(day, activeKeys);
  const unitName = (id: string | null) => (id ? byId(units.data).get(id)?.name ?? 'A team' : null);

  const lastWeekDate = shiftDays(date, -7);
  const nextWeekDate = shiftDays(date, 7);
  const lastWeekRows = rows.filter((r) => r.service_date === lastWeekDate);
  const lastYearRows = lastYearFigs.data ?? [];
  const tLast = totals(lastWeekRows, activeKeys);
  const tYear = totals(lastYearRows, activeKeys);

  // Twelve most recent services with any figures, newest first (and chronological for trend charts).
  const dates = [...new Set(rows.map((r) => r.service_date))].sort().reverse().slice(0, 12);
  const chronoDates = [...dates].reverse();
  const weeklySummaries = chronoDates.map((d) => {
    const r = rows.filter((x) => x.service_date === d);
    return { date: d, rows: r, totals: totals(r, activeKeys) };
  });

  // SECURITY REVIEW 47 O03: a switched-off section that was filled for this date is still shown read-only.
  const shown = all.filter((s) => s.is_active || day.some((r) => r.section === s.section));
  const totalSections = active.length;
  const enteredSections = totalSections - t.missing.length;
  const enteredPct = totalSections > 0 ? Math.round((enteredSections / totalSections) * 100) : 0;
  const canImport = hasRole(me.data, 'operations_lead', 'gsquad_coordinator');
  const isOps = hasRole(me.data, 'operations_lead');

  const allTimings = timingWeeks(timings.data ?? []);
  const thisTiming = allTimings.find((w) => w.service_date === date) ?? null;

  // Sections the signed-in leader can fill that are still open for this Sunday (team-owned first).
  const myUnitIds = new Set(
    (me.data?.roles ?? [])
      .filter((r) => (r.role === 'unit_lead' || r.role === 'deputy_unit_lead') && r.unit_id)
      .map((r) => r.unit_id!),
  );
  const myOpenSections = active.filter(
    (s) => t.missing.includes(s.section) && canFill(me.data, s, date, today) && s.unit_id && myUnitIds.has(s.unit_id),
  );
  const anyOpenFillable = active.filter((s) => t.missing.includes(s.section) && canFill(me.data, s, date, today));

  const totalNow = combinedTotal(t);
  const totalLast = combinedTotal(tLast);
  const totalYear = combinedTotal(tYear);
  const wowTotal = formatDelta(totalNow, totalLast);
  const yoyTotal = formatDelta(totalNow, totalYear);
  const inPersonShare = totalNow && t.inPerson !== null ? Math.round((t.inPerson / totalNow) * 100) : null;
  const onlineShare = totalNow && t.online !== null ? Math.round((t.online / totalNow) * 100) : null;
  const guestsPctAdults = t.adults && t.guests !== null ? ((t.guests / t.adults) * 100).toFixed(1) : null;
  const peoplePerCar = t.cars && t.cars > 0 && t.inPerson !== null ? (t.inPerson / t.cars).toFixed(1) : null;
  const missingNames = active.filter((s) => t.missing.includes(s.section)).map((s) => s.name);

  function jumpToSection(section?: Section) {
    setAutoEdit(section ?? null);
    setTab('sections');
  }

  function pickDate(next: string) {
    setDate(next);
    setAutoEdit(null);
    setTimingOpen(false);
  }

  const tabs: TabItem<ViewTab>[] = [
    { id: 'insights', label: 'Insights & charts' },
    { id: 'sections', label: 'Sections & entry', count: `${enteredSections}/${totalSections}` },
    { id: 'history', label: '12-week log & timing', count: dates.length },
  ];

  return (
    <>
      {/* 1. Compact Sticky Service Bar */}
      <div className="sa-bar" role="region" aria-label="Service date selector">
        <div className="sa-bar-nav">
          <Button
            size="sm"
            variant="secondary"
            aria-label={`Previous Sunday (${shortDate(lastWeekDate)})`}
            onClick={() => pickDate(lastWeekDate)}
          >
            ‹ Prev
          </Button>
          <label className="sa-bar-date" htmlFor="sa-date">
            <span className="app-visually-hidden">Service date</span>
            <input
              id="sa-date"
              type="date"
              className="tec-input sa-date-input"
              max={today}
              value={date}
              onChange={(e) => e.target.value && pickDate(e.target.value)}
            />
          </label>
          <Button
            size="sm"
            variant="secondary"
            disabled={nextWeekDate > today}
            aria-label={`Next Sunday (${shortDate(nextWeekDate)})`}
            onClick={() => pickDate(nextWeekDate)}
          >
            Next ›
          </Button>
          {date !== latest && (
            <button type="button" className="app-chip-filter" onClick={() => pickDate(latest)}>
              Latest ({shortDate(latest)})
            </button>
          )}
        </div>

        <div className="sa-bar-actions">
          <button
            type="button"
            className="sa-filing-pill"
            onClick={() => jumpToSection(anyOpenFillable[0]?.section)}
            title="View section filing status"
          >
            <span className={`tec-dot ${t.missing.length === 0 ? 'tec-dot-lime' : 'tec-dot-amber'}`} aria-hidden="true" />
            <span>{enteredSections} / {totalSections} sections filed</span>
          </button>
          {canImport && (
            <Link to="/attendance/import" className="tec-btn tec-btn-secondary tec-btn-sm">
              Import past figures
            </Link>
          )}
          <Link to="/check-in" className="tec-btn tec-btn-quiet tec-btn-sm">
            Check-in
          </Link>
        </div>
      </div>

      {/* 2. Zero-Scroll Role-Aware Quick-Entry Banner */}
      {myOpenSections.length > 0 && tab !== 'sections' && (
        <div className="sa-prompt" role="status">
          <div className="sa-prompt-copy">
            <strong>Your team&apos;s figures are open for {shortDate(date)}</strong>
            <span className="type-caption">
              {myOpenSections.map((s) => `${s.name}${s.unit_id ? ` (${unitName(s.unit_id)})` : ''}`).join(', ')} — counts only, within 7 days of service.
            </span>
          </div>
          <Button size="sm" variant="primary" onClick={() => jumpToSection(myOpenSections[0].section)}>
            Enter {myOpenSections[0].name} now
          </Button>
        </div>
      )}

      {/* 3. Unified Executive Summary */}
      <section className="bento-hero-grid" aria-label="Service attendance summary">
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">Service attendance · {dateLabel(date)}</span>
              <div className="sa-hero-total-row">
                <h1 className="sa-hero-total">{show(totalNow)}</h1>
                <span className="sa-hero-total-unit">combined attendance</span>
              </div>
              <div className="sa-hero-deltas">
                {wowTotal ? (
                  <span className={`sa-delta is-${wowTotal.tone}`}>
                    {wowTotal.text} vs {shortDate(lastWeekDate)}
                  </span>
                ) : (
                  <span className="sa-delta is-neutral">No comparison for {shortDate(lastWeekDate)}</span>
                )}
                {yoyTotal && (
                  <span className={`sa-delta is-${yoyTotal.tone}`}>
                    {yoyTotal.text} vs last year
                  </span>
                )}
              </div>
            </div>
            {totalSections > 0 && <BentoRing pct={enteredPct} label="Filed" />}
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>In-Church</dt>
              <dd>{show(t.inPerson)}</dd>
              <span>{inPersonShare !== null ? `${inPersonShare}% of total` : 'all halls'}</span>
            </div>
            <div>
              <dt>Online</dt>
              <dd>{show(t.online)}</dd>
              <span>{onlineShare !== null ? `${onlineShare}% of total` : 'live channels'}</span>
            </div>
            <div>
              <dt>Service time</dt>
              <dd>{thisTiming ? hoursMinutes(thisTiming.minutes) : '—'}</dd>
              <span>
                {thisTiming
                  ? thisTiming.change === null
                    ? `${thisTiming.actual_start.slice(0, 5)} – ${thisTiming.actual_end.slice(0, 5)}`
                    : changeWords(thisTiming.change)
                  : 'not recorded'}
              </span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            {anyOpenFillable.length > 0 && (
              <button
                type="button"
                className="tec-btn tec-btn-lime tec-btn-sm"
                onClick={() => jumpToSection(myOpenSections[0]?.section ?? anyOpenFillable[0]?.section)}
              >
                Enter missing figures
              </button>
            )}
            {isOps && date <= today && (
              <button
                type="button"
                className="bento-hero-ghost"
                onClick={() => {
                  setTimingOpen((v) => !v);
                  setTab('history');
                }}
              >
                {thisTiming ? 'Edit service time' : '+ Record service time'}
              </button>
            )}
            <Link to="/sundays" className="bento-hero-ghost">
              Sunday Operations
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <div className="sa-signals-2x2">
            <SignalCard
              label="Guests"
              value={show(t.guests)}
              delta={formatDelta(t.guests, tLast.guests)}
              note={guestsPctAdults ? `${guestsPctAdults}% of adults` : 'among adults'}
            />
            <SignalCard
              label="Converts"
              value={show(t.converts)}
              delta={formatDelta(t.converts, tLast.converts)}
              note="among adults"
            />
            <SignalCard
              label="Cars"
              value={show(t.cars)}
              delta={formatDelta(t.cars, tLast.cars)}
              note={peoplePerCar ? `~${peoplePerCar} people / car` : 'car park count'}
            />
            <div className="tec-stat sa-signal-card">
              <div className="sa-signal-top">
                <span className="tec-stat-label">Sections filed</span>
                {t.missing.length === 0 ? <Chip tone="ok">Complete</Chip> : <Chip tone="warn">{`${t.missing.length} open`}</Chip>}
              </div>
              <span className="tec-stat-value">{enteredSections} <small>/ {totalSections}</small></span>
              <span className="tec-stat-note">
                {missingNames.length > 0 ? `Waiting: ${missingNames.join(', ')}` : 'All teams filed · counts only'}
              </span>
            </div>
          </div>
        </div>
      </section>

      {/* 4. Three-Tab Workspace */}
      <div className="app-zone-bar">
        <Tabs label="Attendance views" items={tabs} value={tab} onChange={setTab} idPrefix="sa-view" />
        <span className="type-caption">
          Guests &amp; converts are already counted among adults. A dash means a section wasn&apos;t entered.
        </span>
      </div>

      {tab === 'insights' && (
        <div className="sa-insights-stack" role="tabpanel" id="sa-view-panel-insights" aria-labelledby="sa-view-tab-insights">
          {/* Chart 1: 12-Week Attendance Trend */}
          <AttendanceTrendChart juniorName={juniorName} teensName={teensName} weeks={weeklySummaries} selectedDate={date} onSelectDate={pickDate} />

          {/* Chart 2 & Chart 3 side-by-side on wide screens */}
          <div className="sa-two-col">
            <HallMixChart
              juniorName={juniorName}
              teensName={teensName}
              date={date}
              lastWeekDate={lastWeekDate}
              lastYearDate={lastYearDate}
              tThis={t}
              tLast={tLast}
              tYear={tYear}
            />
            <MinistryBreakdownChart
              date={date}
              lastWeekDate={lastWeekDate}
              lastYearDate={lastYearDate}
              thisWeek={day}
              lastWeek={lastWeekRows}
              lastYear={lastYearRows}
            />
          </div>

          {/* Chart 4: Outreach & Operations Sparkline Cards */}
          <OutreachSparklines
            weeks={weeklySummaries}
            timings={allTimings}
            date={date}
            thisWeek={day}
            tThis={t}
            tLast={tLast}
            tYear={tYear}
            thisTiming={thisTiming}
          />
        </div>
      )}

      {tab === 'sections' && (
        <div role="tabpanel" id="sa-view-panel-sections" aria-labelledby="sa-view-tab-sections">
          <div className="sa-sections-grid">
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
                initialEditing={autoEdit === s.section}
                onCloseEdit={() => {
                  if (autoEdit === s.section) setAutoEdit(null);
                }}
              />
            ))}
          </div>
        </div>
      )}

      {tab === 'history' && (
        <div className="sa-insights-stack" role="tabpanel" id="sa-view-panel-history" aria-labelledby="sa-view-tab-history">
          <ServiceTimeCard date={date} today={today} initialOpen={timingOpen} onToggleOpen={setTimingOpen} />

          <Card title={`Recent services (${dates.length})`}>
            {dates.length === 0 ? (
              <div className="app-empty">
                <p className="app-empty-title">No attendance figures yet</p>
                <p className="app-empty-body">Once teams file a Sunday report, the last 12 weeks will appear here.</p>
              </div>
            ) : (
              <DataTable
                paginate={false}
                columns={[
                  { key: 'service', label: 'Service' },
                  { key: 'adults', label: 'Adults', align: 'right' },
                  { key: 'infants', label: 'Infants', align: 'right' },
                  { key: 'junior', label: juniorName, align: 'right' },
                  { key: 'teenz', label: teensName, align: 'right' },
                  { key: 'inPerson', label: 'In person', align: 'right' },
                  { key: 'online', label: 'Online', align: 'right' },
                  { key: 'guests', label: 'Guests', align: 'right' },
                  { key: 'converts', label: 'Converts', align: 'right' },
                  { key: 'cars', label: 'Cars', align: 'right' },
                ]}
                rows={dates.map((d) => {
                  const w = totals(
                    rows.filter((r) => r.service_date === d),
                    activeKeys,
                  );
                  return {
                    id: d,
                    service: (
                      <button
                        type="button"
                        className="app-link-button"
                        style={{ padding: 0, textAlign: 'left' }}
                        onClick={() => {
                          pickDate(d);
                          setTab('insights');
                        }}
                      >
                        {dateLabel(d)}
                        {d === date ? ' (viewing)' : ''}
                      </button>
                    ),
                    adults: show(w.adults),
                    infants: show(w.infants),
                    junior: show(w.juniorChurch),
                    teenz: show(w.teenzNation),
                    inPerson: <strong>{show(w.inPerson)}</strong>,
                    online: show(w.online),
                    guests: show(w.guests),
                    converts: show(w.converts),
                    cars: show(w.cars),
                  };
                })}
              />
            )}
            <p className="type-caption" style={{ margin: 0 }}>
              Select any date to inspect its breakdown and charts. A dash means a section was not entered.
            </p>
          </Card>
        </div>
      )}
    </>
  );
}

// ---------- Compact signal card with inline delta pill ----------
function SignalCard({
  label,
  value,
  delta,
  note,
}: {
  label: string;
  value: string;
  delta: { text: string; tone: 'ok' | 'danger' | 'neutral' } | null;
  note: string;
}) {
  return (
    <div className="tec-stat sa-signal-card">
      <div className="sa-signal-top">
        <span className="tec-stat-label">{label}</span>
        {delta && <Chip tone={delta.tone}>{delta.text}</Chip>}
      </div>
      <span className="tec-stat-value">{value}</span>
      <span className="tec-stat-note">{note}</span>
    </div>
  );
}

// ---------- Chart 1: Interactive 12-Week Attendance Trend (SVG Stacked Bar + Average Line) ----------
function AttendanceTrendChart({
  juniorName,
  teensName,
  weeks,
  selectedDate,
  onSelectDate,
}: {
  juniorName: string;
  teensName: string;
  weeks: { date: string; rows: AttendanceRow[]; totals: ServiceTotals }[];
  selectedDate: string;
  onSelectDate: (iso: string) => void;
}) {
  const [includeOnline, setIncludeOnline] = useState(true);

  if (weeks.length === 0) {
    return (
      <Card title="12-week attendance trend">
        <div className="app-empty">
          <p className="app-empty-title">No trend data yet</p>
          <p className="app-empty-body">As weekly figures are recorded, your 12-week trajectory will plot here.</p>
        </div>
      </Card>
    );
  }

  const barValue = (w: (typeof weeks)[number]) => {
    const t = w.totals;
    const base = (t.adults ?? 0) + (t.infants ?? 0) + (t.juniorChurch ?? 0) + (t.teenzNation ?? 0);
    const onl = includeOnline ? (t.online ?? 0) : 0;
    return base + onl;
  };

  // Average is calculated only across complete weeks (never dragged down by half-entered weeks).
  const completeTotals = weeks
    .filter((w) => (includeOnline ? w.totals.inPerson !== null && w.totals.online !== null : w.totals.inPerson !== null))
    .map((w) => (includeOnline ? (w.totals.inPerson ?? 0) + (w.totals.online ?? 0) : (w.totals.inPerson ?? 0)));
  const avg = completeTotals.length > 0 ? Math.round(completeTotals.reduce((a, b) => a + b, 0) / completeTotals.length) : null;

  const maxVal = Math.max(10, ...weeks.map(barValue), avg ?? 0);
  const svgW = 720;
  const svgH = 228;
  const padL = 42;
  const padR = 16;
  const padT = 22;
  const padB = 38;
  const plotW = svgW - padL - padR;
  const plotH = svgH - padT - padB;
  const slotW = plotW / Math.max(weeks.length, 1);
  const barW = Math.min(36, Math.max(14, slotW * 0.56));
  const yOf = (val: number) => padT + plotH - (val / maxVal) * plotH;
  const hOf = (val: number) => (val / maxVal) * plotH;
  const ticks = [0, 0.25, 0.5, 0.75, 1].map((f) => Math.round(maxVal * f));

  return (
    <Card
      title="12-week attendance trend"
      action={
        <div className="sa-chart-controls">
          <button
            type="button"
            className="app-chip-filter"
            aria-pressed={includeOnline}
            onClick={() => setIncludeOnline(true)}
          >
            In-Church + Online
          </button>
          <button
            type="button"
            className="app-chip-filter"
            aria-pressed={!includeOnline}
            onClick={() => setIncludeOnline(false)}
          >
            In-Church only
          </button>
        </div>
      }
    >
      <div className="sa-trend-wrap">
        <svg
          className="sa-trend-svg"
          viewBox={`0 0 ${svgW} ${svgH}`}
          role="img"
          aria-label={`Attendance trend across the last ${weeks.length} services`}
        >
          <defs>
            <pattern id="sa-hatch" width="6" height="6" patternTransform="rotate(45 0 0)" patternUnits="userSpaceOnUse">
              <line x1="0" y1="0" x2="0" y2="6" stroke="var(--control-border)" strokeWidth="1.5" strokeOpacity="0.4" />
            </pattern>
          </defs>

          {/* Horizontal gridlines + Y labels */}
          {ticks.map((tk, idx) => {
            const y = yOf(tk);
            return (
              <g key={`${tk}-${idx}`}>
                <line x1={padL} x2={svgW - padR} y1={y} y2={y} className="sa-grid-line" />
                <text x={padL - 8} y={y + 4} textAnchor="end" className="sa-axis-text">
                  {tk}
                </text>
              </g>
            );
          })}

          {/* 12-week average reference line */}
          {avg !== null && (
            <g>
              <line x1={padL} x2={svgW - padR} y1={yOf(avg)} y2={yOf(avg)} className="sa-avg-line" />
              <text x={svgW - padR} y={yOf(avg) - 5} textAnchor="end" className="sa-avg-label">
                Avg {avg.toLocaleString('en-GB')}
              </text>
            </g>
          )}

          {/* Stacked bars per Sunday */}
          {weeks.map((w, i) => {
            const cx = padL + i * slotW + slotW / 2;
            const x = cx - barW / 2;
            const t = w.totals;
            const incomplete = t.inPerson === null || (includeOnline && t.online === null);
            const isSelected = w.date === selectedDate;
            const segs: { key: string; val: number; color: string }[] = [
              { key: 'adults', val: t.adults ?? 0, color: 'var(--data-1)' },
              { key: 'junior', val: t.juniorChurch ?? 0, color: 'var(--data-3)' },
              { key: 'teens', val: t.teenzNation ?? 0, color: 'var(--data-2)' },
              { key: 'infants', val: t.infants ?? 0, color: 'var(--data-4)' },
              ...(includeOnline ? [{ key: 'online', val: t.online ?? 0, color: 'var(--value-5)' }] : []),
            ];
            let cursorY = padT + plotH;
            const totalH = segs.reduce((acc, s) => acc + hOf(s.val), 0);
            const sumVal = segs.reduce((acc, s) => acc + s.val, 0);

            return (
              <g
                key={w.date}
                className={`sa-bar-group${isSelected ? ' is-selected' : ''}`}
                role="button"
                tabIndex={0}
                aria-label={`${dateLabel(w.date)}: ${incomplete ? 'incomplete sections' : sumVal.toLocaleString('en-GB')}`}
                onClick={() => onSelectDate(w.date)}
                onKeyDown={(e) => {
                  if (e.key === 'Enter' || e.key === ' ') {
                    e.preventDefault();
                    onSelectDate(w.date);
                  }
                }}
              >
                <title>
                  {`${dateLabel(w.date)} — ${incomplete ? 'Partial (' : ''}${sumVal.toLocaleString('en-GB')}${incomplete ? ' · missing sections)' : ''}`}
                </title>
                {isSelected && (
                  <rect
                    x={x - 5}
                    y={padT - 6}
                    width={barW + 10}
                    height={plotH + 10}
                    rx={8}
                    className="sa-selected-col"
                  />
                )}
                {segs.map((s) => {
                  if (s.val <= 0) return null;
                  const sh = Math.max(1.5, hOf(s.val));
                  cursorY -= sh;
                  return (
                    <rect
                      key={s.key}
                      x={x}
                      y={cursorY}
                      width={barW}
                      height={sh}
                      fill={s.color}
                      rx={2}
                      opacity={incomplete ? 0.55 : 1}
                    />
                  );
                })}
                {incomplete && (
                  <rect
                    x={x}
                    y={Math.min(padT + plotH - Math.max(totalH, 16), padT + plotH - 16)}
                    width={barW}
                    height={Math.max(totalH, 16)}
                    fill="url(#sa-hatch)"
                    stroke="var(--control-border)"
                    strokeDasharray="3 2"
                    rx={3}
                  />
                )}
                <text x={cx} y={padT + plotH - Math.max(totalH, incomplete ? 16 : 0) - 6} textAnchor="middle" className="sa-bar-val">
                  {incomplete ? `${sumVal}*` : sumVal}
                </text>
                <text x={cx} y={padT + plotH + 18} textAnchor="middle" className={`sa-axis-text${isSelected ? ' is-selected' : ''}`}>
                  {shortDate(w.date)}
                </text>
              </g>
            );
          })}
        </svg>
      </div>

      <div className="sa-legend-row">
        <ul className="app-mix-legend" aria-label="Chart key">
          <li><span className="app-mix-swatch" style={{ background: 'var(--data-1)' }} /> Adults</li>
          <li><span className="app-mix-swatch" style={{ background: 'var(--data-3)' }} /> {juniorName}</li>
          <li><span className="app-mix-swatch" style={{ background: 'var(--data-2)' }} /> {teensName}</li>
          <li><span className="app-mix-swatch" style={{ background: 'var(--data-4)' }} /> Infants</li>
          {includeOnline && <li><span className="app-mix-swatch" style={{ background: 'var(--value-5)' }} /> Online</li>}
        </ul>
        <span className="type-caption">Click any Sunday bar to inspect it. Hatched bars (*) have unentered sections.</span>
      </div>
    </Card>
  );
}

// ---------- Chart 2: Hall & Channel Mix (Single Shared Scale: This Week / Last Week / Last Year) ----------
function HallMixChart({
  juniorName,
  teensName,
  date,
  lastWeekDate,
  lastYearDate,
  tThis,
  tLast,
  tYear,
}: {
  juniorName: string;
  teensName: string;
  date: string;
  lastWeekDate: string;
  lastYearDate: string;
  tThis: ServiceTotals;
  tLast: ServiceTotals;
  tYear: ServiceTotals;
}) {
  const periods = [
    { label: 'This Week', sub: shortDate(date), t: tThis },
    { label: 'Last Week', sub: shortDate(lastWeekDate), t: tLast },
    { label: 'Same Week Last Year', sub: shortDate(lastYearDate), t: tYear },
  ];

  const rowTotal = (t: ServiceTotals) =>
    (t.adults ?? 0) + (t.juniorChurch ?? 0) + (t.teenzNation ?? 0) + (t.infants ?? 0) + (t.online ?? 0);
  const maxTotal = Math.max(1, ...periods.map((p) => rowTotal(p.t)));

  return (
    <Card title="Hall & channel mix">
      <p className="type-caption" style={{ margin: 0 }}>
        One shared scale across all three periods — compare total volume and ministry share at a glance.
      </p>

      <div className="sa-mix-list">
        {periods.map((p) => {
          const sum = rowTotal(p.t);
          const hasAny = p.t.adults !== null || p.t.juniorChurch !== null || p.t.teenzNation !== null || p.t.online !== null;
          const partial = p.t.inPerson === null || p.t.online === null;
          const segs = [
            { label: 'Adults', val: p.t.adults ?? 0, color: 'var(--data-1)' },
            { label: juniorName, val: p.t.juniorChurch ?? 0, color: 'var(--data-3)' },
            { label: teensName, val: p.t.teenzNation ?? 0, color: 'var(--data-2)' },
            { label: 'Infants', val: p.t.infants ?? 0, color: 'var(--data-4)' },
            { label: 'Online', val: p.t.online ?? 0, color: 'var(--value-5)' },
          ];

          return (
            <div key={p.label} className="sa-mix-period">
              <div className="sa-mix-head">
                <span>
                  <strong>{p.label}</strong>
                  <span className="type-caption"> · {p.sub}</span>
                </span>
                <span className="sa-mix-total">
                  {hasAny ? (
                    <>
                      <strong>{sum.toLocaleString('en-GB')}</strong>
                      {partial && <span className="type-caption"> (partial)</span>}
                    </>
                  ) : (
                    <span className="type-caption">Not entered</span>
                  )}
                </span>
              </div>

              {hasAny ? (
                <div className="sa-mix-track" role="img" aria-label={`${p.label}: ${segs.filter((s) => s.val > 0).map((s) => `${s.label} ${s.val}`).join(', ')}`}>
                  <div className="sa-mix-fill-wrap" style={{ width: `${Math.max(4, Math.round((sum / maxTotal) * 100))}%` }}>
                    {segs.map((s) =>
                      s.val > 0 ? (
                        <span
                          key={s.label}
                          title={`${s.label}: ${s.val.toLocaleString('en-GB')}`}
                          style={{ width: `${(s.val / sum) * 100}%`, background: s.color }}
                        />
                      ) : null,
                    )}
                  </div>
                </div>
              ) : (
                <div className="sa-mix-empty">No figures recorded for this date</div>
              )}

              {hasAny && (
                <div className="sa-mix-sub">
                  {segs
                    .filter((s) => s.val > 0)
                    .map((s) => `${s.label} ${s.val}`)
                    .join(' · ')}
                </div>
              )}
            </div>
          );
        })}
      </div>
    </Card>
  );
}

// ---------- Chart 3: Ministry Breakdown — Paired Demographic Comparison ----------
function MinistryBreakdownChart({
  date,
  lastWeekDate,
  lastYearDate,
  thisWeek,
  lastWeek,
  lastYear,
}: {
  date: string;
  lastWeekDate: string;
  lastYearDate: string;
  thisWeek: AttendanceRow[];
  lastWeek: AttendanceRow[];
  lastYear: AttendanceRow[];
}) {
  const [ministry, setMinistry] = useState<MinistryTab>('adults');

  const sectionKey: Section =
    ministry === 'adults'
      ? 'service_experience'
      : ministry === 'junior'
        ? 'junior_church'
        : ministry === 'teens'
          ? 'teenz_nation'
          : 'communications';

  const rThis = sec(thisWeek, sectionKey);
  const rLast = sec(lastWeek, sectionKey);
  const rYear = sec(lastYear, sectionKey);

  const metrics: { label: string; now: number | null; prev: number | null; year: number | null }[] =
    ministry === 'adults'
      ? [
          { label: 'Men', now: rThis?.males ?? null, prev: rLast?.males ?? null, year: rYear?.males ?? null },
          { label: 'Women', now: rThis?.females ?? null, prev: rLast?.females ?? null, year: rYear?.females ?? null },
          { label: 'Infants', now: rThis?.infants ?? null, prev: rLast?.infants ?? null, year: rYear?.infants ?? null },
        ]
      : ministry === 'online'
        ? [
            { label: 'YouTube Live', now: rThis ? (rThis.youtube_viewers ?? 0) : null, prev: rLast ? (rLast.youtube_viewers ?? 0) : null, year: rYear ? (rYear.youtube_viewers ?? 0) : null },
            { label: 'Instagram Live', now: rThis ? (rThis.instagram_viewers ?? 0) : null, prev: rLast ? (rLast.instagram_viewers ?? 0) : null, year: rYear ? (rYear.instagram_viewers ?? 0) : null },
            {
              label: rThis?.other_channel || rLast?.other_channel || 'Other channel',
              now: rThis ? (rThis.other_viewers ?? 0) : null,
              prev: rLast ? (rLast.other_viewers ?? 0) : null,
              year: rYear ? (rYear.other_viewers ?? 0) : null,
            },
          ]
        : [
            { label: 'Boys', now: rThis?.males ?? null, prev: rLast?.males ?? null, year: rYear?.males ?? null },
            { label: 'Girls', now: rThis?.females ?? null, prev: rLast?.females ?? null, year: rYear?.females ?? null },
            { label: 'Male teachers', now: rThis?.male_teachers ?? null, prev: rLast?.male_teachers ?? null, year: rYear?.male_teachers ?? null },
            { label: 'Female teachers', now: rThis?.female_teachers ?? null, prev: rLast?.female_teachers ?? null, year: rYear?.female_teachers ?? null },
          ];

  // Actionable safeguarding/staffing ratio for Junior Church & Teenz Nation.
  const kids = rThis ? (rThis.males ?? 0) + (rThis.females ?? 0) : null;
  const teachers = rThis ? (rThis.male_teachers ?? 0) + (rThis.female_teachers ?? 0) : null;
  const ratio =
    (ministry === 'junior' || ministry === 'teens') && kids !== null && teachers !== null && teachers > 0
      ? `1 : ${(kids / teachers).toFixed(1)}`
      : null;

  const maxVal = Math.max(
    1,
    ...metrics.flatMap((m) => [m.now ?? 0, m.prev ?? 0, m.year ?? 0]),
  );

  const ministryTabs: TabItem<MinistryTab>[] = [
    { id: 'adults', label: 'Adults' },
    { id: 'junior', label: 'Junior' },
    { id: 'teens', label: 'Teens' },
    { id: 'online', label: 'Online' },
  ];

  return (
    <Card
      title="Ministry breakdown"
      action={ratio ? <Chip tone="info">{`Teacher ratio ${ratio}`}</Chip> : undefined}
    >
      <Tabs label="Ministry breakdown" items={ministryTabs} value={ministry} onChange={setMinistry} idPrefix="sa-min" />

      <div className="sa-paired-list">
        {metrics.map((m) => {
          const delta = formatDelta(m.now, m.prev);
          const bars: { key: string; period: string; val: number | null; cls: string }[] = [
            { key: 'now', period: `This wk (${shortDate(date)})`, val: m.now, cls: 'is-now' },
            { key: 'prev', period: `Last wk (${shortDate(lastWeekDate)})`, val: m.prev, cls: 'is-prev' },
            { key: 'year', period: `Last yr (${shortDate(lastYearDate)})`, val: m.year, cls: 'is-year' },
          ];
          return (
            <div key={m.label} className="sa-paired-group">
              <div className="sa-paired-head">
                <strong>{m.label}</strong>
                {delta && <Chip tone={delta.tone}>{delta.text}</Chip>}
              </div>
              {bars.map((b) => (
                <div key={b.key} className="sa-paired-row">
                  <span className="sa-paired-lbl">{b.period}</span>
                  <div className="sa-paired-track" aria-hidden="true">
                    {b.val !== null ? (
                      <div
                        className={`sa-paired-fill ${b.cls}`}
                        style={{ width: `${b.val > 0 ? Math.max(3, Math.round((b.val / maxVal) * 100)) : 0}%` }}
                      />
                    ) : (
                      <div className="sa-paired-missing" />
                    )}
                  </div>
                  <span className="sa-paired-val">{show(b.val)}</span>
                </div>
              ))}
            </div>
          );
        })}
      </div>
    </Card>
  );
}

// ---------- Chart 4: Outreach & Operations Sparkline Cards ----------
function OutreachSparklines({
  weeks,
  timings,
  date,
  thisWeek,
  tThis,
  tLast,
  tYear,
  thisTiming,
}: {
  weeks: { date: string; rows: AttendanceRow[]; totals: ServiceTotals }[];
  timings: TimingWeek[];
  date: string;
  thisWeek: AttendanceRow[];
  tThis: ServiceTotals;
  tLast: ServiceTotals;
  tYear: ServiceTotals;
  thisTiming: TimingWeek | null;
}) {
  const guestsRow = sec(thisWeek, 'assimilation');
  const convertsRow = sec(thisWeek, 'new_believers');
  const timingSeries = [...timings].slice(0, 12).reverse().map((w) => ({ date: w.service_date, value: w.minutes as number | null }));

  return (
    <div className="sa-spark-grid">
      <SparkCard
        title="Guests"
        value={show(tThis.guests)}
        wow={formatDelta(tThis.guests, tLast.guests)}
        yoy={formatDelta(tThis.guests, tYear.guests)}
        points={weeks.map((w) => ({ date: w.date, value: w.totals.guests }))}
        selectedDate={date}
        split={
          guestsRow
            ? { leftLabel: 'Men', leftVal: guestsRow.males ?? 0, rightLabel: 'Women', rightVal: guestsRow.females ?? 0 }
            : undefined
        }
      />
      <SparkCard
        title="Converts"
        value={show(tThis.converts)}
        wow={formatDelta(tThis.converts, tLast.converts)}
        yoy={formatDelta(tThis.converts, tYear.converts)}
        points={weeks.map((w) => ({ date: w.date, value: w.totals.converts }))}
        selectedDate={date}
        split={
          convertsRow
            ? { leftLabel: 'Men', leftVal: convertsRow.males ?? 0, rightLabel: 'Women', rightVal: convertsRow.females ?? 0 }
            : undefined
        }
      />
      <SparkCard
        title="Cars"
        value={show(tThis.cars)}
        wow={formatDelta(tThis.cars, tLast.cars)}
        yoy={formatDelta(tThis.cars, tYear.cars)}
        points={weeks.map((w) => ({ date: w.date, value: w.totals.cars }))}
        selectedDate={date}
        footnote={
          tThis.cars && tThis.cars > 0 && tThis.inPerson !== null
            ? `Approx. ${(tThis.inPerson / tThis.cars).toFixed(1)} in-person attendees per car`
            : 'Car park count'
        }
      />
      <SparkCard
        title="Service duration"
        value={thisTiming ? hoursMinutes(thisTiming.minutes) : '—'}
        wow={
          thisTiming && thisTiming.change !== null
            ? {
                text: changeWords(thisTiming.change),
                tone: thisTiming.verdict === 'improved' ? 'ok' : thisTiming.verdict === 'poorer' ? 'danger' : 'neutral',
              }
            : null
        }
        yoy={null}
        points={timingSeries}
        selectedDate={date}
        footnote={
          thisTiming
            ? `${thisTiming.actual_start.slice(0, 5)} – ${thisTiming.actual_end.slice(0, 5)}`
            : 'Recorded by Operations Lead'
        }
      />
    </div>
  );
}

function SparkCard({
  title,
  value,
  wow,
  yoy,
  points,
  selectedDate,
  split,
  footnote,
}: {
  title: string;
  value: string;
  wow: { text: string; tone: 'ok' | 'danger' | 'neutral' } | null;
  yoy: { text: string; tone: 'ok' | 'danger' | 'neutral' } | null;
  points: { date: string; value: number | null }[];
  selectedDate: string;
  split?: { leftLabel: string; leftVal: number; rightLabel: string; rightVal: number };
  footnote?: string;
}) {
  const valid = points.filter((p): p is { date: string; value: number } => p.value !== null);
  const w = 220;
  const h = 44;
  const pad = 6;
  const max = Math.max(1, ...valid.map((p) => p.value));
  const min = Math.min(0, ...valid.map((p) => p.value));
  const span = Math.max(1, max - min);
  const coords = points.map((p, i) => {
    const x = points.length > 1 ? pad + (i / (points.length - 1)) * (w - pad * 2) : w / 2;
    const y = p.value === null ? null : pad + (1 - (p.value - min) / span) * (h - pad * 2);
    return { ...p, x, y };
  });

  // Build SVG path segments skipping null gaps (never plotting unentered weeks as 0).
  const pathParts: string[] = [];
  let penDown = false;
  for (const c of coords) {
    if (c.y === null) {
      penDown = false;
    } else {
      pathParts.push(`${penDown ? 'L' : 'M'}${c.x.toFixed(1)},${c.y.toFixed(1)}`);
      penDown = true;
    }
  }

  const splitSum = split ? split.leftVal + split.rightVal : 0;

  return (
    <Card className="sa-spark-card">
      <div className="sa-spark-head">
        <span className="tec-stat-label">{title}</span>
        {wow && <Chip tone={wow.tone}>{wow.text}</Chip>}
      </div>
      <div className="sa-spark-val-row">
        <strong className="sa-spark-val">{value}</strong>
        {yoy && <span className="type-caption">YoY {yoy.text}</span>}
      </div>

      <svg className="sa-spark-svg" viewBox={`0 0 ${w} ${h}`} aria-hidden="true">
        {pathParts.length > 0 ? (
          <>
            <path d={pathParts.join(' ')} fill="none" stroke="var(--link)" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
            {coords.map((c) =>
              c.y !== null ? (
                <circle
                  key={c.date}
                  cx={c.x}
                  cy={c.y}
                  r={c.date === selectedDate ? 4 : 2}
                  fill={c.date === selectedDate ? 'var(--lime)' : 'var(--link)'}
                  stroke={c.date === selectedDate ? 'var(--navy)' : 'none'}
                  strokeWidth={c.date === selectedDate ? 1.5 : 0}
                />
              ) : null,
            )}
          </>
        ) : (
          <line x1={pad} x2={w - pad} y1={h / 2} y2={h / 2} stroke="var(--line)" strokeDasharray="3 3" />
        )}
      </svg>

      {split && (
        <div className="sa-split">
          <div className="sa-split-bar" aria-hidden="true">
            {splitSum > 0 ? (
              <>
                <span style={{ width: `${(split.leftVal / splitSum) * 100}%`, background: 'var(--data-1)' }} />
                <span style={{ width: `${(split.rightVal / splitSum) * 100}%`, background: 'var(--value-4)' }} />
              </>
            ) : (
              <span style={{ width: '100%', background: 'var(--neutral-soft)' }} />
            )}
          </div>
          <span className="type-caption">
            {split.leftLabel} {split.leftVal} · {split.rightLabel} {split.rightVal}
          </span>
        </div>
      )}
      {footnote && <span className="type-caption">{footnote}</span>}
    </Card>
  );
}

// ---------- Section card: figures + inline entry/correction form ----------
function SectionCard({
  section,
  row,
  date,
  today,
  team,
  mayFill,
  initialEditing,
  onCloseEdit,
}: {
  section: SectionRow;
  row: AttendanceRow | undefined;
  date: string;
  today: string;
  team: string | null;
  mayFill: boolean;
  initialEditing?: boolean;
  onCloseEdit?: () => void;
}) {
  const [editing, setEditing] = useState(!!initialEditing && mayFill);
  const late = daysSince(date, today) > 7;
  const entered = !!row;

  const done = () => {
    setEditing(false);
    onCloseEdit?.();
  };

  return (
    <Card
      title={section.name}
      action={
        entered ? (
          <Chip tone="ok">Entered</Chip>
        ) : (
          <Chip tone={late ? 'warn' : 'neutral'}>{late ? 'Not entered' : 'Open'}</Chip>
        )
      }
    >
      <p className="type-caption" style={{ margin: 0 }}>
        {team ? `Filled by ${team}` : 'No team linked yet (Admin › Reference forms › Service report sections)'}
      </p>
      {editing && mayFill ? (
        <SectionForm section={section.section} row={row} date={date} onDone={done} />
      ) : entered ? (
        <Figures section={section.section} row={row!} />
      ) : (
        <p className="type-caption" style={{ margin: 0 }}>
          No counts recorded for {shortDate(date)} yet.
        </p>
      )}
      {mayFill && !editing && (
        <div className="tec-row" style={{ padding: 0, marginTop: 'auto' }}>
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
    <dl className="app-focus-counts">
      {items.map(([label, v]) => (
        <div key={label}>
          <dt>{label}</dt>
          <dd>{typeof v === 'number' ? v.toLocaleString('en-GB') : v}</dd>
        </div>
      ))}
    </dl>
  );
}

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
        ? await supabase.from('service_attendance').update(built).eq('id', row.id).select('id').single()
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
        <div className="tec-fields app-grid-2">
          {SECTION_FIGURES[section].map((f) => field(f.key, f.label))}
        </div>
      )}
      {problem && <Notice tone="danger">{problem}</Notice>}
      <div className="tec-row" style={{ padding: 0 }}>
        <Button type="submit" size="sm" variant="primary" disabled={save.isPending}>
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
function ServiceTimeCard({
  date,
  today,
  initialOpen,
  onToggleOpen,
}: {
  date: string;
  today: string;
  initialOpen?: boolean;
  onToggleOpen?: (open: boolean) => void;
}) {
  const me = useMe();
  const isOps = hasRole(me.data, 'operations_lead');
  const timings = useServiceTimings();
  const save = useSaveTiming();
  const weeks = timingWeeks(timings.data ?? []);
  const week = weeks.find((w) => w.service_date === date);
  const [edit, setEdit] = useState(!!initialOpen && isOps && date <= today);
  const [start, setStart] = useState(week?.actual_start.slice(0, 5) ?? '10:30');
  const [end, setEnd] = useState(week?.actual_end.slice(0, 5) ?? '');

  const open = () => {
    setStart(week?.actual_start.slice(0, 5) ?? '10:30');
    setEnd(week?.actual_end.slice(0, 5) ?? '');
    setEdit(true);
    onToggleOpen?.(true);
  };
  const close = () => {
    setEdit(false);
    onToggleOpen?.(false);
  };
  const tone = (v: string | null) => (v === 'improved' ? 'ok' : v === 'poorer' ? 'warn' : 'neutral');
  const verdictWord = (v: string | null) => (v === 'improved' ? 'Improved' : v === 'poorer' ? 'Poorer' : 'Same');

  return (
    <Card
      className="app-bounded"
      title={`Service time · ${shortDate(date)}`}
      action={
        <div className="tec-row" style={{ padding: 0 }}>
          {week?.verdict && <Chip tone={tone(week.verdict)}>{verdictWord(week.verdict)}</Chip>}
          {isOps && date <= today && !edit && (
            <Button size="sm" variant="secondary" icon="clock" onClick={open}>
              {week ? 'Correct times' : 'Record start & end'}
            </Button>
          )}
        </div>
      }
    >
      {timings.isError && <Notice tone="danger">{friendlyError(timings.error)}</Notice>}
      {week ? (
        <div className="tec-stats sa-time-stats">
          <div className="tec-stat">
            <span className="tec-stat-label">Started</span>
            <span className="tec-stat-value">{week.actual_start.slice(0, 5)}</span>
          </div>
          <div className="tec-stat">
            <span className="tec-stat-label">Ended</span>
            <span className="tec-stat-value">{week.actual_end.slice(0, 5)}</span>
          </div>
          <div className="tec-stat tec-stat-brand">
            <span className="tec-stat-label">Overall</span>
            <span className="tec-stat-value">{hoursMinutes(week.minutes)}</span>
            <span className="tec-stat-note">
              {week.change === null ? 'first Sunday recorded' : `${changeWords(week.change)} than the Sunday before`}
            </span>
          </div>
        </div>
      ) : (
        <p className="type-caption" style={{ margin: 0 }}>
          <Icon name="clock" size={14} />{' '}
          {isOps ? 'Not recorded yet for this Sunday.' : 'The Operations Lead has not recorded the times for this Sunday yet.'}
        </p>
      )}
      {edit && (
        <form
          className="app-form"
          onSubmit={(e) => {
            e.preventDefault();
            save.mutate({ date, start, end }, { onSuccess: close });
          }}
        >
          <div className="tec-fields app-grid-2">
            <TextField id="st-start" label="Actual start" type="time" required value={start} onChange={(e) => setStart(e.target.value)} />
            <TextField id="st-end" label="Actual end" type="time" required value={end} onChange={(e) => setEnd(e.target.value)} />
          </div>
          {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
          <div className="tec-row" style={{ padding: 0 }}>
            <Button type="submit" size="sm" variant="primary" disabled={!start || !end || save.isPending}>
              Save times
            </Button>
            <Button type="button" size="sm" variant="quiet" onClick={close}>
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
