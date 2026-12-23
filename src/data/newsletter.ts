// -------------------------------------------------------------------------------------
// The Greatness Brief (slice 6): issues, their content, approval and sending.
// The database decides everything that matters (migrations 5, 6, 8 and 27): who reads and
// edits issues (editors, the G-Squad Coordinator, the Resident Pastor, the Operations Lead),
// the approval order (R17), named items needing agreement (R18), what the content holds, and
// when and to whom it is sent. These hooks read and write through it; the helpers at the
// bottom only decide which buttons to offer, and are unit-tested.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import type { Database } from '../lib/database.types';
import { supabase, supabaseUrl } from '../lib/supabase';
import { BUILT_IN_CARDS, REACTIONS, type BuiltInCard, type IssueContent } from '../../supabase/functions/_shared/newsletter.ts';
import type { AppRole } from '../auth/useMe';

type T = Database['public']['Tables'];
export type Issue = T['newsletter_issues']['Row'];
export type IssueItem = T['newsletter_items']['Row'];
export type IssueStatus = Database['public']['Enums']['issue_status'];
export type Settings = T['church_settings']['Row'];

export const useIssues = () =>
  useQuery({
    queryKey: ['newsletter_issues'],
    queryFn: async () => {
      const { data, error } = await supabase.from('newsletter_issues').select('*').order('issue_month', { ascending: false });
      if (error) throw error;
      return data ?? [];
    },
  });

export const useIssue = (id: string | undefined) =>
  useQuery({
    queryKey: ['newsletter_issues', id],
    enabled: !!id,
    queryFn: async () => {
      const { data, error } = await supabase.from('newsletter_issues').select('*').eq('id', id!).maybeSingle();
      if (error) throw error;
      return data;
    },
  });

// The issue's content as the email will show it (public.newsletter_issue_content).
export const useIssueContent = (id: string | undefined) =>
  useQuery({
    queryKey: ['newsletter_content', id],
    enabled: !!id,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('newsletter_issue_content', { p_issue: id! });
      if (error) throw error;
      return data as unknown as IssueContent;
    },
  });

// Counts only: how many received it, RSVPs per gathering, reactions.
export const useIssueStats = (id: string | undefined, enabled: boolean) =>
  useQuery({
    queryKey: ['newsletter_stats', id],
    enabled: !!id && enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('newsletter_issue_stats', { p_issue: id! });
      if (error) throw error;
      return data ?? [];
    },
  });

export const useRecipientCount = () =>
  useQuery({
    queryKey: ['newsletter_recipients'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('newsletter_recipient_count');
      if (error) throw error;
      return data as number;
    },
  });

export const useSettings = () =>
  useQuery({
    queryKey: ['church_settings'],
    queryFn: async () => {
      const { data, error } = await supabase.from('church_settings').select('*').maybeSingle();
      if (error) throw error;
      return data;
    },
  });

// Refreshes everything shown on an issue's page after a change.
export function useRefreshIssue() {
  const qc = useQueryClient();
  return (id?: string) =>
    Promise.all([
      qc.invalidateQueries({ queryKey: ['newsletter_issues'] }),
      qc.invalidateQueries({ queryKey: ['newsletter_content', id] }),
      qc.invalidateQueries({ queryKey: ['newsletter_stats', id] }),
    ]);
}

// Asks the send-newsletter Edge Function to send due issues now (after "Send now"), or a
// test to the test list. The function's error message is passed on when it gives one.
export async function callSender(body: { action: 'tick' } | { action: 'test'; issue_id: string }): Promise<{ sent?: number }> {
  const { data, error } = await supabase.functions.invoke('send-newsletter', { body });
  if (error) {
    const ctx = (error as { context?: Response }).context;
    const msg = ctx ? ((await ctx.json().catch(() => null)) as { error?: string } | null)?.error : null;
    throw new Error(msg ?? 'The email service could not be reached. Try again later.');
  }
  return (data ?? {}) as { sent?: number };
}

