// Unit test for the appointment notice wording (migration 39).
import { describe, expect, it } from 'vitest';
import { noticeText } from './notices';

describe('noticeText', () => {
  const name = (id: string | null) => ({ u1: 'Ada', u2: 'Grace' })[id ?? ''] ?? 'A leader';
  const place = (n: { unit_id: string | null; purpose_id: string | null }) => (n.unit_id ? 'Ushers' : 'Maturity');
  it('says who was appointed, to what, by whom and when', () => {
    expect(
      noticeText(
        { change: 'appointed', role: 'unit_lead', user_id: 'u1', unit_id: 't', purpose_id: null, changed_by: 'u2', created_at: '2026-12-03T10:00:00Z' },
        name,
        place,
      ),
    ).toBe('Ada appointed Team Lead of Ushers by Grace (3 Dec)');
  });
  it('says when a role ended, even without who made the change', () => {
    expect(
      noticeText(
        { change: 'ended', role: 'purpose_head', user_id: 'u1', unit_id: null, purpose_id: 'p', changed_by: null, created_at: '2026-12-03T10:00:00Z' },
        name,
        place,
      ),
    ).toBe('Ada no longer Purpose Head of Maturity by the system (3 Dec)');
  });
  it('uses the names kept in the notice, and says when an account was switched off', () => {
    expect(
      noticeText(
        {
          change: 'ended',
          role: 'unit_lead',
          user_id: 'gone',
          person_name: 'Tunde',
          unit_id: 'x',
          purpose_id: null,
          place_name: 'a removed team',
          account_change: true,
          changed_by: 'u2',
          created_at: '2026-12-03T10:00:00Z',
        },
        name,
        place,
      ),
    ).toBe('Tunde no longer Team Lead of a removed team (account switched off or removed) by Grace (3 Dec)');
  });
});
