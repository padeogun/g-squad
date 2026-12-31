// -------------------------------------------------------------------------------------
// The leaders' side of the Congress companion (migration 95): setting it up, moving every phone
// on, making members' links, and reading what teams and members sent. The tables have no direct
// access; every call here is a database function that checks who is asking.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import type { Database } from '../lib/database.types';
import { formatWhen } from './projects';
import { STAGES, type CardWords, type StageKey } from './congressVisit';

type Fn = Database['public']['Functions'];
export type Guest = Fn['congress_people']['Returns'][number];
export type NewLink = Fn['congress_make_links']['Returns'][number];

export interface CompanionPage {
  on: boolean;
  can_run: boolean;
  can_read?: boolean;
  can_care?: boolean;
  can_remove?: boolean;
  can_remove_guest?: boolean;
  is_open?: boolean;
  stage?: StageKey;
  place?: string | null;
  theme?: string | null;
  guests?: number;
  steps?: number;
  care?: number;
  cards?: CardWords[] | null;
}
export interface Results {
  invited: number;
  coming: number;
  parts: Partial<Record<'new' | 'serving' | 'leading', number>>;
  here: number;
  steps_shared: number;
  steps_followed: number;
  closed: boolean; // feedback stays open, and unseen, until three days after the event
  feedback: number | null;
  shown: boolean;
  late_links: number;
  rates: number[] | null;
  keep: string[] | null;
  change: string[] | null;
  ashlie: { team: string | null; people: number; cards: string[] }[] | null;
}

const key = (project: string, part?: string) => (part ? ['congress', project, part] : ['congress', project]);

export const useCompanion = (project: string, live = false) =>
  useQuery({
    queryKey: key(project, 'page'),
    retry: false,
    // While members' pages are open, the host's counts follow along.
    refetchInterval: live ? 30_000 : false,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('congress_page', { p_project: project });
      if (error) throw error;
      return data as unknown as CompanionPage;
    },
  });
export const useGuests = (project: string) =>
  useQuery({
    queryKey: key(project, 'guests'),
    queryFn: async () => {
      const { data, error } = await supabase.rpc('congress_people', { p_project: project });
      if (error) throw error;
      return data;
    },
  });
export const useSteps = (project: string) =>
  useQuery({
    queryKey: key(project, 'steps'),
    queryFn: async () => {
      const { data, error } = await supabase.rpc('congress_steps_list', { p_project: project });
      if (error) throw error;
      return data;
    },
  });
export const useHuddles = (project: string) =>
  useQuery({
    queryKey: key(project, 'huddles'),
    queryFn: async () => {
      const { data, error } = await supabase.rpc('congress_huddles_list', { p_project: project });
      if (error) throw error;
      return data;
    },
  });
export const useResults = (project: string) =>
  useQuery({
    queryKey: key(project, 'results'),
    queryFn: async () => {
      const { data, error } = await supabase.rpc('congress_results', { p_project: project });
      if (error) throw error;
      return data as unknown as Results;
    },
  });
// Reading this is logged, so it is asked for only when the leader opens the list, never again in
// the background, and it is not kept once the list closes.
export const useCare = (project: string) =>
  useQuery({
    queryKey: key(project, 'care'),
    staleTime: Infinity,
    gcTime: 0,
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('congress_care_list', { p_project: project });
      if (error) throw error;
      return data;
    },
  });

// One hook for the changes: each is one database function, after which this page's lists refresh.
// The pastors' list is left out (reading it is logged); its own card refreshes it.
type Change = {
  [K in 'congress_start' | 'congress_save' | 'congress_save_card' | 'congress_open' | 'congress_go' | 'congress_invite' | 'congress_tables'
    | 'congress_cancel_links' | 'congress_step_followed' | 'congress_reply' | 'congress_care_done' | 'congress_remove_guest' | 'congress_remove_words']: { fn: K; args: Fn[K]['Args'] };
}[keyof Pick<Fn, 'congress_start' | 'congress_save' | 'congress_save_card' | 'congress_open' | 'congress_go' | 'congress_invite' | 'congress_tables'
    | 'congress_cancel_links' | 'congress_step_followed' | 'congress_reply' | 'congress_care_done' | 'congress_remove_guest' | 'congress_remove_words'>];

export function useChange(project: string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (c: Change) => {
      const { data, error } = await supabase.rpc(c.fn, c.args as never);
      if (error) throw error;
      return data as unknown;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: key(project), predicate: (q) => q.queryKey[2] !== 'care' }),
  });
}

// The links come back once and only their hashes are kept, so this answer is never cached.
export function useMakeLinks(project: string) {
  const qc = useQueryClient();
  return useMutation({
    meta: { banner: { saved: 'Links made' } },
    gcTime: 0,
    mutationFn: async (people: string[]) => {
      const { data, error } = await supabase.rpc('congress_make_links', { p_project: project, p_people: people });
      if (error) throw error;
      return data;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: key(project, 'guests') }),
  });
}

export const linkUrl = (token: string, origin = window.location.origin) => `${origin}/c/${token}`;

// The message a leader pastes into WhatsApp. The app sends nothing itself.
export function inviteText(l: Pick<NewLink, 'first_name' | 'token'>, event: { name: string; starts_at: string; ends_at: string }, place: string | null | undefined, origin?: string): string {
  return [
    `Hi ${l.first_name}, you're invited to ${event.name}: ${formatWhen(event.starts_at, event.ends_at)}${place ? `, ${place}` : ''}.`,
    `This is your own page for the day. Please open it, tell us if you're coming, and keep the link: ${linkUrl(l.token, origin)}`,
    "It's just for you, so please don't forward it.",
  ].join('\n\n');
}

// The card after this one, for the host's button. After "phones away", the next is chosen by hand.
export function nextStage(stage: StageKey): StageKey | null {
  const i = STAGES.indexOf(stage);
  return i >= 0 && i < STAGES.length - 1 ? STAGES[i + 1] : null;
}

// "11:40" typed by the host, as minutes from the event's start (the day it starts), and back.
export function minutesFrom(startTime: string, time: string): number | null {
  const m = (t: string) => (/^([01]\d|2[0-3]):[0-5]\d$/.test(t) ? Number(t.slice(0, 2)) * 60 + Number(t.slice(3)) : null);
  const a = m(startTime);
  const b = m(time);
  return a === null || b === null ? null : b - a;
}
