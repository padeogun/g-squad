// -------------------------------------------------------------------------------------
// Team needs through the year: a value for each month (migration 60; Paul chose this over
// seasons, 5 Dec 2026).
//
// A team keeps its usual "slots needed a month" and "target team size" on the unit. For any
// calendar month (each year set on its own) the Operations Lead or G-Squad Coordinator may give
// the team its own slots and target size; a month with no value uses the usual figures.
//
// Every leader reads the values (no personal data). Row-level security decides who may change
// them, and the database checks whole months, one value per team per month and the 0 to 500
// limit; the checks here are for clear messages beside the fields, not for security. Spare
// capacity and the dashboards' targets are worked out in the database (app.unit_monthly_need,
// app.unit_target_headcount).
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { mustChange } from './errors';
import { partlySaved } from '../lib/saveBanner';

export interface MonthNeed {
  id: string;
  unit_id: string;
  month: string; // YYYY-MM-01
  monthly_need: number;
  target_headcount: number | null;
}

// One row of the year grid as the form holds it (text, as typed).
export interface MonthRow {
  month: string; // YYYY-MM-01
  monthly_need: string;
  target_headcount: string;
}

// Today in London as YYYY-MM-DD: the month whose figures apply now.
export const londonToday = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Europe/London' });

// The twelve months of a year, as YYYY-MM-01.
export const yearMonths = (year: number) => Array.from({ length: 12 }, (_, i) => `${year}-${String(i + 1).padStart(2, '0')}-01`);

// "Jan 2027", for the grid.
export const monthLabel = (month: string) =>
  new Date(`${month}T12:00:00Z`).toLocaleDateString('en-GB', { month: 'short', year: 'numeric', timeZone: 'UTC' });

// A whole number from 0 to 500, as the database allows; null when it is not one.
export function wholeNumber(s: string): number | null {
  const t = s.trim();
  if (!/^\d{1,3}$/.test(t)) return null;
  const n = Number(t);
  return n <= 500 ? n : null;
}

// A team's figures for the month holding `day` (YYYY-MM-DD): the month's own, else the usual.
// Mirrors app.unit_monthly_need and app.unit_target_headcount, for screens that show them.
export function needsFor(
  unit: { id: string; regular_monthly_need: number; target_headcount: number | null },
  values: MonthNeed[],
  day: string,
): { monthly_need: number; target_headcount: number | null; own: boolean } {
  const month = `${day.slice(0, 7)}-01`;
  const v = values.find((x) => x.unit_id === unit.id && x.month === month);
  return {
    monthly_need: v ? v.monthly_need : unit.regular_monthly_need,
    target_headcount: v && v.target_headcount !== null ? v.target_headcount : unit.target_headcount,
    own: !!v,
  };
}

// The year grid for one team, filled from saved values, else the usual figures.
export function yearGrid(
  unit: { id: string; regular_monthly_need: number; target_headcount: number | null },
  values: MonthNeed[],
  year: number,
): MonthRow[] {
  return yearMonths(year).map((month) => {
    const v = values.find((x) => x.unit_id === unit.id && x.month === month);
    return {
      month,
      monthly_need: String(v ? v.monthly_need : unit.regular_monthly_need),
      target_headcount: v ? (v.target_headcount === null ? '' : String(v.target_headcount)) : unit.target_headcount === null ? '' : String(unit.target_headcount),
    };
  });
}

// Checks matching the database's, keyed by month, with the message for that row.
export function checkGrid(rows: MonthRow[]): Record<string, string> {
  const e: Record<string, string> = {};
  for (const r of rows) {
    if (wholeNumber(r.monthly_need) === null) e[r.month] = 'Slots: a whole number between 0 and 500';
    else if (r.target_headcount.trim() && wholeNumber(r.target_headcount) === null) e[r.month] = 'Target size: a whole number between 0 and 500, or empty';
  }
  return e;
}

// What to save. A month whose figures equal the usual ones is not stored (it is removed if it
// was), so a change to the usual figures later still reaches it.
export function toChanges(
  unit: { id: string; regular_monthly_need: number; target_headcount: number | null },
  rows: MonthRow[],
  saved: MonthNeed[],
) {
  const upsert: { unit_id: string; month: string; monthly_need: number; target_headcount: number | null }[] = [];
  const remove: string[] = [];
  for (const r of rows) {
    const need = wholeNumber(r.monthly_need) ?? 0;
    const target = r.target_headcount.trim() ? wholeNumber(r.target_headcount) : null;
    const usual = need === unit.regular_monthly_need && target === unit.target_headcount;
    const existing = saved.find((x) => x.unit_id === unit.id && x.month === r.month);
    if (usual) {
      if (existing) remove.push(existing.id);
    } else if (!existing || existing.monthly_need !== need || existing.target_headcount !== target) {
      upsert.push({ unit_id: unit.id, month: r.month, monthly_need: need, target_headcount: target });
    }
  }
  return { upsert, remove };
}

export const useMonthNeeds = () =>
  useQuery({
    // Under 'ref' so it refreshes with the other reference lists (units).
    queryKey: ['ref', 'unit_month_needs'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('unit_month_needs')
        .select('id, unit_id, month, monthly_need, target_headcount')
        .order('month');
      if (error) throw error;
      return (data ?? []) as MonthNeed[];
    },
  });

export function useSaveMonthNeeds() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async ({ upsert, remove }: ReturnType<typeof toChanges>) => {
      // church_id comes from the column default and updated_by from the database's guard;
      // neither is sent. One value per team per month: an existing month is updated in place.
      if (upsert.length) {
        const { error } = await supabase.from('unit_month_needs').upsert(upsert, { onConflict: 'unit_id,month,church_id' }).select('id');
        if (error) throw error;
      }
      if (remove.length) {
        const { data, error } = await supabase.from('unit_month_needs').delete().in('id', remove).select('id');
        if (error) throw upsert.length ? partlySaved(error) : error;
        // With other months just saved, a month already cleared by someone else is no failure.
        if (!upsert.length) mustChange(data);
      }
    },
    // Monthly values change spare capacity and the dashboards' targets, so refresh those too.
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['ref', 'unit_month_needs'] });
      qc.invalidateQueries({ queryKey: ['dashboard'] });
      qc.invalidateQueries({ queryKey: ['capacity'] });
    },
  });
}
