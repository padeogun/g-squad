// Service timing week on week (migration 57): shorter than the Sunday before is improved,
// longer is poorer, and the first Sunday recorded has nothing to compare with.
import { describe, expect, it } from 'vitest';
import { changeWords, hoursMinutes, timingWeeks } from './serviceTiming';

describe('timingWeeks', () => {
  const rows = [
    { service_date: '2026-11-29', actual_start: '10:35:00', actual_end: '12:50:00' }, // 135
    { service_date: '2026-11-15', actual_start: '10:30:00', actual_end: '12:40:00' }, // 130
    { service_date: '2026-11-22', actual_start: '10:30:00', actual_end: '12:30:00' }, // 120
    { service_date: '2026-12-06', actual_start: '10:30:00', actual_end: '12:45:00' }, // 135
  ];
  const w = timingWeeks(rows);
  it('lists newest first with the overall time', () => {
    expect(w.map((x) => [x.service_date, x.minutes])).toEqual([
      ['2026-12-06', 135], ['2026-11-29', 135], ['2026-11-22', 120], ['2026-11-15', 130],
    ]);
  });
  it('compares each Sunday with the one recorded before it', () => {
    expect(w.map((x) => [x.change, x.verdict])).toEqual([[0, 'same'], [15, 'poorer'], [-10, 'improved'], [null, null]]);
  });
  it('skips a Sunday with no times (compares with the last one recorded)', () => {
    const gap = timingWeeks([rows[1], rows[3]]);
    expect(gap[0].change).toBe(5);
  });
});

describe('wording', () => {
  it('writes times and changes plainly', () => {
    expect(hoursMinutes(129)).toBe('2 h 09 min');
    expect(hoursMinutes(55)).toBe('55 min');
    expect(changeWords(12)).toBe('12 min longer');
    expect(changeWords(-8)).toBe('8 min shorter');
    expect(changeWords(0)).toBe('Same length');
  });
});
