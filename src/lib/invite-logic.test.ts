// Tests for the invite-leader Edge Function's rules (supabase/functions/invite-leader/logic.ts).
// The database enforces the same rules; these make sure a refused invite never sends an email.
import { describe, expect, it } from 'vitest';
import {
  bodyTooLarge,
  canResend,
  claimRefusal,
  inviteMode,
  isResend,
  resendTooSoon,
  RESEND_GAP_MS,
  validateResend,
  checkGrants,
  corsHeaders,
  defaultOrigins,
  invitesPerHour,
  isFreshUser,
  parseOrigins,
  PRODUCTION_ORIGINS,
  safeDbMessage,
  validateInvite,
} from '../../supabase/functions/invite-leader/logic.ts';

const UNIT = '11111111-1111-4111-8111-111111111111';
const PURPOSE = '22222222-2222-4222-8222-222222222222';

describe('validateInvite', () => {
  it('accepts a clean request and normalises email and name', () => {
    const r = validateInvite({ email: ' Lead@Example.org ', display_name: '  Ada   Test ', roles: [{ role: 'unit_lead', unit_id: UNIT }] });
    expect(r).toEqual({
      ok: true,
      value: { email: 'lead@example.org', display_name: 'Ada Test', roles: [{ role: 'unit_lead', unit_id: UNIT, purpose_id: null }] },
    });
  });

  it('carries the member record to link (migration 53), and checks its id', () => {
    const P = '33333333-3333-4333-8333-333333333333';
    const r = validateInvite({ email: 'a@b.org', display_name: 'A', roles: [{ role: 'unit_lead', unit_id: UNIT }], person_id: P });
    expect(r.ok && r.value.person_id).toBe(P);
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: [{ role: 'unit_lead', unit_id: UNIT }], person_id: 'x' }).ok).toBe(false);
  });

  it('rejects bad email, missing name, unknown roles and too many roles', () => {
    expect(validateInvite({ email: 'nope', display_name: 'A', roles: [{ role: 'unit_lead', unit_id: UNIT }] }).ok).toBe(false);
    expect(validateInvite({ email: 'a@b.org', display_name: '', roles: [{ role: 'finance' }] }).ok).toBe(false);
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: [{ role: 'superuser' }] }).ok).toBe(false);
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: [] }).ok).toBe(false);
    const six = Array.from({ length: 6 }, () => ({ role: 'finance' }));
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: six }).ok).toBe(false);
    expect(validateInvite(null).ok).toBe(false);
  });

  it('rejects control characters in the name', () => {
    expect(validateInvite({ email: 'a@b.org', display_name: 'A\u0000B', roles: [{ role: 'finance' }] }).ok).toBe(false);
  });

  it('needs the right scope for scoped roles, and none for others', () => {
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: [{ role: 'unit_lead' }] }).ok).toBe(false);
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: [{ role: 'purpose_head' }] }).ok).toBe(false);
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: [{ role: 'finance', unit_id: UNIT }] }).ok).toBe(false);
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: [{ role: 'unit_lead', unit_id: 'x' }] }).ok).toBe(false);
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: [{ role: 'purpose_head', purpose_id: PURPOSE }] }).ok).toBe(true);
  });

  // Security review 13 (S06): the Leaders screen offers the Deputy Team Lead.
  it('accepts a Deputy Team Lead with a team, and needs the team', () => {
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: [{ role: 'deputy_unit_lead', unit_id: UNIT }] }).ok).toBe(true);
    expect(validateInvite({ email: 'a@b.org', display_name: 'A', roles: [{ role: 'deputy_unit_lead' }] }).ok).toBe(false);
    expect(checkGrants(['operations_lead'], [{ role: 'deputy_unit_lead', unit_id: UNIT }])).toBeNull();
  });
});

