// -------------------------------------------------------------------------------------
// The quarterly Maturity report (migration 35, decision of 25 Nov 2026): how the G-Squad is
// growing, in counts only, never names. Leadership stages and moves, the discipleship pathway
// (Encounter to Sending) and moves on it, courses completed, baptisms, settling in, mentoring
// and one-to-ones, maturity habits and team engagement (migration 36). Any of the last four quarters; printable for the leadership meeting.
// Read by the roles that read the monthly report (the database checks in maturity_report).
// -------------------------------------------------------------------------------------
import { useState, type CSSProperties } from 'react';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { todayIso } from '../../data/sundays';
import { hasRole, useMe } from '../../auth/useMe';
import { previousQuarter, quarterName, quarterOf } from '../../data/focus';
import { mentorKind } from '../../data/growth';
import { MATURITY_READERS, useMaturityReport, type MaturityReport as Report } from '../../data/maturity';
import { LoadingState } from '../../components/LoadingState';

const { SectionHeading, Card, Notice, Button, SelectField } = TEC;

export function MaturityReport() {
  const me = useMe();
  const allowed = hasRole(me.data, ...MATURITY_READERS);
  const [thisQ] = useState(() => quarterOf(todayIso()));
  // This quarter and the three before it.
  const quarters = [thisQ];
  for (let i = 0; i < 3; i++) quarters.push(previousQuarter(quarters[quarters.length - 1]));
  const [q, setQ] = useState(thisQ);
  const report = useMaturityReport(q, allowed);
  const before = useMaturityReport(previousQuarter(q), allowed);

  if (me.isPending) return <LoadingState />;
  return (
    <>
      <SectionHeading eyebrow="Maturity" title="Quarterly Maturity report" rule>
        How the G-Squad is growing as disciples and leaders. Counts only, never names; people are never scored.
      </SectionHeading>
      {!allowed ? (
        <Notice tone="info">The Maturity report is for the Coordinator, Resident Pastor, Purpose Heads, Operations Lead and Pastoral Lead.</Notice>
      ) : (
        <>
          <div className="tec-row app-no-print" style={{ padding: 0, alignItems: 'flex-end' }}>
            <SelectField
              id="maturity-quarter"
              label="Quarter"
              value={q}
              onChange={(e) => setQ(e.target.value)}
              options={quarters.map((x, i) => ({
                value: x,
                label: `${quarterName(x)}${i === 0 ? ' (this quarter)' : ''}`,
              }))}
            />
            <Button variant="secondary" onClick={() => window.print()}>
              Print
            </Button>
          </div>
          {report.error && <Notice tone="danger">{friendlyError(report.error)}</Notice>}
          {report.isPending && <LoadingState />}
          {report.data && <Body r={report.data} prev={before.data} />}
        </>
      )}
    </>
  );
}

// "+2 on last quarter", for figures that are counted within a quarter.
function Change({ now, prev }: { now: number; prev: number | undefined }) {
  if (prev === undefined) return null;
  const d = now - prev;
  return <span className="type-caption"> ({d === 0 ? 'same as' : d > 0 ? `+${d} on` : `${d} on`} the quarter before)</span>;
}

function Row({ label, value, prev }: { label: string; value: number | string; prev?: number }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>
        {value}
        {typeof value === 'number' && <Change now={value} prev={prev} />}
      </dd>
    </div>
  );
}

// One animated bar per stage: label | bar | count.
// Uses .app-hbar instead of a table so bars animate on mount (grow keyframe in app.css).
// Counts only — same data as the old table, never member names.
function StageBars({ rows, total, caption }: { rows: Array<{ stage: string; members: number }>; total: number; caption: string }) {
  return (
    <>
      <p className="type-caption" style={{ margin: 0 }}>
        {caption}
      </p>
      <div className="app-hbar" role="img" aria-label={caption}>
        {rows.map((r) => {
          const pct = total > 0 ? Math.round((r.members / total) * 100) : 0;
          return (
            <div key={r.stage} className="app-hbar-row">
              <span className="app-hbar-label">{r.stage}</span>
              <div className="app-hbar-track" aria-hidden="true">
                <div
                  className="app-hbar-fill"
                  style={{ '--w': `${pct}%` } as unknown as CSSProperties}
                />
              </div>
              <span className="app-hbar-val">{r.members}</span>
            </div>
          );
        })}
      </div>
    </>
  );
}

