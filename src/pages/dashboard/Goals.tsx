// -------------------------------------------------------------------------------------
// Goals (migration 38, decisions of 29 Nov 2026): the year's church goals, the team goals that
// serve them, and how many projects serve each, in one place.
//   * The Resident Pastor or the Operations Lead enters the church goals agreed with the
//     leadership (usually at the December retreat), records their progress each quarter and
//     retires them; the Resident Pastor approves them.
//   * A Team Lead drafts the team's goals, links each to at least one church goal, records their
//     progress, and submits them; the team's Purpose Head (or the Resident Pastor) approves them
//     or sends them back with a note. Where the Team Lead is also the purpose's Head, the
//     Operations Lead approves instead (decisions of 29 Nov 2026). Who decides what comes from
//     the database (goals_i_decide).
//   * Every leader reads every goal: they are the church's plans, not personal data. Progress is
//     a count of the church's work, never a score of a person or of a value (R20).
// The database decides every rule (app.goal_guard and friends); this page only offers what the
// signed-in leader may do.
// -------------------------------------------------------------------------------------
import { useState, type CSSProperties } from 'react';
import { Link } from 'react-router-dom';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { partlySaved } from '../../lib/saveBanner';
import { friendlyError } from '../../data/errors';
import { FOCUS_AREAS, focusName } from '../../data/focus';
import { byId, useUnits } from '../../data/reference';
import { hasRole, ledUnitIds, useMe } from '../../auth/useMe';
import { todayIso } from '../../data/sundays';
import {
  GOAL_STATUS_LABEL,
  GOAL_STATUS_TONE,
  progressPercent,
  quarterStart,
  useGoalProgress,
  useGoals,
  useGoalsIDecide,
  useGoalsOverview,
  useGoalSupports,
  type Goal,
} from '../../data/goals';
import type { Database } from '../../lib/database.types';
import { LoadingState } from '../../components/LoadingState';
import { BentoRing } from '../../components/BentoRing';
import { Tabs, type TabItem } from '../../components/Tabs';

const { Card, Button, TextField, SelectField, Notice, Chip, StatTile } = TEC;
type FocusArea = Database['public']['Enums']['focus_area'];

