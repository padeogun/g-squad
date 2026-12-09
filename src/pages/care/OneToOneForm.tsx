// -------------------------------------------------------------------------------------
// Team Lead One-to-One (one per member per team per quarter). Sections follow the focus
// areas agreed on 23 and 25 Oct 2026:
//   1. Serving: how they are finding it and any support needed.
//   2. Sense of family as a team member.
//   3. Competence in their role or unit.
//   4. Personal walk with God: restricted (the writing Team Lead, the G-Squad Coordinator and
//      the Resident Pastor; every view logged), saved through set_one_to_one_walk.
//   5. ASHLIE values: one lived out and one to grow in, with a note. Never scored (R20).
//   6. Leadership questions being asked when it was held.
//   7. A development goal and serving notes.
//   8. Growing in the four focus areas (migration 33): one area to grow in this quarter, a
//      next step, and how the step agreed last time went. A commitment, never a score.
// Recording also offers a Values in Action recognition (shared only with their agreement,
// R19) and a pastoral check-in flag (pastoral matters are not written in the one-to-one).
// Only the Team Lead who wrote it edits it; others who may read it see it read-only.
// A saved one opens as the story view (design option C, 9 Dec 2026): a navy header with the
// quick answers, then cards that read as text; the writer's Edit button shows the form.
// -------------------------------------------------------------------------------------
import { useEffect, useRef, useState, type FormEvent } from 'react';
import { Link, useNavigate, useParams, useSearchParams } from 'react-router-dom';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { byId, useUnits } from '../../data/reference';
import { usePersonNames } from '../../data/people';
import { shortDate, todayIso } from '../../data/sundays';
import {
  FEELINGS,
  heldOnMax,
  heldOnProblem,
  promptsFor,
  quarterLabel,
  quarterStart,
  saveErrorMessage,
  SUPPORT,
  useAnswers,
  useCoreValues,
  useOneToOne,
  usePrompts,
  walkAccess,
  type OneToOne,
} from '../../data/oneToOnes';
import { hasRole, ledUnitIds, useMe } from '../../auth/useMe';
import { NotFound } from '../NotFound';
import { engagementFacts, usePersonEngagement } from '../../data/attendance';
import { FOCUS_AREAS, focusName, GROWTH_PROGRESS, previousQuarter, type FocusArea, type GrowthProgress } from '../../data/focus';
import { LoadingState } from '../../components/LoadingState';
import { AutoText } from '../../components/AutoText';
// Migration 63: leader resources shown where they are needed.
import { ResourcesHere } from '../../components/ResourcesHere';

const { SectionHeading, Card, Notice, Button, TextField, SelectField, Checkbox, Chip } = TEC;

export function OneToOneForm() {
  const { id } = useParams();
  const [params] = useSearchParams();
  const existing = useOneToOne(id);
  if (id && existing.isPending) return <LoadingState />;
  if (id && existing.error) return <Notice tone="danger">{friendlyError(existing.error)}</Notice>;
  if (id && !existing.data) return <NotFound />;
  const unitId = existing.data?.unit_id ?? params.get('unit') ?? '';
  const personId = existing.data?.person_id ?? params.get('person') ?? '';
  if (!unitId || !personId) return <NotFound />;
  return <Form key={existing.data?.id ?? 'new'} oto={existing.data ?? null} unitId={unitId} personId={personId} />;
}

type Vals = {
  held_on: string;
  feeling: string;
  support_needed: string;
  sense_of_family: string;
  competence: string;
  value_lived_id: string;
  value_lived_note: string;
  value_to_grow_id: string;
  value_to_grow_note: string;
  development_goal: string;
  notes: string;
  growth_area: string;
  growth_step: string;
  last_step: string;
};

