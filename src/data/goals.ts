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
//   * Migration 87 (27 Dec 2026): a lead, quarter targets and the network priority on a goal; a
//     status, wins, challenges and adjustments each quarter; the year's risks, resources and
//     support requests.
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

export type GoalTrack = Database['public']['Enums']['goal_track'];
export type NetworkPriority = Database['public']['Enums']['network_priority'];
export type GoalPlanItem = T['goal_plan_items']['Row'];
export type GoalPlanKind = Database['public']['Enums']['goal_plan_kind'];
export type GoalRiskLevel = Database['public']['Enums']['goal_risk_level'];

// How a quarter is going. The words are the plan's own; about the work, never a person (R20).
export const GOAL_TRACKS: GoalTrack[] = ['not_started', 'on_track', 'at_risk', 'done'];
export const TRACK_LABEL: Record<GoalTrack, string> = { not_started: 'Not started', on_track: 'On track', at_risk: 'At risk', done: 'Done' };
export const TRACK_TONE: Record<GoalTrack, 'neutral' | 'info' | 'warn' | 'ok'> = { not_started: 'neutral', on_track: 'info', at_risk: 'warn', done: 'ok' };

// The network's five priorities for 2027, as its plan words them.
export const NETWORK_PRIORITY_LABEL: Record<NetworkPriority, string> = {
  decisions_for_christ: 'Decisions for Christ',
  young_professionals: 'Reach young professionals',
  greatness_communities: 'Greatness Communities',
  discipleship_pipeline: 'Discipleship pipeline',
  leaders_development: 'Leaders development',
};

export const RISK_LABEL: Record<GoalRiskLevel, string> = { low: 'Low', medium: 'Medium', high: 'High' };
export const RISK_TONE: Record<GoalRiskLevel, 'neutral' | 'warn' | 'danger'> = { low: 'neutral', medium: 'warn', high: 'danger' };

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

// The four quarters of a year, as the database dates them (first day of each).
export const quartersOf = (year: number): string[] => ['01', '04', '07', '10'].map((m) => `${year}-${m}-01`);

// The quarters that have begun: the ones the database lets the keeper record.
export const begunQuarters = (year: number, today: string): string[] => quartersOf(year).filter((q) => q <= today);

// A quarter's target (0 = Q1). Q4 is the year-end target, so it is never typed twice.
export const quarterTarget = (g: Pick<Goal, 'q1_target' | 'q2_target' | 'q3_target' | 'target'>, index: number): number | null =>
  [g.q1_target, g.q2_target, g.q3_target, g.target][index] ?? null;

// A typed count: null when empty, undefined when it is not a whole number the database takes.
export function parseCount(text: string): number | null | undefined {
  const t = text.trim();
  if (t === '') return null;
  return /^\d+$/.test(t) && Number(t) <= 1000000 ? Number(t) : undefined;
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

// The year's risks, resources and support requests (migration 87), oldest first.
export const useGoalPlanItems = (year: number) =>
  useQuery({
    queryKey: ['goal-plan-items', year],
    queryFn: async () => {
      const { data, error } = await supabase.from('goal_plan_items').select('*').eq('plan_year', year).order('created_at');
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