// ---------- Words ----------
export const STATUS_LABEL: Record<IssueStatus, string> = {
  draft: 'Draft',
  awaiting_coordinator: 'With the G-Squad Coordinator',
  awaiting_pastor: 'With the Resident Pastor',
  approved: 'Approved',
  sent: 'Sent',
};
export const STATUS_TONE: Record<IssueStatus, 'neutral' | 'info' | 'warn' | 'ok'> = {
  draft: 'neutral',
  awaiting_coordinator: 'info',
  awaiting_pastor: 'info',
  approved: 'ok',
  sent: 'ok',
};

export const EDITOR_ROLES: AppRole[] = ['newsletter_editor', 'operations_lead'];
export const STARTER_ROLES: AppRole[] = ['newsletter_editor', 'gsquad_coordinator', 'operations_lead'];
export const READER_ROLES: AppRole[] = ['newsletter_editor', 'gsquad_coordinator', 'resident_pastor', 'operations_lead'];

// ---------- Helpers (unit-tested) ----------

// Months an issue can be started for: this month and the next 12, first days, newest last.
export function startableMonths(today: string, taken: string[]): string[] {
  const out: string[] = [];
  let y = Number(today.slice(0, 4));
  let m = Number(today.slice(5, 7));
  for (let i = 0; i <= 12; i++) {
    const iso = `${y}-${String(m).padStart(2, '0')}-01`;
    if (!taken.includes(iso)) out.push(iso);
    m += 1;
    if (m > 12) {
      m = 1;
      y += 1;
    }
  }
  return out;
}

// The approval steps for the Stepper: editors, Coordinator, Resident Pastor, sent.
export function approvalSteps(status: IssueStatus): { label: string; note: string; state: 'done' | 'current' | 'todo' }[] {
  const order: IssueStatus[] = ['draft', 'awaiting_coordinator', 'awaiting_pastor', 'approved', 'sent'];
  const at = order.indexOf(status);
  const state = (i: number) => (at > i ? 'done' : at === i ? 'current' : 'todo') as 'done' | 'current' | 'todo';
  return [
    { label: 'Editors', note: at === 0 ? 'Writing now' : 'Sent for approval', state: state(0) },
    { label: 'G-Squad Coordinator', note: 'Approves first', state: state(1) },
    { label: 'Resident Pastor', note: 'Final approval', state: state(2) },
    // SECURITY REVIEW 40 B04: an approved issue also goes out by itself on its send date.
    { label: 'Sent', note: 'On its send date, or when the Coordinator presses Send now. Any edit after approval goes back to the Coordinator', state: status === 'sent' ? 'done' : at === 3 ? 'current' : 'todo' },
  ];
}

// What this leader may do with the issue now. A courtesy only: the database refuses the rest.
export function issueActions(issue: Pick<Issue, 'status' | 'send_started_at' | 'send_now_at' | 'send_attempts'>, roles: AppRole[], sendingNow: boolean) {
  const has = (...r: AppRole[]) => r.some((x) => roles.includes(x));
  const open = issue.status !== 'sent' && !sendingNow;
  return {
    edit: open && has(...EDITOR_ROLES),
    submit: open && issue.status === 'draft' && has(...EDITOR_ROLES),
    coordinatorApprove: open && issue.status === 'awaiting_coordinator' && has('gsquad_coordinator'),
    pastorApprove: open && issue.status === 'awaiting_pastor' && has('resident_pastor'),
    sendBack: open && ['awaiting_coordinator', 'awaiting_pastor', 'approved'].includes(issue.status) && has('gsquad_coordinator', 'resident_pastor', ...EDITOR_ROLES),
    // Migration 41 (2 Dec 2026): the G-Squad Coordinator sends; the Resident Pastor approves only.
    sendNow: open && issue.status === 'approved' && !issue.send_now_at && has('gsquad_coordinator'),
    // SECURITY REVIEW 18 (Y08): after 5 failed attempts the Coordinator may try again (the
    // database allows it then, and only then).
    retry: open && issue.status === 'approved' && issue.send_attempts >= 5 && has('gsquad_coordinator'),
    test: issue.status !== 'sent' && has(...READER_ROLES),
  };
}