describe('checkGrants', () => {
  const unitLead = [{ role: 'unit_lead' as const, unit_id: UNIT }];

  it('lets the Operations Lead and Coordinator invite Unit Leads', () => {
    expect(checkGrants(['operations_lead'], unitLead)).toBeNull();
    expect(checkGrants(['gsquad_coordinator'], unitLead)).toBeNull();
  });

  it('refuses callers who are not inviters', () => {
    expect(checkGrants(['unit_lead'], unitLead)).toMatch(/Only the Operations Lead/);
    expect(checkGrants([], unitLead)).toMatch(/Only the Operations Lead/);
  });

  // Migration 18: senior roles are given by the Resident Pastor or the G-Squad Coordinator;
  // the Resident Pastor role by the Resident Pastor only.
  it('lets the Coordinator give senior roles, but not the Resident Pastor role', () => {
    for (const role of ['gsquad_coordinator', 'teci_coordinator', 'pastoral_lead', 'safeguarding_lead'] as const) {
      expect(checkGrants(['operations_lead'], [{ role }])).toMatch(/Resident Pastor or the G-Squad Coordinator/);
      expect(checkGrants(['gsquad_coordinator'], [{ role }])).toBeNull();
      expect(checkGrants(['resident_pastor'], [{ role }])).toBeNull();
    }
    expect(checkGrants(['gsquad_coordinator'], [{ role: 'resident_pastor' }])).toMatch(/Resident Pastor role/);
    expect(checkGrants(['operations_lead'], [{ role: 'resident_pastor' }])).toMatch(/Resident Pastor role/);
    expect(checkGrants(['resident_pastor'], [{ role: 'resident_pastor' }])).toBeNull();
  });

  it('lets the Coordinator and Operations Leads give the Operations Lead role', () => {
    expect(checkGrants(['gsquad_coordinator'], [{ role: 'operations_lead' }])).toBeNull();
    expect(checkGrants(['operations_lead'], [{ role: 'operations_lead' }])).toBeNull();
  });
});

describe('CORS', () => {
  it('only echoes allowed origins', () => {
    const allowed = ['https://app.example.org'];
    expect(corsHeaders('https://app.example.org', allowed)['Access-Control-Allow-Origin']).toBe('https://app.example.org');
    expect(corsHeaders('https://evil.example', allowed)['Access-Control-Allow-Origin']).toBeUndefined();
    expect(corsHeaders(null, allowed)['Access-Control-Allow-Origin']).toBeUndefined();
  });

  it('parses the origins list and falls back when empty or invalid', () => {
    expect(parseOrigins('https://a.org/, http://localhost:5173', ['x'])).toEqual(['https://a.org', 'http://localhost:5173']);
    expect(parseOrigins('', ['https://fallback.org'])).toEqual(['https://fallback.org']);
    expect(parseOrigins('javascript:alert(1), https://a.org/path', ['f'])).toEqual(['f']);
  });
});

// Security review 6 (SECURITY_LOG.md, K01 and K05 to K08).
describe('security review 6', () => {
  it('K01: only a user created by this request counts as new', () => {
    const start = Date.parse('2026-10-23T12:00:00Z');
    expect(isFreshUser('2026-10-23T12:00:00.300Z', start)).toBe(true);
    expect(isFreshUser('2026-10-23T11:59:58Z', start)).toBe(true); // clock slack
    expect(isFreshUser('2026-10-22T09:00:00Z', start)).toBe(false); // pending invitation from yesterday
    expect(isFreshUser(undefined, start)).toBe(false);
    expect(isFreshUser('not a date', start)).toBe(false);
  });

  it('K05: passes on our rule messages only', () => {
    const fb = 'These roles could not be given';
    expect(safeDbMessage({ code: '42501', message: 'Only the Resident Pastor can assign or remove this role' }, fb)).toMatch(
      /Resident Pastor/,
    );
    expect(safeDbMessage({ code: '42501', message: 'new row violates row-level security policy for table "x"' }, fb)).toBe(fb);
    expect(safeDbMessage({ code: '23503', message: 'violates foreign key constraint "role_assignments_church_id_unit_id_fkey"' }, fb)).toBe(fb);
    expect(safeDbMessage(null, fb)).toBe(fb);
  });

  it('K06: refuses a large or nonsense Content-Length', () => {
    expect(bodyTooLarge(null)).toBe(false);
    expect(bodyTooLarge('512')).toBe(false);
    expect(bodyTooLarge('4001')).toBe(true);
    expect(bodyTooLarge('-1')).toBe(true);
    expect(bodyTooLarge('abc')).toBe(true);
  });

  it('K07: localhost is allowed only on a local Supabase stack', () => {
    expect(defaultOrigins('https://abcd.supabase.co')).toEqual(PRODUCTION_ORIGINS);
    expect(defaultOrigins(undefined)).toEqual(PRODUCTION_ORIGINS);
    expect(defaultOrigins('http://kong:8000')).toContain('http://localhost:5173');
    expect(defaultOrigins('http://127.0.0.1:54321')).toContain('http://127.0.0.1:5173');
    expect(defaultOrigins('http://localhost.evil.example')).toEqual(PRODUCTION_ORIGINS);
  });

  it('K08: hourly invitation limit defaults to 20 and stays in range', () => {
    expect(invitesPerHour(undefined)).toBe(20);
    expect(invitesPerHour('5')).toBe(5);
    expect(invitesPerHour('0')).toBe(20);
    expect(invitesPerHour('100000')).toBe(20);
    expect(invitesPerHour('2.5')).toBe(20);
  });
});

