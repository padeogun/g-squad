// Tests for the role labels shown in the top bar and on My profile.
import { describe, expect, it } from 'vitest';
import { roleLines, roleSummary } from './profile';

const units = new Map([['u1', { name: 'Ushering' }]]);
const purposes = new Map([['p1', { name: 'Connect' }]]);

describe('roleLines', () => {
  it('puts the most senior role first and names the team or purpose', () => {
    const lines = roleLines(
      [
        { role: 'unit_lead', unit_id: 'u1', purpose_id: null },
        { role: 'purpose_head', unit_id: null, purpose_id: 'p1' },
        { role: 'operations_lead', unit_id: null, purpose_id: null },
      ],
      units,
      purposes,
    );
    expect(lines.map((l) => [l.label, l.scope])).toEqual([
      ['Operations Lead', null],
      ['Purpose Head', 'Connect'],
      ['Team Lead', 'Ushering'],
    ]);
  });

  it('never shows an id when a name is unknown', () => {
    const [line] = roleLines([{ role: 'unit_lead', unit_id: 'missing', purpose_id: null }], units, purposes);
    expect(line.scope).toBeNull();
  });
});

describe('roleSummary', () => {
  it('handles no roles, one role and several roles', () => {
    expect(roleSummary([])).toBe('No role yet');
    const one = roleLines([{ role: 'resident_pastor', unit_id: null, purpose_id: null }], units, purposes);
    expect(roleSummary(one)).toBe('Resident Pastor');
    const many = roleLines(
      [
        { role: 'deputy_unit_lead', unit_id: 'u1', purpose_id: null },
        { role: 'unit_lead', unit_id: 'u1', purpose_id: null },
      ],
      units,
      purposes,
    );
    expect(roleSummary(many)).toBe('Team Lead, Ushering +1 more');
  });
});