export function Goals() {
  const me = useMe();
  const units = useUnits();
  const [today] = useState(todayIso);
  const thisYear = Number(today.slice(0, 4));
  // From October the leadership is setting next year's goals, so open on it.
  const [year, setYear] = useState(Number(today.slice(5, 7)) >= 10 ? thisYear + 1 : thisYear);
  const goals = useGoals(year);
  const supports = useGoalSupports();
  const overview = useGoalsOverview(year);
  const progress = useGoalProgress();
  const iDecide = useGoalsIDecide(year);

  // Church goals are entered by the Resident Pastor or the Operations Lead.
  const entersChurch = hasRole(me.data, 'resident_pastor', 'operations_lead');
  const unitMap = byId(units.data);
  // Migration 58 (review 62, Z07): the Leadership team has no team goals.
  const led = ledUnitIds(me.data).filter((id) => !unitMap.get(id)?.is_leadership);
  const decides = (g: Goal) => (iDecide.data ?? []).includes(g.id);
  const keeps = (g: Goal) => (g.unit_id ? led.includes(g.unit_id) : entersChurch);

  const all = goals.data ?? [];
  const church = all.filter((g) => !g.unit_id);
  const team = all.filter((g) => !!g.unit_id);
  const supportsOf = (teamGoal: string) => (supports.data ?? []).filter((s) => s.team_goal_id === teamGoal).map((s) => s.church_goal_id);
  const servingTeamGoals = (churchGoal: string) =>
    team.filter((t) => (supports.data ?? []).some((s) => s.team_goal_id === t.id && s.church_goal_id === churchGoal));
  const ov = new Map((overview.data ?? []).map((o) => [o.goal_id, o]));
  const latest = (goalId: string) => (progress.data ?? []).filter((x) => x.goal_id === goalId).at(-1);
  // Team goals waiting for this leader's decision.
  const waiting = team.filter((g) => g.status === 'submitted' && decides(g));
  const approvedCount = all.filter((g) => g.status === 'approved').length;
  const draftOrSubmitted = all.filter((g) => g.status === 'draft' || g.status === 'submitted').length;
  const approvedPct = all.length > 0 ? Math.round((approvedCount / all.length) * 100) : 0;
  const yearTabs: TabItem<string>[] = [thisYear - 1, thisYear, thisYear + 1, thisYear + 2].map((y) => ({
    id: String(y),
    label: String(y),
  }));
  const err = goals.error ?? supports.error ?? overview.error ?? progress.error;

  return (
    <>
      <section className="bento-hero-grid" aria-label={`Goals ${year} overview`}>
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">Planning</span>
              <h1 className="bento-hero-title">Goals {year}</h1>
              <p className="bento-hero-sub">
                Every project serves a goal. Leadership sets the church&rsquo;s goals for the year; each team sets goals that
                serve them.
              </p>
            </div>
            {all.length > 0 && <BentoRing pct={approvedPct} label="Approved" />}
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>Church goals</dt>
              <dd>{church.length}</dd>
              <span>set for {year}</span>
            </div>
            <div>
              <dt>Team goals</dt>
              <dd>{team.length}</dd>
              <span>serving church</span>
            </div>
            <div>
              <dt>Waiting for you</dt>
              <dd>{waiting.length}</dd>
              <span>to decide</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            <Link to="/year-plan" className="tec-btn tec-btn-lime tec-btn-sm">
              Year plan
            </Link>
            <Link to="/projects" className="bento-hero-ghost">
              Projects
            </Link>
            <Link to="/projects/new" className="bento-hero-ghost">
              + New project
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <div className="bento-signals">
            <StatTile label="Approved" value={approvedCount} note={`of ${all.length} goal${all.length === 1 ? '' : 's'}`} />
            <StatTile label="In draft / review" value={draftOrSubmitted} note="still being finalised" />
            <StatTile
              label="Waiting for you"
              value={waiting.length}
              note="team goals to approve"
              tone={waiting.length ? 'brand' : 'default'}
            />
          </div>
          <Card title="Planning year">
            <div className="bento-control-group">
              <span className="bento-control-label">Switch year</span>
              <Tabs
                label="Goal year"
                items={yearTabs}
                value={String(year)}
                onChange={(v) => setYear(Number(v))}
                idPrefix="goals-year"
              />
            </div>
          </Card>
        </div>
      </section>

      {err && <Notice tone="danger">{friendlyError(err)}</Notice>}
      {goals.isPending && <LoadingState variant="card" />}

      {waiting.length > 0 && (
        <Card title={`Team goals waiting for you (${waiting.length})`}>
          {waiting.map((g) => (
            <GoalRow key={g.id} g={g} who={unitMap.get(g.unit_id!)?.name ?? 'Team'} canDecide canKeep={false} latestValue={latest(g.id)?.value} today={today} />
          ))}
        </Card>
      )}

      <Card title={`Church goals (${church.length})`}>
        {church.length === 0 && !goals.isPending && (
          <p style={{ margin: 0 }}>No church goals for {year} yet{entersChurch ? '' : '; the Resident Pastor or Operations Lead enters them as the leadership agrees them'}.</p>
        )}
        {church.map((g) => {
          const o = ov.get(g.id);
          const serving = servingTeamGoals(g.id);
          return (
            <div key={g.id} className="app-goal">
              <GoalRow g={g} who="Church" canDecide={decides(g)} canKeep={keeps(g)} latestValue={o?.latest_value ?? undefined} today={today} />
              <p className="type-caption" style={{ margin: 0 }}>
                {o ? `${o.projects} project${o.projects === 1 ? '' : 's'} serving it (${o.projects_done} done), ${o.team_goals} team goal${o.team_goals === 1 ? '' : 's'}` : ''}
                {serving.length > 0 && `: ${serving.map((t) => `${unitMap.get(t.unit_id!)?.name ?? 'Team'} – ${t.statement}`).join('; ')}`}
              </p>
            </div>
          );
        })}
        {entersChurch && <NewGoal year={year} unitId={null} churchGoals={[]} />}
      </Card>

      {/* Team goals: the leader's own teams first (to draft), then every team's (to read). */}
      {led.map((u) => (
        <Card key={u} title={`${unitMap.get(u)?.name ?? 'Team'} goals`}>
          {team
            .filter((g) => g.unit_id === u)
            .map((g) => (
              <div key={g.id} className="app-goal">
                <GoalRow g={g} who={unitMap.get(u)?.name ?? 'Team'} canDecide={decides(g)} canKeep={keeps(g)} latestValue={latest(g.id)?.value} today={today} />
                <SupportsEditor g={g} churchGoals={church} linked={supportsOf(g.id)} editable={keeps(g) && g.status === 'draft'} />
              </div>
            ))}
          <NewGoal year={year} unitId={u} churchGoals={church} />
        </Card>
      ))}
      <Card title="Every team's goals">
        {team.filter((g) => !led.includes(g.unit_id!)).length === 0 && <p style={{ margin: 0 }}>No other team goals for {year} yet.</p>}
        {team
          .filter((g) => !led.includes(g.unit_id!))
          .map((g) => (
            <div key={g.id} className="app-goal">
              <GoalRow g={g} who={unitMap.get(g.unit_id!)?.name ?? 'Team'} canDecide={decides(g)} canKeep={false} latestValue={latest(g.id)?.value} today={today} />
              <p className="type-caption" style={{ margin: 0 }}>
                Serves: {supportsOf(g.id).map((id) => church.find((c) => c.id === id)?.statement ?? 'a church goal').join('; ') || '—'}
              </p>
            </div>
          ))}
      </Card>
    </>
  );
}

