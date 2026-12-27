// -------------------------------------------------------------------------------------
// The year's risks, resources needed and support asked for (migration 87, Paul, 27 Dec 2026),
// beside the church goals they affect. The Resident Pastor or the Operations Lead keeps the
// list; every leader reads it. A settled item stays, marked, as a record of the year.
// The database decides who may write (goal_plan_items policies).
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { AutoText } from '../../components/AutoText';
import { useConfirm } from '../../components/ConfirmDialog';
import { RISK_LABEL, RISK_TONE, useGoalPlanItems, type GoalPlanItem, type GoalPlanKind, type GoalRiskLevel } from '../../data/goals';

const { Button, Card, Chip, Notice, SelectField, TextField } = TEC;

// The same three columns mean something different for each kind, so the labels say what.
const KINDS: { kind: GoalPlanKind; heading: string; add: string; title: string; detail: string; settled: string }[] = [
  { kind: 'risk', heading: 'Risks', add: 'Add a risk', title: 'Risk', detail: 'Response', settled: 'Dealt with' },
  { kind: 'resource', heading: 'Resources needed', add: 'Add a resource', title: 'Resource', detail: 'What is needed', settled: 'Provided' },
  { kind: 'support', heading: 'Support asked for', add: 'Ask for support', title: 'Asked of', detail: 'What for', settled: 'Answered' },
];

export function GoalPlanItems({ year, canKeep }: { year: number; canKeep: boolean }) {
  const items = useGoalPlanItems(year);
  return (
    <Card title={`Risks, resources and support ${year}`}>
      {canKeep && (
        // Review 108 (K06): this is free text that every leader reads.
        <p className="type-caption" style={{ margin: 0 }}>
          Every leader reads this list. Name roles and teams, and leave out members&rsquo; names and personal matters.
        </p>
      )}
      {items.error && <Notice tone="danger">{friendlyError(items.error)}</Notice>}
      {KINDS.map((k) => {
        const mine = (items.data ?? []).filter((i) => i.kind === k.kind);
        return (
          <section key={k.kind} className="app-goal" aria-label={k.heading}>
            <strong>{k.heading}</strong>
            {mine.length === 0 && !items.isPending && !items.error && (
              <p className="type-caption" style={{ margin: 0 }}>
                None recorded for {year}.
              </p>
            )}
            {mine.length > 0 && (
              <ul className="app-inputs">
                {mine.map((i) => (
                  <Item key={i.id} item={i} settledLabel={k.settled} canKeep={canKeep} />
                ))}
              </ul>
            )}
            {canKeep && <AddItem key={year} year={year} k={k} />}
          </section>
        );
      })}
    </Card>
  );
}

function Item({ item, settledLabel, canKeep }: { item: GoalPlanItem; settledLabel: string; canKeep: boolean }) {
  const qc = useQueryClient();
  const confirm = useConfirm();
  const refresh = () => qc.invalidateQueries({ queryKey: ['goal-plan-items'] });
  const settle = useMutation({
    mutationFn: async () => {
      const { error } = await supabase.from('goal_plan_items').update({ is_settled: !item.is_settled }).eq('id', item.id).select('id').single();
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  const del = useMutation({
    mutationFn: async () => {
      const { error } = await supabase.from('goal_plan_items').delete().eq('id', item.id).select('id').single();
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  async function askDelete() {
    const message = `"${item.title}" will be removed for everyone. This cannot be undone.`;
    if (await confirm({ title: 'Delete this item?', message, confirmLabel: 'Delete', tone: 'danger' })) del.mutate();
  }
  const failed = settle.error ?? del.error;
  return (
    <li>
      <div className="app-input-head">
        <span>{item.title}</span>
        <span className="tec-row" style={{ padding: 0 }}>
          {item.risk_level && <Chip tone={RISK_TONE[item.risk_level]}>{RISK_LABEL[item.risk_level]}</Chip>}
          {item.is_settled && <Chip tone="ok">{settledLabel}</Chip>}
        </span>
      </div>
      {item.detail && <p className="app-input-body">{item.detail}</p>}
      {canKeep && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Button variant="quiet" size="sm" disabled={settle.isPending} onClick={() => settle.mutate()}>
            {item.is_settled ? 'Reopen' : `Mark as ${settledLabel.toLowerCase()}`}
          </Button>
          <Button variant="quiet" size="sm" disabled={del.isPending} onClick={() => void askDelete()}>
            Delete
          </Button>
        </div>
      )}
      {failed && <Notice tone="danger">{friendlyError(failed)}</Notice>}
    </li>
  );
}

function AddItem({ year, k }: { year: number; k: (typeof KINDS)[number] }) {
  const qc = useQueryClient();
  const empty = { title: '', detail: '', risk_level: 'medium' as GoalRiskLevel };
  const [v, setV] = useState(empty);
  const add = useMutation({
    mutationFn: async () => {
      const { error } = await supabase
        .from('goal_plan_items')
        .insert({
          plan_year: year,
          kind: k.kind,
          title: v.title.trim(),
          detail: v.detail.trim() || null,
          risk_level: k.kind === 'risk' ? v.risk_level : null,
        })
        .select('id')
        .single();
      if (error) throw error;
    },
    onSuccess: () => {
      setV(empty);
      qc.invalidateQueries({ queryKey: ['goal-plan-items'] });
    },
  });
  const id = (f: string) => `gpi-${k.kind}-${f}`;
  return (
    <details className="app-details">
      <summary>{k.add}</summary>
      <div className="app-form">
        <div className="tec-fields">
          <TextField id={id('title')} label={k.title} maxLength={200} value={v.title} onChange={(e) => setV({ ...v, title: e.target.value })} />
          {k.kind === 'risk' && (
            <SelectField
              id={id('level')}
              label="Level"
              value={v.risk_level}
              onChange={(e) => setV({ ...v, risk_level: e.target.value as GoalRiskLevel })}
              options={(['low', 'medium', 'high'] as const).map((l) => ({ value: l, label: RISK_LABEL[l] }))}
            />
          )}
          <label className="tec-field app-field-wide" htmlFor={id('detail')}>
            <span>
              {k.detail} <span className="tec-hint">(optional)</span>
            </span>
            <AutoText id={id('detail')} minRows={2} maxLength={1000} value={v.detail} onChange={(e) => setV({ ...v, detail: e.target.value })} />
          </label>
        </div>
        {add.isError && <Notice tone="danger">{friendlyError(add.error)}</Notice>}
        <div>
          <Button variant="secondary" size="sm" disabled={add.isPending || v.title.trim().length < 2} onClick={() => add.mutate()}>
            {add.isPending ? 'Saving…' : 'Add'}
          </Button>
        </div>
      </div>
    </details>
  );
}
