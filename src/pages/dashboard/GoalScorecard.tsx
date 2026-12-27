// -------------------------------------------------------------------------------------
// One goal's quarterly scorecard (migration 87, Paul, 27 Dec 2026), as the 2027-2028 Expression
// Plan sets it out: each quarter's target beside its figure, how the work is going, and the
// quarter's wins, challenges and adjustments.
//   * Every leader reads it; whoever keeps the goal fills in a quarter once it has begun. An
//     earlier quarter stays open for correction, because Q4 is usually written up in January.
//   * The status is the keeper's own judgement of the work. It is not worked out from the
//     figure, and it never describes a person (R20).
//   * The lead is shown and changed here too, because it can change after the goal is approved.
// The database decides every rule (app.goal_guard, app.goal_progress_guard).
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { AutoText } from '../../components/AutoText';
import { DataTable } from '../../components/DataTable';
import { useLeaders } from '../../data/reference';
import {
  GOAL_TRACKS,
  TRACK_LABEL,
  TRACK_TONE,
  begunQuarters,
  parseCount,
  quarterTarget,
  quartersOf,
  type Goal,
  type GoalProgress,
  type GoalTrack,
} from '../../data/goals';

const { Button, Chip, Notice, SelectField, TextField } = TEC;

const WORDS = [
  { key: 'wins', label: 'Wins' },
  { key: 'challenges', label: 'Challenges' },
  { key: 'adjustments', label: 'Adjustments' },
] as const;

export function GoalScorecard({ g, rows, canKeep, today }: { g: Goal; rows: GoalProgress[]; canKeep: boolean; today: string }) {
  const of = (quarter: string) => rows.find((r) => r.quarter === quarter);
  const begun = begunQuarters(g.goal_year, today);
  const noted = rows.filter((r) => WORDS.some((w) => r[w.key]));
  return (
    <details className="app-details">
      <summary>Quarterly scorecard</summary>
      <div className="app-form">
      <DataTable
        stack={false} /* four short columns fit a phone, and read best side by side */
        caption={g.measure ? `${g.measure}, by quarter` : 'By quarter'}
        columns={[
          { key: 'quarter', label: 'Quarter' },
          { key: 'target', label: 'Target', align: 'right' },
          { key: 'figure', label: 'Figure', align: 'right' },
          { key: 'status', label: 'Status' },
        ]}
        rows={quartersOf(g.goal_year).map((q, i) => {
          const r = of(q);
          return {
            id: q,
            quarter: `Q${i + 1}`,
            target: quarterTarget(g, i) ?? '—',
            figure: r?.value ?? '—',
            status: r?.status ? <Chip tone={TRACK_TONE[r.status]}>{TRACK_LABEL[r.status]}</Chip> : '—',
          };
        })}
      />
      {noted.map((r) => (
        <dl key={r.quarter} className="app-goal-notes">
          {WORDS.filter((w) => r[w.key]).map((w) => (
            <div key={w.key}>
              <dt>
                Q{quartersOf(g.goal_year).indexOf(r.quarter) + 1} {w.label.toLowerCase()}
              </dt>
              <dd>{r[w.key]}</dd>
            </div>
          ))}
        </dl>
      ))}
      {canKeep && g.status === 'approved' && begun.length > 0 && <QuarterForm g={g} rows={rows} begun={begun} />}
      {/* A draft's lead is changed in its own form. */}
      {canKeep && (g.status === 'submitted' || g.status === 'approved') && (
        // Keyed by the lead, so a change made elsewhere refills these two boxes and nothing else (review 108, K07).
        <LeadForm key={`${g.lead_user_id}-${g.lead_role}`} g={g} />
      )}
      </div>
    </details>
  );
}

const CHANGED = 'Someone else changed this since the page loaded: copy what you typed, refresh, and make your change again';

const blank = { value: '', status: '' as GoalTrack | '', wins: '', challenges: '', adjustments: '' };