function Form({ oto, unitId, personId }: { oto: OneToOne | null; unitId: string; personId: string }) {
  const me = useMe();
  const qc = useQueryClient();
  const navigate = useNavigate();
  const [today] = useState(todayIso);
  const units = useUnits();
  const names = usePersonNames([personId]);
  const values = useCoreValues();
  const prompts = usePrompts();
  const answers = useAnswers(oto?.id);
  const person = names.data?.[0];
  const name = person ? `${person.first_name} ${person.surname}` : 'Member';
  const unitName = byId(units.data).get(unitId)?.name ?? 'Team';
  // Only the Team Lead who wrote it (or, for a new one, the team's Team Lead) edits.
  const canWrite = oto ? oto.lead_user_id === me.data?.id && ledUnitIds(me.data).includes(unitId) : ledUnitIds(me.data).includes(unitId);
  const ro = !canWrite;
  // Option C (9 Dec 2026): a saved one-to-one opens as the story view; Edit shows the form.
  const [editing, setEditing] = useState(!oto);
  // Security review 83 (V03): moving between the story and the form keeps keyboard focus
  // in place: on the first field when editing starts, on Edit when it ends.
  const wasEditing = useRef(editing);
  useEffect(() => {
    if (wasEditing.current === editing) return; // first render (and React's dev re-run): no move
    wasEditing.current = editing;
    document.getElementById(editing ? 'o-held' : 'oto-edit')?.focus();
  }, [editing]);

  const s = (x: string | null | undefined) => x ?? '';
  // The saved values (or a new one's defaults); Cancel on a saved one goes back to these.
  const initial = (): Vals => ({
    held_on: oto?.held_on ?? today,
    feeling: oto?.feeling ?? '',
    support_needed: oto?.support_needed ?? 'none',
    sense_of_family: s(oto?.sense_of_family),
    competence: s(oto?.competence),
    value_lived_id: s(oto?.value_lived_id),
    value_lived_note: s(oto?.value_lived_note),
    value_to_grow_id: s(oto?.value_to_grow_id),
    value_to_grow_note: s(oto?.value_to_grow_note),
    development_goal: s(oto?.development_goal),
    notes: s(oto?.notes),
    growth_area: s(oto?.growth_area),
    growth_step: s(oto?.growth_step),
    last_step: s(oto?.last_step),
  });
  const [v, setV] = useState<Vals>(initial);
  const set = (k: keyof Vals, x: string) => setV((cur) => ({ ...cur, [k]: x }));
  const q = quarterStart(v.held_on || today);
  // The step agreed at last quarter's one-to-one in this team (read under the same rules).
  const lastTime = useQuery({
    queryKey: ['one_to_one_last_step', personId, unitId, q],
    queryFn: async () => {
      const { data, error: e } = await supabase
        .from('one_to_ones')
        .select('growth_area, growth_step')
        .eq('person_id', personId)
        .eq('unit_id', unitId)
        .eq('quarter_start', previousQuarter(q))
        .maybeSingle();
      if (e) throw e;
      return data;
    },
  });
  const asked = promptsFor(prompts.data ?? [], v.held_on || today);
  // Answers typed this visit, by question; saved answers fill in until changed.
  const [typed, setTyped] = useState<Record<string, string>>({});
  const answerFor = (pid: string) => typed[pid] ?? answers.data?.find((a) => a.prompt_id === pid)?.answer ?? '';
  const [walk, setWalk] = useState('');
  const [walkTouched, setWalkTouched] = useState(false);
  const [flag, setFlag] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // SECURITY REVIEW 17 (W04): the one-to-one is saved first, then the walk, answers and
  // check-in. If a later step fails, the new one-to-one already exists: remember its id so
  // that saving again updates it (rather than failing as a second one for the quarter), and
  // say that it was saved.
  const savedId = useRef<string | undefined>(oto?.id);
  const [savedFirst, setSavedFirst] = useState(false);

  const save = useMutation({
    mutationFn: async () => {
      const t = (x: string) => (x.trim() === '' ? null : x.trim());
      const row = {
        held_on: v.held_on,
        quarter_start: q,
        feeling: v.feeling as OneToOne['feeling'],
        support_needed: v.support_needed as OneToOne['support_needed'],
        sense_of_family: t(v.sense_of_family),
        competence: t(v.competence),
        value_lived_id: t(v.value_lived_id),
        value_lived_note: v.value_lived_id ? t(v.value_lived_note) : null,
        value_to_grow_id: t(v.value_to_grow_id),
        value_to_grow_note: v.value_to_grow_id ? t(v.value_to_grow_note) : null,
        development_goal: t(v.development_goal),
        notes: t(v.notes),
        growth_area: (t(v.growth_area) as FocusArea | null),
        growth_step: v.growth_area ? t(v.growth_step) : null,
        last_step: (t(v.last_step) as GrowthProgress | null),
      };
      setSavedFirst(false);
      let otoId = savedId.current;
      if (otoId) {
        const { error: e } = await supabase.from('one_to_ones').update(row).eq('id', otoId).select('id').single();
        if (e) throw e;
      } else {
        const { data, error: e } = await supabase
          .from('one_to_ones')
          .insert({ ...row, person_id: personId, unit_id: unitId })
          .select('id')
          .single();
        if (e) throw e;
        otoId = data.id;
        savedId.current = otoId;
      }
      setSavedFirst(true);
      // The walk with God only when written or changed this visit (it is read only on request).
      if (walkTouched) {
        const { error: e } = await supabase.rpc('set_one_to_one_walk', { p_one_to_one: otoId!, p_notes: walk });
        if (e) throw e;
      }
      // Leadership questions: save what was typed; an emptied answer is removed.
      for (const p of asked) {
        if (!(p.id in typed)) continue;
        const text = typed[p.id].trim();
        const prev = answers.data?.find((a) => a.prompt_id === p.id);
        const r = text
          ? prev
            ? await supabase.from('one_to_one_answers').update({ answer: text }).eq('id', prev.id).select('id').single()
            : await supabase.from('one_to_one_answers').insert({ one_to_one_id: otoId!, prompt_id: p.id, answer: text }).select('id').single()
          : prev
            ? await supabase.from('one_to_one_answers').delete().eq('id', prev.id).select('id').single()
            : { error: null };
        if (r.error) throw r.error;
      }
      // A pastoral check-in: a flag only (no reasons); an open one already counts.
      if (flag) {
        const { error: e } = await supabase.from('checkin_flags').insert({ person_id: personId, source: 'manual', status: 'open', raised_by: me.data!.id });
        if (e && e.code !== '23505') throw e;
      }
      return otoId!;
    },
    // Security review 83 (V02): refresh even after a partial failure, so Cancel shows what was saved.
    onError: () => {
      for (const k of [['one_to_ones'], ['one_to_one_answers']]) qc.invalidateQueries({ queryKey: k });
    },
    onSuccess: (otoId) => {
      setFlag(false);   // W04: a check-in is asked for once, not again on the next save
      setWalkTouched(false);
      setTyped({});
      setEditing(false);
      for (const k of [['one_to_ones'], ['one_to_one_answers'], ['unit_dashboard']]) qc.invalidateQueries({ queryKey: k });
      navigate(`/one-to-ones/${otoId}`, { replace: true });
    },
  });

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (!v.feeling) return setError('Choose how they are finding serving.');
    const dateProblem = heldOnProblem(v.held_on, today, oto?.quarter_start ?? null);
    if (dateProblem) return setError(dateProblem);
    // W06: without the saved answers, a typed answer would be added a second time.
    if (oto && !answers.data) return setError('The saved answers to the leadership questions have not loaded yet. Try again in a moment.');
    setError(null);
    save.mutate();
  }

  const valueOpts = [{ value: '', label: 'Choose a value' }, ...(values.data ?? []).map((x) => ({ value: x.id, label: `${x.letter} · ${x.name}` }))];
  const area = (id: string, label: string, key: keyof Vals, hint?: string, max = 1000) => (
    <label className="tec-field app-field-wide" htmlFor={id}>
      <span>
        {label} {hint && <span className="tec-hint">{hint}</span>}
      </span>
      <AutoText id={id} minRows={3} maxLength={max} value={v[key]} onChange={(e) => set(key, e.target.value)} />
    </label>
  );

  // ---------- Story view: a saved one-to-one, read-first ----------
  if (oto && !editing) {
    const said = (x: string) => (x.trim() ? x : <span className="app-oto-empty">Not written.</span>);
    const valueOf = (vid: string) => {
      const i = (values.data ?? []).findIndex((x) => x.id === vid);
      return i < 0 ? null : { ...(values.data ?? [])[i], cls: `app-oto-v${(i % 6) + 1}` };
    };
    const lived = valueOf(v.value_lived_id);
    const grow = valueOf(v.value_to_grow_id);
    const answered = asked.filter((p) => answerFor(p.id).trim());
    return (
      <>
        <Link to="/one-to-ones" className="app-oto-back">
          <span aria-hidden="true">‹ </span>All one-to-ones
        </Link>
        {/* The header: who and when, then the quick answers as pills. */}
        <section className="app-oto-hero" aria-label={`One-to-one with ${name}`}>
          <div className="app-oto-hero-top">
            <span className="app-oto-avatar" aria-hidden="true">
              {person ? `${person.first_name.charAt(0)}${person.surname.charAt(0)}`.toUpperCase() : '?'}
            </span>
            <div>
              <span className="app-oto-eyebrow">
                {unitName} · {quarterLabel(oto.quarter_start)}
              </span>
              <h2>One-to-one with {name}</h2>
            </div>
            {canWrite && (
              <Button id="oto-edit" variant="lime" onClick={() => setEditing(true)}>
                Edit
              </Button>
            )}
          </div>
          <ul className="app-oto-pills">
            <li>Held {shortDate(v.held_on)}</li>
            <li className={`is-${v.feeling}`}>Serving: {FEELINGS.find((f) => f.value === v.feeling)?.label ?? v.feeling}</li>
            <li>Support: {SUPPORT.find((x) => x.value === v.support_needed)?.label}</li>
            {v.growth_area && <li>Focus: {focusName(v.growth_area as FocusArea)}</li>}
          </ul>
        </section>
        {ro && <Notice tone="info">View only: one-to-ones are written by the Team Lead who held them.</Notice>}
        {(values.error || prompts.error || answers.error) && (
          <Notice tone="danger" title="Part of this one-to-one did not load">
            {friendlyError(values.error ?? prompts.error ?? answers.error)}
          </Notice>
        )}
        <ResourcesHere place="one_to_ones" title="Help for this conversation" />

        <div className="app-oto-story">
          <Card title="Belonging and role">
            <dl>
              <dt>Sense of family</dt>
              <dd>{said(v.sense_of_family)}</dd>
              <dt>Competence in their role</dt>
              <dd>{said(v.competence)}</dd>
            </dl>
          </Card>
          <Card title="Growth">
            <dl>
              <dt>Development goal</dt>
              <dd>{said(v.development_goal)}</dd>
              <dt>Notes about serving</dt>
              <dd>{said(v.notes)}</dd>
            </dl>
          </Card>

          {/* Values are named with a note, never scored (R20). */}
          <Card title="ASHLIE values" className="app-oto-wide">
            {!values.data ? (
              <LoadingState />
            ) : v.value_lived_id || v.value_to_grow_id ? (
              <ul className="app-oto-pair">
                {[
                  { label: 'Lived out', id: v.value_lived_id, val: lived, note: v.value_lived_note },
                  { label: 'To grow in', id: v.value_to_grow_id, val: grow, note: v.value_to_grow_note },
                ]
                  .filter((x) => x.id) // V04: a value no longer in the list still shows, with its note
                  .map((x) => (
                    <li key={x.label} className={x.val?.cls}>
                      <span className="app-oto-letter" aria-hidden="true">
                        {x.val?.letter ?? '?'}
                      </span>
                      <div>
                        <strong>
                          {x.label} · {x.val?.name ?? 'a value no longer in the list'}
                        </strong>
                        {x.note.trim() ? x.note : <span className="app-oto-empty">No note.</span>}
                      </div>
                    </li>
                  ))}
              </ul>
            ) : (
              <p className="app-oto-empty" style={{ margin: 0 }}>No values written.</p>
            )}
          </Card>

          <Card title="Growing in the four focus areas">
            {lastTime.data?.growth_step && (
              <p style={{ margin: 0 }}>
                <span className="type-caption">Last time ({focusName(lastTime.data.growth_area)}): </span>
                {lastTime.data.growth_step}{' '}
                {v.last_step && <Chip tone={v.last_step === 'done' ? 'ok' : v.last_step === 'in_progress' ? 'info' : 'neutral'}>{GROWTH_PROGRESS.find((g) => g.value === v.last_step)?.label}</Chip>}
              </p>
            )}
            {v.growth_area ? (
              <div className="app-oto-step">
                <strong>{focusName(v.growth_area as FocusArea)} · next step</strong>
                {said(v.growth_step)}
              </div>
            ) : (
              <p className="app-oto-empty" style={{ margin: 0 }}>No area chosen.</p>
            )}
            {personId && <TakingPartLine personId={personId} quarter={oto.quarter_start} />}
          </Card>

          {answered.length > 0 && (
            <Card title="Questions from the leadership">
              <dl>
                {answered.map((p) => (
                  <div key={p.id}>
                    <dt>{p.question}</dt>
                    <dd>{answerFor(p.id)}</dd>
                  </div>
                ))}
              </dl>
            </Card>
          )}

          {/* Read-only here even for the writer: Edit is where it is changed. Each view is still logged. */}
          <WalkPanel oto={oto} canWrite={false} className="app-oto-walk app-oto-wide" value={walk} onChange={setWalk} onLoaded={setWalk} />
        </div>

        {canWrite && <Recognise personId={personId} unitId={unitId} name={name} />}
      </>
    );
  }

  return (
    <>
      <SectionHeading eyebrow={`${unitName} · ${quarterLabel(oto?.quarter_start ?? q)}`} title={`One-to-one with ${name}`} rule>
        {oto ? `Held ${shortDate(oto.held_on)}.` : 'Short notes for each area. Values are recognised, never scored.'}
      </SectionHeading>
      <ResourcesHere place="one_to_ones" title="Help for this conversation" />
      <p style={{ margin: 0 }}>
        <Link to="/one-to-ones">All one-to-ones</Link>
      </p>
      {ro && <Notice tone="info">View only: one-to-ones are written by the Team Lead who held them.</Notice>}
      {/* W06: a list that failed to load must not look like an empty one. */}
      {(values.error || prompts.error || answers.error) && (
        <Notice tone="danger" title="Part of this one-to-one did not load">
          {friendlyError(values.error ?? prompts.error ?? answers.error)}
        </Notice>
      )}

      <form className="app-form" onSubmit={onSubmit} noValidate>
        <Card title="Serving">
          <fieldset className="app-fieldset tec-fields" disabled={ro}>
            <TextField id="o-held" label="Held on" type="date" min={oto ? oto.quarter_start : quarterStart(today)} max={heldOnMax(oto ? oto.quarter_start : quarterStart(today), today)} value={v.held_on} onChange={(e) => set('held_on', e.target.value)} />
            <SelectField id="o-feeling" label="How are they finding serving?" value={v.feeling} onChange={(e) => set('feeling', e.target.value)} options={[{ value: '', label: 'Choose' }, ...FEELINGS]} />
            <SelectField id="o-support" label="Support needed" value={v.support_needed} onChange={(e) => set('support_needed', e.target.value)} options={SUPPORT} />
          </fieldset>
        </Card>

        <Card title="Belonging and role">
          <fieldset className="app-fieldset tec-fields" disabled={ro}>
            {area('o-family', 'Sense of family as a team member', 'sense_of_family', 'Do they feel they belong?')}
            {area('o-competence', 'Competence in their role or unit', 'competence', 'Confidence, skills, training wanted')}
          </fieldset>
        </Card>

        <WalkPanel oto={oto} canWrite={canWrite} value={walk} onChange={(x) => { setWalk(x); setWalkTouched(true); }} onLoaded={setWalk} />

        <Card title="ASHLIE values">
          <p className="type-caption" style={{ margin: 0 }}>A value they have lived out, and one to grow in. Names and notes only: values are never scored or rated.</p>
          <fieldset className="app-fieldset tec-fields" disabled={ro}>
            <SelectField id="o-lived" label="A value lived out" value={v.value_lived_id} onChange={(e) => set('value_lived_id', e.target.value)} options={valueOpts} />
            <TextField id="o-lived-note" label="How they live it out" hint={v.value_lived_id ? undefined : 'Choose a value first'} maxLength={280} disabled={!v.value_lived_id} value={v.value_lived_note} onChange={(e) => set('value_lived_note', e.target.value)} />
            <SelectField id="o-grow" label="A value to grow in" value={v.value_to_grow_id} onChange={(e) => set('value_to_grow_id', e.target.value)} options={valueOpts} />
            <TextField id="o-grow-note" label="How they could grow in it" hint={v.value_to_grow_id ? undefined : 'Choose a value first'} maxLength={280} disabled={!v.value_to_grow_id} value={v.value_to_grow_note} onChange={(e) => set('value_to_grow_note', e.target.value)} />
          </fieldset>
        </Card>

        {asked.length > 0 && (
          <Card title="Questions from the leadership">
            <fieldset className="app-fieldset tec-fields" disabled={ro}>
              {asked.map((p) => (
                <label key={p.id} className="tec-field app-field-wide" htmlFor={`o-q-${p.id}`}>
                  <span>{p.question}</span>
                  <AutoText id={`o-q-${p.id}`} minRows={2} maxLength={1000} value={answerFor(p.id)} onChange={(e) => setTyped((cur) => ({ ...cur, [p.id]: e.target.value }))} />
                </label>
              ))}
            </fieldset>
          </Card>
        )}

        <Card title="Growth">
          <fieldset className="app-fieldset tec-fields" disabled={ro}>
            {area('o-goal', 'Development goal', 'development_goal')}
            {area('o-notes', 'Notes about serving', 'notes', 'Serving only; pastoral matters go to a check-in', 2000)}
          </fieldset>
          {canWrite && (
            <Checkbox id="o-flag" label="Ask for a pastoral check-in (a flag only: no reasons are recorded)" checked={flag} onChange={(e) => setFlag(e.target.checked)} />
          )}
          {/* SECURITY REVIEW 17 (W08): "Support needed: a pastoral check-in" is a note on the
              one-to-one only; the pastoral team is told only by the flag. */}
          {canWrite && v.support_needed === 'pastoral_check_in' && !flag && (
            <p className="type-caption" role="status" style={{ margin: 0 }}>
              You chose a pastoral check-in as the support needed. Tick the box above so the pastoral team is told; the one-to-one
              itself is not shared with them.
            </p>
          )}
        </Card>

        <Card title="Growing in the four focus areas">
          <p className="type-caption" style={{ margin: 0 }}>
            One area they would like to grow in this quarter, and one next step. A commitment between you, never a score. Keep anything
            personal about their faith in Personal walk with God.
          </p>
          {/* Migration 36 (27 Nov 2026): this quarter's facts to talk about, never a score. */}
          {personId && <TakingPartLine personId={personId} quarter={oto?.quarter_start ?? q} />}
          {lastTime.data?.growth_step && (
            <p style={{ margin: 0 }}>
              <span className="type-caption">Last time ({focusName(lastTime.data.growth_area)}): </span>
              {lastTime.data.growth_step}
            </p>
          )}
          <fieldset className="app-fieldset tec-fields" disabled={ro}>
            {(lastTime.data?.growth_step || v.last_step) && (
              <SelectField id="o-last-step" label="How did last time's step go?" value={v.last_step} onChange={(e) => set('last_step', e.target.value)} options={[{ value: '', label: 'Choose' }, ...GROWTH_PROGRESS]} />
            )}
            <SelectField id="o-growth-area" label="Area to grow in" value={v.growth_area} onChange={(e) => set('growth_area', e.target.value)} options={[{ value: '', label: 'Choose an area' }, ...FOCUS_AREAS.map((a) => ({ value: a.key, label: `${a.name}: ${a.short}` }))]} />
            <TextField id="o-growth-step" label="Next step" hint={v.growth_area ? 'e.g. invite one friend to the carol service' : 'Choose an area first'} maxLength={500} disabled={!v.growth_area} value={v.growth_step} onChange={(e) => set('growth_step', e.target.value)} />
          </fieldset>
        </Card>

        {(error || save.error) && (
          <Notice tone="danger" title={error || !savedFirst ? 'Not saved' : 'Partly saved'}>
            {error ?? saveErrorMessage(save.error, savedFirst)}
          </Notice>
        )}
        {canWrite && (
          <div className="tec-row" style={{ padding: 0 }}>
            <Button type="submit" variant="primary" disabled={save.isPending}>
              {save.isPending ? 'Saving…' : oto ? 'Save changes' : 'Save one-to-one'}
            </Button>
            {/* Editing a saved one goes back to its story view; a new one back to the list. */}
            {oto ? (
              <Button
                type="button"
                variant="quiet"
                disabled={save.isPending}
                onClick={() => {
                  // V02: clear a failed save's message; the record was refreshed when it settled.
                  save.reset();
                  // Drop unsaved changes so the story view shows what is saved.
                  setV(initial());
                  setTyped({});
                  setWalkTouched(false);
                  setFlag(false);
                  setError(null);
                  setEditing(false);
                }}
              >
                Cancel
              </Button>
            ) : (
              <Link to="/one-to-ones">Cancel</Link>
            )}
          </div>
        )}
      </form>

      {oto && canWrite && <Recognise personId={personId} unitId={unitId} name={name} />}
    </>
  );
}

