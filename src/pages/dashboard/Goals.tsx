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
//   * Migration 87 (Paul, 27 Dec 2026): each goal shows its lead, network priority and quarterly
//     scorecard (GoalScorecard), and the year's risks, resources and support requests sit below
//     the church goals (GoalPlanItems). A draft can now be edited, so these can be added to it.
// The database decides every rule (app.goal_guard and friends); this page only offers what the
// signed-in leader may do.
// -------------------------------------------------------------------------------------
import { useState, type CSSProperties } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { partlySaved } from '../../lib/saveBanner';
import { friendlyError } from '../../data/errors';
import { FOCUS_AREAS, focusName } from '../../data/focus';
import { byId, useLeaders, useUnits } from '../../data/reference';
import { hasRole, ledUnitIds, useMe } from '../../auth/useMe';
import { todayIso } from '../../data/sundays';
import {
  GOAL_STATUS_LABEL,
  GOAL_STATUS_TONE,
  NETWORK_PRIORITY_LABEL,
  parseCount,
  progressPercent,
  useGoalProgress,
  useGoals,
  useGoalsIDecide,
  useGoalsOverview,
  useGoalSupports,
  type Goal,
  type GoalProgress,
  type NetworkPriority,
} from '../../data/goals';
import type { Database } from '../../lib/database.types';
import { LoadingState } from '../../components/LoadingState';
import { BentoRing } from '../../components/BentoRing';
import { Tabs, type TabItem } from '../../components/Tabs';
import { GoalScorecard, LeadFields } from './GoalScorecard';
import { GoalPlanItems } from './GoalPlanItems';

const { Card, Button, TextField, SelectField, Notice, Chip, StatTile } = TEC;
type FocusArea = Database['public']['Enums']['focus_area'];

