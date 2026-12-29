// -------------------------------------------------------------------------------------
// Time off emails (migration 66, Paul 8 Dec 2026), shared by the send-absence-emails Edge
// Function and the app (the Sunday count). Pure TypeScript: no Deno or network code, so
// Vitest tests it from src/lib/absence-email.test.ts.
//
// What an email says is decided here; who gets which email is decided by the database
// (public.absence_email_claim). Emails never carry the leader's reason (it could be health
// information): they say what happened and link to the Time off page.
// -------------------------------------------------------------------------------------
import { esc } from './account.ts';

// One queued email, as public.absence_email_claim returns it.
export interface AbsenceEmailRow {
  id: string;
  kind: string;
  to_email: string;
  to_name: string;
  person_name: string;
  starts_on: string;
  ends_on: string;
  proxy_name: string | null;
  decider_name: string | null;
  decision_note: string | null;
  church_name: string;
}

export interface RenderedEmail {
  subject: string;
  html: string;
  text: string;
}

// Parses yyyy-mm-dd as a calendar day (UTC midnight), or null when it is not one.
function day(iso: string): Date | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso);
  if (!m) return null;
  const d = new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])));
  return d.getUTCDate() === Number(m[3]) ? d : null;
}

// Calendar days from first to last, both included (0 when the dates are not valid).
export function daysBetween(starts: string, ends: string): number {
  const a = day(starts);
  const b = day(ends);
  if (!a || !b || b < a) return 0;
  return Math.round((b.getTime() - a.getTime()) / 86_400_000) + 1;
}

// Sundays from first to last day, both included: shown because Sunday cover matters most to
// a church (the specification's "Sundays affected"). Worked out, not counted day by day, so a
// long range costs nothing.
export function sundaysBetween(starts: string, ends: string): number {
  const a = day(starts);
  const n = daysBetween(starts, ends);
  if (!a || n === 0) return 0;
  // Days from the first day to its first Sunday (0 when it is a Sunday).
  const toSunday = (7 - a.getUTCDay()) % 7;
  return toSunday >= n ? 0 : Math.floor((n - 1 - toSunday) / 7) + 1;
}

// "3 days, 1 Sunday" (the summary under the dates on the screens and in emails).
export function lengthWords(starts: string, ends: string): string {
  const d = daysBetween(starts, ends);
  const s = sundaysBetween(starts, ends);
  return `${d} day${d === 1 ? '' : 's'}, ${s === 0 ? 'no Sundays' : `${s} Sunday${s === 1 ? '' : 's'}`}`;
}

const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
// "Mon 8 Dec – Wed 10 Dec 2026", as the Time off page shows it.
export function periodWords(starts: string, ends: string): string {
  const f = (iso: string, year: boolean) => {
    const d = day(iso);
    if (!d) return iso;
    return `${DAYS[d.getUTCDay()]} ${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]}${year ? ` ${d.getUTCFullYear()}` : ''}`;
  };
  return starts === ends ? f(starts, true) : `${f(starts, false)} – ${f(ends, true)}`;
}

// Addresses that can never receive email: the reserved test domains (RFC 2606/6761) used by
// sample and test leaders. Sending to them would only bounce and harm the sender's standing,
// so they are closed unsent.
export function undeliverable(email: string): boolean {
  const domain = email.toLowerCase().split('@')[1] ?? '';
  return (
    !domain ||
    /(^|\.)(test|example|invalid|localhost)$/.test(domain) ||
    /(^|\.)example\.(com|org|net)$/.test(domain)
  );
}

// Subject and lines for each kind. The decider's comment is added for the leader only (the
// database gives it only to them).
function content(r: AbsenceEmailRow): { subject: string; lines: string[] } {
  const when = periodWords(r.starts_on, r.ends_on);
  const length = lengthWords(r.starts_on, r.ends_on);
  const proxy = r.proxy_name ? ` ${r.proxy_name} is named as proxy.` : '';
  switch (r.kind) {
    case 'approval_needed':
      return {
        subject: `Approval needed: ${r.person_name}, ${when}`,
        lines: [`${r.person_name} has asked for time off: ${when} (${length}).${proxy}`, 'Please approve or decline it in the app.'],
      };
    case 'withdrawn':
      return {
        subject: `Withdrawn: ${r.person_name}, ${when}`,
        lines: [`${r.person_name} has withdrawn their request for time off on ${when}. Nothing more is needed from you.`],
      };
    case 'approved':
      return {
        subject: `Approved: your time off, ${when}`,
        lines: [
          `Your time off on ${when} (${length}) was approved${r.decider_name ? ` by ${r.decider_name}` : ''}.`,
          ...(r.proxy_name ? [`${r.proxy_name} covers for you while you are away and can approve what you normally approve, except time off.`] : []),
        ],
      };
    case 'declined':
      return {
        subject: `Declined: your time off, ${when}`,
        lines: [`Your time off on ${when} was declined${r.decider_name ? ` by ${r.decider_name}` : ''}.`],
      };
    case 'ended_early':
      return {
        subject: `Ended early: your time off, ${when}`,
        lines: [
          `Your time off on ${when} was ended early. Days not yet taken are back on the rota.`,
          'If you did not expect this, please speak to the leader who approved it.',
        ],
      };
    case 'proxy_start':
      return {
        subject: `You are covering for ${r.person_name}, ${when}`,
        lines: [
          `${r.person_name} is away on ${when} (${length}) and has named you as their proxy.`,
          `While they are away you can approve what they normally approve in the app, except time off. The Time off page shows what you are covering. You do not see their restricted notes.`,
        ],
      };
    case 'proxy_released':
      return {
        subject: `Cover no longer needed: ${r.person_name}, ${when}`,
        lines: [`${r.person_name}'s time off on ${when} was cancelled or ended early, so you are no longer covering for them.`],
      };
    case 'recorded':
      return {
        subject: `Resident Pastor away: ${when}`,
        lines: [
          `${r.person_name} has recorded time off: ${when} (${length}).${proxy}`,
          'As Deputy Resident Pastor you decide the time off that would go to the Resident Pastor while they are away.',
        ],
      };
    default:
      return { subject: `Time off: ${r.person_name}, ${when}`, lines: [`There is an update to time off on ${when}.`] };
  }
}

// The email for one queued row. Every value from the database is escaped in the HTML.
export function renderAbsenceEmail(r: AbsenceEmailRow, appUrl: string): RenderedEmail {
  const { subject, lines } = content(r);
  const note = r.decision_note ? `Comment: ${r.decision_note}` : null;
  const link = `${appUrl.replace(/\/+$/, '')}/absences`;
  const greeting = `Dear ${r.to_name},`;
  const footer = `${r.church_name} · G-Squad Planner`;
  const html =
    `<!doctype html><html lang="en-GB"><body style="font:15px/1.6 Inter,'Segoe UI',Arial,sans-serif;color:#0E1E3A">` +
    `<p>${esc(greeting)}</p>` +
    lines.map((l) => `<p>${esc(l)}</p>`).join('') +
    (note ? `<p style="border-left:3px solid #C9D3E0;padding-left:12px">${esc(note).replace(/\n/g, '<br>')}</p>` : '') +
    `<p><a href="${esc(link)}">Open Time off</a></p>` +
    `<p style="color:#4A5B73">${esc(footer)}</p></body></html>`;
  const text = [greeting, '', ...lines, ...(note ? ['', note] : []), '', `Open Time off: ${link}`, '', footer].join('\n');
  // A subject is one line (names could carry a line break from an old record).
  return { subject: subject.replace(/[\r\n]+/g, ' ').slice(0, 200), html, text };
}
