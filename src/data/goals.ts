// -------------------------------------------------------------------------------------
// The goals framework (migration 38, decisions of 29 Nov 2026).
//   * Church goals: set for a year by the Resident Pastor, as agreed with the leadership.
//   * Team goals: drafted by the Team Lead, each serving at least one church goal of the same
//     year, approved by the team's Purpose Head (or the Resident Pastor).
//   * A goal: a statement, a focus area, and optionally a measure, baseline and target, with
//     progress typed each quarter. Goals are about the church's work, never people (R20).
//   * Every event and goal-based project serves at least one approved goal of its year before it
//     is submitted: a church project, church goals; a team project, its own team's goals or church
//     goals. Ordinary Sundays and routine team activities are exempt.
// The database decides every rule; these helpers shape what the screens show.
// -------------------------------------------------------------------------------------
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import type { Database } from '../lib/database.types';

type T = Database['public']['Tables'];
export type Goal = T['goals']['Row'];
export type GoalStatus = Database['public']['Enums']['goal_status'];
export type GoalProgress = T['goal_progress']['Row'];
export type GoalOverview = Database['public']['Functions']['goals_overview']['Returns'][number];

export const GOAL_STATUS_LABEL: Record<GoalStatus, string> = {
  draft: 'Draft',
  submitted: 'Waiting for approval',
  approved: 'Approved',
  retired: 'Retired',
};
export const GOAL_STATUS_TONE: Record<GoalStatus, 'neutral' | 'warn' | 'ok' | 'info'> = {
  draft: 'neutral',
  submitted: 'warn',
  approved: 'ok',
  retired: 'info',
};

// Does a project need a goal before it is submitted? Events (not ordinary Sundays) and
// goal-based projects do; routine team activities and the Brief do not (as the database).
export const needsGoal = (p: { is_event: boolean; is_goal: boolean; is_sunday_service: boolean }) =>
  p.is_goal || (p.is_event && !p.is_sunday_service);

// The London years a project runs in (a goal-based project may span two).
export function projectYears(startsAt: string, endsAt: string): number[] {
  const y = (iso: string) => Number(new Date(iso).toLocaleDateString('en-GB', { year: 'numeric', timeZone: 'Europe/London' }));
  const out: number[] = [];
  for (let i = y(startsAt); i <= y(endsAt); i++) out.push(i);
  return out;
}

// Which goals may serve a project: approved, of a year it runs in; church goals for any
// project, a team's goals only for that team's own projects (as app.goal_fits_project).
export function goalsForProject<G extends Pick<Goal, 'id' | 'status' | 'goal_year' | 'unit_id'>>(
  goals: G[],
  p: { level: string; unit_id: string | null; starts_at: string; ends_at: string },
): G[] {
  const years = projectYears(p.starts_at, p.ends_at);
  return goals.filter(
    (g) => g.status === 'approved' && years.includes(g.goal_year) && (g.unit_id === null || (p.level === 'unit' && g.unit_id === p.unit_id)),
  );
}

// How far towards the target, from the baseline (0-100, or null when there is no target).
// A count of the church's work, never a score of a person or a value.
export function progressPercent(g: Pick<Goal, 'baseline' | 'target'>, value: number | null | undefined): number | null {
  if (g.target === null || value === null || value === undefined) return null;
  const from = g.baseline ?? 0;
  if (g.target === from) return value >= g.target ? 100 : 0;
  const pct = ((value - from) / (g.target - from)) * 100;
  return Math.max(0, Math.min(100, Math.round(pct)));
}

// The first day of the quarter a date falls in (YYYY-MM-DD).
export function quarterStart(iso: string): string {
  const m = Number(iso.slice(5, 7));
  const q = Math.floor((m - 1) / 3) * 3 + 1;
  return `${iso.slice(0, 4)}-${String(q).padStart(2, '0')}-01`;
}

export const useGoals = (year?: number) =>
  useQuery({
    queryKey: ['goals', year ?? 'all'],
    queryFn: async () => {
      let q = supabase.from('goals').select('*').order('goal_year').order('created_at');
      if (year) q = q.eq('goal_year', year);
      const { data, error } = await q;
      if (error) throw error;
      return data;
    },
  });

export const useGoalSupports = () =>
  useQuery({
    queryKey: ['goal-supports'],
    queryFn: async () => {
      const { data, error } = await supabase.from('goal_supports').select('team_goal_id, church_goal_id');
      if (error) throw error;
      return data;
    },
  });

export const useGoalsOverview = (year: number) =>
  useQuery({
    queryKey: ['goals-overview', year],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('goals_overview', { p_year: year });
      if (error) throw error;
      return data;
    },
  });

export const useGoalProgress = () =>
  useQuery({
    queryKey: ['goal-progress'],
    queryFn: async () => {
      const { data, error } = await supabase.from('goal_progress').select('*').order('quarter');
      if (error) throw error;
      return data;
    },
  });

// The year's goals the signed-in leader decides (app.can_decide_goal): the Resident Pastor's
// church goals; team goals for their Purpose Head, or for the Operations Lead where the team's
// Team Lead is also its purpose's Head (decision of 29 Nov 2026). Never one's own team's.
export const useGoalsIDecide = (year: number) =>
  useQuery({
    queryKey: ['goals-i-decide', year],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('goals_i_decide', { p_year: year });
      if (error) throw error;
      return (data ?? []) as unknown as string[];
    },
  });

export const useProjectGoals = (projectId: string | undefined) =>
  useQuery({
    queryKey: ['project-goals', projectId],
    enabled: !!projectId,
    queryFn: async () => {
      const { data, error } = await supabase.from('project_goals').select('goal_id').eq('project_id', projectId!);
      if (error) throw error;
      return data.map((r) => r.goal_id);
    },
  });
