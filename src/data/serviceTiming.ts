// -------------------------------------------------------------------------------------
// Service timing (migration 57, Paul 4 Dec 2026): the Operations Lead records each Sunday's
// actual start and end as part of the service report. The measure is the overall service
// time, week on week: shorter than the week before counts as improved, longer as poorer
// (Paul: "just overall service time"). Times only; nobody is named.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';

export interface TimingRow {
  service_date: string;
  actual_start: string; // "10:32:00"
  actual_end: string;
}

export interface TimingWeek extends TimingRow {
  minutes: number;
  // Minutes longer (+) or shorter (−) than the previous recorded Sunday; null for the first.
  change: number | null;
  verdict: 'improved' | 'poorer' | 'same' | null;
}

const mins = (t: string) => {
  const [h, m] = t.split(':').map(Number);
  return h * 60 + m;
};

// Newest first, each compared with the Sunday recorded before it.
export function timingWeeks(rows: TimingRow[]): TimingWeek[] {
  const asc = [...rows].sort((a, b) => a.service_date.localeCompare(b.service_date));
  const out: TimingWeek[] = [];
  asc.forEach((r, i) => {
    const minutes = mins(r.actual_end) - mins(r.actual_start);
    const prev = i > 0 ? out[i - 1].minutes : null;
    const change = prev === null ? null : minutes - prev;
    out.push({
      ...r,
      minutes,
      change,
      verdict: change === null ? null : change < 0 ? 'improved' : change > 0 ? 'poorer' : 'same',
    });
  });
  return out.reverse();
}

// "2 h 09 min", "55 min".
export function hoursMinutes(total: number): string {
  const h = Math.floor(total / 60);
  const m = total % 60;
  return h ? `${h} h ${String(m).padStart(2, '0')} min` : `${m} min`;
}

// "12 min longer", "8 min shorter", "Same length".
export function changeWords(change: number): string {
  if (change === 0) return 'Same length';
  return `${Math.abs(change)} min ${change > 0 ? 'longer' : 'shorter'}`;
}

export const useServiceTimings = () =>
  useQuery({
    queryKey: ['service_timings'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('service_timings')
        .select('service_date, actual_start, actual_end')
        .order('service_date', { ascending: false })
        .limit(26);
      if (error) throw error;
      return (data ?? []) as TimingRow[];
    },
  });

// Record or correct a Sunday's times (Operations Lead; the database checks, and records who).
export const useSaveTiming = () => {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (v: { date: string; start: string; end: string }) => {
      const { error } = await supabase
        .from('service_timings')
        .upsert({ service_date: v.date, actual_start: v.start, actual_end: v.end }, { onConflict: 'church_id,service_date' });
      if (error) throw error;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['service_timings'] }),
  });
};
