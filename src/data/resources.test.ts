// -------------------------------------------------------------------------------------
// Checks for the leader resources helpers (migration 63). The link rule must match
// app.resource_link_ok in the database, so a leader hears the problem before saving; the
// scope helpers only decide what the screens offer (the database decides the rest).
// -------------------------------------------------------------------------------------
import { describe, expect, it } from 'vitest';
import type { Me } from '../auth/useMe';
import {
  canEditResource,
  canEditScope,
  cleanFileName,
  editableScopes,
  fileExtension,
  fileProblem,
  isReviewDue,
  linkHost,
  linkProblem,
  MAX_FILE_BYTES,
  SHELF_KINDS,
  storagePath,
} from './resources';

// A signed-in leader with the given roles.
const me = (roles: Me['roles']): Me => ({ id: 'u1', displayName: 'Test', churchId: 'c1', roles, leadershipUnitId: 'lt' }) as Me;

describe('linkProblem (same rule as app.resource_link_ok)', () => {
  it('accepts SharePoint, OneDrive and video links', () => {
    expect(linkProblem('https://tec.sharepoint.com/:w:/s/ops/EaBc?e=xyz')).toBeNull();
    expect(linkProblem('https://onedrive.live.com/view.aspx?resid=ABC%21123')).toBeNull();
    expect(linkProblem('https://www.youtube.com/@tecmanchester')).toBeNull();
  });
  it('refuses anything but https', () => {
    expect(linkProblem('javascript:alert(1)')).toMatch(/https/);
    expect(linkProblem('http://example.org')).toMatch(/https/);
    expect(linkProblem('data:text/html,hi')).toMatch(/https/);
  });
  it('refuses an @ that hides the real site', () => {
    expect(linkProblem('https://tec.org@other.example/doc')).toMatch(/@/);
  });
  it('refuses spaces, quotes and angle brackets', () => {
    expect(linkProblem('https://example.org/a b')).toMatch(/characters/);
    expect(linkProblem('https://example.org/"x"')).toMatch(/characters/);
    expect(linkProblem('https://example.org/<x>')).toMatch(/characters/);
  });
  it('refuses links over 2000 characters', () => {
    expect(linkProblem(`https://example.org/${'a'.repeat(2000)}`)).toMatch(/too long/);
  });
});

describe('files', () => {
  it('knows the accepted types', () => {
    expect(fileExtension('SOP v2.PDF')).toBe('pdf');
    expect(fileExtension('budget.xlsx')).toBe('xlsx');
    expect(fileExtension('page.html')).toBeNull();
    expect(fileExtension('logo.svg')).toBeNull();
    expect(fileExtension('noextension')).toBeNull();
  });
  it('says why a file cannot go up', () => {
    expect(fileProblem({ name: 'a.pdf', size: 10 })).toBeNull();
    expect(fileProblem({ name: 'a.exe', size: 10 })).toMatch(/PDF/);
    expect(fileProblem({ name: 'a.pdf', size: MAX_FILE_BYTES + 1 })).toMatch(/20 MB/);
    expect(fileProblem({ name: 'a.pdf', size: 0 })).toMatch(/empty/);
  });
  it('makes its own storage name, never the uploader\'s', () => {
    expect(storagePath('c', 'r', '../../evil name.PDF', 'rand')).toBe('c/r/rand.pdf');
    expect(() => storagePath('c', 'r', 'x.html', 'rand')).toThrow();
  });
  it('keeps a clean display name', () => {
    expect(cleanFileName('C:\\Users\\me\\SOP.pdf')).toBe('SOP.pdf');
    expect(cleanFileName('folder/inner/Plan.docx')).toBe('Plan.docx');
    expect(cleanFileName(`a${String.fromCharCode(0x202e)}fdp.exe`)).toBe('afdp.exe');
    expect(cleanFileName('x'.repeat(300)).length).toBe(150);
  });
});

describe('display helpers', () => {
  it('shows the site a link opens', () => {
    expect(linkHost('https://www.youtube.com/watch?v=1')).toBe('youtube.com');
    expect(linkHost('not a link')).toBe('');
  });
  it('flags a review that is due', () => {
    expect(isReviewDue('2026-12-01', '2026-12-07')).toBe(true);
    expect(isReviewDue('2027-01-01', '2026-12-07')).toBe(false);
    expect(isReviewDue(null, '2026-12-07')).toBe(false);
  });
  it('puts SOPs and templates on the Team toolkit, books on Grow', () => {
    expect(SHELF_KINDS.toolkit).toContain('sop');
    expect(SHELF_KINDS.grow).not.toContain('sop');
    expect(SHELF_KINDS.grow).toContain('book');
  });
});