// While the sending job holds the issue (15 minutes from when it started).
export function isSending(sendStartedAt: string | null, now = Date.now()): boolean {
  if (!sendStartedAt) return false;
  return now - Date.parse(sendStartedAt) < 15 * 60_000;
}

// Test addresses typed one per line or separated by commas: cleaned, lower case, no repeats.
export function parseTestList(raw: string): { list: string[]; bad: string[] } {
  const parts = raw
    .split(/[\s,;]+/)
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);
  const list = [...new Set(parts)];
  const bad = list.filter((x) => !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(x) || x.length > 254);
  return { list, bad };
}

// Toggles an id in the issue's "left out" list.
export function toggleExcluded(excluded: string[], id: string): string[] {
  return excluded.includes(id) ? excluded.filter((x) => x !== id) : [...excluded, id];
}

// ---------- The public link page (/e/<token>) ----------
export interface Peek {
  purpose: 'rsvp' | 'react' | 'unsubscribe' | 'vote' | 'invalid';
  reaction?: string | null;
  event?: string | null;
  option?: string | null; // migration 62: the poll option a vote link chooses
  used?: boolean;
  done?: string;
}

// The question and the thank-you for each kind of link.
export function linkWords(p: Peek): { ask: string; button: string; done: string } {
  if (p.purpose === 'rsvp') return { ask: `Let the team know you'll be at ${p.event ?? 'this gathering'}?`, button: "Yes, I'll be there", done: `Thank you. We look forward to seeing you at ${p.event ?? 'the gathering'}.` };
  if (p.purpose === 'react') {
    const r = REACTIONS.find((x) => x.key === p.reaction);
    return { ask: `Send your reaction to this issue: ${r ? `${r.emoji} ${r.label}` : ''}?`, button: 'Send', done: 'Thank you. Your reaction has been counted (editors see totals only).' };
  }
  if (p.purpose === 'vote')
    return {
      ask: `Choose "${p.option ?? 'this option'}" for next month's Greatness Brief?`,
      button: 'Choose this',
      // SECURITY REVIEW 70 (AA01): totals only on screen; the choice is kept with the member's
      // record and is in their copy of their data, which the Operations Lead or Resident Pastor makes.
      done: 'Thank you. Your choice has been counted: leaders see totals only, and it is kept with your record (it is in your copy of your data if you ask for one). Tap another option in the email to change it.',
    };
  if (p.purpose === 'unsubscribe') return { ask: 'Stop receiving The Greatness Brief by email?', button: 'Stop the emails', done: 'Done. You will not receive The Greatness Brief any more. Ask your Team Lead if you would like it again.' };
  return { ask: '', button: '', done: '' };
}

// -------------------------------------------------------------------------------------
// Migration 41 (Paul, 2 Dec 2026, review 40 B05): an issue the Resident Pastor approved after
// its send time is not sent by itself; it waits for the Coordinator's "Send now". Same test as
// the database's newsletter_claim_due: approved after <send date> at <send hour>, London time.
// -------------------------------------------------------------------------------------

// The instant <date> <hour>:00 London time happens (allowing for summer time).
export function londonInstant(date: string, hour: number): number {
  const [y, m, d] = date.split('-').map(Number);
  const asUtc = Date.UTC(y, m - 1, d, hour);
  // London's offset from UTC at that moment, read from the browser's time-zone data.
  const parts = new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Europe/London',
    hourCycle: 'h23',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
  }).formatToParts(new Date(asUtc));
  const get = (t: string) => Number(parts.find((p) => p.type === t)?.value);
  const londonAsUtc = Date.UTC(get('year'), get('month') - 1, get('day'), get('hour'));
  return asUtc - (londonAsUtc - asUtc);
}

