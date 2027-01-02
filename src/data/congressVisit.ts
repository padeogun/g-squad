// -------------------------------------------------------------------------------------
// A member's side of the Congress companion (migration 95): what the personal link shows, the
// choices that make it personal, and the notes kept on the phone. Kept apart from the leaders'
// side (data/congress.ts) so a member's phone downloads only this.
//
// What stays on the phone, and is never sent: which values they saw, both notes, the area of life
// they are trusting God for (it can touch on family, health or money), and a next step they
// didn't share. Each page says so, so keep these words and the code in step.
//
// The phone also remembers what WAS sent (a shared step, that feedback was given): the link itself
// never shows it back, because whoever made the link could open it too (review 115 R01, R02).
// -------------------------------------------------------------------------------------
import { supabase } from '../lib/supabase';

export type Part = 'new' | 'serving' | 'leading';
export type StepKey = 'kyc' | 'teci' | 'one' | 'gc' | 'story' | 'grow';
export type StageKey = 'before' | 'door' | 'table' | 'ashlie' | 'word' | 'huddle' | 'step' | 'declare' | 'after' | 'pause';
export type AreaKey = 'spirit' | 'self' | 'rel' | 'work' | 'min' | 'city' | 'sup';
export type ProgressKey = 'done' | 'yet' | 'help';

// The cards in the order of the day (app.congress_position in migration 95).
export const STAGES: readonly StageKey[] = ['before', 'door', 'table', 'ashlie', 'word', 'huddle', 'step', 'declare', 'after'];

export interface CardWords {
  key: StageKey;
  minutes: number | null; // from the event's start
  title: string;
  subtitle: string | null;
  body: string | null;
  questions: Record<string, string>;
}
export interface VisitTeam {
  id: string;
  name: string;
  attempt: string | null;
  strengthen: string | null;
  reply: string | null;
}
export interface Visit {
  state: 'ok';
  ref: string; // names this member's notes on the phone
  first_name: string;
  event: string;
  starts_at: string;
  ends_at: string;
  place: string | null;
  theme: string | null;
  stage: StageKey;
  reached: number;
  coming: boolean | null;
  part: Part | null;
  table_no: number | null;
  feedback_open: boolean; // from "My next step" until three days after the event
  event_day: boolean;
  here: boolean;
  teams: VisitTeam[];
  cards: CardWords[];
}
export type Answer = Visit | { state: 'invalid' };

export async function askCongress(token: string, action = 'see', data: Record<string, string | number | boolean> = {}): Promise<Answer> {
  const res = await supabase.functions.invoke('congress-link', { body: { token, action, data } });
  if (res.error) throw res.error;
  return res.data as Answer;
}

// ---- The choices -------------------------------------------------------------------------
export const PARTS: { id: Part; title: string; note: string }[] = [
  { id: 'new', title: 'New to G-Squad', note: 'I joined in the last six months' },
  { id: 'serving', title: 'Serving in a team', note: 'I know my way around' },
  { id: 'leading', title: 'Helping to lead', note: 'Team Lead, Deputy or Coordinator' },
];

export const STEPS: Record<StepKey, { title: string; note: string }> = {
  kyc: { title: 'Book my KYC Saturday', note: 'The first level of TECi' },
  teci: { title: 'Join the next TECi round', note: 'Three weekends on Zoom' },
  one: { title: 'Ask for a 1-2-1', note: 'A conversation with my Team Lead' },
  gc: { title: 'Join a Greatness Community', note: 'A small group near me' },
  story: { title: 'Practise my testimony', note: 'With someone from my team' },
  grow: { title: 'Grow as a leader', note: 'Build my capacity and influence' },
};
export const isStep = (k: unknown): k is StepKey => typeof k === 'string' && Object.hasOwn(STEPS, k);

// The seven dimensions of the 2027 leadership vision, each with the next step that fits it best.
export const AREAS: Record<AreaKey, { title: string; step: StepKey }> = {
  spirit: { title: 'My walk with God', step: 'teci' },
  self: { title: 'Purpose and growth', step: 'grow' },
  rel: { title: 'Family and relationships', step: 'gc' },
  work: { title: 'Work and finances', step: 'one' },
  min: { title: 'Ministry', step: 'story' },
  city: { title: 'Reaching our city', step: 'story' },
  sup: { title: 'Miracles and healing', step: 'one' },
};
export const isArea = (k: unknown): k is AreaKey => typeof k === 'string' && Object.hasOwn(AREAS, k);

