// -------------------------------------------------------------------------------------
// Projects and goals waiting for the signed-in leader's decision (migration 89, 29 Dec 2026).
// The database lists them with the same checks that approve them, so the Projects page and
// "Needs your attention" agree, also for a proxy and for whoever stands in for a missing
// Resident Pastor.
// Saving a project (useRefreshProject) or a goal (Goals.tsx) refreshes it, so a decided one
// leaves the list at once.
// -------------------------------------------------------------------------------------
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import type { WaitingDecision } from './attention';

export const useWaitingDecisions = (enabled: boolean) =>
  useQuery({
    queryKey: ['waiting-decisions'],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('my_waiting_decisions');
      if (error) throw error;
      return (data ?? []) as WaitingDecision[];
    },
  });
