// -------------------------------------------------------------------------------------
// Members (people) and their unit memberships.
// What each leader sees is decided by row-level security (app.can_read_person): a Unit Lead
// sees their own unit's members, the Operations Lead and senior roles see more. These hooks
// just ask for everything and receive what the database allows.
// Faith fields are NOT here: they are read and written only through get_person_faith /
// set_person_faith (see faith helpers at the bottom), which check access and log every view.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import type { Database } from '../lib/database.types';
import { supabase } from '../lib/supabase';
import { selectPeople } from './peopleSource';
import { isServingUnit } from './reference';

export type Person = Database['public']['Tables']['people']['Row'];
export type PersonInsert = Database['public']['Tables']['people']['Insert'];
export type Membership = Database['public']['Tables']['unit_memberships']['Row'];
export type Faith = Database['public']['Functions']['get_person_faith']['Returns'][number];

// Columns shown in lists and the form (never select('*') on people: consent columns are not
// needed on screen). anonymised_at is fetched only so anonymised records can be left out.
// SECURITY REVIEW FIX L07: created_by (a leader's account id) is no longer fetched; no screen
// uses it, and the database checks it.
const PERSON_COLUMNS =
  'id, first_name, other_names, surname, date_joined, date_left, status, birth_day, birth_month, email, area, ' +
  'marital_status, anniversary_day, anniversary_month, teci_stage_id, greatness_community_id, ' +
  'newsletter_subscribed, celebration_opt_in, anonymised_at, phones, other_emails';

export const usePeople = () =>
  useQuery({
    queryKey: ['people'],
    queryFn: async () => {
      const { data, error } = await selectPeople(PERSON_COLUMNS)
        .is('anonymised_at', null)
        .order('surname')
        .order('first_name');
      if (error) throw error;
      return data as unknown as Person[];
    },
  });

export const usePerson = (id: string | undefined) =>
  useQuery({
    queryKey: ['people', id],
    enabled: !!id,
    queryFn: async () => {
      const { data, error } = await selectPeople(PERSON_COLUMNS).eq('id', id!).maybeSingle();
      if (error) throw error;
      return data as unknown as Person | null;
    },
  });

// SECURITY REVIEW FIX Q10: names only, for only the people a screen shows. The rota and
// check-in screens used usePeople(), which loads email, birthday, marital status and
// anniversary of everyone the leader can see (the whole church for the Operations Lead and
// Coordinator) just to print names beside slots.
export type PersonName = Pick<Person, 'id' | 'first_name' | 'surname'>;
export const usePersonNames = (ids: string[]) => {
  const unique = [...new Set(ids)].sort();
  return useQuery({
    queryKey: ['people', 'names', unique],
    enabled: unique.length > 0,
    queryFn: async () => {
      const { data, error } = await selectPeople('id, first_name, surname')
        .in('id', unique)
        .is('anonymised_at', null);
      if (error) throw error;
      return data as PersonName[];
    },
  });
};

// Names only of everyone this leader may see, for pickers (e.g. an event's on-the-day lead):
// no contact or personal details are loaded.
export const usePeopleNames = () =>
  useQuery({
    queryKey: ['people', 'names', 'all'],
    queryFn: async () => {
      const { data, error } = await selectPeople('id, first_name, surname')
        .is('anonymised_at', null)
        .neq('status', 'left')
        .order('surname')
        .order('first_name');
      if (error) throw error;
      return data as PersonName[];
    },
  });

// Live memberships (pending or active) the leader can see, for lists and My Unit.
export const useMemberships = () =>
  useQuery({
    queryKey: ['memberships'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('unit_memberships')
        .select('id, person_id, unit_id, church_role_id, is_team_leader, leadership_stage_id, status, joined_on, ended_on')
        .neq('status', 'ended');
      if (error) throw error;
      return data as Membership[];
    },
  });

// Teams an existing member can still join: active serving teams (never the Leadership team,
// which follows leaders' roles) they are not already in or waiting to join.
export function teamsToJoin<U extends { id: string; is_active: boolean; is_leadership: boolean }>(
  units: U[],
  theirs: Pick<Membership, 'unit_id' | 'status'>[],
): U[] {
  const held = new Set(theirs.filter((m) => m.status !== 'ended').map((m) => m.unit_id));
  return units.filter((u) => isServingUnit(u) && !held.has(u.id));
}

// One more team for an existing member (24 Dec 2026). A new row, so their other places and any
// ended place in the same team (their history) are untouched. The status is read back because
// the database chooses it: 'pending_approval' when they are at the church's team limit (R3).
export const useAddToTeam = () => {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (v: { personId: string; unitId: string; roleId: string | null }) => {
      const { data, error } = await supabase
        .from('unit_memberships')
        .insert({ person_id: v.personId, unit_id: v.unitId, church_role_id: v.roleId })
        .select('id, status')
        .single();
      if (error) throw error;
      return data;
    },
    onSuccess: () => {
      // The places themselves, team figures, and the Coordinator's list of approvals.
      for (const key of ['memberships', 'dashboard', 'serving_approvals']) void qc.invalidateQueries({ queryKey: [key] });
    },
  });
};

