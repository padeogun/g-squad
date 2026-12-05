// -------------------------------------------------------------------------------------
// Team needs through the year (migration 59, Paul, 5 Dec 2026).
//
// A team keeps its usual "slots needed a month" and "target team size" on the unit. A SEASON
// (whole months, at most a year, never overlapping another of the same team's) replaces them
// in the months it covers, e.g. "Christmas: December to January, 12 slots, 15 people".
//
// Every leader reads seasons (no personal data); only the Operations Lead and the G-Squad
// Coordinator add, change or remove them. Row-level security decides that, and the database
// checks whole months, the one-year limit and overlaps; the checks here are for clear
// messages beside the fields, not for security. The spare-capacity and dashboard figures are
// worked out in the database (app.unit_monthly_need, app.unit_target_headcount).
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';

export interface Season {
  id: string;
  unit_id: string;
  label: string;
  starts_month: string; // YYYY-MM-01
  ends_month: string; // YYYY-MM-01
  monthly_need: number;
  target_headcount: number | null;
}

// What the form holds: months as the browser's <input type="month"> gives them (YYYY-MM).
export interface SeasonInput {
  unit_id: string;
  label: string;
  from: string;
  to: string;
  monthly_need: string;
  target_headcount: string;
}

const MONTH = /^(\d{4})-(0[1-9]|1[0-2])$/;
// Months between two YYYY-MM values (0 when the same month); NaN when either is not a month.
export function monthsBetween(from: string, to: string): number {
  const a = MONTH.exec(from);
  const b = MONTH.exec(to);
  if (!a || !b) return NaN;
  return (Number(b[1]) - Number(a[1])) * 12 + (Number(b[2]) - Number(a[2]));
}

// A whole number from 0 to 500, as the database allows; null when it is not one.
function wholeNumber(s: string): number | null {
  const t = s.trim();
  if (!/^\d{1,3}$/.test(t)) return null;
  const n = Number(t);
  return n <= 500 ? n : null;
}

// Do two month ranges (YYYY-MM-01 dates, both ends included) share a month?
const overlaps = (a1: string, a2: string, b1: string, b2: string) => a1 <= b2 && b1 <= a2;

// Checks matching the database's, with the message beside the field it is about.
export function checkSeason(v: SeasonInput, existing: Season[]): Record<string, string> {
  const e: Record<string, string> = {};
  if (!v.unit_id) e.unit_id = 'Choose a team';
  const label = v.label.trim();
  if (!label) e.label = 'Give the season a short name, e.g. Christmas';
  else if (label.length > 60) e.label = 'At most 60 characters';
  const span = monthsBetween(v.from, v.to);
  if (!MONTH.test(v.from)) e.from = 'Choose the first month';
  if (!MONTH.test(v.to)) e.to = 'Choose the last month';
  else if (span < 0) e.to = 'The last month is before the first';
  // Over a year is the team's usual need, kept on the team itself (Reference forms).
  else if (span > 11) e.to = 'A season lasts at most 12 months; change the usual figure instead';
  if (wholeNumber(v.monthly_need) === null) e.monthly_need = 'A whole number between 0 and 500';
  if (v.target_headcount.trim() && wholeNumber(v.target_headcount) === null) e.target_headcount = 'A whole number between 0 and 500, or empty';
  if (!e.unit_id && !e.from && !e.to) {
    const from = `${v.from}-01`;
    const to = `${v.to}-01`;
    const clash = existing.find((s) => s.unit_id === v.unit_id && overlaps(from, to, s.starts_month, s.ends_month));
    if (clash) e.from = `Overlaps "${clash.label}" for this team`;
  }
  return e;
}

// The row sent to the database. created_by and church_id are set by the database itself.
export function toSeasonRow(v: SeasonInput) {
  return {
    unit_id: v.unit_id,
    label: v.label.trim(),
    starts_month: `${v.from}-01`,
    ends_month: `${v.to}-01`,
    monthly_need: wholeNumber(v.monthly_need) ?? 0,
    target_headcount: v.target_headcount.trim() ? wholeNumber(v.target_headcount) : null,
  };
}

// A team's figures for the month holding `day` (YYYY-MM-DD): the season's, else the usual.
// Mirrors app.unit_monthly_need and app.unit_target_headcount, for screens that show them.
export function needsFor(
  unit: { id: string; regular_monthly_need: number; target_headcount: number | null },
  seasons: Season[],
  day: string,
): { monthly_need: number; target_headcount: number | null; season: Season | null } {
  const month = `${day.slice(0, 7)}-01`;
  const season = seasons.find((s) => s.unit_id === unit.id && s.starts_month <= month && month <= s.ends_month) ?? null;
  return {
    monthly_need: season ? season.monthly_need : unit.regular_monthly_need,
    target_headcount: season && season.target_headcount !== null ? season.target_headcount : unit.target_headcount,
    season,
  };
}

// Today in London as YYYY-MM-DD: the month whose figures apply now.
export const londonToday = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Europe/London' });

// "Dec 2026 to Jan 2027" (or one month alone), for lists.
export function monthRange(s: Pick<Season, 'starts_month' | 'ends_month'>): string {
  const fmt = (d: string) => new Date(`${d}T12:00:00Z`).toLocaleDateString('en-GB', { month: 'short', year: 'numeric', timeZone: 'UTC' });
  return s.starts_month === s.ends_month ? fmt(s.starts_month) : `${fmt(s.starts_month)} to ${fmt(s.ends_month)}`;
}

export const useTeamSeasons = () =>
  useQuery({
    // Under 'ref' so it refreshes with the other reference lists (units).
    queryKey: ['ref', 'unit_need_seasons'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('unit_need_seasons')
        .select('id, unit_id, label, starts_month, ends_month, monthly_need, target_headcount')
        .order('starts_month');
      if (error) throw error;
      return (data ?? []) as Season[];
    },
  });

export function useSeasonActions() {
  const qc = useQueryClient();
  // Seasons change spare capacity and the dashboards' targets, so refresh those too.
  const refresh = () => {
    qc.invalidateQueries({ queryKey: ['ref', 'unit_need_seasons'] });
    qc.invalidateQueries({ queryKey: ['dashboard'] });
    qc.invalidateQueries({ queryKey: ['capacity'] });
  };
  const add = useMutation({
    mutationFn: async (v: SeasonInput) => {
      // .select().single(): an insert refused by row-level security becomes an error, not a silent no-op.
      const { error } = await supabase.from('unit_need_seasons').insert(toSeasonRow(v)).select('id').single();
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  const remove = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('unit_need_seasons').delete().eq('id', id).select('id').single();
      if (error) throw error;
    },
    onSuccess: refresh,
  });
  return { add, remove };
}
