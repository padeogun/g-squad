// -------------------------------------------------------------------------------------
// One-to-ones: for a team and a quarter, who has had their one-to-one and who hasn't. The
// Team Lead records them (one per member per quarter); the team's Purpose Head, the G-Squad
// Coordinator and the Resident Pastor read them. The Deputy Team Lead does not see one-to-ones.
// Below: Values in Action for the team this quarter, counted by value (never per person, R20).
// The G-Squad Coordinator and Resident Pastor also manage the leadership's questions.
// Layout (9 Dec 2026, design option A, "quarter pulse"): a navy band with the pickers and the
// quarter's progress, compact member rows (to-hold first; two-line cards on phones, never
// "Label value" stacks), and Values in Action as coloured tiles. Built from the TEC Design
// System's PulseBand, PersonList and ValueTiles (added to the system on 9 Dec 2026).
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

const { SectionHeading, Card, Notice, Chip, SelectField, PulseBand, PersonList, ValueTiles } = TEC;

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
            <div>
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
// Dot tone per feeling in the pulse band (TEC tones; always beside the feeling's name).
const FEEL_DOT: Record<Feeling, 'lime' | 'sky' | 'amber' | 'coral'> = { thriving: 'lime', doing_well: 'sky', finding_it_hard: 'amber', overstretched: 'coral' };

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
      {/* The pulse band (TEC PulseBand): the pickers, then this quarter's progress. */}
      <PulseBand
        label={`${unitName}, ${quarterLabel(quarter)}`}
        controls={pickers}
        intro="Once a quarter, each member and their Team Lead talk about the ASHLIE values, belonging, their role and their walk with God. Values are recognised, never scored."
        value={otos.data ? held : undefined}
        total={team.length}
        unit="held"
        todo={otos.data && toHold > 0 ? `${toHold} to hold` : undefined}
        breakdownLabel="How serving feels"
        breakdown={otos.data && held > 0 ? feelings.map((f) => ({ label: f.label, n: f.n, tone: FEEL_DOT[f.value] })) : undefined}
      />

      <Card title={`${unitName} team`}>
        {(memberships.isPending || otos.isPending) && <LoadingState />}
        {(memberships.error || otos.error) && <Notice tone="danger">{friendlyError(memberships.error ?? otos.error)}</Notice>}
        {memberships.data && team.length === 0 && <p>No one in this team yet.</p>}
        {otos.data && team.length > 0 && (
          // TEC PersonList: one row per member; two-line cards on phones; each cell is labelled for screen readers.
          <PersonList
            label={`Members of ${unitName}`}
            nameLabel="Member"
            columns={['One-to-one', 'Serving', 'Support needed']}
            rows={sorted.map((m) => {
              const o = byPerson.get(m.person_id);
              const n = nameMap.get(m.person_id);
              const name = n ? `${n.first_name} ${n.surname}` : 'Member';
              return {
                id: m.id,
                name,
                initials: n ? initials(n.first_name, n.surname) : '?',
                pending: !o,
                cells: [
                  o ? `Held ${shortDate(o.held_on)}` : 'Not yet',
                  o ? <Chip tone={FEEL_TONE[o.feeling]}>{FEELINGS.find((f) => f.value === o.feeling)?.label ?? o.feeling}</Chip> : null,
                  o ? SUPPORT.find((x) => x.value === o.support_needed)?.label : null,
                ],
                action: o ? (
                  <Link to={`/one-to-ones/${o.id}`} aria-label={`Open ${name}'s one-to-one`}>
                    Open
                  </Link>
                ) : canWrite && isCurrent ? (
                  <Link to={`/one-to-ones/new?unit=${unitId}&person=${m.person_id}`} className="tec-btn tec-btn-lime tec-btn-sm" aria-label={`Record ${name}'s one-to-one`}>
                    Record
                  </Link>
                ) : null,
              };
            })}
          />
        )}
        {!canWrite && <p className="type-caption" style={{ margin: 0 }}>View only: one-to-ones are recorded by the team's Team Lead.</p>}
      </Card>

      <Card title="Values in Action this quarter">
        <p className="type-caption" style={{ margin: 0 }}>
          Recognitions for {unitName}, counted by value. Values are recognised, never scored or compared between people.
        </p>
        {counts.error && <Notice tone="danger">{friendlyError(counts.error)}</Notice>}
        {/* TEC ValueTiles: colours follow each value's place in the list, never a rank (R20). */}
        {counts.data && <ValueTiles label="Recognitions by value" items={counts.data.map((c) => ({ letter: c.letter, name: c.value_name, count: c.recognitions }))} />}
      </Card>
    </>
  );
}