// Take a member out of one team (migration 82). The database ends the place and answers with
// what is left to tidy: the dates they are still booked, and whether their sign-in still leads the team.
export const useEndTeamPlace = () => {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (placeId: string) => {
      const { data, error } = await supabase.rpc('end_team_place', { p_place: placeId });
      if (error) throw error;
      const r = data as { upcoming: string[]; still_leads: boolean };
      return { upcoming: r.upcoming, stillLeads: r.still_leads };
    },
    onSuccess: () => {
      // Review 102 N5: a Team Lead may no longer read this member. Marked stale without
      // refetching now, so the result stays on screen; the next page asks the database again.
      void qc.invalidateQueries({ queryKey: ['people'], refetchType: 'none' });
      for (const key of ['memberships', 'dashboard', 'serving_approvals']) void qc.invalidateQueries({ queryKey: [key] });
    },
  });
};

// "Ada Obi" style display name.
export const fullName = (p: Pick<Person, 'first_name' | 'surname'>) => `${p.first_name} ${p.surname}`;

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
// "14 Mar" from day and month (no year is ever held).
export const dayMonth = (d: number | null, m: number | null) => (d && m ? `${d} ${MONTHS.at(m - 1)}` : '');

// ---------- Faith fields (logged functions only) ----------

// Returns the faith record, an empty record if none is saved yet, or 'restricted' if this
// leader may not see faith fields for the person (the function refuses, and nothing is shown).
export async function fetchFaith(personId: string): Promise<Faith | 'restricted' | null> {
  const { data, error } = await supabase.rpc('get_person_faith', { p_person: personId });
  if (error) {
    if (error.code === '42501') return 'restricted';
    throw error;
  }
  return (data as Faith[])[0] ?? null;
}

export interface FaithInput {
  salvation_date: string | null;
  water_baptism: boolean;
  water_baptism_date: string | null;
  holy_spirit_baptism: boolean;
  holy_spirit_baptism_date: string | null;
  speaks_in_tongues: boolean;
  speaks_in_tongues_date: string | null;
}

// A date is kept only while its tick is set (the table has the same rule).
export function cleanFaith(f: FaithInput): FaithInput {
  return {
    ...f,
    water_baptism_date: f.water_baptism ? f.water_baptism_date : null,
    holy_spirit_baptism_date: f.holy_spirit_baptism ? f.holy_spirit_baptism_date : null,
    speaks_in_tongues_date: f.speaks_in_tongues ? f.speaks_in_tongues_date : null,
  };
}

export async function saveFaith(personId: string, input: FaithInput): Promise<void> {
  const f = cleanFaith(input);
  const { error } = await supabase.rpc('set_person_faith', {
    p_person: personId,
    p_salvation_date: f.salvation_date as string,
    p_water_baptism: f.water_baptism,
    p_water_baptism_date: f.water_baptism_date as string,
    p_holy_spirit_baptism: f.holy_spirit_baptism,
    p_holy_spirit_baptism_date: f.holy_spirit_baptism_date as string,
    p_speaks_in_tongues: f.speaks_in_tongues,
    p_speaks_in_tongues_date: f.speaks_in_tongues_date as string,
  });
  if (error) throw error;
}

// Only the columns that changed, so an edit never re-sends (and so never overwrites, or trips
// a column rule on) fields the leader did not touch. Pure, so it is unit-tested.
// SECURITY REVIEW 16 (V07): lists (phones, other_emails) are compared by their entries. With
// !== two copies of the same list always differed, so every save re-sent both lists: a leader
// saving an unrelated change overwrote numbers another leader had just changed (the lost update
// L06 fixed), and a save with no changes still wrote the record.
const same = (a: unknown, b: unknown): boolean =>
  Array.isArray(a) && Array.isArray(b) ? a.length === b.length && a.every((x, i) => x === b[i]) : a === b;
export function changedColumns<T extends Record<string, unknown>>(before: T, after: T): Partial<T> {
  const out: Partial<T> = {};
  for (const k of Object.keys(after) as (keyof T)[]) if (!same(before[k], after[k])) out[k] = after[k];
  return out;
}

// SECURITY REVIEW 16 (V05): the positions of entries that repeat an earlier one (compared as
// stored: trimmed, emails in lower case), for the member form. The database refuses repeats.
export function repeatedAt(values: string[], lower = false): number[] {
  const seen = new Set<string>();
  const out: number[] = [];
  values.forEach((raw, i) => {
    const v = lower ? raw.trim().toLowerCase() : raw.trim();
    if (!v) return;
    if (seen.has(v)) out.push(i);
    else seen.add(v);
  });
  return out;
}
