// -------------------------------------------------------------------------------------
// Costed action points and bottom-up budgets (migration 64, Paul, 8 Dec 2026).
// Action points (events) and milestones (goal-based projects) can carry a cost or an income,
// with an estimate and the actual amount. public.project_money() adds them up beside the
// top-down estimate, and public.budget_alerts() lists projects whose expected spend is over
// the tolerance Finance set. Every total is worked out in the database, never here, so the
// screens show exactly what row-level security lets the leader read.
// Pure helpers (money formatting and parsing, who may record an actual) are unit-tested.
// -------------------------------------------------------------------------------------
import { useQuery } from '@tanstack/react-query';
import type { Database } from '../lib/database.types';
import { supabase } from '../lib/supabase';

export type MoneyKind = Database['public']['Enums']['money_kind'];
export type BudgetSettings = Database['public']['Tables']['budget_settings']['Row'];

// The shape public.project_money() returns (see the comment on the function).
export interface ProjectMoney {
  project_id: string;
  kind: 'event' | 'goal' | 'other';
  top_down: number | null;
  budget_status: Database['public']['Enums']['budget_status'] | null;
  approved: number | null;
  cost_estimated: number;
  cost_actual: number;
  cost_forecast: number;
  income_estimated: number;
  income_actual: number;
  income_forecast: number;
  net_forecast: number;
  cost_lines: number;
  income_lines: number;
  lines_without_estimate: number;
  done_without_actual: number;
  basis: number | null;
  over: number | null;
  alert: boolean;
  tolerance_pct: number | null;
  tolerance_gbp: number | null;
  tolerance_set_by_finance: boolean;
  suggestion: { events: number; median: number; suggested: number } | null;
  past_events_with_actuals: number;
}

export interface BudgetAlert {
  project_id: string;
  project_name: string;
  kind: string;
  basis: number;
  cost_forecast: number;
  over: number;
}

export const useProjectMoney = (projectId: string | undefined) =>
  useQuery({
    queryKey: ['money', projectId],
    enabled: !!projectId,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('project_money', { p_project: projectId! });
      if (error) throw error;
      return (data ?? null) as unknown as ProjectMoney | null;
    },
  });

// The church's tolerance row (null until Finance first sets it; the database then uses 10% and £50).
export const useBudgetSettings = () =>
  useQuery({
    queryKey: ['budget_settings'],
    queryFn: async () => {
      const { data, error } = await supabase.from('budget_settings').select('*').maybeSingle();
      if (error) throw error;
      return data;
    },
  });

// Alerts for the attention inbox. The database decides whose they are (managers, Finance,
// Resident Pastor); `enabled` only saves a call for leaders who could never have one.
export const useBudgetAlerts = (enabled = true) =>
  useQuery({
    queryKey: ['budget_alerts'],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('budget_alerts');
      if (error) throw error;
      return (data ?? []) as BudgetAlert[];
    },
  });

// "£1,234.50", or "£1,234" for whole pounds; "—" for nothing.
const GBP = new Intl.NumberFormat('en-GB', { style: 'currency', currency: 'GBP', minimumFractionDigits: 0, maximumFractionDigits: 2 });
export function gbp(n: number | null | undefined): string {
  if (n === null || n === undefined || Number.isNaN(Number(n))) return '—';
  const v = Number(n);
  return Number.isInteger(v) ? GBP.format(v) : new Intl.NumberFormat('en-GB', { style: 'currency', currency: 'GBP' }).format(v);
}

// What a leader typed as an amount: '' is "no amount" (null); a valid amount is a number of
// pounds with at most two decimals, 0 to 99,999,999.99 (the columns are numeric(10,2) and
// never negative); anything else is undefined, so the form can say so before the database does.
export function parseGbp(input: string): number | null | undefined {
  const s = input.replace(/[£,\s]/g, '');
  if (s === '') return null;
  if (!/^\d{1,8}(\.\d{1,2})?$/.test(s)) return undefined;
  return Number(s);
}

// One line's money in words: "Cost £150 · spent £210", "Income £60 (estimate)".
export function moneyLine(kind: MoneyKind | null, est: number | null, act: number | null): string {
  if (!kind) return '';
  const name = kind === 'cost' ? 'Cost' : 'Income';
  const done = kind === 'cost' ? 'spent' : 'received';
  if (act !== null && act !== undefined) return `${name} ${gbp(est)} · ${done} ${gbp(act)}`;
  return `${name} ${gbp(est)} (estimate)`;
}

// Mirrors app.action_guard (migration 64): the project's managers, and the leader the action
// point is given to, record the actual amount. A Team Lead ticking for a committee member does not.
export function mayRecordActual(line: { owner_user_id: string | null }, me: string | undefined, canManage: boolean): boolean {
  return canManage || (!!me && line.owner_user_id === me);
}

// The tolerance in words: "more than 10% and more than £50".
export function toleranceText(pct: number | null, pounds: number | null): string {
  const parts = [pct !== null ? `more than ${Number(pct)}%` : null, pounds !== null ? `more than ${gbp(pounds)}` : null].filter(Boolean);
  return parts.join(' and ');
}
