// -------------------------------------------------------------------------------------
// Time off (absence) for leaders, with proxies (migration 50, Paul, 3 Dec 2026).
//   * A leader books time off; their own lead decides (Deputy -> Team Lead, Team Lead ->
//     Purpose Head, Purpose Head / Ops Lead / Coordinator / Pastoral Lead -> Resident Pastor,
//     other roles -> G-Squad Coordinator). The Resident Pastor's own time off is recorded at
//     once. The database works out the route and checks every decision.
//   * Every booking names a proxy. While approved time off runs, the proxy makes the absent
//     leader's decisions (never their reading rights).
//   * All leaders see all time off. No reason is recorded, only dates.
// Every call goes through the database functions; nothing here decides who may do what.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import type { Database } from '../lib/database.types';

export type AbsenceRow = Database['public']['Functions']['absence_list']['Returns'][number];

// Plain-English role names for the "Roles" column (matches ROLE_LABEL in useMe).
const ROLE_WORDS: Record<string, string> = {
  resident_pastor: 'Resident Pastor',
  purpose_head: 'Purpose Head',
  gsquad_coordinator: 'G-Squad Coordinator',
  teci_coordinator: 'TECi Coordinator',
  unit_lead: 'Team Lead',
  deputy_unit_lead: 'Deputy Team Lead',
  operations_lead: 'Operations Lead',
  pastoral_lead: 'Pastoral Lead',
  newsletter_editor: 'Newsletter editor',
  finance: 'Finance',
};
export function roleWords(csv: string | null): string {
  return (csv ?? '').split(',').map((r) => ROLE_WORDS[r.trim()] ?? r.trim()).filter(Boolean).join(', ');
}

export const STATUS_WORDS: Record<string, string> = {
  pending: 'Waiting for approval',
  approved: 'Approved',
  declined: 'Declined',
  cancelled: 'Cancelled',
};

// "Mon 8 Dec – Wed 10 Dec 2026" (one day: just the day). Built by hand, not with
// toLocaleDateString, so every browser shows the same words.
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
export function periodLabel(starts: string, ends: string): string {
  const f = (iso: string, year: boolean) => {
    const [y, m, d] = iso.split('-').map(Number);
    const day = DAYS[new Date(Date.UTC(y, m - 1, d)).getUTCDay()];
    return `${day} ${d} ${MONTHS[m - 1]}${year ? ` ${y}` : ''}`;
  };
  return starts === ends ? f(starts, true) : `${f(starts, false)} – ${f(ends, true)}`;
}

// Is this absence running on the given day (yyyy-mm-dd)?
export function isAwayOn(a: Pick<AbsenceRow, 'starts_on' | 'ends_on' | 'status'>, day: string): boolean {
  return a.status === 'approved' && a.starts_on <= day && day <= a.ends_on;
}

// ---- reads --------------------------------------------------------------------------

export const useAbsenceList = () =>
  useQuery({
    queryKey: ['absences', 'list'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('absence_list', {});
      if (error) throw error;
      return data ?? [];
    },
  });

export const useAbsenceCounts = () =>
  useQuery({
    queryKey: ['absences', 'counts'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('absence_counts');
      if (error) throw error;
      return data?.[0] ?? { away_today: 0, starting_soon: 0, waiting_for_me: 0 };
    },
  });

// Whom the signed-in leader is covering today (shown as "Acting for ...").
export const useActingFor = () =>
  useQuery({
    queryKey: ['absences', 'acting'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('my_acting_for');
      if (error) throw error;
      return data ?? [];
    },
  });

// Leaders who may be named as proxy: only the caller's own team (migration 60); the suggested
// one (a Team Lead's Deputy, a Deputy's Team Lead) comes first, flagged is_my_deputy.
export const useProxyOptions = () =>
  useQuery({
    queryKey: ['absences', 'proxies'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('absence_proxy_options');
      if (error) throw error;
      return data ?? [];
    },
  });

// ---- changes --------------------------------------------------------------------------

function useAbsenceMutation<T>(fn: (v: T) => Promise<void>) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: fn,
    // Approvals change what the proxy may decide elsewhere, so refresh broadly.
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['absences'] });
      void qc.invalidateQueries({ queryKey: ['projects'] });
    },
  });
}

export const useRequestAbsence = () =>
  useAbsenceMutation(async (v: { starts: string; ends: string; proxy: string }) => {
    const { error } = await supabase.rpc('request_absence', { p_starts: v.starts, p_ends: v.ends, p_proxy: v.proxy });
    if (error) throw error;
  });

export const useDecideAbsence = () =>
  useAbsenceMutation(async (v: { id: string; approve: boolean }) => {
    const { error } = await supabase.rpc('decide_absence', { p_id: v.id, p_approve: v.approve });
    if (error) throw error;
  });

// Review 53 (P05): the Resident Pastor, or whoever approved it, ends approved time off early.
export const useRevokeAbsence = () =>
  useAbsenceMutation(async (id: string) => {
    const { error } = await supabase.rpc('revoke_absence', { p_id: id });
    if (error) throw error;
  });

export const useCancelAbsence = () =>
  useAbsenceMutation(async (id: string) => {
    const { error } = await supabase.rpc('cancel_absence', { p_id: id });
    if (error) throw error;
  });