function Body({ r, prev }: { r: Report; prev: Report | undefined }) {
  const withLeadStage = r.leadership.stages.reduce((n, s) => n + s.members, 0);
  const withPathway = r.pathway.stages.reduce((n, s) => n + s.members, 0);
  const discipleship = r.courses.filter((c) => c.kind === 'discipleship');
  const leadership = r.courses.filter((c) => c.kind === 'leadership');
  const prevCourse = (name: string) => prev?.courses.find((c) => c.course === name)?.completed;
  const prevPair = (kind: string) => prev?.pairings.find((p) => p.kind === kind);
  return (
    <div className="app-maturity">
      <p className="type-caption" style={{ margin: 0 }}>
        {quarterName(r.quarter_start)}: {r.members} active G-Squad {r.members === 1 ? 'member' : 'members'}. Stage counts are where members stand at the end of the quarter.
      </p>

      <Card title="Discipleship pathway">
        <StageBars rows={r.pathway.stages} total={withPathway} caption={`Members by pathway stage (${withPathway} with a stage recorded)`} />
        {/* app-chart-counts adds a top border separating the bar chart from the movement counts. */}
        <dl className="app-focus-counts app-chart-counts">
          <Row label="Moved on to a later stage this quarter" value={r.pathway.moved_on} prev={prev?.pathway.moved_on} />
          <Row label="First stage recorded this quarter" value={r.pathway.first_recorded} prev={prev?.pathway.first_recorded} />
          <Row label="No stage recorded yet" value={r.pathway.not_recorded} />
        </dl>
      </Card>

      {/* Migration 36: attending prayer, Bible study and discipleship events as a maturity habit. */}
      <Card title="Maturity habits">
        <dl className="app-focus-counts">
          <Row label="Members who attended prayer, Bible study or discipleship" value={r.habits.members_attending} prev={prev?.habits.members_attending} />
          <Row label="Members who attended three or more" value={r.habits.members_attending_3_plus} prev={prev?.habits.members_attending_3_plus} />
          <Row label="Attendances in all" value={r.habits.attendances} prev={prev?.habits.attendances} />
          <Row label="Maturity events with check-ins" value={r.habits.maturity_events} prev={prev?.habits.maturity_events} />
        </dl>
        <p className="type-caption" style={{ margin: 0 }}>
          Prayer itself can't be counted; attending prayer and Bible study events can. Facts, never a score for anyone.
        </p>
      </Card>

      <Card title="Leadership development">
        <StageBars rows={r.leadership.stages} total={withLeadStage} caption={`Members by leadership stage (${withLeadStage} with a stage)`} />
        {/* app-chart-counts adds a top border separating the bar chart from the movement counts. */}
        <dl className="app-focus-counts app-chart-counts">
          <Row label="Moves to a later leadership stage" value={r.leadership.moves_up} prev={prev?.leadership.moves_up} />
          <Row label="Members who moved up" value={r.leadership.members_moved_up} prev={prev?.leadership.members_moved_up} />
          <Row label="Leadership training completed" value={r.leadership.leadership_courses} prev={prev?.leadership.leadership_courses} />
          <Row label="Members with no leadership stage" value={r.leadership.no_stage} />
        </dl>
      </Card>

      <Card title="Courses and baptisms">
        <dl className="app-focus-counts">
          {discipleship.map((c) => (
            <Row key={c.course} label={c.course} value={c.completed} prev={prevCourse(c.course)} />
          ))}
          {leadership.map((c) => (
            <Row key={c.course} label={c.course} value={c.completed} prev={prevCourse(c.course)} />
          ))}
          {/* Section divider: courses group → baptisms group. */}
          <div className="app-section-divider"><span>Baptisms</span></div>
          <Row label="Water baptisms" value={r.water_baptisms} prev={prev?.water_baptisms} />
          <Row label="Holy Spirit baptisms" value={r.spirit_baptisms} prev={prev?.spirit_baptisms} />
        </dl>
      </Card>

      <Card title="Team engagement">
        <div className="tec-table-wrap">
          <table className="tec-table" aria-label="Members of each team taking part this quarter">
            <thead>
              <tr>
                <th scope="col">Team</th>
                <th scope="col">Members</th>
                <th scope="col">Attended or served at an event</th>
                <th scope="col">Prayer, Bible study or discipleship</th>
                <th scope="col">On a committee</th>
              </tr>
            </thead>
            <tbody>
              {r.teams.map((t) => (
                <tr key={t.team}>
                  <td>{t.team}</td>
                  <td>{t.members}</td>
                  <td>{t.took_part}</td>
                  {/* SECURITY REVIEW 28 (Ann A01): per team only for the Coordinator and Resident Pastor. */}
                  <td>{t.attended_maturity ?? '—'}</td>
                  <td>{t.on_committees}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        {r.teams.some((t) => t.attended_maturity === null) && (
          <p className="type-caption" style={{ margin: 0 }}>
            In a small team a count can point to one person, so prayer, Bible study and discipleship are shown team by team only to the
            G-Squad Coordinator and the Resident Pastor, and are left out of the other columns here.
          </p>
        )}
      </Card>

      <Card title="Settling in and mentoring">
        <dl className="app-focus-counts">
          <Row label="New members" value={r.new_members} prev={prev?.new_members} />
          <Row label="Settled in (all six steps done)" value={r.settled_in} prev={prev?.settled_in} />
          <Row label="30-day conversations held" value={r.day_30_held} prev={prev?.day_30_held} />
          <Row label="90-day conversations held" value={r.day_90_held} prev={prev?.day_90_held} />
          {/* Section divider: settling-in group → mentoring and pairings group. */}
          <div className="app-section-divider"><span>Mentoring &amp; pairings</span></div>
          {r.pairings.map((p) => (
            <Row
              key={p.kind}
              label={`${mentorKind(p.kind).label} pairings open (${p.started} started this quarter)`}
              value={p.open}
              prev={prevPair(p.kind)?.open}
            />
          ))}
          <Row label="Members with a one-to-one" value={`${r.one_to_ones} of ${r.members}`} />
        </dl>
      </Card>
    </div>
  );
}
