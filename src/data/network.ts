// -------------------------------------------------------------------------------------
// The network layer (migrations 65-69 and 74): calls for the network screens and the
// church's figures page. The database decides everything (who is a network leader, two-step
// sign-in, which network, small numbers hidden, who may decide what); these hooks only ask,
// and the screens only hide buttons as a courtesy.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import type { Database } from '../lib/database.types';
import { supabase } from '../lib/supabase';
import { partlySaved } from '../lib/saveBanner';

export type NetworkRole = Database['public']['Enums']['network_role'];

export const NETWORK_ROLE_LABELS: Record<NetworkRole, string> = {
  network_admin: 'Network Admin',
  network_pastor: 'Network Pastor',
  network_portfolio: 'Network portfolio',
};

// ----------------------------------------------------------------- who am I (network)
export interface NetworkStatus {
  is_network_user: boolean;
  display_name: string | null;
  network_name: string | null;
  roles: NetworkRole[];
  has_two_step: boolean;
  has_church_account: boolean;
  // Migration 77: may this sign-in decide for a church with no Resident Pastor? (A network-only
  // sign-in, or one whose only church role is Resident Pastor.) The database still decides.
  can_decide_for_churches: boolean;
}

// Asked by any sign-in; answers only about the caller (works before the two-step code).
export const useNetworkStatus = (enabled = true) =>
  useQuery({
    queryKey: ['network', 'status'],
    enabled,
    staleTime: 60_000,
    queryFn: async (): Promise<NetworkStatus> => {
      const { data, error } = await supabase.rpc('my_network_status');
      if (error) throw error;
      const row = data?.[0];
      return {
        is_network_user: !!row?.is_network_user,
        display_name: row?.display_name ?? null,
        network_name: row?.network_name ?? null,
        roles: (row?.roles ?? []) as NetworkRole[],
        has_two_step: !!row?.has_two_step,
        has_church_account: !!row?.has_church_account,
        can_decide_for_churches: !!row?.can_decide_for_churches,
      };
    },
  });

export function hasNetworkRole(status: NetworkStatus | undefined, ...roles: NetworkRole[]): boolean {
  return !!status && status.roles.some((r) => roles.includes(r));
}

// ----------------------------------------------------------------- churches and cover
export interface ChurchCover {
  church_id: string;
  church_name: string;
  has_resident_pastor: boolean;
  interim_name: string | null;
}

export const useChurchCover = () =>
  useQuery({
    queryKey: ['network', 'cover'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('network_resident_pastor_cover');
      if (error) throw error;
      return (data ?? []) as ChurchCover[];
    },
  });

// ----------------------------------------------------------------- waiting decisions
export type DecisionKind = 'goal' | 'project' | 'sunday' | 'time_off';

export const DECISION_KIND_LABELS: Record<DecisionKind, string> = {
  goal: 'Goal',
  project: 'Goal-based project',
  sunday: 'Sunday run of show',
  time_off: 'Time off',
};

export interface WaitingDecision {
  church_id: string;
  church_name: string;
  kind: DecisionKind;
  item_id: string;
  title: string;
  item_date: string | null;
  leader_name: string | null;
}

export const useWaitingDecisions = (enabled: boolean) =>
  useQuery({
    queryKey: ['network', 'decisions'],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('network_waiting_decisions');
      if (error) throw error;
      return (data ?? []) as WaitingDecision[];
    },
  });

// Send back / decline needs a reason, except a Sunday run of show, which is only approved.
export function decisionNeedsNote(kind: DecisionKind, approve: boolean): boolean {
  return !approve && kind !== 'sunday';
}

export function useDecide() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (v: { kind: DecisionKind; id: string; approve: boolean; note?: string }) => {
      const { error } = await supabase.rpc('network_decide', {
        p_kind: v.kind,
        p_id: v.id,
        p_approve: v.approve,
        p_note: v.note?.trim() || undefined,
      });
      if (error) throw error;
    },
    onSuccess: () => void qc.invalidateQueries({ queryKey: ['network'] }),
  });
}

// ----------------------------------------------------------------- first Resident Pastor
export type RequestStatus = 'waiting' | 'approved' | 'refused' | 'done' | 'withdrawn';

export const REQUEST_STATUS_LABELS: Record<RequestStatus, string> = {
  waiting: 'Waiting for approval',
  approved: 'Approved: invitation to send',
  refused: 'Refused',
  done: 'Done',
  withdrawn: 'Withdrawn',
};

