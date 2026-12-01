// -------------------------------------------------------------------------------------
// What each card on the Church Dashboard's "Four focus areas" shows, worked out from
// public.focus_areas_summary (migration 33 onwards). Kept apart from the screen so it can be
// tested without React. Counts only, never names; events are rated, people never are.
//
// Layout contract (design of 1 Dec 2026): every card has the same seven sections, so the
// screen can line them up across cards with CSS subgrid. "x of y" measures become progress
// bars; everything else becomes a single-line counted row. Labels are kept short so each row
// stays on one line in a ~260px column, which keeps row N level with row N in every card.
// -------------------------------------------------------------------------------------
import { FOCUS_AREAS, ratingSpread, type FocusArea, type FocusSummary } from './focus';

export interface FocusMeasure {
  label: string;
  value: number;
  max: number;
}

export interface FocusRow {
  label: string;
  value: string;
  // A zero reads muted so the eye goes to what has happened; colour is never the only signal.
  muted: boolean;
}

export interface FocusCardModel {
  key: FocusArea;
  number: number; // 1-4, shown as the eyebrow "FOCUS AREA n"
  name: string;
  short: string;
  eventsAimed: number;
  eventsPrimary: number;
  rated: { text: string; tone: 'ok' | 'neutral' | 'info' };
  growing: number;
  teams: number;
  groupTitle: string;
  measures: FocusMeasure[];
  rows: FocusRow[];
  source: string;
}

// The sub-heading over each card's own measures, and the line saying where its numbers come from.
const GROUP: Record<FocusArea, { title: string; source: string }> = {
  discipleship: { title: 'Maturity habits', source: 'From event reviews, courses, TECi and mentoring' },
  assimilation: { title: 'Welcome and belonging', source: 'From guest follow-ups, settling in and Greatness Communities' },
  pastoral_care: { title: 'Care', source: 'From one-to-ones, check-ins and celebrations' },
  soul_winning: { title: 'Reach', source: 'From event counts · numbers only, never names' },
};

const count = (label: string, n: number): FocusRow => ({ label, value: String(n), muted: n === 0 });
const text = (label: string, value: string, muted = true): FocusRow => ({ label, value, muted });

// An "x of y" measure: a progress bar when there is a total to measure against, else a row
// that says so in words (a bar of 0 of 0 would read as failure when nothing was due).
function ofTotal(label: string, value: number, max: number, none: string): { measure?: FocusMeasure; row?: FocusRow } {
  return max > 0 ? { measure: { label, value, max } } : { row: text(label, none) };
}

// The rating chip: worded, so it never relies on colour.
export function ratedChip(counts: number[]): FocusCardModel['rated'] {
  const { rated, mostlyOrMore } = ratingSpread(counts);
  if (rated === 0) return { text: 'None rated yet', tone: 'neutral' };
  return { text: `${mostlyOrMore} of ${rated} rated mostly or fully`, tone: mostlyOrMore > 0 ? 'ok' : 'info' };
}

function areaMeasures(area: FocusArea, s: FocusSummary): { measures: FocusMeasure[]; rows: FocusRow[] } {
  const g = s.gsquad;
  const o = s.outcomes;
  const measures: FocusMeasure[] = [];
  const rows: FocusRow[] = [];
  const add = (x: { measure?: FocusMeasure; row?: FocusRow }) => {
    if (x.measure) measures.push(x.measure);
    if (x.row) rows.push(x.row);
  };
  switch (area) {
    case 'discipleship':
      add(ofTotal('Members in TECi', g.in_teci, g.members, 'No members yet'));
      rows.push(
        count('Next-step sign-ups at events', o.next_step_signups),
        count('Water Baptisms', g.water_baptisms),
        count('Holy Spirit Baptisms', g.spirit_baptisms),
        count('Discipleship courses completed', g.discipleship_courses),
        count('Members discipling one another', g.discipling),
        count('Leadership training completed', g.leadership_courses),
        count('Apprentices beside a leader', g.apprentices),
      );
      break;
    case 'assimilation':
      add(ofTotal('Members in a Greatness Community', g.in_community, g.members, 'No members yet'));
      add(ofTotal('New members with a buddy', g.new_with_buddy, g.new_members, 'No new members'));
      // Guests within 48 hours stays a row: with no guests it says so rather than showing a bar.
      rows.push(
        o.first_time_guests > 0
          ? text('Guests reached in 48 hours', `${o.guests_contacted_48h} of ${o.first_time_guests}`, o.guests_contacted_48h === 0)
          : text('Guests reached in 48 hours', 'None yet'),
        count('Guests connected to a community', o.connected_to_community),
        text('30- and 90-day conversations', `${g.day_30_held} and ${g.day_90_held}`, g.day_30_held + g.day_90_held === 0),
        count('Values in Action recognitions', g.recognitions),
      );
      break;
    case 'pastoral_care':
      add(ofTotal('Members with a one-to-one', g.one_to_ones, g.members, 'No members yet'));
      rows.push(
        count('Check-ins open', g.open_checkins),
        count('Birthdays and anniversaries', g.celebrations_opted_in),
        count('Prayer and care follow-ups', o.care_followups),
      );
      break;
    case 'soul_winning':
      rows.push(count('First-time guests at events', o.first_time_guests), count('Decisions for Christ', o.decisions_for_christ));
      break;
  }
  return { measures, rows };
}

// One model per area, in TEC's order; an area missing from the summary is left out.
export function buildFocusCards(s: FocusSummary): FocusCardModel[] {
  return FOCUS_AREAS.flatMap((info, i) => {
    const a = s.areas.find((x) => x.area === info.key);
    if (!a) return [];
    const { measures, rows } = areaMeasures(info.key, s);
    return [
      {
        key: info.key,
        number: i + 1,
        name: info.name,
        short: info.short,
        eventsAimed: a.events_aimed,
        eventsPrimary: a.events_primary,
        rated: ratedChip(a.rating_counts),
        growing: a.members_growing,
        teams: a.teams_talked,
        groupTitle: GROUP[info.key].title,
        measures,
        rows,
        source: GROUP[info.key].source,
      },
    ];
  });
}