export function heldForSendNow(
  issue: Pick<Issue, 'status' | 'send_on' | 'send_now_at' | 'pastor_approved_at'>,
  sendHour: number,
): boolean {
  if (issue.status !== 'approved' || issue.send_now_at || !issue.send_on || !issue.pastor_approved_at) return false;
  return Date.parse(issue.pastor_approved_at) > londonInstant(issue.send_on, sendHour);
}

// ---- the newsletter team (migration 51) -----------------------------------------------
// G-Squad members named as the editor's team: no account and no access to the app. The
// editor cannot read member records, so names come from definer functions that return
// the name (and, while searching, team names) only.
export const TEAM_KEEPER_ROLES: AppRole[] = ['newsletter_editor', 'gsquad_coordinator'];

export const useNewsletterTeam = () =>
  useQuery({
    queryKey: ['newsletter', 'team'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('newsletter_team_list');
      if (error) throw error;
      return data ?? [];
    },
  });

// Search as you type: nothing is asked for until two letters are typed.
export const useNewsletterMemberSearch = (term: string) => {
  const q = term.trim();
  return useQuery({
    queryKey: ['newsletter', 'team-search', q],
    enabled: q.length >= 2,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('newsletter_member_search', { p_q: q });
      if (error) throw error;
      return data ?? [];
    },
  });
};

export function useNewsletterTeamChange() {
  const qc = useQueryClient();
  const refresh = () => void qc.invalidateQueries({ queryKey: ['newsletter'] });
  const add = useMutation({
    mutationFn: async (v: { personId: string; contribution: string }) => {
      const { error } = await supabase.rpc('add_newsletter_team_member', {
        p_person: v.personId,
        p_contribution: v.contribution.trim() || undefined,
      });
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  const remove = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc('remove_newsletter_team_member', { p_id: id });
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  return { add, remove };
}

// ---- the Brief as cards (migration 61) ------------------------------------------------
// Editors arrange the issue as cards: move, remove and add. The database checks the names
// (built-in sections or the issue's own cards) and that only editors change them; these
// helpers only work out the new order to save. Unit-tested.

// Moves the card at `from` to `to` (both clamped to the list); the others keep their order.
export function moveCard(layout: string[], from: number, to: number): string[] {
  if (from < 0 || from >= layout.length) return layout;
  const t = Math.max(0, Math.min(layout.length - 1, to));
  if (t === from) return layout;
  const out = [...layout];
  const [k] = out.splice(from, 1);
  out.splice(t, 0, k);
  return out;
}

// Takes a card out of the issue (a built-in section can be added back later).
export const removeCard = (layout: string[], key: string): string[] => layout.filter((k) => k !== key);

// Adds a card at the end, unless it is already there.
export const addCard = (layout: string[], key: string): string[] => (layout.includes(key) ? layout : [...layout, key]);

// The built-in sections not in the issue now, in the standard order, to offer under "Add a card".
export const addableSections = (layout: string[]): BuiltInCard[] => BUILT_IN_CARDS.filter((k) => !layout.includes(k));

// ---- Picture Gallery (migration 74) ---------------------------------------------------
export const NEWSLETTER_MEDIA_BUCKET = 'newsletter-media';
export const NEWSLETTER_PHOTO_MAX_BYTES = 5 * 1024 * 1024;
export const MAX_ISSUE_PHOTOS = 6;
export const NEWSLETTER_PHOTO_EXT: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
};

export function newsletterMediaBaseUrl(): string {
  return `${supabaseUrl.replace(/\/+$/, '')}/storage/v1/object/public/${NEWSLETTER_MEDIA_BUCKET}`;
}

export function newsletterPhotoPath(churchId: string, issueId: string, mimeType: string, randomId: string): string {
  const ext = NEWSLETTER_PHOTO_EXT[mimeType];
  if (!ext) throw new Error('Only JPEG, PNG or WebP images can be uploaded.');
  return `${churchId}/${issueId}/${randomId}.${ext}`;
}