export interface FirstPastorRequest {
  id: string;
  church_id: string;
  first_name: string;
  surname: string;
  email: string;
  status: RequestStatus;
  requested_by: string;
  requested_at: string;
  decided_by: string | null;
  decided_at: string | null;
}

// Read by the Network Admin and the Network Pastor (row-level security).
export const useFirstPastorRequests = (enabled: boolean) =>
  useQuery({
    queryKey: ['network', 'first-pastor'],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('first_pastor_requests')
        .select('id, church_id, first_name, surname, email, status, requested_by, requested_at, decided_by, decided_at')
        .order('requested_at', { ascending: false });
      if (error) throw error;
      return (data ?? []) as FirstPastorRequest[];
    },
  });

function useNetworkMutation<V>(fn: (v: V) => Promise<unknown>) {
  const qc = useQueryClient();
  return useMutation({ mutationFn: fn, onSuccess: () => void qc.invalidateQueries({ queryKey: ['network'] }) });
}

export const useRequestFirstPastor = () =>
  useNetworkMutation(async (v: { church: string; first: string; surname: string; email: string }) => {
    const { error } = await supabase.rpc('request_first_pastor', {
      p_church: v.church,
      p_first_name: v.first.trim(),
      p_surname: v.surname.trim(),
      p_email: v.email.trim(),
    });
    if (error) throw error;
  });

export const useDecideFirstPastor = () =>
  useNetworkMutation(async (v: { id: string; approve: boolean }) => {
    const { error } = await supabase.rpc('decide_first_pastor', { p_request: v.id, p_approve: v.approve });
    if (error) throw error;
  });

export const useWithdrawFirstPastor = () =>
  useNetworkMutation(async (id: string) => {
    const { error } = await supabase.rpc('withdraw_first_pastor', { p_request: id });
    if (error) throw error;
  });

// The network-admin Edge Function returns { error } with a non-2xx status: surface it.
async function invokeNetworkAdmin(body: Record<string, unknown>): Promise<Record<string, unknown>> {
  const { data, error } = await supabase.functions.invoke('network-admin', { body });
  if (error) {
    let msg = error.message;
    let partial = false;
    try {
      const ctx = (error as { context?: Response }).context;
      const j = ctx ? await ctx.json() : null;
      if (j?.error) msg = String(j.error);
      partial = j?.partial === true;
    } catch {
      /* keep the generic message */
    }
    // `partial`: the function finished some of its steps before this one failed.
    throw partial ? partlySaved(new Error(msg)) : new Error(msg);
  }
  return (data ?? {}) as Record<string, unknown>;
}

export const useSendFirstPastor = () =>
  useNetworkMutation((id: string) => invokeNetworkAdmin({ action: 'send_first_pastor', request_id: id }));

// A web-address name for a church from its name: "TEC Leeds" -> "tec-leeds".
export function slugFromName(name: string): string {
  return name
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 60);
}

export const useAddChurch = () =>
  useNetworkMutation((v: { name: string; slug: string }) =>
    invokeNetworkAdmin({ action: 'add_church', name: v.name.trim(), slug: v.slug }),
  );

// ----------------------------------------------------------------- network team
export interface NetworkMember {
  id: string;
  display_name: string;
  is_active: boolean;
  roles: { id: string; role: NetworkRole; portfolio: string | null }[];
}

export const useNetworkTeam = () =>
  useQuery({
    queryKey: ['network', 'team'],
    queryFn: async () => {
      const [users, roles] = await Promise.all([
        supabase.from('network_users').select('id, display_name, is_active').order('display_name'),
        supabase.from('network_role_assignments').select('id, user_id, role, portfolio').eq('is_active', true),
      ]);
      if (users.error) throw users.error;
      if (roles.error) throw roles.error;
      return (users.data ?? []).map((u) => ({
        ...u,
        roles: (roles.data ?? [])
          .filter((r) => r.user_id === u.id)
          .map((r) => ({ id: r.id, role: r.role as NetworkRole, portfolio: r.portfolio })),
      })) as NetworkMember[];
    },
  });