describe('who looks after which resources (screens only; the database decides)', () => {
  const unitPurpose = (u: string) => ({ t1: 'p1', t2: 'p1', t3: 'p2' })[u] ?? null;
  const units = [
    { id: 't1', purpose_id: 'p1', is_active: true, is_leadership: false },
    { id: 't2', purpose_id: 'p1', is_active: true, is_leadership: false },
    { id: 't3', purpose_id: 'p2', is_active: true, is_leadership: false },
    { id: 'lt', purpose_id: null, is_active: true, is_leadership: true },
  ];
  it('the Coordinator looks after everything, but never the Leadership team as a scope', () => {
    const c = me([{ role: 'gsquad_coordinator', unit_id: null, purpose_id: null }]);
    expect(canEditScope(c, { purpose_id: null, unit_id: null }, unitPurpose)).toBe(true);
    const s = editableScopes(c, units);
    expect(s.church).toBe(true);
    expect(s.unitIds).not.toContain('lt');
  });
  it('a Team Lead looks after their own team only', () => {
    const tl = me([{ role: 'unit_lead', unit_id: 't1', purpose_id: null }]);
    expect(canEditScope(tl, { purpose_id: null, unit_id: 't1' }, unitPurpose)).toBe(true);
    expect(canEditScope(tl, { purpose_id: null, unit_id: 't3' }, unitPurpose)).toBe(false);
    expect(canEditScope(tl, { purpose_id: null, unit_id: null }, unitPurpose)).toBe(false);
    expect(editableScopes(tl, units)).toEqual({ church: false, purposeIds: [], unitIds: ['t1'] });
  });
  it('a Purpose Head looks after their purpose and its teams', () => {
    const ph = me([{ role: 'purpose_head', unit_id: null, purpose_id: 'p1' }]);
    expect(canEditScope(ph, { purpose_id: 'p1', unit_id: null }, unitPurpose)).toBe(true);
    expect(canEditScope(ph, { purpose_id: null, unit_id: 't2' }, unitPurpose)).toBe(true);
    expect(canEditScope(ph, { purpose_id: null, unit_id: 't3' }, unitPurpose)).toBe(false);
    expect(editableScopes(ph, units)).toEqual({ church: false, purposeIds: ['p1'], unitIds: ['t1', 't2'] });
  });
  it('a Deputy only reads', () => {
    const d = me([{ role: 'deputy_unit_lead', unit_id: 't1', purpose_id: null }]);
    expect(canEditScope(d, { purpose_id: null, unit_id: 't1' }, unitPurpose)).toBe(false);
  });
  it('SOPs: Purpose Heads write them, the Coordinator maintains them (Paul, 7 Dec 2026)', () => {
    const ph = me([{ role: 'purpose_head', unit_id: null, purpose_id: 'p1' }]);
    const tl = me([{ role: 'unit_lead', unit_id: 't1', purpose_id: null }]);
    const ops = me([{ role: 'operations_lead', unit_id: null, purpose_id: null }]);
    const coord = me([{ role: 'gsquad_coordinator', unit_id: null, purpose_id: null }]);
    const sop = (purpose_id: string | null, unit_id: string | null, owner_user_id: string | null = null) =>
      ({ kind: 'sop' as const, purpose_id, unit_id, owner_user_id });
    expect(canEditResource(ph, sop(null, 't1'), unitPurpose)).toBe(true);
    expect(canEditResource(ph, sop(null, null, 'u1'), unitPurpose)).toBe(true);
    expect(canEditResource(ph, sop(null, null, 'someone else'), unitPurpose)).toBe(false);
    expect(canEditResource(tl, sop(null, 't1'), unitPurpose)).toBe(false);
    expect(canEditResource(ops, sop(null, null), unitPurpose)).toBe(false);
    expect(canEditResource(coord, sop(null, 't3'), unitPurpose)).toBe(true);
    expect(editableScopes(tl, units, 'sop')).toEqual({ church: false, purposeIds: [], unitIds: [] });
    expect(editableScopes(ph, units, 'sop')).toEqual({ church: true, purposeIds: ['p1'], unitIds: ['t1', 't2'] });
  });
});
