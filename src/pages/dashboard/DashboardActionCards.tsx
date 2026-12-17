// -------------------------------------------------------------------------------------
// Two Church Dashboard cards, redesigned 17 Dec 2026 (Paul: "Outstanding project inputs and
// Shortfalls"). The old versions wrapped long sentences over three lines, repeated an
// "Overdue" chip on every row, and spelled out "Jan, Feb, Mar ..." for each unit.
//
// - Outstanding project inputs: one row per input, the input's title on one line, then
//   project, who owes it and the date as a quieter second line; one chip says how late.
// - Shortfalls: one row per unit with a 12-month heat strip (short, tight, covered) and how
//   many months are short, so a whole year reads at a glance. Same data, same audiences:
//   the capacity calendar's figures (public.capacity_calendar, R04) and v_project_inputs (RLS).
// Both keep the bounded-card rule: four rows, "Showing 4 of N", a link or "Show all".
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { dueWords, shortfallStrips, useCapacity, useOutstandingInputs, type MonthState } from '../../data/dashboards';
import { shortDate } from '../../data/sundays';
import { BoundedList } from '../../components/BoundedList';
import { LoadingState } from '../../components/LoadingState';

const { Card, Notice, Chip } = TEC;

// Month initials for the strip's header, and full names for screen readers and hover.
const MONTH_INITIALS = ['J', 'F', 'M', 'A', 'M', 'J', 'J', 'A', 'S', 'O', 'N', 'D'] as const;
const MONTH_NAMES = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'] as const;

// Words for one heat cell, used as its hover title (spare is rounded to one place, as on the calendar).
function cellWords(month: number, state: MonthState, spare: number | null) {
  const name = MONTH_NAMES[month];
  if (state === 'none' || spare === null) return `${name}: no figures`;
  const v = Math.round(Math.abs(spare) * 10) / 10;
  if (state === 'short') return `${name}: short by ${v}`;
  return `${name}: ${v} spare`;
}

// What a screen reader hears for one strip: the months short and, if any, the months tight,
// so nothing the colours show is left out (security review 87).
function stripWords(months: { state: MonthState }[]) {
  const named = (state: MonthState) => months.map((c, i) => (c.state === state ? MONTH_NAMES[i] : null)).filter(Boolean).join(', ');
  const tight = named('tight');
  return `Short in ${named('short')}.${tight ? ` Tight in ${tight}.` : ''}`;
}

// "All year", "3 months", "1 month": how often a unit is short.
const monthsWords = (n: number) => (n === 12 ? 'All year' : `${n} month${n === 1 ? '' : 's'}`);

// The one chip on an input row. The database's status decides late or not; the date only
// adds how late ("14 days late") or how soon ("Due in 3 days").
function chipText(late: boolean, due: { text: string; late: boolean } | null) {
  if (late) return due?.late ? due.text : 'Overdue';
  return due && !due.late ? due.text : 'Requested';
}

export function OutstandingInputsCard({ enabled, overdue }: { enabled: boolean; overdue: number }) {
  const inputs = useOutstandingInputs(enabled);
  // Read once per visit (render must not read the clock directly), as an ISO date in local time.
  const [today] = useState(() => {
    const d = new Date();
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  });
  // Overdue inputs first, then by due date (the oldest owed is the one to chase).
  const rows = [...(inputs.data ?? [])].sort(
    (a, b) => Number(b.display_status === 'overdue') - Number(a.display_status === 'overdue') || (a.due_on ?? '').localeCompare(b.due_on ?? ''),
  );
  return (
    <Card className="app-bounded" title="Outstanding project inputs" action={overdue ? <Chip tone="danger">{`${overdue} overdue`}</Chip> : undefined}>
      {inputs.isPending && <LoadingState />}
      {inputs.error && <Notice tone="danger">{friendlyError(inputs.error)}</Notice>}
      {inputs.data && inputs.data.length === 0 && <p style={{ margin: 0 }}>Nothing outstanding.</p>}
      {rows.length > 0 && (
        <BoundedList
          label="Outstanding project inputs"
          className="app-due-rows"
          items={rows}
          keyOf={(i) => i.id!}
          render={(i) => {
            // An input without a due date can't be late; the database's status still wins.
            const due = i.due_on ? dueWords(i.due_on, today) : null;
            const late = i.display_status === 'overdue';
            return (
              <>
                <span className="app-due-main">
                  {/* Long titles stop at one line; the whole title shows on hover and to screen readers. */}
                  <span className="app-due-title" title={i.title ?? undefined}>
                    {i.title}
                  </span>
                  <span className="type-caption app-due-meta">
                    {/* Security review 87: never build "/projects/null"; the id is encoded so a
                        stray value can only ever name a project path, never another route. */}
                    {i.project_id ? <Link to={`/projects/${encodeURIComponent(i.project_id)}`}>{i.project}</Link> : i.project}
                    {` · ${i.owedBy}`}
                    {i.due_on ? ` · ${shortDate(i.due_on)}` : ''}
                  </span>
                </span>
                <Chip tone={late ? 'danger' : 'neutral'}>{chipText(late, due)}</Chip>
              </>
            );
          }}
        />
      )}
    </Card>
  );
}

export function YearShortfallsCard({ year, enabled }: { year: number; enabled: boolean }) {
  const capacity = useCapacity(year, enabled);
  const strips = shortfallStrips(capacity.data ?? []);
  return (
    <Card
      className="app-bounded app-heat-card"
      title={`${year} shortfalls`}
      action={strips.length ? <Chip tone="warn">{`${strips.length} unit${strips.length === 1 ? '' : 's'} short`}</Chip> : undefined}
    >
      {capacity.isPending && <LoadingState />}
      {capacity.error && <Notice tone="danger">{friendlyError(capacity.error)}</Notice>}
      {capacity.data && strips.length === 0 && <p style={{ margin: 0 }}>No unit is short in any month of {year} on current plans.</p>}
      {strips.length > 0 && (
        <>
          {/* Key and month initials share the rows' grid, so each letter sits over its column. */}
          <div className="app-heat-row app-heat-head" aria-hidden="true">
            <span className="app-heat-key type-caption">
              <i className="app-heat-cell is-short" /> Short <i className="app-heat-cell is-tight" /> Tight
            </span>
            <span className="app-heat-cells">
              {MONTH_INITIALS.map((m, i) => (
                <span key={i} className="app-heat-month">
                  {m}
                </span>
              ))}
            </span>
            <span />
          </div>
          <BoundedList
            label={`Units short in ${year}`}
            className="app-heat-rows"
            items={strips}
            keyOf={(s) => s.id}
            to="/capacity"
            linkLabel="Capacity calendar"
            render={(s) => (
              <span className="app-heat-row">
                <span className="app-heat-unit" title={s.unit}>
                  {s.unit}
                </span>
                {/* Colour is never the only signal: the cells are hidden from screen readers,
                    which hear the months named instead, and the count is in words. */}
                <span className="app-heat-cells" aria-hidden="true">
                  {s.months.map((c, i) => (
                    <i key={i} className={`app-heat-cell is-${c.state}`} title={cellWords(i, c.state, c.spare)} />
                  ))}
                </span>
                {/* Security review 87: tight months are shown in colour, so they are read out too. */}
                <span className="app-visually-hidden">{stripWords(s.months)}</span>
                <span className="app-heat-count">{monthsWords(s.shortMonths)}</span>
              </span>
            )}
          />
        </>
      )}
    </Card>
  );
}
