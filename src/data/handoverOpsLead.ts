// -------------------------------------------------------------------------------------
// Migration 85 (Paul, 26 Dec 2026): who becomes Operations Lead (Deputy Resident Pastor) at
// the go-live hand-over. The Resident Pastor names them; the hand-over carries it out.
// The database decides who may see or change it (handover_ops_lead_state answers no row to
// anyone but the Resident Pastor, the G-Squad Coordinator and the Operations Lead).
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';

export interface HandoverOpsLeadState {
  in_setup: boolean;
  can_name: boolean;
  named_user_id: string | null;
  named_name: string | null;
  named_by_name: string | null;
  named_at: string | null;
  applied_at: string | null;
  suggested_user_id: string | null;
  suggested_name: string | null;
  current_names: string[];
  // Review 105 H01: sign-in addresses, given to the Resident Pastor only; and lower-cased
  // names that more than one active leader shares.
  named_email: string | null;
  suggested_email: string | null;
  duplicate_names: string[];
  // Review 105 H03: why the saved choice can't be carried out now (the hand-over refuses).
  problem: string | null;
}

export const useHandoverOpsLead = (enabled = true) =>
  useQuery({
    queryKey: ['handover-ops-lead'],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('handover_ops_lead_state');
      if (error) throw error;
      return (data?.[0] ?? null) as HandoverOpsLeadState | null;
    },
  });

// Name (or, with null, clear) the next Operations Lead. The database refuses anyone but the
// Resident Pastor, and any time outside the set-up window.
export function useSetHandoverOpsLead() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (userId: string | null) => {
      const { error } = await supabase.rpc('set_handover_ops_lead', { p_user: userId as string });
      if (error) throw error;
    },
    onSuccess: () => void qc.invalidateQueries({ queryKey: ['handover-ops-lead'] }),
  });
}

// The leader the picker starts on: the one already named, otherwise the database's suggestion
// (the holder of the "Deputy Resident Pastor" team label), otherwise nobody.
export function initialPick(s: HandoverOpsLeadState): string {
  return s.named_user_id ?? s.suggested_user_id ?? '';
}

// One plain sentence on what the hand-over will do with the role (or did).
export function opsLeadPlan(s: HandoverOpsLeadState): string {
  const now = s.current_names.length ? s.current_names.join(' and ') : 'nobody';
  if (s.applied_at) return `${s.named_name ?? 'The named leader'} became Operations Lead at hand-over.`;
  if (!s.named_user_id) {
    return `Not named yet: at hand-over the Operations Lead stays as it is (now ${now}).`;
  }
  if (s.current_names.length === 1 && s.current_names[0] === s.named_name) {
    return `${s.named_name} is already Operations Lead and stays so at hand-over.`;
  }
  return `At hand-over ${s.named_name} becomes Operations Lead (Deputy Resident Pastor), taking over from ${now}. Named by ${s.named_by_name ?? 'the Resident Pastor'}.`;
}

// Review 105 H01: true when another active leader has the same name, so the picker shows
// the sign-in address beside it.
export function sharesName(s: HandoverOpsLeadState, name: string | null): boolean {
  return !!name && s.duplicate_names.includes(name.trim().toLowerCase());
}