// ---------- Personal walk with God: restricted and logged ----------
// SECURITY REVIEW 17 (W05): who is offered the panel follows walkAccess (the writer even if
// they no longer lead the team, so a refusal from the database is shown, not hidden); the
// button names the section and says the view is recorded, and the loaded notes are announced.
function WalkPanel({ oto, canWrite, value, onChange, onLoaded, className }: { oto: OneToOne | null; canWrite: boolean; value: string; onChange: (v: string) => void; onLoaded: (v: string) => void; className?: string }) {
  const me = useMe();
  const access = walkAccess({
    isNew: !oto,
    canWrite,
    isWriter: !!oto && oto.lead_user_id === me.data?.id,
    isWide: hasRole(me.data, 'gsquad_coordinator', 'resident_pastor'),
  });
  const [shown, setShown] = useState<boolean>(access === 'edit');
  const read = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase.rpc('get_one_to_one_walk', { p_one_to_one: oto!.id });
      if (error) throw error;
      return (data as string | null) ?? '';
    },
    onSuccess: (text) => {
      onLoaded(text);
      setShown(true);
    },
  });
  return (
    <Card title="Personal walk with God" className={className}>
      <p id="o-walk-who" className="type-caption" style={{ margin: 0 }}>
        Seen only by the Team Lead who held the one-to-one, the G-Squad Coordinator and the Resident Pastor. Every view is recorded.
      </p>
      {access === 'none' ? (
        <p style={{ margin: 0 }}>Not shown to your role.</p>
      ) : !shown ? (
        <div>
          <Button size="sm" variant="secondary" icon="lock" disabled={read.isPending} onClick={() => read.mutate()} aria-label="Show the personal walk with God notes (your view is recorded)" aria-describedby="o-walk-who">
            {read.isPending ? 'Opening…' : 'Show this section'}
          </Button>
        </div>
      ) : canWrite ? (
        <label className="tec-field" htmlFor="o-walk">
          <span>
            Notes on their walk with God <span className="tec-hint">(optional)</span>
          </span>
          <AutoText id="o-walk" minRows={3} maxLength={1000} value={value} aria-describedby="o-walk-who" onChange={(e) => onChange(e.target.value)} />
        </label>
      ) : (
        <p role="status" style={{ margin: 0, whiteSpace: 'pre-wrap' }}>{value || 'Nothing recorded.'}</p>
      )}
      {read.error && <Notice tone="danger">{friendlyError(read.error)}</Notice>}
    </Card>
  );
}

