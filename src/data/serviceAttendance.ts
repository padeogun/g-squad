// -------------------------------------------------------------------------------------
// The weekly service attendance report (migration 44, Paul's request of 2 Dec 2026), which
// replaces the Microsoft Form "Combined Service Attendance v1.0". One report per service date
// in six sections; each team fills its own section, every leader reads every figure (counts
// only). The database decides who may enter what; these helpers only describe and add up.
// -------------------------------------------------------------------------------------
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import type { Database } from '../lib/database.types';
import { hasRole, type Me } from '../auth/useMe';

export type Section = Database['public']['Enums']['service_section'];
export type AttendanceRow = Database['public']['Tables']['service_attendance']['Row'];
export type SectionRow = Database['public']['Tables']['service_report_sections']['Row'];
export type Figure = 'males' | 'females' | 'infants' | 'cars' | 'male_teachers' | 'female_teachers';

// The figures each section asks for, in the form's order and words.
export const SECTION_FIGURES: Record<Exclude<Section, 'communications'>, { key: Figure; label: string }[]> = {
  service_experience: [
    { key: 'males', label: 'Men (adult church)' },
    { key: 'females', label: 'Women (adult church)' },
    { key: 'infants', label: 'Infants' },
    { key: 'cars', label: 'Cars' },
  ],
  junior_church: [
    { key: 'males', label: 'Boys' },
    { key: 'females', label: 'Girls' },
    { key: 'male_teachers', label: 'Male teachers' },
    { key: 'female_teachers', label: 'Female teachers' },
  ],
  teenz_nation: [
    { key: 'males', label: 'Boys' },
    { key: 'females', label: 'Girls' },
    { key: 'male_teachers', label: 'Male teachers' },
    { key: 'female_teachers', label: 'Female teachers' },
  ],
  assimilation: [
    { key: 'males', label: 'Male guests' },
    { key: 'females', label: 'Female guests' },
  ],
  new_believers: [
    { key: 'males', label: 'Male converts' },
    { key: 'females', label: 'Female converts' },
  ],
};

// The report form's own words for each section, used until the church's names have loaded.
const DEFAULT_SECTION_NAMES: Record<Section, string> = {
  service_experience: 'Service Experience',
  junior_church: 'Junior Church',
  teenz_nation: 'Teenz Nation',
  communications: 'Communications',
  assimilation: 'Assimilation',
  new_believers: 'New Believers',
};

// What this church calls a section (migration 84: TEC Manchester uses its team names), so every
// chart and table says the same as the section cards.
export function sectionName(sections: Pick<SectionRow, 'section' | 'name'>[] | undefined, key: Section): string {
  return sections?.find((s) => s.section === key)?.name ?? DEFAULT_SECTION_NAMES[key];
}

const n = (v: number | null | undefined) => v ?? 0;

export interface ServiceTotals {
  adults: number | null; // Service Experience: men + women
  infants: number | null;
  juniorChurch: number | null; // children + teachers
  teenzNation: number | null; // teens + teachers
  inPerson: number | null; // everyone in the building (see below)
  online: number | null; // viewers across the channels that were live
  guests: number | null;
  converts: number | null;
  cars: number | null;
  missing: Section[]; // sections not entered yet
}