// Resend mode (migration 40): a fresh link for a leader who hasn't accepted.

describe('resend mode', () => {
  const id = '3b3a3423-9e86-493e-a984-7959ac4f552b';

  it('is chosen only by a body carrying resend_user_id', () => {
    expect(isResend({ resend_user_id: id })).toBe(true);
    expect(isResend({ email: 'a@b.co', display_name: 'A', roles: [] })).toBe(false);
    expect(isResend(null)).toBe(false);
  });

  it('takes exactly one valid id and nothing else', () => {
    expect(validateResend({ resend_user_id: id.toUpperCase() })).toEqual({ ok: true, userId: id });
    expect(validateResend({ resend_user_id: 'not-an-id' }).ok).toBe(false);
    // An email in the request is refused: the address always comes from Supabase Auth.
    expect(validateResend({ resend_user_id: id, email: 'someone@else.org' }).ok).toBe(false);
  });

  it('allows one resend a minute per leader', () => {
    const now = Date.parse('2026-12-01T19:00:00Z');
    expect(resendTooSoon(new Date(now - 10_000).toISOString(), now)).toBe(true);
    expect(resendTooSoon(new Date(now - RESEND_GAP_MS).toISOString(), now)).toBe(false);
    expect(resendTooSoon(null, now)).toBe(false);
  });

  it('is open to the same people who may invite', () => {
    expect(canResend(['operations_lead'])).toBe(true);
    expect(canResend(['resident_pastor'])).toBe(true);
    expect(canResend(['unit_lead', 'purpose_head'])).toBe(false);
  });
});

// SECURITY REVIEW 37 X01: only 'ok' from claim_invitation_email lets an email go.
describe('security review 37', () => {
  it('sends only when the church budget says ok', () => {
    expect(claimRefusal('ok')).toBeNull();
    expect(claimRefusal('church_limit')?.status).toBe(429);
    expect(claimRefusal('too_soon')?.status).toBe(429);
    expect(claimRefusal('not_pending')?.status).toBe(409);
    expect(claimRefusal('not_allowed')?.status).toBe(403);
    // Anything unexpected (null, an unknown word) refuses too.
    expect(claimRefusal(null)?.status).toBe(500);
    expect(claimRefusal('OK')?.status).toBe(500);
  });
});

// Migration 42: nobody holds two of Resident Pastor, G-Squad Coordinator and Operations Lead.
describe('senior roles are never combined in one invitation', () => {
  it('refuses two of the three, even from the Resident Pastor', () => {
    expect(checkGrants(['resident_pastor'], [{ role: 'resident_pastor' }, { role: 'operations_lead' }])).toMatch(/Nobody holds two/);
    expect(checkGrants(['resident_pastor'], [{ role: 'resident_pastor' }, { role: 'finance' }])).toBeNull();
  });
  // Migration 86: the G-Squad Coordinator may raise the limit.
  it("follows the church's limit", () => {
    const two = [{ role: 'resident_pastor' as const }, { role: 'operations_lead' as const }];
    expect(checkGrants(['resident_pastor'], two, 2)).toBeNull();
    expect(checkGrants(['resident_pastor'], [...two, { role: 'gsquad_coordinator' }], 2)).toMatch(/more than 2/);
  });
});

// Migration 72: held invitations in the go-live set-up window.
describe('held invitations', () => {
  it('acts only on the two answers the database gives', () => {
    expect(inviteMode('hold')).toBe('hold');
    expect(inviteMode('send')).toBe('send');
    expect(inviteMode(null)).toBeNull();
    expect(inviteMode('HOLD')).toBeNull();
  });
  it('explains that a held invitation goes at hand-over', () => {
    expect(claimRefusal('held')).toEqual({ status: 409, error: expect.stringMatching(/hands over/) });
  });
});
