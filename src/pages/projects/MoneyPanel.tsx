// -------------------------------------------------------------------------------------
// The bottom-up budget beside the top-down estimate (migration 64, Paul, 8 Dec 2026).
// Shown in section 5 (Budget) of an event plan and on a goal-based project. It reads the
// totals the database works out (public.project_money): the estimate, the costed action
// points (or milestones), what has been spent and received so far, and the forecast. When the
// forecast is over the budget by more than the tolerance it says so (option B: inform and
// alert; nothing here blocks or reopens an approval). Finance sets the tolerance here.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { gbp, parseGbp, toleranceText, useBudgetSettings, useProjectMoney, type MoneyKind, type ProjectMoney } from '../../data/money';
import { LoadingState } from '../../components/LoadingState';

const { Notice, Button, TextField } = TEC;

export function MoneyPanel({ projectId }: { projectId: string }) {
  const money = useProjectMoney(projectId);
  const me = useMe();
  const isFinance = hasRole(me.data, 'finance');
  if (money.isPending) return <LoadingState />;
  if (money.error) return <Notice tone="danger">{friendlyError(money.error)}</Notice>;
  const m = money.data;
  if (!m) return null;
  const event = m.kind === 'event';

  // Bottom-up against the top-down estimate, in words (events only).
  const gap = event && m.top_down !== null && m.cost_lines > 0 ? m.cost_estimated - Number(m.top_down) : null;

  return (
    <div className="app-form">
      <h4 className="app-subhead">{event ? 'Budget build-up' : 'Costs and income'}</h4>
      <p className="type-caption" style={{ margin: 0 }}>
        {event
          ? 'Each action point that spends or brings in money carries an estimate, and the actual amount once known. They add up here beside the estimate above.'
          : 'Each milestone that spends or brings in money carries an estimate, and the actual amount once known. Once the plan is approved, only the actual amounts change.'}
      </p>
      <dl className="app-money">
        {event && <Figure term={m.approved !== null ? 'Approved budget' : 'Top-down estimate'} value={gbp(m.approved ?? m.top_down)} />}
        <Figure term={event ? 'Bottom-up (costed action points)' : 'Estimated costs'} value={gbp(m.cost_estimated)} note={`${m.cost_lines} cost line${m.cost_lines === 1 ? '' : 's'}`} />
        <Figure term="Spent so far" value={gbp(m.cost_actual)} />
        <Figure term="Forecast cost" value={gbp(m.cost_forecast)} note="actual where known, otherwise the estimate" />
        {m.income_lines > 0 && <Figure term="Expected income" value={gbp(m.income_forecast)} note={`received so far ${gbp(m.income_actual)}`} />}
        {m.income_lines > 0 && <Figure term="Net forecast cost" value={gbp(m.net_forecast)} />}
      </dl>
      {gap !== null && gap !== 0 && (
        <p style={{ margin: 0 }}>
          The bottom-up figure is <strong>{gbp(Math.abs(gap))} {gap > 0 ? 'above' : 'below'}</strong> the {m.approved !== null ? 'approved budget' : 'top-down estimate'}.
        </p>
      )}
      {m.alert && (
        <Notice tone="warn">
          The forecast cost is {gbp(m.over)} over {m.kind === 'goal' ? 'the estimated costs' : m.basis ? 'the approved budget' : 'a budget of nothing'}. The project&apos;s managers
          and Finance are alerted; Finance decides whether the budget needs a fresh decision.
        </Notice>
      )}
      {(m.lines_without_estimate > 0 || m.done_without_actual > 0) && (
        <p className="type-caption" style={{ margin: 0 }}>
          {m.lines_without_estimate > 0 && `${m.lines_without_estimate} money line${m.lines_without_estimate === 1 ? ' has' : 's have'} no estimate yet. `}
          {m.done_without_actual > 0 && `${m.done_without_actual} done line${m.done_without_actual === 1 ? ' has' : 's have'} no actual amount yet.`}
        </p>
      )}
      {event && <Suggestion m={m} />}
      <p className="type-caption" style={{ margin: 0 }}>
        Alerts when the forecast cost is over the budget by {toleranceText(m.tolerance_pct, m.tolerance_gbp)}
        {m.tolerance_set_by_finance ? ' (set by Finance).' : ' (starting values until Finance sets them).'}
      </p>
      {isFinance && <ToleranceForm m={m} />}
    </div>
  );
}

function Figure({ term, value, note }: { term: string; value: string; note?: string }) {
  return (
    <div>
      <dt>{term}</dt>
      <dd>
        <strong>{value}</strong>
        {note && <span className="type-caption"> {note}</span>}
      </dd>
    </div>
  );
}

