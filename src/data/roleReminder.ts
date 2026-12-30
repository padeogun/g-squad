// -------------------------------------------------------------------------------------
// The note about a team's two roles, Deputy Team Lead and Welfare and Pastoral Coordinator
// (migration 93, Paul 30 Dec 2026): shown to every leader at first sign-in, then weekly while a
// team of theirs lacks one. The database decides when it is due and which teams are the
// leader's; this file reads that and chooses the words.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';

export interface RoleTeam {
  unit_id: string;
  name: string;
  part: 'lead' | 'deputy' | 'purpose_head'; // the leader's own part in this team
  deputy: boolean; // filled?
  welfare: boolean; // filled?
  others: number; // active members who could still be chosen
}
export interface RoleReminder {
  first: boolean;
  due: boolean;
  teams: RoleTeam[];
}

// Under ['memberships'], so choosing someone in My Unit refreshes the note as well.
const KEY = ['memberships', 'role-reminder'];

export function useRoleReminder(enabled: boolean) {
  return useQuery({
    queryKey: KEY,
    enabled,
    staleTime: 5 * 60_000,
    queryFn: async (): Promise<RoleReminder> => {
      const { data, error } = await supabase.rpc('team_role_reminder');
      if (error) throw error;
      return data as unknown as RoleReminder;
    },
  });
}

export function useCloseRoleReminder() {
  const qc = useQueryClient();
  return useMutation({
    // Closing a note is not a change to anyone's record, so no "Changes saved" banner.
    meta: { banner: false },
    mutationFn: async () => {
      const { error } = await supabase.rpc('close_team_role_reminder');
      if (error) throw error;
    },
    onSuccess: () => {
      // Gone at once, then checked with the database.
      qc.setQueryData<RoleReminder>(KEY, (cur) => (cur ? { ...cur, first: false, due: false } : cur));
      void qc.invalidateQueries({ queryKey: KEY });
    },
  });
}

export const missingCount = (t: RoleTeam) => Number(!t.deputy) + Number(!t.welfare);

// "Ushers needs a Deputy Team Lead and a Welfare and Pastoral Coordinator. ..."
export function teamLine(t: RoleTeam): string {
  const missing = [!t.deputy && 'a Deputy Team Lead', !t.welfare && 'a Welfare and Pastoral Coordinator'].filter(Boolean);
  const needs = `${t.name} needs ${missing.join(' and ')}.`;
  // Only the Team Lead chooses; and nobody can be chosen from a team that is too small.
  if (t.part !== 'lead') return `${needs} The Team Lead chooses.`;
  return t.others < missing.length ? `${needs} Add members to the team first.` : needs;
}