// ---------- Values in Action: recognise an act of service (shared only with agreement) ----------
function Recognise({ personId, unitId, name }: { personId: string; unitId: string; name: string }) {
  const values = useCoreValues();
  const qc = useQueryClient();
  const [v, setV] = useState({ value: '', description: '', newsletter: false, meeting: false, agreed: false });
  const add = useMutation({
    mutationFn: async () => {
      const { error } = await supabase.from('recognitions').insert({
        person_id: personId,
        unit_id: unitId,
        value_id: v.value,
        description: v.description.trim(),
        offered_to_newsletter: v.agreed && v.newsletter,
        offered_to_meeting: v.agreed && v.meeting,
        person_agreed: v.agreed,
      });
      if (error) throw error;
    },
    onSuccess: () => {
      setV({ value: '', description: '', newsletter: false, meeting: false, agreed: false });
      qc.invalidateQueries({ queryKey: ['values_in_action'] });
    },
  });
  return (
    <Card title="Values in Action">
      <p className="type-caption" style={{ margin: 0 }}>
        Recognise {name} for an act of service that showed one of the values. It is shared in The Greatness Brief or a G-Squad
        meeting only if they agree.
      </p>
      <div className="tec-fields">
        <SelectField id="r-value" label="Value shown" value={v.value} onChange={(e) => setV({ ...v, value: e.target.value })} options={[{ value: '', label: 'Choose a value' }, ...(values.data ?? []).map((x) => ({ value: x.id, label: `${x.letter} · ${x.name}` }))]} />
        <TextField id="r-desc" label="What they did" maxLength={280} value={v.description} onChange={(e) => setV({ ...v, description: e.target.value })} />
        <Checkbox id="r-agreed" label={`${name} agrees to it being shared`} checked={v.agreed} onChange={(e) => setV({ ...v, agreed: e.target.checked, newsletter: e.target.checked && v.newsletter, meeting: e.target.checked && v.meeting })} />
        <Checkbox id="r-news" label="Offer it to the newsletter" disabled={!v.agreed} checked={v.newsletter} onChange={(e) => setV({ ...v, newsletter: e.target.checked })} />
        <Checkbox id="r-meet" label="Offer it to a G-Squad meeting" disabled={!v.agreed} checked={v.meeting} onChange={(e) => setV({ ...v, meeting: e.target.checked })} />
      </div>
      {add.isError && <Notice tone="danger">{friendlyError(add.error)}</Notice>}
      {add.isSuccess && <Notice tone="ok">Recognised. Thank you for noticing.</Notice>}
      <div>
        <Button variant="secondary" disabled={!v.value || !v.description.trim() || add.isPending} onClick={() => add.mutate()}>
          Add recognition
        </Button>
      </div>
    </Card>
  );
}

// This quarter's taking part (events attended, prayer and Bible study among them, events served
// at, committees), from check-ins and the rota. Facts to talk about, never a score.
function TakingPartLine({ personId, quarter }: { personId: string; quarter: string }) {
  const e = usePersonEngagement(personId, quarter);
  if (!e.data) return null;
  return (
    <p style={{ margin: 0 }}>
      <span className="type-caption">Taking part this quarter: </span>
      {engagementFacts(e.data).join(' · ')}
    </p>
  );
}