// One goal: what it says, its status and progress, and the actions this leader may take.
function GoalRow({
  g,
  who,
  canDecide,
  canKeep,
  latestValue,
  today,
}: {
  g: Goal;
  who: string;
  canDecide: boolean;
  canKeep: boolean;
  latestValue: number | null | undefined;
  today: string;
}) {
  const qc = useQueryClient();
  const [note, setNote] = useState('');
  const [value, setValue] = useState('');
  const [confirmDelete, setConfirmDelete] = useState(false);
  const refresh = () => {
    qc.invalidateQueries({ queryKey: ['goals'] });
    qc.invalidateQueries({ queryKey: ['goals-overview'] });
    qc.invalidateQueries({ queryKey: ['goal-progress'] });
  };
  const setStatus = useMutation({
    mutationFn: async ({ seen, ...patch }: { status: Goal['status']; decision_note?: string | null; seen?: string }) => {
      let q = supabase.from('goals').update(patch).eq('id', g.id);
      if (seen) q = q.eq('updated_at', seen);
      const { data, error } = await q.select('id');
      if (error) throw error;
      if (!data?.length) throw new Error('This goal changed since the page loaded: refresh and read it again before approving');
    },
    onSuccess: refresh,
  });
  const record = useMutation({
    mutationFn: async () => {
      const n = Number(value);
      if (!/^\d+$/.test(value.trim()) || n > 1000000) throw new Error('Type a whole number');
      const { error } = await supabase
        .from('goal_progress')
        .upsert({ goal_id: g.id, quarter: quarterStart(today), value: n }, { onConflict: 'goal_id,quarter' });
      if (error) throw error;
    },
    onSuccess: () => {
      setValue('');
      refresh();
    },
  });
  const del = useMutation({
    mutationFn: async () => {
      const { error } = await supabase.from('goals').delete().eq('id', g.id).select('id').single();
      if (error) throw error;
    },
    onSuccess: refresh,
  });

  const pct = progressPercent(g, latestValue);
  const isChurch = !g.unit_id;
  // Progress for this quarter, while the goal's year has begun and the goal is approved.
  const canRecord = canKeep && g.status === 'approved' && Number(today.slice(0, 4)) === g.goal_year;
  const failed = setStatus.error ?? record.error ?? del.error;
  return (
    <>
      <div className="tec-row" style={{ padding: 0, justifyContent: 'space-between', flexWrap: 'wrap' }}>
        <strong>
          {who}: {g.statement}
        </strong>
        <span className="tec-row" style={{ padding: 0 }}>
          <Chip tone="info">{focusName(g.focus_area)}</Chip>
          <Chip tone={GOAL_STATUS_TONE[g.status]}>{GOAL_STATUS_LABEL[g.status]}</Chip>
        </span>
      </div>
      {g.measure && (
        <p className="type-caption" style={{ margin: 0 }}>
          {g.measure}: {g.baseline ?? '—'} → {g.target ?? '—'}
          {latestValue !== null && latestValue !== undefined ? ` · latest ${latestValue}` : ''}
        </p>
      )}
      {pct !== null && (
        // .app-hbar-row: label | animated bar | % value — replaces the thin .app-bar.
        <div className="app-hbar-row" style={{ marginTop: 'var(--space-1)' }} role="img" aria-label={`${pct}% of the way to the target`}>
          <span className="app-hbar-label">{g.measure ?? 'Progress'}</span>
          <div className="app-hbar-track" aria-hidden="true">
            <div className="app-hbar-fill" style={{ '--w': `${pct}%` } as unknown as CSSProperties} />
          </div>
          <span className="app-hbar-val">{pct}%</span>
        </div>
      )}
      {g.status === 'draft' && g.decision_note && <Notice tone="warn">Sent back: {g.decision_note}</Notice>}
      <div className="tec-row" style={{ padding: 0, flexWrap: 'wrap' }}>
        {/* Church goals are approved directly by the Resident Pastor; team goals are submitted. */}
        {isChurch && canDecide && g.status === 'draft' && (
          // SECURITY REVIEW 32 (J01): approve only the words shown; if the Operations Lead changed the
          // draft since this page loaded, the update matches no row and the Pastor is told.
          <span style={{ display: 'flex', flexDirection: 'column', gap: 'var(--space-1)', alignItems: 'flex-start' }}>
            <Button variant="primary" disabled={setStatus.isPending} onClick={() => setStatus.mutate({ status: 'approved', seen: g.updated_at })}>
              Approve
            </Button>
            <span className="type-caption">Agreed with the leadership</span>
          </span>
        )}
        {!isChurch && canKeep && g.status === 'draft' && (
          <Button variant="primary" disabled={setStatus.isPending} onClick={() => setStatus.mutate({ status: 'submitted' })}>
            Submit for approval
          </Button>
        )}
        {!isChurch && canDecide && g.status === 'submitted' && (
          <>
            <Button variant="primary" disabled={setStatus.isPending} onClick={() => setStatus.mutate({ status: 'approved' })}>
              Approve
            </Button>
            <TextField id={`g-note-${g.id}`} label="Note if sending back" value={note} maxLength={1000} onChange={(e) => setNote(e.target.value)} />
            <Button variant="secondary" disabled={setStatus.isPending} onClick={() => setStatus.mutate({ status: 'draft', decision_note: note.trim() || null })}>
              Send back
            </Button>
          </>
        )}
        {canDecide && g.status === 'approved' && (
          <Button variant="quiet" disabled={setStatus.isPending} onClick={() => setStatus.mutate({ status: 'draft', decision_note: null })}>
            Reopen as a draft
          </Button>
        )}
        {(canKeep || canDecide) && g.status === 'approved' && (
          <Button variant="quiet" disabled={setStatus.isPending} onClick={() => setStatus.mutate({ status: 'retired' })}>
            Retire
          </Button>
        )}
        {canKeep && g.status === 'draft' && (
          confirmDelete ? (
            <>
              <Button variant="quiet" disabled={del.isPending} onClick={() => { del.mutate(); setConfirmDelete(false); }}>
                Confirm delete
              </Button>
              <Button variant="quiet" onClick={() => setConfirmDelete(false)}>
                Cancel
              </Button>
            </>
          ) : (
            <Button variant="quiet" disabled={del.isPending} onClick={() => setConfirmDelete(true)}>
              Delete
            </Button>
          )
        )}
        {canRecord && g.measure && (
          <>
            <TextField id={`g-val-${g.id}`} label="This quarter's figure" inputMode="numeric" value={value} onChange={(e) => setValue(e.target.value)} />
            <Button variant="secondary" disabled={record.isPending || !value} onClick={() => record.mutate()}>
              Record
            </Button>
          </>
        )}
      </div>
      {confirmDelete && <Notice tone="warn">Delete this draft goal? This cannot be undone.</Notice>}
      {failed && <Notice tone="danger">{friendlyError(failed)}</Notice>}
    </>
  );
}

