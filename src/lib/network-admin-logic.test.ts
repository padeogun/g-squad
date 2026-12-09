// Unit checks for the network-admin Edge Function's request validation (migration 67).
// The database decides who may act; these refuse malformed requests before any email.
import { describe, expect, it } from 'vitest';
import { validateNetworkRequest } from '../../supabase/functions/network-admin/logic';

describe('validateNetworkRequest', () => {
  it('accepts a church with a valid short name, lower-cased', () => {
    expect(validateNetworkRequest({ action: 'add_church', name: ' TEC Leeds ', slug: 'TEC-Leeds' })).toEqual({
      ok: true,
      value: { action: 'add_church', name: 'TEC Leeds', slug: 'tec-leeds' },
    });
  });
  it('refuses a bad short name', () => {
    expect(validateNetworkRequest({ action: 'add_church', name: 'X', slug: 'bad slug!' }).ok).toBe(false);
  });
  it('accepts a portfolio leader only with a portfolio', () => {
    expect(validateNetworkRequest({ action: 'invite_leader', email: 'A@Example.org', display_name: 'A', role: 'network_portfolio', portfolio: 'Maturity' }))
      .toEqual({ ok: true, value: { action: 'invite_leader', email: 'a@example.org', display_name: 'A', role: 'network_portfolio', portfolio: 'Maturity' } });
    expect(validateNetworkRequest({ action: 'invite_leader', email: 'a@example.org', display_name: 'A', role: 'network_portfolio' }).ok).toBe(false);
    expect(validateNetworkRequest({ action: 'invite_leader', email: 'a@example.org', display_name: 'A', role: 'network_pastor', portfolio: 'X' }).ok).toBe(false);
  });
  it('refuses senior network roles (appointed by the host, review 78 P01)', () => {
    expect(validateNetworkRequest({ action: 'invite_leader', email: 'a@example.org', display_name: 'A', role: 'network_pastor' }).ok).toBe(false);
    expect(validateNetworkRequest({ action: 'invite_leader', email: 'a@example.org', display_name: 'A', role: 'network_admin' }).ok).toBe(false);
  });
  it('refuses unknown roles, bad emails and unknown actions', () => {
    expect(validateNetworkRequest({ action: 'invite_leader', email: 'a@example.org', display_name: 'A', role: 'resident_pastor' }).ok).toBe(false);
    expect(validateNetworkRequest({ action: 'invite_leader', email: 'not-an-email', display_name: 'A', role: 'network_pastor' }).ok).toBe(false);
    expect(validateNetworkRequest({ action: 'delete_everything' }).ok).toBe(false);
    expect(validateNetworkRequest(null).ok).toBe(false);
  });
  it('needs a request id for a first Resident Pastor', () => {
    expect(validateNetworkRequest({ action: 'send_first_pastor', request_id: 'x' }).ok).toBe(false);
    expect(validateNetworkRequest({ action: 'send_first_pastor', request_id: '3f2a9c1e-5b7d-4e8a-9c21-7d4e5f6a8b90' }).ok).toBe(true);
  });
});
