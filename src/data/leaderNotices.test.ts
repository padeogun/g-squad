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
});
