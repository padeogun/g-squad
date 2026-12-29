// -------------------------------------------------------------------------------------
// Linking a leader's login to their G-Squad member record (migration 52).
// The database decides who may (the Resident Pastor or G-Squad Coordinator; the Resident
// Pastor's own login only by the Resident Pastor; never your own) and what (one login per
// active member). These hooks read and write through row-level security; the screen only
// mirrors the rules in what it offers.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { selectPeople } from './peopleSource';
import type { AppRole } from '../auth/useMe';

// Who may change a link (mirrors app.app_user_link_guard).
export const LINKERS: AppRole[] = ['resident_pastor', 'gsquad_coordinator'];

// A name search term made safe for a PostgREST "or" filter: letters (any alphabet) with their
// accents, spaces,
// hyphens and apostrophes only, so commas or brackets cannot change the filter, and % and _
// cannot act as wildcards. Returns '' when fewer than two letters remain.
export function searchPattern(term: string): string {
  // Review 55 (R05): keep combining marks (\p{M}) so Yoruba and other tone-marked names
  // such as "Adéṣẹ́gun" are still found.
  const clean = term.normalize('NFC').replace(/[^\p{L}\p{M}\s'-]/gu, '').trim().replace(/\s+/g, ' ');
  return clean.replace(/\s/g, '').length >= 2 ? clean : '';
}

// Names of the members linked to leaders' logins (only readers of member records get rows).
export const useLinkedPeople = (ids: string[]) =>
  useQuery({
    queryKey: ['linked-people', [...ids].sort()],
    enabled: ids.length > 0,
    queryFn: async () => {
      const { data, error } = await selectPeople('id, first_name, surname').in('id', ids);
      if (error) throw error;
      return new Map((data ?? []).map((p) => [p.id, `${p.first_name} ${p.surname}`]));
    },
  });

// Search as you type: active, not anonymised members whose first name or surname starts
// with the term. Nothing is asked for until two letters are typed.
// anyStatus (pastoral care): inactive and past members too, who may be the ones needing care.
export const useLinkSearch = (term: string, anyStatus = false) => {
  const pat = searchPattern(term);
  return useQuery({
    queryKey: ['link-search', pat, anyStatus],
    enabled: pat.length > 0,
    queryFn: async () => {
      const base = selectPeople('id, first_name, surname');
      const { data, error } = await (anyStatus ? base : base.eq('status', 'active'))
        .is('anonymised_at', null)
        .or(`first_name.ilike.${pat}*,surname.ilike.${pat}*`)
        .order('surname')
        .limit(10);
      if (error) throw error;
      return data ?? [];
    },
  });
};

// Set or clear the link. The database refuses anything this leader may not do.
export function useSetLink() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (v: { userId: string; personId: string | null }) => {
      const { error } = await supabase.from('app_users').update({ person_id: v.personId }).eq('id', v.userId).select('id').single();
      if (error) throw error;
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['leaders'] });
      void qc.invalidateQueries({ queryKey: ['linked-people'] });
    },
  });
}
