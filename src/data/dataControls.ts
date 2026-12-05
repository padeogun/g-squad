// -------------------------------------------------------------------------------------
// Sample data and go-live reset (migration 59, Paul 5 Dec 2026).
// The G-Squad Coordinator loads or removes the sample data, or resets all data ready for
// go-live. Every rule (the Coordinator role, the typed phrase, never once live) is decided
// by the database through the data-controls Edge Function; these hooks only ask, and the
// phrase check here only saves a round trip.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';

export type DataAction = 'load_sample' | 'remove_sample' | 'go_live_reset';

// The words a person types to confirm. Must match app.data_action_phrase (migration 59).
export const DATA_ACTION_PHRASES: Record<DataAction, string> = {
  load_sample: 'LOAD SAMPLE DATA',
  remove_sample: 'REMOVE SAMPLE DATA',
  go_live_reset: 'RESET ALL DATA FOR GO-LIVE',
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

// The function answers { error } with a non-2xx status: surface that sentence.
async function invoke(action: DataAction, phrase: string): Promise<Record<string, unknown>> {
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