// One service's totals. In person = adults + infants + Junior Church (children and teachers) +
// Teenz Nation (teens and teachers). Guests and converts are not added again: they are among
// the adults counted by Service Experience. Online is shown separately. A total is null while a
// section it needs is missing, so a half-entered week never looks like a low week.
export function totals(rows: AttendanceRow[], active: Section[]): ServiceTotals {
  const by = new Map(rows.map((r) => [r.section, r]));
  const se = by.get('service_experience');
  const jc = by.get('junior_church');
  const tn = by.get('teenz_nation');
  const cm = by.get('communications');
  const as = by.get('assimilation');
  const nb = by.get('new_believers');
  const adults = se ? n(se.males) + n(se.females) : null;
  const juniorChurch = jc ? n(jc.males) + n(jc.females) + n(jc.male_teachers) + n(jc.female_teachers) : null;
  const teenzNation = tn ? n(tn.males) + n(tn.females) + n(tn.male_teachers) + n(tn.female_teachers) : null;
  // SECURITY REVIEW 47 O03: a section that was filled counts even if it has since been switched
  // off; before, switching Junior Church off silently lowered every past week's in-person total.
  const needed = [adults, juniorChurch, teenzNation].filter((_, i) => {
    const s = (['service_experience', 'junior_church', 'teenz_nation'] as Section[])[i];
    return active.includes(s) || by.has(s);
  });
  return {
    adults,
    infants: se ? n(se.infants) : null,
    juniorChurch,
    teenzNation,
    inPerson: se && needed.every((x) => x !== null) ? needed.reduce<number>((a, b) => a + n(b), 0) + n(se.infants) : null,
    online: cm ? n(cm.youtube_viewers) + n(cm.instagram_viewers) + n(cm.other_viewers) : null,
    guests: as ? n(as.males) + n(as.females) : null,
    converts: nb ? n(nb.males) + n(nb.females) : null,
    cars: se ? n(se.cars) : null,
    missing: active.filter((s) => !by.has(s)),
  };
}

// The most recent Sunday on or before today, as yyyy-mm-dd in London time.
export function lastSunday(now = new Date()): string {
  const london = new Date(now.toLocaleString('en-US', { timeZone: 'Europe/London' }));
  london.setDate(london.getDate() - london.getDay());
  const p = (x: number) => String(x).padStart(2, '0');
  return `${london.getFullYear()}-${p(london.getMonth() + 1)}-${p(london.getDate())}`;
}

// Today's date in London as yyyy-mm-dd, the date the database's rules use.
// SECURITY REVIEW 47 O04: the page used the browser's own date (todayIso), so a leader abroad
// (Lagos is an hour ahead) was offered tomorrow, or an eighth day, which the database refuses.
export function londonToday(now = new Date()): string {
  const parts = new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/London', year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(now);
  const get = (t: string) => parts.find((p) => p.type === t)?.value ?? '';
  return `${get('year')}-${get('month')}-${get('day')}`;
}

// Days between a service date and today (London), for the 7-day window teams have.
// (Both dates parse as UTC midnight, so the difference is whole days whatever the clocks do.)
export function daysSince(date: string, today: string): number {
  return Math.round((Date.parse(today) - Date.parse(date)) / 86_400_000);
}

// May I enter or correct this section? Mirrors the database's rules, which decide in the end.
export function canFill(me: Me | null | undefined, section: SectionRow | undefined, date: string, today: string): boolean {
  if (!section || !section.is_active) return false;
  // SECURITY REVIEW 47 O04: the database refuses a future date or one before 2020 for everyone.
  if (date > today || date < '2020-01-01') return false;
  if (hasRole(me, 'operations_lead', 'gsquad_coordinator')) return true;
  const mine = (me?.roles ?? []).some(
    (r) => (r.role === 'unit_lead' || r.role === 'deputy_unit_lead') && r.unit_id && r.unit_id === section.unit_id,
  );
  return mine && daysSince(date, today) <= 7 && daysSince(date, today) >= 0;
}

export function useReportSections() {
  return useQuery({
    queryKey: ['service_report_sections'],
    queryFn: async () => {
      const { data, error } = await supabase.from('service_report_sections').select('*').order('sort_order');
      if (error) throw error;
      return data;
    },
  });
}

// A single week's figures by exact service date (used for the year-ago comparison slot).
export function useAttendanceDate(date: string) {
  return useQuery({
    queryKey: ['service_attendance_date', date],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('service_attendance')
        .select('*')
        .eq('service_date', date);
      if (error) throw error;
      return data;
    },
  });
}

// The last `weeks` services' figures (every section), newest first.
export function useAttendance(from: string) {
  return useQuery({
    queryKey: ['service_attendance', from],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('service_attendance')
        .select('*')
        .gte('service_date', from)
        .order('service_date', { ascending: false });
      if (error) throw error;
      return data;
    },
  });
}