// A team goal's links to church goals, chosen while it is a draft.
function SupportsEditor({ g, churchGoals, linked, editable }: { g: Goal; churchGoals: Goal[]; linked: string[]; editable: boolean }) {
  const qc = useQueryClient();
  const [choice, setChoice] = useState('');
  const refresh = () => {
    qc.invalidateQueries({ queryKey: ['goal-supports'] });
    qc.invalidateQueries({ queryKey: ['goals-overview'] });
  };
  const add = useMutation({
    mutationFn: async () => {
      const { error } = await supabase.from('goal_supports').insert({ team_goal_id: g.id, church_goal_id: choice });
      if (error) throw error;
    },
    onSuccess: () => {
      setChoice('');
      refresh();
    },
  });
  const remove = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('goal_supports').delete().eq('team_goal_id', g.id).eq('church_goal_id', id).select('team_goal_id').single();
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  const offer = churchGoals.filter((c) => c.status === 'approved' && !linked.includes(c.id));
  return (
    <>
      <p className="type-caption" style={{ margin: 0 }}>
        Serves: {linked.map((id) => churchGoals.find((c) => c.id === id)?.statement ?? 'a church goal').join('; ') || 'no church goal yet (needed to submit)'}
      </p>
      {editable && (
        <div className="tec-row" style={{ padding: 0 }}>
          <SelectField
            id={`g-sup-${g.id}`}
            label="Serves the church goal"
            value={choice}
            onChange={(e) => setChoice(e.target.value)}
            options={[{ value: '', label: offer.length ? 'Choose a church goal' : 'No approved church goals for this year yet' }, ...offer.map((c) => ({ value: c.id, label: c.statement }))]}
          />
          <Button variant="secondary" disabled={!choice || add.isPending} onClick={() => add.mutate()}>
            Link
          </Button>
          {linked.map((id) => (
            <Button key={id} variant="quiet" disabled={remove.isPending} onClick={() => remove.mutate(id)}>
              Unlink {churchGoals.find((c) => c.id === id)?.statement ?? ''}
            </Button>
          ))}
        </div>
      )}
      {(add.isError || remove.isError) && <Notice tone="danger">{friendlyError(add.error ?? remove.error)}</Notice>}
    </>
  );
}

