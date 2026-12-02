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
import { useState } from 'react';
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
  useReportSections,
  type AttendanceRow,
  type Figure,
  type Section,
  type SectionRow,
} from '../../data/serviceAttendance';
import { LoadingState } from '../../components/LoadingState';

type FiguresPatch = Database['public']['Tables']['service_attendance']['Update'];

const { SectionHeading, Card, Button, TextField, Notice, Chip, StatTile, Checkbox } = TEC;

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

  if (sections.isLoading || figures.isLoading) return <LoadingState />;
  const all = sections.data ?? [];
  const active = all.filter((s) => s.is_active);
  const activeKeys = active.map((s) => s.section);
  const rows = figures.data ?? [];
  const day = rows.filter((r) => r.service_date === date);
  const t = totals(day, activeKeys);
  const unitName = (id: string | null) => (id ? byId(units.data).get(id)?.name ?? 'A team' : null);

  // The last twelve services that have any figures, newest first.
  const dates = [...new Set(rows.map((r) => r.service_date))].sort().reverse().slice(0, 12);
  // SECURITY REVIEW 44 O03: a switched-off section that was filled for this date is still shown
  // (read only: canFill refuses a switched-off section), so its figures never vanish from view.
  const shown = all.filter((s) => s.is_active || day.some((r) => r.section === s.section));

  return (
    <>
      <SectionHeading eyebrow="Sundays and events" title="Service attendance" rule>
        The weekly attendance report. Each team fills its own section within a week of the service; every leader can read
        the figures. Counts only, never names.
      </SectionHeading>

      <Card title="Service">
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
        <div className="tec-stats app-attendance-stats">
          <StatTile label="In person" value={show(t.inPerson)} note="Adults, infants, Junior Church, Teenz Nation" tone="brand" />
          <StatTile label="Online" value={show(t.online)} note="Viewers on live channels" />
          <StatTile label="Guests" value={show(t.guests)} />
          <StatTile label="Converts" value={show(t.converts)} />
          <StatTile label="Cars" value={show(t.cars)} />
        </div>
        {t.missing.length > 0 && (
          <p className="type-caption" style={{ margin: 0 }}>
            Not entered yet: {active.filter((s) => t.missing.includes(s.section)).map((s) => s.name).join(', ')}. Guests and
            converts are among the adults, so they are not added again.
          </p>
        )}
      </Card>

      <div className="app-card-grid">
        {shown.map((s) => (
          <SectionCard
            // SECURITY REVIEW 44 O05: keyed by date too, so an open form never carries one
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
