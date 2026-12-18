// Each notice kind reads as one plain sentence.
import { describe, expect, it } from 'vitest';
import { leaderNoticeText } from './leaderNotices';

const base = { id: '1', subject_name: 'Ada', changed_by_name: 'Ben', created_at: '', seen_at: null };

describe('leaderNoticeText', () => {
  it('describes link changes', () => {
    expect(leaderNoticeText({ ...base, kind: 'member_linked', detail: { member: 'Ada Obi' } }).text)
      .toBe('Ada\'s login was linked to the member record "Ada Obi" by Ben.');
    expect(leaderNoticeText({ ...base, kind: 'member_unlinked', detail: { anonymised: true } }).text)
      .toMatch(/anonymised/);
  });
  it('describes restore requests with a link to approve', () => {
    const t = leaderNoticeText({ ...base, kind: 'restore_requested', detail: { rows: 12 } });
    expect(t.text).toMatch(/12 records/);
    expect(t.link).toBe('/admin/backup');
  });
  // Migration 70: a Team Lead named a Deputy Team Lead.
  it('asks the Operations Lead to invite a new Deputy Team Lead, with a prefilled link', () => {
    const m = '11111111-2222-4333-8444-555555555555';
    const u = '66666666-7777-4888-9999-000000000000';
    const t = leaderNoticeText({ ...base, kind: 'deputy_named', detail: { member: 'Ada Obi', member_id: m, unit: 'Ushers', unit_id: u, has_login: false } });
    expect(t.text).toBe('Ada Obi was named Deputy Team Lead of Ushers by Ben. Invite them as a leader with the Deputy Team Lead role for Ushers.');
    expect(t.link).toBe(`/admin/leaders?invite=${m}&unit=${u}`);
  });
  it('asks for the role on an existing login, and never builds a link from a bad id', () => {
    const t = leaderNoticeText({ ...base, kind: 'deputy_named', detail: { member: 'Ada Obi', member_id: 'x/../y', unit: 'Ushers', unit_id: 'z', has_login: false } });
    expect(t.link).toBe('/admin/leaders');
    const l = leaderNoticeText({ ...base, kind: 'deputy_named', detail: { member: 'Ada Obi', unit: 'Ushers', has_login: true } });
    expect(l.text).toMatch(/Add role/);
  });
  // Migration 71: a Deputy to-do that closed by itself says why, in the history.
  it('says why a Deputy to-do closed by itself', () => {
    const d = { member: 'Ada Obi', unit: 'Ushers', has_login: false };
    const done = leaderNoticeText({ ...base, kind: 'deputy_named', detail: { ...d, outcome: 'role_given' } });
    expect(done.text).toMatch(/now has the Deputy Team Lead role/);
    expect(done.link).toBeUndefined();
    expect(leaderNoticeText({ ...base, kind: 'deputy_named', detail: { ...d, outcome: 'no_longer_deputy' } }).text).toMatch(/no invitation is needed/);
  });
  // Migration 72.
  it('tells the Resident Pastor and Operations Lead about the hand-over', () => {
    const t = leaderNoticeText({ ...base, kind: 'setup_handed_over', detail: {} });
    expect(t.text).toMatch(/^Ada handed over the go-live set-up/);
    expect(t.link).toBe('/admin/leaders');
  });
});
