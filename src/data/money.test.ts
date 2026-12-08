// Unit tests for the money helpers of costed action points (migration 64).
import { describe, expect, it } from 'vitest';
import { gbp, mayRecordActual, moneyLine, parseGbp, toleranceText } from './money';
import { buildAttention } from './attention';

describe('gbp', () => {
  it('shows whole pounds without pence and other amounts with two decimals', () => {
    expect(gbp(1234)).toBe('£1,234');
    expect(gbp(149.5)).toBe('£149.50');
    expect(gbp(0)).toBe('£0');
  });
  it('shows a dash for nothing', () => {
    expect(gbp(null)).toBe('—');
    expect(gbp(undefined)).toBe('—');
  });
});

describe('parseGbp', () => {
  it('reads pounds, with or without the sign, commas and pence', () => {
    expect(parseGbp('150')).toBe(150);
    expect(parseGbp('£1,250.99')).toBe(1250.99);
    expect(parseGbp(' 0 ')).toBe(0);
  });
  it('treats an empty box as no amount', () => {
    expect(parseGbp('')).toBeNull();
  });
  it('refuses negatives, words, three decimals and amounts the column cannot hold', () => {
    expect(parseGbp('-5')).toBeUndefined();
    expect(parseGbp('ten')).toBeUndefined();
    expect(parseGbp('1.999')).toBeUndefined();
    expect(parseGbp('123456789')).toBeUndefined();
  });
});

describe('moneyLine', () => {
  it('describes a cost or an income, with the actual once recorded', () => {
    expect(moneyLine('cost', 150, null)).toBe('Cost £150 (estimate)');
    expect(moneyLine('cost', 150, 210)).toBe('Cost £150 · spent £210');
    expect(moneyLine('income', 60, 75)).toBe('Income £60 · received £75');
    expect(moneyLine(null, null, null)).toBe('');
  });
});

describe('mayRecordActual (mirrors app.action_guard)', () => {
  it('lets the managers and the action point\'s own leader record it, nobody else', () => {
    expect(mayRecordActual({ owner_user_id: 'u1' }, 'u2', true)).toBe(true);
    expect(mayRecordActual({ owner_user_id: 'u1' }, 'u1', false)).toBe(true);
    expect(mayRecordActual({ owner_user_id: 'u1' }, 'u2', false)).toBe(false);
    expect(mayRecordActual({ owner_user_id: null }, undefined, false)).toBe(false);
  });
});

describe('toleranceText', () => {
  it('names the measures that are set', () => {
    expect(toleranceText(10, 50)).toBe('more than 10% and more than £50');
    expect(toleranceText(null, 50)).toBe('more than £50');
    expect(toleranceText(5, null)).toBe('more than 5%');
  });
});

describe('budget alerts in the attention list', () => {
  it('adds a notice that links to the project, with no button', () => {
    const items = buildAttention(
      {
        budgetAlerts: [{ project_id: 'p1', project_name: 'Gala', kind: 'event', basis: 200, cost_forecast: 250, over: 50 }],
        today: '2026-12-08',
        leaderName: () => 'A leader',
      },
      { id: 'me', isRp: false, isOps: false, isCoordinator: false },
    );
    expect(items).toHaveLength(1);
    expect(items[0]).toMatchObject({ tab: 'notices', tag: 'Over budget', link: '/projects/p1', actions: [], meta: 'Budget £200' });
    expect(items[0].text).toBe('Gala: forecast cost £250, £50 over its budget');
  });
});

describe('new-cost notices (decision 9)', () => {
  it('names the project, the amount and the line, and links only to a real project id', async () => {
    const { leaderNoticeText } = await import('./leaderNotices');
    const base = { id: 'n1', kind: 'unplanned_cost', subject_name: null, changed_by_name: 'Femi', created_at: '2026-12-08T10:00:00Z', seen_at: null };
    const t = leaderNoticeText({ ...base, detail: { project: '11111111-2222-3333-4444-555555555555', project_name: 'Gala', line: 'Extra chairs', amount: 35, closed: false } });
    expect(t.text).toBe('Gala: a new cost of £35 was added by Femi ("Extra chairs"). Reassess the project\'s budget if needed.');
    expect(t.link).toBe('/projects/11111111-2222-3333-4444-555555555555');
    expect(leaderNoticeText({ ...base, detail: { project: 'javascript:alert(1)', amount: 5 } }).link).toBeUndefined();
  });
});