// Records one quarter. Choosing a quarter fills the form with what is already recorded for it,
// so saving a correction never wipes the other boxes.
function QuarterForm({ g, rows, begun }: { g: Goal; rows: GoalProgress[]; begun: string[] }) {
  const qc = useQueryClient();
  const stored = (q: string) => {
    const r = rows.find((x) => x.quarter === q);
    if (!r) return blank;
    return {
      value: r.value === null ? '' : String(r.value),
      status: r.status ?? ('' as const),
      wins: r.wins ?? '',
      challenges: r.challenges ?? '',
      adjustments: r.adjustments ?? '',
    };
  };
  const [quarter, setQuarter] = useState(begun[begun.length - 1]);
  // null = nothing typed yet, so the form follows what is stored (also after a refetch).
  const [typed, setTyped] = useState<typeof blank | null>(null);
  // SECURITY REVIEW 108 (K03): the version typing started from. If another keeper saves the
  // quarter meanwhile, this save is refused instead of wiping their words.
  const [from, setFrom] = useState<GoalProgress | undefined>();
  const [err, setErr] = useState('');
  const v = typed ?? stored(quarter);
  const set = (patch: Partial<typeof blank>) => {
    if (typed === null) setFrom(rows.find((x) => x.quarter === quarter));
    setTyped({ ...v, ...patch });
  };
  const save = useMutation({
    mutationFn: async (value: number | null) => {
      const row = {
        value,
        status: v.status || null,
        wins: v.wins.trim() || null,
        challenges: v.challenges.trim() || null,
        adjustments: v.adjustments.trim() || null,
      };
      const { data, error } = from
        ? await supabase.from('goal_progress').update(row).eq('id', from.id).eq('updated_at', from.updated_at).select('id')
        : await supabase.from('goal_progress').insert({ ...row, goal_id: g.id, quarter }).select('id');
      // 23505 = someone else recorded this quarter first (one row per goal and quarter).
      if (error?.code === '23505' || (!error && !data.length)) throw new Error(CHANGED);
      if (error) throw error;
    },
    onSuccess: async () => {
      // Wait for the fresh rows before letting go of what was typed, so old text never flashes.
      await Promise.all([
        qc.invalidateQueries({ queryKey: ['goal-progress'] }),
        qc.invalidateQueries({ queryKey: ['goals-overview'] }),
      ]);
      setTyped(null);
    },
  });
  function submit() {
    const value = g.measure ? parseCount(v.value) : null;
    if (value === undefined) return setErr('The figure is a whole number');
    if (value === null && !v.status) return setErr(g.measure ? 'Give a figure or a status' : 'Choose a status');
    setErr('');
    save.mutate(value);
  }
  const id = (k: string) => `gq-${k}-${g.id}`;
  const target = quarterTarget(g, quartersOf(g.goal_year).indexOf(quarter));
  return (
    <div className="app-form">
      <div className="tec-fields app-fields-narrow">
        <SelectField
          id={id('quarter')}
          label="Quarter"
          value={quarter}
          disabled={save.isPending}
          onChange={(e) => {
            setQuarter(e.target.value);
            setTyped(null);
            setErr('');
          }}
          options={begun.map((q, i) => ({ value: q, label: `Q${i + 1} ${g.goal_year}` }))}
        />
        {g.measure && (
          <TextField
            id={id('value')}
            label="Figure"
            hint={target === null ? undefined : `target ${target}`}
            inputMode="numeric"
            value={v.value}
            onChange={(e) => set({ value: e.target.value })}
          />
        )}
        <SelectField
          id={id('status')}
          label="Status"
          value={v.status}
          onChange={(e) => set({ status: e.target.value as GoalTrack | '' })}
          options={[{ value: '', label: 'Choose' }, ...GOAL_TRACKS.map((t) => ({ value: t, label: TRACK_LABEL[t] }))]}
        />
      </div>
      <p className="type-caption" style={{ margin: 0 }}>
        Every leader reads these notes. Write about the work, and leave out members&rsquo; names and personal matters.
      </p>
      {WORDS.map((w) => (
        <label key={w.key} className="tec-field" htmlFor={id(w.key)}>
          <span>{w.label}</span>
          <AutoText id={id(w.key)} minRows={2} maxLength={1000} value={v[w.key]} onChange={(e) => set({ [w.key]: e.target.value })} />
        </label>
      ))}
      {(err || save.isError) && <Notice tone="danger">{err || friendlyError(save.error)}</Notice>}
      <div>
        <Button variant="primary" size="sm" disabled={save.isPending || typed === null} onClick={submit}>
          {save.isPending ? 'Saving…' : 'Save the quarter'}
        </Button>
      </div>
    </div>
  );
}

// Who leads the goal. Naming a lead gives them no rights: whoever keeps the goal still records it.
function LeadForm({ g }: { g: Goal }) {
  const qc = useQueryClient();
  const leaders = useLeaders();
  const [v, setV] = useState({ lead_user_id: g.lead_user_id ?? '', lead_role: g.lead_role ?? '' });
  const save = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase
        .from('goals')
        .update({ lead_user_id: v.lead_user_id || null, lead_role: v.lead_role.trim() || null })
        .eq('id', g.id)
        .eq('updated_at', g.updated_at)
        .select('id');
      if (error) throw error;
      if (!data.length) throw new Error(CHANGED);
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['goals'] }),
  });
  const same = v.lead_user_id === (g.lead_user_id ?? '') && v.lead_role.trim() === (g.lead_role ?? '');
  return (
    <div className="app-form">
      <LeadFields idPrefix={`gl-${g.id}`} v={v} onChange={setV} leaders={leaders.data ?? []} />
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      <div>
        <Button variant="secondary" size="sm" disabled={same || save.isPending} onClick={() => save.mutate()}>
          Save the lead
        </Button>
      </div>
    </div>
  );
}

// The lead's two boxes, shared with the new-goal form. Leaders whose sign-in is switched off are
// offered only where they are already the lead, so the box never shows blank for them.
export function LeadFields<V extends { lead_user_id: string; lead_role: string }>({
  idPrefix,
  v,
  onChange,
  leaders,
}: {
  idPrefix: string;
  v: V;
  onChange: (next: V) => void;
  leaders: { id: string; display_name: string; is_active: boolean }[];
}) {
  return (
    <div className="tec-fields" style={{ padding: 0 }}>
      <SelectField
        id={`${idPrefix}-lead`}
        label="Lead"
        hint="(optional) a leader with a sign-in"
        value={v.lead_user_id}
        onChange={(e) => onChange({ ...v, lead_user_id: e.target.value })}
        options={[
          { value: '', label: 'No one named' },
          ...leaders
            .filter((l) => l.is_active || l.id === v.lead_user_id)
            .map((l) => ({ value: l.id, label: l.is_active ? l.display_name : `${l.display_name} (switched off)` })),
        ]}
      />
      <TextField
        id={`${idPrefix}-role`}
        label="Lead’s role"
        hint="(optional) e.g. Soul Winning Lead"
        maxLength={80}
        value={v.lead_role}
        onChange={(e) => onChange({ ...v, lead_role: e.target.value })}
      />
    </div>
  );
}