export const useInvitePortfolioLeader = () =>
  useNetworkMutation((v: { email: string; name: string; portfolio: string }) =>
    invokeNetworkAdmin({
      action: 'invite_leader',
      email: v.email.trim(),
      display_name: v.name.trim(),
      role: 'network_portfolio',
      portfolio: v.portfolio.trim(),
    }),
  );

// Migration 77 (Paul chose "Network Admin sets it"): the Network Admin marks a church's Resident
// Pastor as the network's Network Pastor. The database checks the role, the network and that
// there is no Network Pastor already, and logs it in both the network and church logs.
export const useAppointNetworkPastor = () =>
  useNetworkMutation(async (userId: string) => {
    const { error } = await supabase.rpc('appoint_network_pastor', { p_user: userId });
    if (error) throw error;
  });

// Ends a portfolio role or (migration 77) the Network Pastor role; never a Network Admin's.
export const useEndNetworkRole = () =>
  useNetworkMutation(async (assignmentId: string) => {
    const { error } = await supabase.rpc('end_network_role', { p_assignment: assignmentId });
    if (error) throw error;
  });

// ----------------------------------------------------------------- audit log
export interface NetworkLogRow {
  id: number;
  actor_id: string | null;
  action: string;
  table_name: string | null;
  record_id: string | null;
  detail: Record<string, unknown>;
  at: string;
}

export const useNetworkLog = () =>
  useQuery({
    queryKey: ['network', 'log'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('network_audit_log')
        .select('id, actor_id, action, table_name, record_id, detail, at')
        .order('at', { ascending: false })
        .limit(200);
      if (error) throw error;
      return (data ?? []) as NetworkLogRow[];
    },
  });

// Plain words for the log's actions.
export const LOG_ACTION_LABELS: Record<string, string> = {
  create_church: 'Church added',
  support_view_started: 'Super-Admin view started (read-only)',
  support_view_ended: 'Super-Admin view ended',
  church_joined_network: 'Church joined the network',
  church_left_network: 'Church left the network',
  request_first_pastor: 'First Resident Pastor asked for',
  approve_first_pastor: 'First Resident Pastor request approved',
  refuse_first_pastor: 'First Resident Pastor request refused',
  withdraw_first_pastor: 'First Resident Pastor request withdrawn',
  complete_first_pastor: 'First Resident Pastor in post',
  network_decision: 'Decision for a church without a Resident Pastor',
  network_settings: 'Network definitions changed',
  figures_pack_received: 'Figures pack received',
  grant_network_role: 'Network role given',
  appoint_network_pastor: 'Resident Pastor made Network Pastor',
  end_network_role: 'Network role ended',
  add_network_user: 'Network sign-in added',
  invite_network_user: 'Network leader invited',
  deactivate_network_user: 'Network sign-in switched off',
  rename_network: 'Network renamed',
};

export function logActionLabel(action: string): string {
  return LOG_ACTION_LABELS[action] ?? action.replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase());
}

// ----------------------------------------------------------------- leaders list
export interface ChurchLeader {
  church_id: string;
  church_name: string;
  user_id: string;
  display_name: string;
  role: Database['public']['Enums']['app_role'];
  team_name: string | null;
  purpose_name: string | null;
}

export const useNetworkLeaders = () =>
  useQuery({
    queryKey: ['network', 'leaders'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('network_church_leaders');
      if (error) throw error;
      return (data ?? []) as ChurchLeader[];
    },
  });

// ----------------------------------------------------------------- figures
// The pack's figures, grouped as the network reads them (the four TEC focus areas).
export const FIGURE_GROUPS: { label: string; items: { key: string; label: string }[] }[] = [
  {
    label: 'G-Squad',
    items: [
      { key: 'members_total', label: 'Members' },
      { key: 'members_active', label: 'Active members' },
      { key: 'members_joined', label: 'Joined' },
      { key: 'members_left', label: 'Left' },
      { key: 'serves', label: 'Times served' },
      { key: 'leaders', label: 'Leaders' },
      { key: 'teams', label: 'Teams' },
    ],
  },
  { label: 'Discipleship & Maturity', items: [{ key: 'courses_completed', label: 'Courses completed' }] },
  {
    label: 'Assimilation',
    items: [
      { key: 'assimilation_steps', label: 'Assimilation steps' },
      { key: 'first_time_guests', label: 'First-time guests' },
    ],
  },
  {
    label: 'Pastoral care',
    items: [
      { key: 'one_to_ones', label: 'One-to-ones held' },
      { key: 'checkins_raised', label: 'Check-ins raised' },
    ],
  },
  { label: 'Soul winning', items: [{ key: 'decisions_for_christ', label: 'Decisions for Christ' }] },
];

