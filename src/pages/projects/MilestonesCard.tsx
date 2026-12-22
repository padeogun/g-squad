// -------------------------------------------------------------------------------------
// Milestones and outputs of a goal-based project (migration 37, decision of 27 Nov 2026).
// A goal-based project has these instead of a run of show: it goes for approval with at least
// one, and closes when every one is met. The owner or the Operations Lead keeps them while the
// project is open; everyone in the church reads them. The database checks each change
// (app.milestone_guard): a milestone is met on a day that has come.
// Migration 43 (2 Dec 2026): a milestone can be given to a member of the project's planning
// committee, and changed to another member even after approval. Members never sign in: the
// project's managers or the member's own Team Lead mark it met for them.
// Migration 64 (Paul, 8 Dec 2026): a milestone can carry a cost or an income. The estimate is
// part of the plan (fixed once approved); the managers record the actual amount at any time
// while the project is open. The totals are shown below the table (MoneyPanel).
// Paul's follow-up (decision 9): an approved project may add a new cost (with its amount), and a
// closed one may record actuals and add a cost that came up afterwards (already met); each new
// cost is flagged to the Resident Pastor, the Operations Lead and Finance by the database.
// -------------------------------------------------------------------------------------
import { useState, type FormEvent } from 'react';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { openMilestones, useMilestones } from '../../data/programmes';
import { mediumDate, todayIso } from '../../data/sundays';
import type { Project } from '../../data/projects';
import { LoadingState } from '../../components/LoadingState';
import { useCommittee } from '../../data/attendance';
import { usePeopleNames } from '../../data/people';
import { useLedPeople } from '../../data/committeeTasks';
import { AutoText } from '../../components/AutoText';
import { moneyLine, parseGbp, type MoneyKind } from '../../data/money';
import { ActualAmount, MoneyPanel } from './MoneyPanel';
import { useConfirm } from '../../components/ConfirmDialog';

const { Card, Notice, Button, TextField, SelectField } = TEC;

