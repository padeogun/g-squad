// Tests for the time off emails and the Sunday count (supabase/functions/_shared/absence.ts),
// used by the send-absence-emails Edge Function and by the Time off page (migration 65).
import { describe, expect, it } from 'vitest';
import {
  daysBetween,
  lengthWords,
  periodWords,
  renderAbsenceEmail,
  sundaysBetween,
  undeliverable,
  type AbsenceEmailRow,
} from '../../supabase/functions/_shared/absence';

describe('daysBetween and sundaysBetween', () => {
  // 6 Dec 2026 is a Sunday.
  it('counts both ends', () => {
    expect(daysBetween('2026-12-08', '2026-12-08')).toBe(1);
    expect(daysBetween('2026-12-01', '2026-12-31')).toBe(31);
  });
  it('counts Sundays at either end and in between', () => {
    expect(sundaysBetween('2026-12-06', '2026-12-06')).toBe(1);
    expect(sundaysBetween('2026-12-07', '2026-12-12')).toBe(0);
    expect(sundaysBetween('2026-12-07', '2026-12-13')).toBe(1);
    expect(sundaysBetween('2026-12-06', '2026-12-20')).toBe(3);
    expect(sundaysBetween('2026-12-01', '2026-12-31')).toBe(4);
  });
  it('matches a day-by-day count over a long range', () => {
    let n = 0;
    for (let d = new Date(Date.UTC(2026, 0, 3)); d <= new Date(Date.UTC(2026, 3, 2)); d.setUTCDate(d.getUTCDate() + 1)) {
      if (d.getUTCDay() === 0) n += 1;
    }
    expect(sundaysBetween('2026-01-03', '2026-04-02')).toBe(n);
  });
  it('gives nothing for bad or reversed dates', () => {
    expect(daysBetween('2026-12-10', '2026-12-08')).toBe(0);
    expect(sundaysBetween('2026-02-30', '2026-03-08')).toBe(0);
    expect(sundaysBetween('', '')).toBe(0);
  });
  it('says it in words', () => {
    expect(lengthWords('2026-12-08', '2026-12-08')).toBe('1 day, no Sundays');
    expect(lengthWords('2026-12-06', '2026-12-13')).toBe('8 days, 2 Sundays');
    expect(periodWords('2026-12-08', '2026-12-10')).toBe('Tue 8 Dec – Thu 10 Dec 2026');
  });
});

describe('undeliverable', () => {
  it('closes the reserved test domains', () => {
    expect(undeliverable('ruth@leaders.g-squad.test')).toBe(true);
    expect(undeliverable('a@example.org')).toBe(true);
    expect(undeliverable('a@mail.example.com')).toBe(true);
    expect(undeliverable('nobody')).toBe(true);
  });
  it('sends to real domains', () => {
    expect(undeliverable('pastor@tecmanchester.org')).toBe(false);
    expect(undeliverable('someone@gmail.com')).toBe(false);
    expect(undeliverable('a@testing.co.uk')).toBe(false);
  });
});

describe('renderAbsenceEmail', () => {
  const row: AbsenceEmailRow = {
    id: '00000000-0000-0000-0000-000000000001',
    kind: 'declined',
    to_email: 'ruth@tecmanchester.org',
    to_name: 'Ruth <Bankole>',
    person_name: 'Ruth Bankole',
    starts_on: '2026-12-20',
    ends_on: '2026-12-27',
    proxy_name: 'Mary Johnson',
    decider_name: 'Esther Nwosu',
    decision_note: 'Christmas services <b>need</b> you\nPlease rebook',
    church_name: 'The Elevation Church Manchester',
  };
  it('escapes everything from the database in the HTML', () => {
    const m = renderAbsenceEmail(row, 'https://tecmanchester-g-squad.netlify.app/');
    expect(m.html).not.toContain('<b>');
    expect(m.html).toContain('&lt;b&gt;need&lt;/b&gt;');
    expect(m.html).toContain('Ruth &lt;Bankole&gt;');
    expect(m.html).toContain('href="https://tecmanchester-g-squad.netlify.app/absences"');
  });
  it('gives the decision and the comment to the leader', () => {
    const m = renderAbsenceEmail(row, 'https://x.test');
    expect(m.subject).toBe('Declined: your time off, Sun 20 Dec – Sun 27 Dec 2026');
    expect(m.text).toContain('declined by Esther Nwosu');
    expect(m.text).toContain('Comment: Christmas services <b>need</b> you');
  });
  it('tells approvers the length and Sundays, and the proxy', () => {
    const m = renderAbsenceEmail({ ...row, kind: 'approval_needed', decision_note: null }, 'https://x.test');
    expect(m.subject).toBe('Approval needed: Ruth Bankole, Sun 20 Dec – Sun 27 Dec 2026');
    expect(m.text).toContain('(8 days, 2 Sundays)');
    expect(m.text).toContain('Mary Johnson is named as proxy');
    expect(m.text).not.toContain('Comment:');
  });
  it('has a one-line subject even if a name carries a line break', () => {
    const m = renderAbsenceEmail({ ...row, kind: 'proxy_start', person_name: 'Ruth\r\nBcc: x@y.z' }, 'https://x.test');
    expect(m.subject).not.toMatch(/[\r\n]/);
  });
  it('has wording for every kind the database queues', () => {
    for (const kind of ['approval_needed', 'withdrawn', 'approved', 'declined', 'ended_early', 'proxy_start', 'proxy_released', 'recorded']) {
      const m = renderAbsenceEmail({ ...row, kind }, 'https://x.test');
      expect(m.subject.startsWith('Time off:')).toBe(false);
    }
  });
});
