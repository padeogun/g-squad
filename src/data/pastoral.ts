// -------------------------------------------------------------------------------------
// Pastoral care (migration 89, Paul, 29 Dec 2026): check-ins raised for members, and pastoral
// notes. Read and kept by the Pastoral Lead, Resident Pastor and G-Squad Coordinator; the
// database checks that for every row (flags_close, app.can_see_pastoral).
//   * A check-in is a flag: who, why it was raised (a rule, or "a leader asked"), never details.
//   * Pastoral notes are only read through get_pastoral_notes(), which logs every view, and only
//     written through add_pastoral_note(). They are never cached: nothing here is a useQuery,
//     so a note is fetched only when someone asks for it, and each ask is logged once.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import type { AppRole } from '../auth/useMe';
import type { Database } from '../lib/database.types';
import { supabase } from '../lib/supabase';
import { mustChange } from './errors';

export type CheckinFlag = Database['public']['Tables']['checkin_flags']['Row'];
export type PastoralNote = Database['public']['Functions']['get_pastoral_notes']['Returns'][number];

// Who closes check-ins and keeps notes church-wide (mirrors migration 18).
export const PASTORAL_ROLES: AppRole[] = ['pastoral_lead', 'resident_pastor', 'gsquad_coordinator'];

// The longest note the database takes.
export const PASTORAL_NOTE_MAX = 4000;

// Why a check-in was raised, in plain words (raise_automatic_flags, or a one-to-one).
export const CHECKIN_REASONS: Record<CheckinFlag['source'], string> = {
  inactive: 'Has not served for some time',
  over_limit_two_months: 'Over the monthly limit two months running',
  new_90_days: 'New: 90 days since joining',
  many_units: 'In too many teams',
  leader_load: 'A leader carrying a lot',
  manual: 'A leader asked for a check-in',
};

// Closed check-ins shown: the latest only, so the list stays short.
export const CLOSED_SHOWN = 50;

// Open check-ins wait longest first; closed ones show the latest first.
export const useCheckins = (status: 'open' | 'closed', enabled: boolean) =>
  useQuery({
    queryKey: ['checkin-flags', status],
    enabled,
    queryFn: async () => {
      const q = supabase.from('checkin_flags').select('*').eq('status', status);
      const { data, error } = status === 'open'
        ? await q.order('raised_at')
        : await q.order('closed_at', { ascending: false }).limit(CLOSED_SHOWN);
      if (error) throw error;
      return data;
    },
  });

// Close a check-in once the conversation has happened, or open it again after a mistake.
// The database records who closed it and when.
export function useSetCheckin() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (v: { id: string; status: 'open' | 'closed' }) => {
      const { data, error } = await supabase.from('checkin_flags').update({ status: v.status }).eq('id', v.id).neq('status', v.status).select('id');
      // One open check-in per member and reason: the nightly job may have raised a new one.
      if (error?.code === '23505') throw new Error('They already have an open check-in for this reason.');
      if (error) throw error;
      mustChange(data);
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['checkin-flags'] });
      // The dashboards count open check-ins.
      void qc.invalidateQueries({ queryKey: ['dashboard'] });
    },
  });
}

// Reads one member's notes. Every call is written to the audit log by the database.
export async function fetchPastoralNotes(personId: string): Promise<PastoralNote[]> {
  const { data, error } = await supabase.rpc('get_pastoral_notes', { p_person: personId });
  if (error) throw error;
  return data ?? [];
}

export async function addPastoralNote(v: { personId: string; note: string; followUpOn: string }): Promise<void> {
  const { error } = await supabase.rpc('add_pastoral_note', {
    p_person: v.personId,
    p_note: v.note.trim(),
    // Left out when there is no follow-up date.
    ...(v.followUpOn ? { p_follow_up_on: v.followUpOn } : {}),
  });
  if (error) throw error;
}
