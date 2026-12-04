// -------------------------------------------------------------------------------------
// The goals a project serves (migration 38, decision of 29 Nov 2026). Every event and goal-based
// project is linked to at least one approved goal of its year before it is submitted: a church
// project to church goals, a team project to its own team's goals or to church goals. The
// project's owner or the Operations Lead chooses them while it is a draft or submitted; once it
// is approved they are fixed, as the approver approved it for them. The database checks each
// link (app.project_goal_guard, app.project_needs_goal); this card only offers the goals that fit.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { focusName } from '../../data/focus';
import { byId, useUnits } from '../../data/reference';
import { goalsForProject, needsGoal, useGoals, useProjectGoals } from '../../data/goals';
import type { Project } from '../../data/projects';
import { useBoundedRows } from '../../components/useBoundedRows';

const { Card, Button, Notice, SelectField, Chip } = TEC;

export function GoalsCard({ p, canManage }: { p: Project; canManage: boolean }) {
  const qc = useQueryClient();
  const goals = useGoals();
  const linked = useProjectGoals(p.id);
  const units = useUnits();
  const [choice, setChoice] = useState('');
  const editable = canManage && (p.status === 'draft' || p.status === 'submitted');
  const done = () => qc.invalidateQueries({ queryKey: ['project-goals', p.id] });

  const add = useMutation({
    mutationFn: async (goalId: string) => {
      const { error } = await supabase.from('project_goals').insert({ project_id: p.id, goal_id: goalId });
      if (error) throw error;
    },
    onSuccess: () => {
      setChoice('');
      done();
    },
  });
  const remove = useMutation({
    mutationFn: async (goalId: string) => {
      const { error } = await supabase.from('project_goals').delete().eq('project_id', p.id).eq('goal_id', goalId).select('goal_id').single();
      if (error) throw error;
    },
    onSuccess: done,
  });

  const all = goals.data ?? [];
  const goalMap = byId(all);
  const unitMap = byId(units.data);
  const mine = (linked.data ?? []).map((id) => goalMap.get(id)).filter((g) => !!g);
  const offer = goalsForProject(all, p).filter((g) => !(linked.data ?? []).includes(g.id));
  const label = (g: { unit_id: string | null; statement: string; goal_year: number }) =>
    `${g.unit_id ? `${unitMap.get(g.unit_id)?.name ?? 'Team'} goal` : 'Church goal'} ${g.goal_year}: ${g.statement}`;
  const required = needsGoal(p);

  // Four rows, then 'Show all' (cards across the app, 4 Dec 2026).
  const bGoals = useBoundedRows(mine);
  return (
    <Card title="Goals it serves">
      <p className="type-caption" style={{ margin: 0 }}>
        {required
          ? 'Every event and goal-based project serves at least one goal of its year before it is submitted: a church goal, or one of its own team’s goals.'
          : 'Optional for a routine team activity or a Sunday.'}{' '}
        <Link to="/goals">See the goals</Link>
      </p>
      {(goals.error || linked.error) && <Notice tone="danger">{friendlyError(goals.error ?? linked.error)}</Notice>}
      {mine.length === 0 && !linked.isPending && (
        <Notice tone={required ? 'warn' : 'info'}>{required ? 'Not linked to a goal yet: needed before it is submitted.' : 'Not linked to a goal.'}</Notice>
      )}
      {mine.length > 0 && (
        <ul className="app-checks">
          {bGoals.shown.map((g) => (
            <li key={g.id}>
              <Chip tone="info">{focusName(g.focus_area)}</Chip>
              <span>{label(g)}</span>
              {editable && (
                <Button variant="quiet" disabled={remove.isPending} onClick={() => remove.mutate(g.id)}>
                  Remove
                </Button>
              )}
            </li>
          ))}
        </ul>
      )}
      {bGoals.foot}
      {editable && (
        <div className="tec-row" style={{ padding: 0, alignItems: 'flex-end' }}>
          <SelectField
            id="pg-goal"
            label="Add a goal"
            value={choice}
            onChange={(e) => setChoice(e.target.value)}
            options={[{ value: '', label: offer.length ? 'Choose a goal' : 'No approved goals for its year yet' }, ...offer.map((g) => ({ value: g.id, label: label(g) }))]}
          />
          <Button variant="secondary" disabled={!choice || add.isPending} onClick={() => add.mutate(choice)}>
            Add
          </Button>
        </div>
      )}
      {!editable && canManage && p.status !== 'draft' && p.status !== 'submitted' && (
        <p className="type-caption" style={{ margin: 0 }}>
          Its goals are fixed now it is approved.
        </p>
      )}
      {(add.isError || remove.isError) && <Notice tone="danger">{friendlyError(add.error ?? remove.error)}</Notice>}
    </Card>
  );
}