export function MilestonesCard({ p, canManage }: { p: Project; canManage: boolean }) {
  const qc = useQueryClient();
  const confirm = useConfirm();
  const ms = useMilestones(p.id);
  const [today] = useState(todayIso);
  const blank = { title: '', output: '', due_on: '', person_id: '', kind: '' as MoneyKind | '', estimate: '', note: '' };
  const [v, setV] = useState(blank);
  const committee = useCommittee(p.id);
  const people = usePeopleNames();
  const mayTickFor = useLedPeople();
  const memberName = (id: string | null) => {
    if (!id) return '—';
    const x = people.data?.find((n) => n.id === id);
    return x ? `${x.first_name} ${x.surname}` : 'A G-Squad member';
  };
  const whoOptions = [
    { value: '', label: 'No one yet' },
    ...(committee.data ?? []).map((c) => ({ value: c.person_id, label: memberName(c.person_id) })),
  ];
  const [err, setErr] = useState('');
  const open = !['done', 'cancelled'].includes(p.status);
  // SECURITY REVIEW 30 (G01): the plan is changed only as a draft; once submitted or approved,
  // only whether each milestone is met (approved or under way).
  const editable = canManage && p.status === 'draft';
  // Decision 9: after approval (and after closure) only money lines may be added.
  const moneyOnly = canManage && ['approved', 'in_progress', 'done'].includes(p.status);
  const closed = p.status === 'done';
  // The kind in effect: after approval there is no "None", so the list starts on "A cost".
  const kind: MoneyKind | '' = v.kind || (moneyOnly ? 'cost' : '');
  const canMark = canManage && open && p.status !== 'submitted';

  // Every change refreshes the list and the readiness (which counts open milestones).
  const done = () => {
    qc.invalidateQueries({ queryKey: ['milestones', p.id] });
    qc.invalidateQueries({ queryKey: ['readiness', p.id] });
    // Migration 64: the totals and any budget alert follow the milestones.
    qc.invalidateQueries({ queryKey: ['money', p.id] });
    qc.invalidateQueries({ queryKey: ['budget_alerts'] });
  };
  const add = useMutation({
    mutationFn: async () => {
      const { error } = await supabase
        .from('project_milestones')
        .insert({
          project_id: p.id,
          title: v.title.trim(),
          output: v.output.trim() || null,
          due_on: closed ? today : v.due_on,
          // A line added after closure is already met, so the closed project has no open milestone.
          done_on: closed ? today : null,
          person_id: v.person_id || null,
          money_kind: kind || null,
          // After closure the amount is what was actually spent or received; before, the estimate.
          estimated_gbp: kind && !closed ? (parseGbp(v.estimate) ?? null) : null,
          actual_gbp: kind && closed ? (parseGbp(v.estimate) ?? null) : null,
          money_note: kind && v.note.trim() ? v.note.trim() : null,
        });
      if (error) throw error;
    },
    onSuccess: () => {
      setV(blank);
      done();
    },
  });
  const change = useMutation({
    mutationFn: async ({ id, patch }: { id: string; patch: { done_on?: string | null; person_id?: string | null } }) => {
      const { error } = await supabase.from('project_milestones').update(patch).eq('id', id).select('id').single();
      if (error) throw error;
    },
    onSuccess: done,
  });
  const remove = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('project_milestones').delete().eq('id', id).select('id').single();
      if (error) throw error;
    },
    onSuccess: done,
  });

  function onAdd(e: FormEvent) {
    e.preventDefault();
    if (!v.title.trim()) return setErr('Name the milestone');
    if (!v.due_on && !closed) return setErr('Choose when it is due');
    if (kind && parseGbp(v.estimate) === undefined) return setErr('Enter the amount in pounds, for example 150');
    if (moneyOnly && !((parseGbp(v.estimate) ?? 0) > 0)) return setErr('Enter the amount of the new cost');
    setErr('');
    add.mutate();
  }

  const list = ms.data ?? [];
  // A committee member's Team Lead (not a manager) may mark that member's milestone met.
  const tickable = (m: (typeof list)[number]) => open && p.status !== 'submitted' && mayTickFor(m.person_id);
  const failed = add.error ?? change.error ?? remove.error;
  return (
    <Card title="Milestones and outputs">
      <p className="type-caption" style={{ margin: 0 }}>
        What this project will deliver, and by when. It goes for approval with at least one milestone and closes when every one is met
        {list.length > 0 ? ` (${openMilestones(list)} of ${list.length} still to meet)` : ''}.
      </p>
      {ms.isPending && <LoadingState />}
      {ms.error && <Notice tone="danger">{friendlyError(ms.error)}</Notice>}
      {list.length > 0 && (
        // TEC table look, and one card per milestone on phones (app-stack, 8 Dec 2026); the
        // data-label on each cell names it in that card layout.
        <div className="tec-table-wrap app-stack">
        {/* Explicit roles (review 73, R73-02): browsers drop table meaning once rows are display:block on phones. */}
        <table className="tec-table" role="table">
          <thead role="rowgroup">
            <tr role="row">
              <th scope="col" role="columnheader">Milestone</th>
              <th scope="col" role="columnheader">Output</th>
              <th scope="col" role="columnheader">Who</th>
              <th scope="col" role="columnheader">Due</th>
              <th scope="col" role="columnheader">Met</th>
              {(canMark || list.some((m) => tickable(m))) && (
                <th scope="col" role="columnheader">
                  <span className="app-visually-hidden">Actions</span>
                </th>
              )}
            </tr>
          </thead>
          <tbody role="rowgroup">
            {list.map((m) => (
              <tr key={m.id} role="row">
                <td role="cell" data-label="Milestone">{m.title}</td>
                <td role="cell" data-label="Output" style={{ whiteSpace: 'pre-wrap' }}>
                  {m.output ?? '—'}
                  {m.money_kind && (
                    <span className="type-caption" style={{ display: 'block' }}>
                      {moneyLine(m.money_kind, m.estimated_gbp, m.actual_gbp)}
                      {m.money_note ? ` · ${m.money_note}` : ''}
                    </span>
                  )}
                  {/* Migration 64: the managers record the actual amount while the project is open. */}
                  {m.money_kind && canManage && p.status !== 'cancelled' && (
                    <ActualAmount table="project_milestones" id={m.id} label={m.title} kind={m.money_kind} value={m.actual_gbp} onSaved={done} />
                  )}
                </td>
                <td role="cell" data-label="Who">
                  {/* Who does it may change while the project is open, even after approval. */}
                  {canManage && open && (committee.data ?? []).length > 0 ? (
                    // A plain select named for screen readers: the column heading says "Who", so a
                    // visible label in every row would break the table's alignment.
                    <select
                      id={`ms-who-${m.id}`}
                      className="tec-input app-who-select"
                      aria-label={`Who does "${m.title}"`}
                      value={m.person_id ?? ''}
                      disabled={change.isPending}
                      onChange={(e) => change.mutate({ id: m.id, patch: { person_id: e.target.value || null } })}
                    >
                      {whoOptions.map((o) => (
                        <option key={o.value} value={o.value}>
                          {o.label}
                        </option>
                      ))}
                    </select>
                  ) : (
                    memberName(m.person_id)
                  )}
                </td>
                {/* "Tue 1 Dec 2026" rather than the stored "2026-12-01". */}
                <td role="cell" data-label="Due">{mediumDate(m.due_on)}</td>
                <td role="cell" data-label="Met">{m.done_on ? mediumDate(m.done_on) : m.due_on < today ? 'Overdue' : 'Not yet'}</td>
                {(canMark || list.some((x) => tickable(x))) && (
                  <td role="cell" className="tec-row" data-label="" style={{ padding: 0 }}>
                    {(canMark || tickable(m)) && (
                      <>
                    {m.done_on ? (
                      <Button variant="quiet" disabled={change.isPending} onClick={() => change.mutate({ id: m.id, patch: { done_on: null } })}>
                        Not met
                      </Button>
                    ) : (
                      <Button variant="secondary" disabled={change.isPending} onClick={() => change.mutate({ id: m.id, patch: { done_on: today } })}>
                        Met today
                      </Button>
                    )}
                      </>
                    )}
                    {editable && (
                      <Button
                        variant="quiet"
                        disabled={remove.isPending}
                        onClick={async () => {
                          if (
                            await confirm({
                              title: 'Remove milestone?',
                              message: `Remove "${m.title}"?`,
                              confirmLabel: 'Remove',
                              tone: 'danger',
                            })
                          ) {
                            remove.mutate(m.id);
                          }
                        }}
                      >
                        Remove
                      </Button>
                    )}
                  </td>
                )}
              </tr>
            ))}
          </tbody>
        </table>
        </div>
      )}
      {list.length === 0 && !ms.isPending && <p style={{ margin: 0 }}>No milestones yet.</p>}
      {canManage && open && p.status !== 'draft' && (
        <p className="type-caption" style={{ margin: 0 }}>
          To change the plan, move the project back to draft and submit it again.
        </p>
      )}
      {failed && <Notice tone="danger">{friendlyError(failed)}</Notice>}
      {/* Migration 64: show the totals once any milestone carries money. */}
      {list.some((m) => m.money_kind) && <MoneyPanel projectId={p.id} />}
      {moneyOnly && (
        <p className="type-caption" style={{ margin: 0 }}>
          {closed
            ? 'This project has closed. You can still record what was spent or received, and add a cost that came up afterwards.'
            : 'You can add a new cost.'}{' '}
          A new cost is flagged to the Resident Pastor, the Operations Lead and Finance so the project can be reassessed.
        </p>
      )}
      {(editable || moneyOnly) && (
        <form onSubmit={onAdd} noValidate className="app-form">
          <div className="tec-fields">
            <TextField id="ms-title" label="Milestone" hint={err ? `– ${err}` : undefined} maxLength={200} value={v.title} onChange={(e) => setV({ ...v, title: e.target.value })} />
            {!closed && <TextField id="ms-due" label="Due on" type="date" value={v.due_on} onChange={(e) => setV({ ...v, due_on: e.target.value })} />}
            {(committee.data ?? []).length > 0 && (
              <SelectField id="ms-who" label="Who (committee member)" value={v.person_id} onChange={(e) => setV({ ...v, person_id: e.target.value })} options={whoOptions} />
            )}
            <SelectField
              id="ms-kind"
              label="Money"
              value={kind}
              onChange={(e) => setV({ ...v, kind: e.target.value as MoneyKind | '' })}
              options={[
                // Review 75 (B02): after approval only a new cost (with its amount) is added.
                ...(moneyOnly ? [] : [{ value: '', label: 'None' }]),
                { value: 'cost', label: 'A cost' },
                ...(moneyOnly ? [] : [{ value: 'income', label: 'Income' }]),
              ]}
            />
            {kind && (
              <>
                <TextField id="ms-est" label={closed ? 'Amount (£)' : 'Estimate (£)'} inputMode="decimal" value={v.estimate} onChange={(e) => setV({ ...v, estimate: e.target.value })} />
                <TextField id="ms-note" label="What for" hint="(optional)" maxLength={300} value={v.note} onChange={(e) => setV({ ...v, note: e.target.value })} />
              </>
            )}
            <label className="tec-field app-field-wide" htmlFor="ms-output">
              <span>
                Output <span className="tec-hint">(optional) what is delivered</span>
              </span>
              <AutoText id="ms-output" minRows={2} maxLength={1000} value={v.output} onChange={(e) => setV({ ...v, output: e.target.value })} />
            </label>
          </div>
          <div>
            <Button type="submit" variant="secondary" disabled={add.isPending}>
              {add.isPending ? 'Adding…' : moneyOnly ? 'Add cost' : 'Add milestone'}
            </Button>
          </div>
        </form>
      )}
    </Card>
  );
}