// A new goal, as a draft: for the church (Resident Pastor) or a team (its Team Lead).
function NewGoal({ year, unitId, churchGoals }: { year: number; unitId: string | null; churchGoals: Goal[] }) {
  const qc = useQueryClient();
  const [v, setV] = useState({ statement: '', focus_area: 'discipleship' as FocusArea, measure: '', baseline: '', target: '', serves: '' });
  const [err, setErr] = useState('');
  const add = useMutation({
    mutationFn: async () => {
      const num = (s: string) => (s.trim() === '' ? null : Number(s));
      const { data, error } = await supabase
        .from('goals')
        .insert({
          unit_id: unitId,
          goal_year: year,
          statement: v.statement.trim(),
          focus_area: v.focus_area,
          measure: v.measure.trim() || null,
          baseline: v.measure.trim() ? num(v.baseline) : null,
          target: v.measure.trim() ? num(v.target) : null,
        })
        .select('id')
        .single();
      if (error) throw error;
      // A team goal is linked at once to the church goal chosen (it can't be submitted without one).
      if (unitId && v.serves) {
        const { error: e2 } = await supabase.from('goal_supports').insert({ team_goal_id: data.id, church_goal_id: v.serves });
        if (e2) throw partlySaved(e2); // the goal exists, but is not linked yet
      }
    },
    onSuccess: () => {
      setV({ statement: '', focus_area: 'discipleship', measure: '', baseline: '', target: '', serves: '' });
      qc.invalidateQueries({ queryKey: ['goals'] });
      qc.invalidateQueries({ queryKey: ['goal-supports'] });
      qc.invalidateQueries({ queryKey: ['goals-overview'] });
    },
  });
  function submit() {
    const bad = (s: string) => s.trim() !== '' && (!/^\d+$/.test(s.trim()) || Number(s) > 1000000);
    if (v.statement.trim().length < 3) return setErr('Write the goal');
    if (bad(v.baseline) || bad(v.target)) return setErr('Baseline and target are whole numbers');
    if ((v.baseline.trim() || v.target.trim()) && !v.measure.trim()) return setErr('Say what is counted');
    setErr('');
    add.mutate();
  }
  const approved = churchGoals.filter((c) => c.status === 'approved');
  return (
    <details>
      <summary>{unitId ? 'Draft a team goal' : 'Add a church goal'}</summary>
      <div className="app-form">
        <div className="tec-fields">
          <TextField id={`ng-st-${unitId ?? 'c'}`} label="Goal" hint={err ? `– ${err}` : 'e.g. Grow Greatness Communities from 6 to 10'} maxLength={300} value={v.statement} onChange={(e) => setV({ ...v, statement: e.target.value })} />
          <SelectField
            id={`ng-fa-${unitId ?? 'c'}`}
            label="Focus area"
            value={v.focus_area}
            onChange={(e) => setV({ ...v, focus_area: e.target.value as FocusArea })}
            options={FOCUS_AREAS.map((a) => ({ value: a.key, label: a.name }))}
          />
          {unitId && (
            <SelectField
              id={`ng-sv-${unitId}`}
              label="Serves the church goal"
              value={v.serves}
              onChange={(e) => setV({ ...v, serves: e.target.value })}
              options={[{ value: '', label: approved.length ? 'Choose (needed to submit)' : 'No approved church goals yet' }, ...approved.map((c) => ({ value: c.id, label: c.statement }))]}
            />
          )}
          <TextField id={`ng-me-${unitId ?? 'c'}`} label="Measure" hint="(optional) what is counted" maxLength={120} value={v.measure} onChange={(e) => setV({ ...v, measure: e.target.value })} />
          <TextField id={`ng-ba-${unitId ?? 'c'}`} label="Baseline" hint="(optional)" inputMode="numeric" value={v.baseline} onChange={(e) => setV({ ...v, baseline: e.target.value })} />
          <TextField id={`ng-ta-${unitId ?? 'c'}`} label="Target" hint="(optional)" inputMode="numeric" value={v.target} onChange={(e) => setV({ ...v, target: e.target.value })} />
        </div>
        {add.isError && <Notice tone="danger">{friendlyError(add.error)}</Notice>}
        <div>
          <Button variant="secondary" disabled={add.isPending} onClick={submit}>
            {add.isPending ? 'Saving…' : 'Save as a draft'}
          </Button>
        </div>
      </div>
    </details>
  );
}