// Everyone sees all six steps; the likeliest for them comes first.
const ORDER: Record<Part, StepKey[]> = {
  new: ['kyc', 'gc', 'one', 'teci', 'story', 'grow'],
  serving: ['teci', 'one', 'story', 'gc', 'grow', 'kyc'],
  leading: ['one', 'grow', 'story', 'teci', 'gc', 'kyc'],
};
export function stepsFor(part: Part | null, area: AreaKey | ''): StepKey[] {
  const order = ORDER[part ?? 'serving'];
  if (!area) return order;
  const first = AREAS[area].step;
  return [first, ...order.filter((k) => k !== first)];
}

// "11:40": a card's time, counted from the event's start so that it follows the event.
export function cardTime(startsAt: string, minutes: number | null): string {
  if (minutes === null) return '';
  return new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/London', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(
    new Date(Date.parse(startsAt) + minutes * 60_000),
  );
}

// How often a phone looks for the next card: every 15 seconds around the event, else each 5 minutes.
export const checkEvery = (v: Pick<Visit, 'event_day' | 'starts_at' | 'ends_at'>, now = Date.now()): number | false =>
  !v.event_day ? false : now > Date.parse(v.starts_at) - 3_600_000 && now < Date.parse(v.ends_at) + 3_600_000 ? 15_000 : 300_000;

// ---- Notes on the phone --------------------------------------------------------------------
export interface Notes {
  values: string[];
  note: string;
  area: AreaKey | '';
  word: string;
  step: StepKey | ''; // the step chosen, shared or not
  page: number; // how far through "My next step": step, ASHLIE card, feedback, done
  shared: StepKey | ''; // the step their Team Lead was told about
  back: ProgressKey | ''; // how it is going
  gave: boolean; // feedback was sent
  // Being written: kept so that a locked phone or a moved-on page loses nothing; emptied once sent.
  attempt: string;
  strengthen: string;
  ashlie: string;
  rate: number;
  keep: string;
  change: string;
}
export const NO_NOTES: Notes = {
  values: [], note: '', area: '', word: '', step: '', page: 0, shared: '', back: '', gave: false, attempt: '', strengthen: '', ashlie: '', rate: 0, keep: '', change: '',
};

const PREFIX = 'gsquad.congress.';
const KEEP_MS = 45 * 86_400_000; // as long as the link works

// Reads this member's notes and removes any left from a Congress whose links have ended. What is
// in storage may be old or edited, so only values of the right kind are used.
export function readNotes(ref: string, now = Date.now()): Notes {
  try {
    for (const key of Object.keys(localStorage)) {
      if (key.startsWith(PREFIX) && !((JSON.parse(localStorage.getItem(key) ?? '{}') as { until?: number }).until! > now)) localStorage.removeItem(key);
    }
    const got = (JSON.parse(localStorage.getItem(PREFIX + ref) ?? '{}') as { notes?: Record<string, unknown> }).notes ?? {};
    const text = (k: keyof Notes) => (typeof got[k] === 'string' ? (got[k] as string) : '');
    const number = (k: keyof Notes, max: number) => (Number.isInteger(got[k]) && (got[k] as number) >= 0 && (got[k] as number) <= max ? (got[k] as number) : 0);
    return {
      values: Array.isArray(got.values) ? got.values.filter((v): v is string => typeof v === 'string') : [],
      area: isArea(got.area) ? got.area : '',
      step: isStep(got.step) ? got.step : '',
      shared: isStep(got.shared) ? got.shared : '',
      gave: got.gave === true,
      back: got.back === 'done' || got.back === 'yet' || got.back === 'help' ? got.back : '',
      page: number('page', 3),
      rate: number('rate', 5),
      note: text('note'), word: text('word'), attempt: text('attempt'), strengthen: text('strengthen'), ashlie: text('ashlie'), keep: text('keep'), change: text('change'),
    };
  } catch {
    return NO_NOTES; // storage is blocked or broken: the page still works, without remembering
  }
}

export function writeNotes(ref: string, notes: Notes, endsAt: string): void {
  try {
    localStorage.setItem(PREFIX + ref, JSON.stringify({ until: Date.parse(endsAt) + KEEP_MS, notes }));
  } catch {
    // Not remembered (private browsing): what is on the page stays until it is closed.
  }
}

export function clearNotes(ref: string): void {
  try {
    localStorage.removeItem(PREFIX + ref);
  } catch {
    // Nothing was kept.
  }
}