// Decision 8: a top-down estimate from what past events of the same type and size actually cost.
function Suggestion({ m }: { m: ProjectMoney }) {
  if (!m.suggestion)
    return (
      <p className="type-caption" style={{ margin: 0 }}>
        A suggested estimate appears once three finished events of this type and size have recorded actual costs ({m.past_events_with_actuals} so far).
      </p>
    );
  return (
    <p style={{ margin: 0 }}>
      <strong>Suggested estimate: {gbp(m.suggestion.suggested)}.</strong>{' '}
      <span className="type-caption">
        The middle actual cost of {m.suggestion.events} past events of this type and size was {gbp(m.suggestion.median)}, plus 10%.
      </span>
    </p>
  );
}

// Finance only (the database refuses anyone else): the percentage and the amount. With both
// set, an overrun must pass both to alert.
function ToleranceForm({ m }: { m: ProjectMoney }) {
  const qc = useQueryClient();
  const settings = useBudgetSettings();
  const [v, setV] = useState({
    pct: m.tolerance_pct === null ? '' : String(m.tolerance_pct),
    gbp: m.tolerance_gbp === null ? '' : String(m.tolerance_gbp),
  });
  const [err, setErr] = useState('');
  const save = useMutation({
    mutationFn: async () => {
      const pct = v.pct.trim() === '' ? null : Number(v.pct);
      const pounds = parseGbp(v.gbp);
      // Checked here for a clear message; the table's checks are what count.
      if (pct !== null && (!Number.isFinite(pct) || pct < 0 || pct > 100)) throw new Error('The percentage is between 0 and 100');
      if (pounds === undefined) throw new Error('Enter the amount in pounds, for example 50');
      if (pct === null && pounds === null) throw new Error('Set a percentage, an amount, or both');
      const row = { tolerance_pct: pct, tolerance_gbp: pounds };
      const { error } = settings.data
        ? await supabase.from('budget_settings').update(row).eq('church_id', settings.data.church_id).select('church_id').single()
        : await supabase.from('budget_settings').insert(row).select('church_id').single();
      if (error) throw error;
    },
    onSuccess: () => {
      setErr('');
      void qc.invalidateQueries({ queryKey: ['budget_settings'] });
      void qc.invalidateQueries({ queryKey: ['money'] });
      void qc.invalidateQueries({ queryKey: ['budget_alerts'] });
    },
    onError: (e) => setErr(friendlyError(e)),
  });
  return (
    <div className="app-inline-row">
      <TextField id="tol-pct" label="Alert over (%)" inputMode="decimal" value={v.pct} onChange={(e) => setV({ ...v, pct: e.target.value })} />
      <TextField id="tol-gbp" label="and over (£)" inputMode="decimal" value={v.gbp} onChange={(e) => setV({ ...v, gbp: e.target.value })} />
      <Button size="sm" variant="secondary" disabled={save.isPending} onClick={() => save.mutate()}>
        Save tolerance
      </Button>
      {err && <Notice tone="danger">{err}</Notice>}
    </div>
  );
}

// ---------- Migration 64: record the actual amount of one money line ----------
// Used by action points (the project's managers and the action point's own leader) and by
// milestones (the project's managers). The database checks who may (app.action_guard,
// app.milestone_guard); this only offers the field to those it would accept.
export function ActualAmount({
  table,
  id,
  label,
  kind,
  value,
  onSaved,
}: {
  table: 'event_plan_actions' | 'project_milestones';
  id: string;
  label: string;
  kind: MoneyKind;
  value: number | null;
  onSaved: () => void;
}) {
  const [text, setText] = useState(value === null ? '' : String(value));
  const save = useMutation({
    mutationFn: async () => {
      const amount = parseGbp(text);
      if (amount === undefined) throw new Error('Enter the amount in pounds, for example 150 or 149.99');
      const { error } = await supabase.from(table).update({ actual_gbp: amount }).eq('id', id).select('id').single();
      if (error) throw error;
    },
    onSuccess: onSaved,
  });
  const changed = text !== (value === null ? '' : String(value));
  return (
    <span className="app-inline-row">
      <TextField
        id={`actual-${id}`}
        label={kind === 'cost' ? 'Spent (£)' : 'Received (£)'}
        aria-label={`${label}: ${kind === 'cost' ? 'amount spent' : 'amount received'} in pounds`}
        inputMode="decimal"
        value={text}
        onChange={(e) => setText(e.target.value)}
      />
      <Button size="sm" variant="quiet" disabled={!changed || save.isPending} onClick={() => save.mutate()}>
        Save
      </Button>
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
    </span>
  );
}