export const FIGURE_ITEMS = FIGURE_GROUPS.flatMap((g) => g.items.map((i) => ({ ...i, group: g.label })));

// How the network shows one figure: a number, "fewer than N" (hidden small number), or a dash.
export function showFigure(value: unknown, threshold: number): string {
  if (value === null) return `fewer than ${threshold}`;
  if (typeof value === 'number') return value.toLocaleString('en-GB');
  return '–';
}

// "2026-11-01" -> "November 2026"
export function monthLabel(period: string): string {
  const [y, m] = period.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, 1)).toLocaleDateString('en-GB', { month: 'long', year: 'numeric', timeZone: 'UTC' });
}

// The last n finished months, newest first, as "YYYY-MM-01" (today's month is not finished).
export function finishedMonths(today: Date, n: number): string[] {
  const out: string[] = [];
  for (let i = 1; i <= n; i++) {
    const d = new Date(Date.UTC(today.getFullYear(), today.getMonth() - i, 1));
    out.push(d.toISOString().slice(0, 10));
  }
  return out;
}

export interface NetworkFiguresRow {
  church_id: string;
  church_name: string;
  period: string;
  version: number;
  submitted_at: string;
  submitted_by_name: string | null;
  active_window_months: number;
  small_number_threshold: number;
  figures: Record<string, number | null>;
  // False while the church is still on sample data (review 94: never passed off as real).
  church_is_live: boolean;
}

export const useNetworkFigures = (from: string, to: string) =>
  useQuery({
    queryKey: ['network', 'figures', from, to],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('network_figures', { p_from: from, p_to: to });
      if (error) throw error;
      return (data ?? []) as NetworkFiguresRow[];
    },
  });

export interface NetworkSettings {
  active_window_months: number;
  small_number_threshold: number;
}

export const useNetworkSettings = () =>
  useQuery({
    queryKey: ['network', 'settings'],
    queryFn: async (): Promise<NetworkSettings> => {
      const { data, error } = await supabase
        .from('network_settings')
        .select('active_window_months, small_number_threshold')
        .maybeSingle();
      if (error) throw error;
      return data ?? { active_window_months: 3, small_number_threshold: 5 };
    },
  });

export const useSaveNetworkSettings = () =>
  useNetworkMutation(async (v: NetworkSettings) => {
    const { error } = await supabase.rpc('set_network_settings', {
      p_active_window_months: v.active_window_months,
      p_small_number_threshold: v.small_number_threshold,
    });
    if (error) throw error;
  });

// ----------------------------------------------------------------- the church's own packs
export interface FiguresPreview {
  period: string;
  active_window_months: number;
  figures: Record<string, number>;
}

export const useFiguresPreview = (month: string, enabled: boolean) =>
  useQuery({
    queryKey: ['figures-pack', 'preview', month],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('figures_pack_preview', { p_month: month });
      if (error) throw error;
      return data as unknown as FiguresPreview;
    },
  });

export interface FiguresPack {
  id: string;
  period: string;
  version: number;
  submitted_at: string;
  figures: Record<string, number>;
}

export const useFiguresPacks = () =>
  useQuery({
    queryKey: ['figures-pack', 'list'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('figures_packs')
        .select('id, period, version, submitted_at, figures')
        .order('period', { ascending: false })
        .order('version', { ascending: false });
      if (error) throw error;
      return (data ?? []) as unknown as FiguresPack[];
    },
  });

export function useSubmitFiguresPack() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (month: string) => {
      const { error } = await supabase.rpc('submit_figures_pack', { p_month: month });
      if (error) throw error;
    },
    onSuccess: () => void qc.invalidateQueries({ queryKey: ['figures-pack'] }),
  });
}

// The newest version of each month (what the network reads), from packs newest first.
export function latestPerMonth<T extends { period: string; version: number }>(packs: T[]): T[] {
  const seen = new Map<string, T>();
  for (const p of packs) {
    const cur = seen.get(p.period);
    if (!cur || p.version > cur.version) seen.set(p.period, p);
  }
  return [...seen.values()].sort((a, b) => b.period.localeCompare(a.period));
}
