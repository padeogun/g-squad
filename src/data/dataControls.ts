// -------------------------------------------------------------------------------------
// Sample data and go-live reset (migration 59, Paul 5 Dec 2026).
// The G-Squad Coordinator loads or removes the sample data, or resets all data ready for
// go-live. Every rule (the Coordinator role, the typed phrase, never once live) is decided
// by the database through the data-controls Edge Function; these hooks only ask, and the
// phrase check here only saves a round trip.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';

// Migration 72: 'hand_over' ends the go-live set-up window and emails the held invitations.
export type DataAction = 'load_sample' | 'remove_sample' | 'go_live_reset' | 'hand_over';

// The words a person types to confirm. Must match app.data_action_phrase (migration 59).
export const DATA_ACTION_PHRASES: Record<DataAction, string> = {
  load_sample: 'LOAD SAMPLE DATA',
  remove_sample: 'REMOVE SAMPLE DATA',
  go_live_reset: 'RESET ALL DATA FOR GO-LIVE',
  hand_over: 'HAND OVER', // must match public.run_handover (migration 72)
};

// Same rule as the database: spaces at either end and letter case do not matter.
export function phraseMatches(action: DataAction, typed: string): boolean {
  return typed.trim().toUpperCase() === DATA_ACTION_PHRASES[action];
}

export interface DataControlsStatus {
  went_live_at: string | null;
  sample_people: number;
  sample_projects: number;
  other_people: number;
}

export const useDataControlsStatus = (enabled: boolean) =>
  useQuery({
    queryKey: ['data-controls-status'],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('data_controls_status');
      if (error) throw error;
      const row = (data?.[0] ?? null) as DataControlsStatus | null;
      return row;
    },
  });

// Migration 72: the go-live set-up checklist (counts only). Coordinator only.
export interface SetupStatus {
  went_live_at: string | null;
  handed_over_at: string | null;
  held_invitations: number;
  teams_without_lead: number;
  members_without_team: number;
  has_operations_lead: boolean;
  has_resident_pastor: boolean;
}

export const useSetupStatus = (enabled: boolean) =>
  useQuery({
    queryKey: ['setup-status'],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('setup_status');
      if (error) throw error;
      return (data?.[0] ?? null) as SetupStatus | null;
    },
  });

// Checklist lines for the set-up card: what is still missing before hand-over. Advice only;
// hand-over is allowed with gaps (a church may add teams' leads later).
export function setupGaps(s: SetupStatus): string[] {
  const gaps: string[] = [];
  if (!s.has_resident_pastor) gaps.push('No Resident Pastor in post.');
  if (!s.has_operations_lead) gaps.push('No Operations Lead yet.');
  if (s.teams_without_lead > 0)
    gaps.push(`${s.teams_without_lead} team${s.teams_without_lead === 1 ? ' has' : 's have'} no Team Lead.`);
  if (s.members_without_team > 0)
    gaps.push(`${s.members_without_team} active member${s.members_without_team === 1 ? ' is' : 's are'} not in a team.`);
  return gaps;
}

// What the hand-over (or "send the remaining") did, as the function reports it.
export interface HandOverResult {
  sent: number;
  failed: number;
  remaining: number;
  limited: boolean;
}

export function handOverSummary(r: HandOverResult): string {
  const parts = [`${r.sent} invitation${r.sent === 1 ? '' : 's'} sent.`];
  if (r.remaining > 0) {
    parts.push(
      r.limited
        ? `${r.remaining} still to send: the hourly email limit was reached. Use "Send the remaining invitations" in an hour.`
        : `${r.remaining} still to send. Use "Send the remaining invitations".`,
    );
  }
  return parts.join(' ');
}

// The function answers { error } with a non-2xx status: surface that sentence.
async function invoke(action: DataAction | 'send_held', phrase: string): Promise<Record<string, unknown>> {
  const { data, error } = await supabase.functions.invoke('data-controls', { body: { action, phrase } });
  if (error) {
    let msg = error.message;
    try {
      const ctx = (error as { context?: Response }).context;
      const j = ctx ? await ctx.json() : null;
      if (j?.error) msg = String(j.error);
    } catch {
      /* keep the generic message */
    }
    throw new Error(msg);
  }
  return ((data as { result?: Record<string, unknown> } | null)?.result ?? {}) as Record<string, unknown>;
}

export function useDataAction() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (v: { action: DataAction; phrase: string }) => invoke(v.action, v.phrase),
    // Almost every screen's data changes, so everything is fetched afresh.
    onSuccess: () => void qc.invalidateQueries(),
  });
}

// Migration 72: after hand-over, email any held invitations an email limit stopped.
export function useSendHeld() {
  const qc = useQueryClient();
  return useMutation({
    meta: { banner: false }, // sends emails, not a save: the card says how many went
    mutationFn: () => invoke('send_held', ''),
    onSuccess: () => void qc.invalidateQueries(),
  });
}
