// Migration 85: the words and starting choice for "Operations Lead from hand-over".
import { describe, expect, it } from 'vitest';
import { initialPick, opsLeadPlan, sharesName, type HandoverOpsLeadState } from './handoverOpsLead';

const base: HandoverOpsLeadState = {
  in_setup: true,
  can_name: true,
  named_user_id: null,
  named_name: null,
  named_by_name: null,
  named_at: null,
  applied_at: null,
  suggested_user_id: 'b',
  suggested_name: 'Babatunde Adegbite',
  current_names: ['Paul Adeogun'],
  named_email: null,
  suggested_email: 'b@example.org',
  duplicate_names: [],
  problem: null,
};

describe('initialPick', () => {
  it('starts on the Deputy Resident Pastor label holder when nobody is named', () => {
    expect(initialPick(base)).toBe('b');
  });
  it('keeps the Resident Pastor’s own choice over the suggestion', () => {
    expect(initialPick({ ...base, named_user_id: 'x', named_name: 'X' })).toBe('x');
  });
  it('is empty with no choice and no suggestion', () => {
    expect(initialPick({ ...base, suggested_user_id: null, suggested_name: null })).toBe('');
  });
});

describe('opsLeadPlan', () => {
  it('says nothing changes until someone is named', () => {
    expect(opsLeadPlan(base)).toBe('Not named yet: at hand-over the Operations Lead stays as it is (now Paul Adeogun).');
  });
  it('names who takes over from whom, and who decided', () => {
    expect(
      opsLeadPlan({ ...base, named_user_id: 'b', named_name: 'Babatunde Adegbite', named_by_name: 'Tosin Babalola' }),
    ).toBe(
      'At hand-over Babatunde Adegbite becomes Operations Lead (Deputy Resident Pastor), taking over from Paul Adeogun. Named by Tosin Babalola.',
    );
  });
  it('notices when the named leader already holds the role', () => {
    expect(opsLeadPlan({ ...base, named_user_id: 'p', named_name: 'Paul Adeogun' })).toBe(
      'Paul Adeogun is already Operations Lead and stays so at hand-over.',
    );
  });
  it('reports a hand-over that has happened', () => {
    expect(opsLeadPlan({ ...base, named_user_id: 'b', named_name: 'Babatunde Adegbite', applied_at: '2027-01-05T10:00:00Z' })).toBe(
      'Babatunde Adegbite became Operations Lead at hand-over.',
    );
  });
});

describe('sharesName', () => {
  it('flags a name another active leader shares, whatever the case or spaces', () => {
    const s = { ...base, duplicate_names: ['babatunde adegbite'] };
    expect(sharesName(s, ' Babatunde Adegbite ')).toBe(true);
    expect(sharesName(s, 'Paul Adeogun')).toBe(false);
    expect(sharesName(s, null)).toBe(false);
  });
});
