// -------------------------------------------------------------------------------------
// One-to-ones: for a team and a quarter, who has had their one-to-one and who hasn't. The
// Team Lead records them (one per member per quarter); the team's Purpose Head, the G-Squad
// Coordinator and the Resident Pastor read them. The Deputy Team Lead does not see one-to-ones.
// Below: Values in Action for the team this quarter, counted by value (never per person, R20).
// The G-Squad Coordinator and Resident Pastor also manage the leadership's questions.
// Layout (9 Dec 2026, design option A, "quarter pulse"): a navy band with the pickers and the
// quarter's progress, compact member rows (to-hold first; two-line cards on phones, never
// "Label value" stacks), and Values in Action as coloured tiles. Styles: .app-oto-* in app.css.
// -------------------------------------------------------------------------------------
import { useState, type ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { byId, useUnits } from '../../data/reference';
import { useMemberships, usePersonNames } from '../../data/people';
import { shortDate, todayIso } from '../../data/sundays';
import { FEELINGS, quarterEnd, quarterLabel, recentQuarters, SUPPORT, useOneToOnes, useValueCounts, type Feeling } from '../../data/oneToOnes';
import { hasRole, ledUnitIds, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';

const { SectionHeading, Card, Notice, Chip, SelectField } = TEC;

export function OneToOnes() {
  const me = useMe();
  const units = useUnits();
  const [today] = useState(todayIso);
  const quarters = recentQuarters(today, 4);
  const [quarter, setQuarter] = useState(quarters[0]);
  const [chosen, setChosen] = useState('');

  const led = ledUnitIds(me.data);
  const wide = hasRole(me.data, 'gsquad_coordinator', 'resident_pastor');
  const myPurposes = (me.data?.roles ?? []).filter((r) => r.role === 'purpose_head').map((r) => r.purpose_id);
  // Teams this leader may see one-to-ones for: those they lead first, then their purposes' units, or all.
  const scope = (units.data ?? []).filter((u) => u.is_active && (wide || led.includes(u.id) || myPurposes.includes(u.purpose_id)));
  const ordered = [...scope.filter((u) => led.includes(u.id)), ...scope.filter((u) => !led.includes(u.id))];
  const unitId = chosen || ordered[0]?.id || '';
  const canWrite = led.includes(unitId);

  if (me.isPending || units.isPending) return <LoadingState />;
  if (ordered.length === 0)
    return (
      <>
        <SectionHeading eyebrow="Care and growth" title="One-to-ones" rule />
        <Notice tone="info">
          One-to-ones are held by each Team Lead with their team, and read by the team's Purpose Head, the G-Squad Coordinator and
          the Resident Pastor.
        </Notice>
      </>
    );

  return (
    <>
      {/* Heading and the leadership's questions link share one line, to keep the page compact. */}
      <div className="app-oto-head">
        <SectionHeading eyebrow="Care and growth" title="One-to-ones" />
        {wide && <Link to="/one-to-ones/questions">Leadership questions</Link>}
      </div>
      {unitId && (
        <TeamQuarter
          key={`${unitId}-${quarter}`}
          unitId={unitId}
          unitName={byId(units.data).get(unitId)?.name ?? 'Team'}
          quarter={quarter}
          canWrite={canWrite}
          isCurrent={quarter === quarters[0]}
          pickers={
            <div className="app-oto-pickers">
              <SelectField
                id="oto-unit"
                label="Team"
                value={unitId}
                onChange={(e) => setChosen(e.target.value)}
                options={ordered.map((u) => ({ value: u.id, label: led.includes(u.id) ? u.name : `${u.name} (view only)` }))}
              />
              <SelectField id="oto-quarter" label="Quarter" value={quarter} onChange={(e) => setQuarter(e.target.value)} options={quarters.map((q) => ({ value: q, label: quarterLabel(q) }))} />
            </div>
          }
        />
      )}
    </>
  );
}

// Chip tone per feeling: the two that may need care stand out (warn, danger); the others read as fine.
const FEEL_TONE: Record<Feeling, 'ok' | 'info' | 'warn' | 'danger'> = { thriving: 'ok', doing_well: 'info', finding_it_hard: 'warn', overstretched: 'danger' };
// Dot colour per feeling in the navy band: tokens only, and always beside the feeling's name.
const FEEL_DOT: Record<Feeling, string> = { thriving: 'var(--lime)', doing_well: 'var(--data-2)', finding_it_hard: 'var(--signal-amber)', overstretched: 'var(--data-4)' };

const initials = (first: string, surname: string) => `${first.charAt(0)}${surname.charAt(0)}`.toUpperCase();

function TeamQuarter({
  unitId,
  unitName,
  quarter,
  canWrite,
  isCurrent,
  pickers,
}: {
  unitId: string;
  unitName: string;
  quarter: string;
  canWrite: boolean;
  isCurrent: boolean;
  pickers: ReactNode;
}) {
  const memberships = useMemberships();
  const otos = useOneToOnes(unitId, quarter);
  const counts = useValueCounts(unitId, quarter, quarterEnd(quarter));
  const team = (memberships.data ?? []).filter((m) => m.unit_id === unitId && m.status !== 'ended');
  const names = usePersonNames(team.map((m) => m.person_id));
  const nameMap = byId(names.data);
  const byPerson = new Map((otos.data ?? []).map((o) => [o.person_id, o]));
  const held = team.filter((m) => byPerson.has(m.person_id)).length;
  const toHold = team.length - held;
  const pct = team.length ? Math.round((held / team.length) * 100) : 0;

  // Who still needs a one-to-one comes first (the Team Lead's to-do), then by surname.
  const surname = (personId: string) => nameMap.get(personId)?.surname ?? '';
  const sorted = [...team].sort(
    (a, b) => Number(byPerson.has(a.person_id)) - Number(byPerson.has(b.person_id)) || surname(a.person_id).localeCompare(surname(b.person_id)),
  );
  // How serving feels across the current team this quarter: a count per feeling, never a score.
  const heldOtos = team.map((m) => byPerson.get(m.person_id)).filter((o) => o !== undefined);
  const feelings = FEELINGS.map((f) => ({ ...f, n: heldOtos.filter((o) => o.feeling === f.value).length }));

  return (
    <>
      {/* The pulse band: the pickers, then this quarter's progress. */}
      <section className="app-oto-pulse" aria-label={`${unitName}, ${quarterLabel(quarter)}`}>
        <div>
          {pickers}
          <p className="app-oto-intro">
            Once a quarter, each member and their Team Lead talk about the ASHLIE values, belonging, their role and their walk with God.
            Values are recognised, never scored.
          </p>
        </div>
        <div>
          <p className="app-oto-count" style={{ margin: 0 }}>
            <strong>{otos.data ? held : '–'}</strong>
            <span>of {team.length} held</span>
            {otos.data && toHold > 0 && <span className="app-oto-todo">{toHold} to hold</span>}
          </p>
          <div className="app-oto-bar" role="img" aria-label={otos.data ? `${held} of ${team.length} one-to-ones held` : 'Loading'}>
            <span style={{ width: `${pct}%` }} />
          </div>
          {otos.data && held > 0 && (
            <ul className="app-oto-feel" aria-label="How serving feels">
              {feelings.map((f) => (
                <li key={f.value}>
                  <span className="app-oto-dot" style={{ background: FEEL_DOT[f.value] }} aria-hidden="true" />
                  {f.label} {f.n}
                </li>
              ))}
            </ul>
          )}
        </div>
      </section>

      <Card title={`${unitName} team`}>
        {(memberships.isPending || otos.isPending) && <LoadingState />}
        {(memberships.error || otos.error) && <Notice tone="danger">{friendlyError(memberships.error ?? otos.error)}</Notice>}
        {memberships.data && team.length === 0 && <p>No one in this team yet.</p>}
        {otos.data && team.length > 0 && (
          <ul className="app-oto-list" aria-label={`Members of ${unitName}`}>
            {/* Column headings for sighted readers on wider screens; each row also reads well on its own. */}
            <li className="app-oto-row app-oto-cols" aria-hidden="true">
              <span>Member</span>
              <span>One-to-one</span>
              <span>Serving</span>
              <span>Support needed</span>
              <span />
            </li>
            {sorted.map((m) => {
              const o = byPerson.get(m.person_id);
              const n = nameMap.get(m.person_id);
              const name = n ? `${n.first_name} ${n.surname}` : 'Member';
              return (
                <li key={m.id} className="app-oto-row">
                  <span className="app-oto-who">
                    <span className={o ? 'app-oto-avatar' : 'app-oto-avatar is-todo'} aria-hidden="true">
                      {n ? initials(n.first_name, n.surname) : '?'}
                    </span>
                    <span>{name}</span>
                  </span>
                  <span className="app-oto-meta">
                    <span className="app-oto-when">{o ? `Held ${shortDate(o.held_on)}` : 'Not yet'}</span>
                    <span>
                      {/* The headings are hidden from screen readers, so each value says what it is (security review 82, O01). */}
                      {o && (
                        <>
                          <span className="app-visually-hidden">Serving: </span>
                          <Chip tone={FEEL_TONE[o.feeling]}>{FEELINGS.find((f) => f.value === o.feeling)?.label ?? o.feeling}</Chip>
                        </>
                      )}
                    </span>
                    <span className="app-oto-support">
                      {o && (
                        <>
                          <span className="app-visually-hidden">Support needed: </span>
                          {SUPPORT.find((s) => s.value === o.support_needed)?.label}
                        </>
                      )}
                    </span>
                  </span>
                  <span className="app-oto-act">
                    {o ? (
                      <Link to={`/one-to-ones/${o.id}`} aria-label={`Open ${name}'s one-to-one`}>
                        Open
                      </Link>
                    ) : canWrite && isCurrent ? (
                      <Link to={`/one-to-ones/new?unit=${unitId}&person=${m.person_id}`} className="tec-btn tec-btn-lime tec-btn-sm" aria-label={`Record ${name}'s one-to-one`}>
                        Record
                      </Link>
                    ) : null}
                  </span>
                </li>
              );
            })}
          </ul>
        )}
        {!canWrite && <p className="type-caption" style={{ margin: 0 }}>View only: one-to-ones are recorded by the team's Team Lead.</p>}
      </Card>

      <Card title="Values in Action this quarter">
        <p className="type-caption" style={{ margin: 0 }}>
          Recognitions for {unitName}, counted by value. Values are recognised, never scored or compared between people.
        </p>
        {counts.error && <Notice tone="danger">{friendlyError(counts.error)}</Notice>}
        {counts.data && (
          <ul className="app-oto-values">
            {counts.data.map((c, i) => (
              // Colours follow each value's place in the list: they tell values apart, never rank them (R20).
              <li key={c.letter} className={`v${(i % 6) + 1}${i % 6 === 1 ? ' is-lime' : ''}`}>
                <span className="app-oto-letter" aria-hidden="true">
                  {c.letter}
                </span>
                <span>
                  <strong>{c.recognitions}</strong>
                  <small>{c.value_name}</small>
                </span>
              </li>
            ))}
          </ul>
        )}
      </Card>
    </>
  );
}
