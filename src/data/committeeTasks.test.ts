// Tests for committee members' task lists (migration 43).
import { describe, expect, it } from 'vitest';
import { dueLabel, tasksFor, whatsappText } from './committeeTasks';

const actions = [
  { person_id: 'p1', description: 'Book the hall', due_on: '2027-01-05', status: 'open' },
  { person_id: 'p1', description: 'Print flyers', due_on: null, status: 'done' },
  { person_id: 'p2', description: 'Someone else', due_on: '2027-01-01', status: 'open' },
];
const milestones = [{ person_id: 'p1', title: 'Quotes in', due_on: '2027-01-02', done_on: null }];

describe('tasksFor', () => {
  it('lists only that member, open first and soonest due first', () => {
    expect(tasksFor('p1', actions, milestones).map((t) => t.title)).toEqual(['Quotes in', 'Book the hall', 'Print flyers']);
  });
});

describe('whatsappText', () => {
  it('shows only open tasks, with due dates and overdue', () => {
    const text = whatsappText('Carol service', 'Nia', tasksFor('p1', actions, milestones), '2027-01-03');
    expect(text).toContain('*Carol service*');
    expect(text).toContain('1. Quotes in [milestone] (due Sat 2 Jan, overdue)');
    expect(text).toContain('2. Book the hall (due Tue 5 Jan)');
    expect(text).not.toContain('Print flyers');
    expect(text).not.toContain('Someone else');
  });
  it('says so when nothing is open', () => {
    expect(whatsappText('Carol service', 'Nia', [], '2027-01-03')).toContain('Nothing open right now');
  });
  it('reads dates as calendar days', () => {
    expect(dueLabel('2027-03-28')).toBe('Sun 28 Mar');
  });
});
