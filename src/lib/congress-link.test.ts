// The congress-link Edge Function's request rules (migration 95).
import { describe, expect, it } from 'vitest';
import { readAsk } from '../../supabase/functions/congress-link/logic';

const token = 'a1'.repeat(32);

describe('readAsk', () => {
  it('passes a plain look through', () => {
    expect(readAsk({ token })).toEqual({ token, action: 'see', data: {} });
  });
  it('keeps only the fields each action may carry', () => {
    expect(readAsk({ token, action: 'coming', data: { coming: true, part: 'new', person_id: 'x', table_no: 1 } })).toEqual({ token, action: 'coming', data: { coming: true, part: 'new' } });
    expect(readAsk({ token, action: 'here', data: { attended_on: '2027-01-01' } })).toMatchObject({ data: {} });
  });
  it('drops lists and objects given as values', () => {
    expect(readAsk({ token, action: 'step', data: { step: { a: 1 } } })).toMatchObject({ data: {} });
  });
  it('refuses unknown actions, including names every object has', () => {
    for (const action of ['drop', 'constructor', '__proto__', 'toString', 5]) expect(readAsk({ token, action })).toBeNull();
    for (const body of [null, 'x', 5, { token, data: null }, { token, data: 'x' }]) expect(readAsk(body)).toBeNull();
  });
  it("calls a link that can't be ours invalid without asking the database", () => {
    for (const t of [undefined, '', 'a1', token.toUpperCase(), token + '0', `${token.slice(1)}'`]) expect(readAsk({ token: t })).toBe('invalid');
  });
});