export function Goals() {
  const me = useMe();
  const units = useUnits();
  const [today] = useState(todayIso);
  const thisYear = Number(today.slice(0, 4));
  // From October the leadership is setting next year's goals, so open on it.
  // "Needs your attention" links here with the year of the goal to decide (29 Dec 2026).
  const [params] = useSearchParams();
  const asked = Number(params.get('year'));
  const [year, setYear] = useState(
    asked >= thisYear - 1 && asked <= thisYear + 2 ? asked : Number(today.slice(5, 7)) >= 10 ? thisYear + 1 : thisYear,
  );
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
  const quarters = (goalId: string) => (progress.data ?? []).filter((x) => x.goal_id === goalId);
  // The latest figure: a quarter may hold a status only (migration 87).
  const latest = (goalId: string) => quarters(goalId).filter((x) => x.value !== null).at(-1);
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
            <GoalRow key={g.id} g={g} who={unitMap.get(g.unit_id!)?.name ?? 'Team'} canDecide canKeep={false} latestValue={latest(g.id)?.value} quarters={quarters(g.id)} today={today} />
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
              <GoalRow g={g} who="Church" canDecide={decides(g)} canKeep={keeps(g)} latestValue={o?.latest_value ?? undefined} quarters={quarters(g.id)} today={today} />
              <p className="type-caption" style={{ margin: 0 }}>
                {o ? `${o.projects} project${o.projects === 1 ? '' : 's'} serving it (${o.projects_done} done), ${o.team_goals} team goal${o.team_goals === 1 ? '' : 's'}` : ''}
                {serving.length > 0 && `: ${serving.map((t) => `${unitMap.get(t.unit_id!)?.name ?? 'Team'} – ${t.statement}`).join('; ')}`}
              </p>
            </div>
          );
        })}
        {/* Open while there are no goals, so what a goal can hold is seen without a click (27 Dec 2026). */}
        {entersChurch && goals.data && <GoalForm key={`${year}-${church.length === 0}`} year={year} unitId={null} churchGoals={[]} startOpen={church.length === 0} />}
      </Card>

      <GoalPlanItems year={year} canKeep={entersChurch} />

      {/* Team goals: the leader's own teams first (to draft), then every team's (to read). */}
      {led.map((u) => (
        <Card key={u} title={`${unitMap.get(u)?.name ?? 'Team'} goals`}>
          {team
            .filter((g) => g.unit_id === u)
            .map((g) => (
              <div key={g.id} className="app-goal">
                <GoalRow g={g} who={unitMap.get(u)?.name ?? 'Team'} canDecide={decides(g)} canKeep={keeps(g)} latestValue={latest(g.id)?.value} quarters={quarters(g.id)} today={today} />
                <SupportsEditor g={g} churchGoals={church} linked={supportsOf(g.id)} editable={keeps(g) && g.status === 'draft'} />
              </div>
            ))}
          <GoalForm year={year} unitId={u} churchGoals={church} />
        </Card>
      ))}
      <Card title="Every team's goals">
        {team.filter((g) => !led.includes(g.unit_id!)).length === 0 && <p style={{ margin: 0 }}>No other team goals for {year} yet.</p>}
        {team
          .filter((g) => !led.includes(g.unit_id!))
          .map((g) => (
            <div key={g.id} className="app-goal">
              <GoalRow g={g} who={unitMap.get(g.unit_id!)?.name ?? 'Team'} canDecide={decides(g)} canKeep={false} latestValue={latest(g.id)?.value} quarters={quarters(g.id)} today={today} />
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
  quarters,
  today,
}: {
  g: Goal;
  who: string;
  canDecide: boolean;
  canKeep: boolean;
  latestValue: number | null | undefined;
  quarters: GoalProgress[];
  today: string;
}) {
  const qc = useQueryClient();
  const [note, setNote] = useState('');
  const leaders = useLeaders();
  const [confirmDelete, setConfirmDelete] = useState(false);
  const refresh = () => {
    qc.invalidateQueries({ queryKey: ['goals'] });
    qc.invalidateQueries({ queryKey: ['waiting-decisions'] });
    qc.invalidateQueries({ queryKey: ['goals-overview'] });
    qc.invalidateQueries({ queryKey: ['goal-progress'] });
  };
  const setStatus = useMutation({
    mutationFn: async ({ seen, ...patch }: { status: Goal['status']; decision_note?: string | null; seen?: string }) => {
      let q = supabase.from('goals').update(patch).eq('id', g.id);
      if (seen) q = q.eq('updated_at', seen);
      const { data, error } = await q.select('id');
      if (error) throw error;
      if (!data?.length) throw new Error('This goal changed since the page loaded: refresh and read it again before deciding');
    },
    onSuccess: refresh,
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
  // "Ada Obi (Soul Winning Lead)", or whichever half is recorded.
  const leadName = leaders.data?.find((l) => l.id === g.lead_user_id)?.display_name;
  const lead = leadName && g.lead_role ? `${leadName} (${g.lead_role})` : (leadName ?? g.lead_role);
  const failed = setStatus.error ?? del.error;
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
          {/* Review 108 (K05): fixed at approval, so the approver sees them without opening anything. */}
          {[g.q1_target, g.q2_target, g.q3_target].map((t, i) => (t === null ? '' : ` · Q${i + 1} target ${t}`)).join('')}
          {latestValue !== null && latestValue !== undefined ? ` · latest ${latestValue}` : ''}
        </p>
      )}
      {(lead || g.network_priority) && (
        <p className="type-caption" style={{ margin: 0 }}>
          {[lead && `Lead: ${lead}`, g.network_priority && `Network priority: ${NETWORK_PRIORITY_LABEL[g.network_priority]}`].filter(Boolean).join(' · ')}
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
            {/* SECURITY REVIEW 108 (K01): as for church goals, only the version on screen is decided;
                a Team Lead could otherwise withdraw, change and resubmit it in the meantime. */}
            <Button variant="primary" disabled={setStatus.isPending} onClick={() => setStatus.mutate({ status: 'approved', seen: g.updated_at })}>
              Approve
            </Button>
            <TextField id={`g-note-${g.id}`} label="Note if sending back" value={note} maxLength={1000} onChange={(e) => setNote(e.target.value)} />
            <Button variant="secondary" disabled={setStatus.isPending} onClick={() => setStatus.mutate({ status: 'draft', decision_note: note.trim() || null, seen: g.updated_at })}>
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
      </div>
      {confirmDelete && <Notice tone="warn">Delete this draft goal? This cannot be undone.</Notice>}
      {failed && <Notice tone="danger">{friendlyError(failed)}</Notice>}
      {/* Keyed by the last change, so an edit saved elsewhere refills the form. */}
      {canKeep && g.status === 'draft' && <GoalForm key={`${g.id}-${g.updated_at}`} year={g.goal_year} unitId={g.unit_id} churchGoals={[]} draft={g} />}
      <GoalScorecard g={g} rows={quarters} canKeep={canKeep} today={today} />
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

// A goal's words and figures: a new goal (saved as a draft), or a draft being changed. A team's
// links to church goals are chosen here for a new goal and in SupportsEditor for a draft.
function GoalForm({ year, unitId, churchGoals, draft, startOpen }: { year: number; unitId: string | null; churchGoals: Goal[]; draft?: Goal; startOpen?: boolean }) {
  const qc = useQueryClient();
  const leaders = useLeaders();
  const text = (n: number | null | undefined) => (n === null || n === undefined ? '' : String(n));
  const start = {
    statement: draft?.statement ?? '',
    focus_area: draft?.focus_area ?? ('discipleship' as FocusArea),
    measure: draft?.measure ?? '',
    baseline: text(draft?.baseline),
    q1: text(draft?.q1_target),
    q2: text(draft?.q2_target),
    q3: text(draft?.q3_target),
    target: text(draft?.target),
    network_priority: draft?.network_priority ?? ('' as NetworkPriority | ''),
    lead_user_id: draft?.lead_user_id ?? '',
    lead_role: draft?.lead_role ?? '',
    serves: '',
  };
  const [v, setV] = useState(start);
  const [err, setErr] = useState('');
  const save = useMutation({
    mutationFn: async () => {
      const num = (s: string) => parseCount(s) ?? null; // submit() has refused anything not a count
      const row = {
        statement: v.statement.trim(),
        focus_area: v.focus_area,
        measure: v.measure.trim() || null,
        baseline: num(v.baseline),
        q1_target: num(v.q1),
        q2_target: num(v.q2),
        q3_target: num(v.q3),
        target: num(v.target),
        network_priority: v.network_priority || null,
        lead_user_id: v.lead_user_id || null,
        lead_role: v.lead_role.trim() || null,
      };
      if (draft) {
        // Only the version on screen is changed, so two keepers never overwrite each other unseen.
        const { data, error } = await supabase.from('goals').update(row).eq('id', draft.id).eq('updated_at', draft.updated_at).select('id');
        if (error) throw error;
        if (!data?.length) throw new Error('This goal changed since the page loaded: refresh and make your change again');
        return;
      }
      const { data, error } = await supabase
        .from('goals')
        .insert({ ...row, unit_id: unitId, goal_year: year })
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
      if (!draft) setV(start);
      qc.invalidateQueries({ queryKey: ['goals'] });
      qc.invalidateQueries({ queryKey: ['waiting-decisions'] });
      qc.invalidateQueries({ queryKey: ['goal-supports'] });
      qc.invalidateQueries({ queryKey: ['goals-overview'] });
    },
  });
  function submit() {
    const figures = [v.baseline, v.q1, v.q2, v.q3, v.target];
    if (v.statement.trim().length < 3) return setErr('Write the goal');
    if (figures.some((s) => parseCount(s) === undefined)) return setErr('Baseline and targets are whole numbers');
    if (figures.some((s) => s.trim()) && !v.measure.trim()) return setErr('Say what is counted');
    setErr('');
    save.mutate();
  }
  const approved = churchGoals.filter((c) => c.status === 'approved');
  const id = (k: string) => `ng-${k}-${draft?.id ?? unitId ?? 'c'}`;
  const figure = (k: 'baseline' | 'q1' | 'q2' | 'q3' | 'target', label: string) => (
    <TextField id={id(k)} label={label} hint="(optional)" inputMode="numeric" value={v[k]} onChange={(e) => setV({ ...v, [k]: e.target.value })} />
  );
  return (
    <details className={draft ? 'app-details' : undefined} open={startOpen || undefined}>
      <summary>{draft ? 'Edit this draft' : unitId ? 'Draft a team goal' : 'Add a church goal'}</summary>
      <div className="app-form">
        <div className="tec-fields">
          <TextField id={id('st')} label="Goal" hint={err ? `– ${err}` : 'e.g. Grow Greatness Communities from 6 to 10'} maxLength={300} value={v.statement} onChange={(e) => setV({ ...v, statement: e.target.value })} />
          <SelectField
            id={id('fa')}
            label="Focus area"
            value={v.focus_area}
            onChange={(e) => setV({ ...v, focus_area: e.target.value as FocusArea })}
            options={FOCUS_AREAS.map((a) => ({ value: a.key, label: a.name }))}
          />
          <SelectField
            id={id('np')}
            label="Network priority"
            hint="(optional)"
            value={v.network_priority}
            onChange={(e) => setV({ ...v, network_priority: e.target.value as NetworkPriority | '' })}
            options={[{ value: '', label: 'None' }, ...Object.entries(NETWORK_PRIORITY_LABEL).map(([value, label]) => ({ value, label }))]}
          />
          {unitId && !draft && (
            <SelectField
              id={id('sv')}
              label="Serves the church goal"
              value={v.serves}
              onChange={(e) => setV({ ...v, serves: e.target.value })}
              options={[{ value: '', label: approved.length ? 'Choose (needed to submit)' : 'No approved church goals yet' }, ...approved.map((c) => ({ value: c.id, label: c.statement }))]}
            />
          )}
          <TextField id={id('me')} label="Measure" hint="(optional) what is counted" maxLength={120} value={v.measure} onChange={(e) => setV({ ...v, measure: e.target.value })} />
        </div>
        <div className="tec-fields app-fields-narrow">
          {figure('baseline', 'Baseline')}
          {figure('q1', 'Q1 target')}
          {figure('q2', 'Q2 target')}
          {figure('q3', 'Q3 target')}
          {figure('target', 'Year-end target')}
        </div>
        {!draft && (
          <p className="type-caption" style={{ margin: 0 }}>
            Once saved, the goal has its quarterly scorecard: figure, status, wins, challenges and adjustments.
          </p>
        )}
        <LeadFields idPrefix={id('ld')} v={v} onChange={setV} leaders={leaders.data ?? []} />
        {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
        <div>
          <Button variant="secondary" disabled={save.isPending} onClick={submit}>
            {save.isPending ? 'Saving…' : draft ? 'Save changes' : 'Save as a draft'}
          </Button>
        </div>
      </div>
    </details>
  );
}
