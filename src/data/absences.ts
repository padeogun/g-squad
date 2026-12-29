// -------------------------------------------------------------------------------------
// Time off (absence) for leaders, with proxies (migration 50, Paul, 3 Dec 2026).
//   * A leader books time off; their own lead decides (Deputy -> Team Lead, Team Lead ->
//     Purpose Head, Purpose Head / Ops Lead / Coordinator / Pastoral Lead -> Resident Pastor,
//     other roles -> G-Squad Coordinator). The Resident Pastor's own time off is recorded at
//     once. The database works out the route and checks every decision.
//   * Every booking names a proxy. While approved time off runs, the proxy makes the absent
//     leader's decisions (never their reading rights), except time off. Migration 89: a Deputy
//     covering their Team Lead also fills the team's rota and marks Sunday check-in.
//   * All leaders see all time off. Migration 66 (Paul, 8 Dec 2026): the leader may give a
//     reason (at most 500 characters), seen only by them and by whoever decides it; a decline
//     needs a comment; each change queues emails, sent by the send-absence-emails function.
// Every call goes through the database functions; nothing here decides who may do what.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import type { Database } from '../lib/database.types';
// One Sunday count for the screens and the emails (migration 66).
export { lengthWords, sundaysBetween } from '../../supabase/functions/_shared/absence.ts';

// Longest reason or comment the database accepts (migration 66).
export const NOTE_MAX = 500;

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
  safeguarding_lead: 'Safeguarding Lead',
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
      return data?.[0] ?? { away_today: 0, starting_soon: 0, waiting_for_me: 0, taken_this_year: 0 };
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

// Teams whose rota and Sunday check-in the signed-in leader covers today: a Deputy who is the
// proxy of their Team Lead (migration 89).
export const useRotaCover = () =>
  useQuery({
    queryKey: ['absences', 'rota-cover'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('rota_units_i_cover');
      if (error) throw error;
      return (data ?? []) as string[];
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

// Migration 66: asks the send-absence-emails function to send what the change just queued,
// so emails go out at once rather than at the next 5-minute run. It sends only what the
// database queued; a failure here is harmless (the scheduled run sends it), so it is ignored.
function sendQueuedEmails() {
  void supabase.functions.invoke('send-absence-emails', { body: { action: 'tick' } }).catch(() => undefined);
}

function useAbsenceMutation<T>(fn: (v: T) => Promise<void>) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: fn,
    // Approvals change what the proxy may decide elsewhere, so refresh broadly.
    onSuccess: () => {
      sendQueuedEmails();
      void qc.invalidateQueries({ queryKey: ['absences'] });
      void qc.invalidateQueries({ queryKey: ['projects'] });
    },
  });
}

export const useRequestAbsence = () =>
  useAbsenceMutation(async (v: { starts: string; ends: string; proxy: string; reason?: string }) => {
    const { error } = await supabase.rpc('request_absence', {
      p_starts: v.starts,
      p_ends: v.ends,
      p_proxy: v.proxy,
      // Blank means no reason (the database also trims it).
      ...(v.reason?.trim() ? { p_reason: v.reason.trim() } : {}),
    });
    if (error) throw error;
  });

export const useDecideAbsence = () =>
  // A decline needs a comment (migration 66); approving may carry one.
  useAbsenceMutation(async (v: { id: string; approve: boolean; comment?: string }) => {
    const { error } = await supabase.rpc('decide_absence', {
      p_id: v.id,
      p_approve: v.approve,
      ...(v.comment?.trim() ? { p_comment: v.comment.trim() } : {}),
    });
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

// Review 77 (C02): the leader removes their own reason (the database checks it is theirs).
export const useClearReason = () =>
  useAbsenceMutation(async (id: string) => {
    const { error } = await supabase.rpc('clear_absence_reason', { p_id: id });
    if (error) throw error;
  });
