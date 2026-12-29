// "Needs your attention" rows (bounded cards, 4 Dec 2026). The database decides what each
// leader may see and do; these check that the buttons offered match those rules, so nobody
// is shown a button the database would refuse, and that the order puts decisions first.
import { describe, expect, it } from 'vitest';
import { attentionCounts, buildAttention, dayMonth, type AttentionSources, type AttentionViewer } from './attention';
import type { DeletionRequest } from './leaderAccount';

const names: Record<string, string> = { u_coord: 'Grace', u_ops: 'Femi', u_ada: 'Ada', u_rp: 'Pastor' };
const base: AttentionSources = { leaderName: (id) => (id ? names[id] ?? 'A leader' : 'the system') };
const viewer = (v: Partial<AttentionViewer>): AttentionViewer => ({ id: 'u_x', isRp: false, isOps: false, isCoordinator: false, ...v });

const serving = (state: string, requested_at: string) => ({
  request_id: `s-${requested_at}`, kind: 'team', person_name: 'Bisi A.', unit_name: 'Media', project_name: '', overlapping: 0,
  state, requested_at, decided_at: '', decided_by: '', starts_on: '', ends_on: '',
});
const deletion = (over: Partial<DeletionRequest>): DeletionRequest => ({
  id: 'd1', kind: 'member', person_id: 'p1', user_id: null, subject_name: 'Sam K.', reason: null,
  requested_by: 'u_coord', status: 'pending', decided_by: null, created_at: '2026-12-01T10:00:00Z', ...over,
});

describe('buildAttention', () => {
  it('lets only the Coordinator decide serving approvals; others are kept in the loop', () => {
    const src = { ...base, serving: [serving('waiting', '2026-12-01T09:00:00Z'), serving('approved', '2026-11-01T09:00:00Z')] };
    const coord = buildAttention(src, viewer({ isCoordinator: true }));
    expect(coord).toHaveLength(1);
    expect(coord[0].actions.map((a) => a.do)).toEqual(['approve', 'decline']);
    const rp = buildAttention(src, viewer({ isRp: true }));
    expect(rp[0].actions).toEqual([]);
    expect(rp[0].meta).toBe('For the G-Squad Coordinator');
  });

  it('never offers a deletion decision to the person who asked; they may withdraw', () => {
    const src = { ...base, deletions: [deletion({})] };
    const asker = buildAttention(src, viewer({ id: 'u_coord', isOps: true }));
    expect(asker[0].actions.map((a) => a.do)).toEqual(['withdraw']);
    const ops = buildAttention(src, viewer({ id: 'u_ops', isOps: true }));
    expect(ops[0].actions.map((a) => a.do)).toEqual(['approve', 'decline']);
    // Anyone else who can see it (row-level security) is only told who decides.
    const other = buildAttention(src, viewer({ id: 'u_rp', isRp: true }));
    expect(other[0].actions).toEqual([]);
  });

  it('keeps a deletion reason out of the short subject used for button labels (review 60 W06)', () => {
    const item = buildAttention({ ...base, deletions: [deletion({ reason: 'Moved to Leeds' })] }, viewer({ id: 'u_ops', isOps: true }))[0];
    expect(item.text).toBe('Sam K. · Moved to Leeds');
    expect(item.subject).toBe('Sam K.');
  });

  it('offers Finish only to the approver of an unfinished leader deletion, and hides decided ones', () => {
    const src = { ...base, deletions: [deletion({ id: 'd2', kind: 'leader', status: 'approved', decided_by: 'u_ops' }), deletion({ id: 'd3', status: 'applied' })] };
    expect(buildAttention(src, viewer({ id: 'u_ops', isOps: true })).map((i) => i.actions.map((a) => a.do))).toEqual([['finish']]);
    expect(buildAttention(src, viewer({ id: 'u_coord' }))).toEqual([]);
  });

  it('sign-in email changes: the Deputy approves others\' asks, the Resident Pastor may only decline', () => {
    const src = { ...base, signins: [{ id: 'e1', user_id: 'u_ada', requested_by: 'u_coord', status: 'pending', created_at: '2026-12-02T09:00:00Z' }] };
    expect(buildAttention(src, viewer({ id: 'u_ops', isOps: true }))[0].actions.map((a) => a.do)).toEqual(['approve', 'decline']);
    expect(buildAttention(src, viewer({ id: 'u_rp', isRp: true }))[0].actions.map((a) => a.do)).toEqual(['decline']);
    // An Operations Lead who asked (a held-over combined account) is not offered Approve.
    expect(buildAttention(src, viewer({ id: 'u_coord', isOps: true }))[0].actions).toEqual([]);
    expect(buildAttention(src, viewer({ id: 'u_ops', isOps: true }))[0].text).toBe("Ada's sign-in email to change");
  });

  it('lists time off only where the database says this leader decides it', () => {
    const row = (id: string, can_decide: boolean, status = 'pending') => ({
      id, can_decide, status, person_name: 'Kemi R.', proxy_name: 'Femi L.', starts_on: '2026-12-20', ends_on: '2026-12-27',
      can_cancel: false, can_revoke: false, decider: '', i_am_proxy: false, mine: false, purposes: '', roles: '', teams: '', reason: '', decision_note: '',
    });
    const items = buildAttention({ ...base, absences: [row('a1', true), row('a2', false), row('a3', true, 'approved')] }, viewer({}));
    expect(items.map((i) => i.key)).toEqual(['absence-a1']);
    expect(items[0].meta).toBe('Proxy: Femi L.');
  });

  it('shows unseen notices only, each with a Seen button', () => {
    const n = (id: string, seen_at: string | null) => ({ id, kind: 'member_linked', subject_name: 'Ada', changed_by_name: null, detail: { member: 'Ada T.' }, created_at: '2026-12-03T09:00:00Z', seen_at });
    const items = buildAttention({ ...base, notices: [n('n1', null), n('n2', '2026-12-03T10:00:00Z')] }, viewer({ isRp: true }));
    expect(items.map((i) => i.key)).toEqual(['notice-n1']);
    expect(items[0].actions).toEqual([{ do: 'seen', source: 'notice', id: 'n1' }]);
  });

  it('puts decisions first, oldest first; then things to tick, newest first; then information', () => {
    const src: AttentionSources = {
      ...base,
      serving: [serving('waiting', '2026-12-03T09:00:00Z'), serving('waiting', '2026-11-28T09:00:00Z')],
      appointments: [
        { id: 'a1', text: 'Old', change: 'appointed', created_at: '2026-12-01T09:00:00Z' },
        { id: 'a2', text: 'New', change: 'ended', created_at: '2026-12-04T09:00:00Z' },
      ],
      actingFor: [{ user_id: 'u_ada', display_name: 'Ada', ends_on: '2026-12-10' }],
    };
    const keys = buildAttention(src, viewer({ isCoordinator: true })).map((i) => i.key);
    expect(keys).toEqual(['serving-s-2026-11-28T09:00:00Z', 'serving-s-2026-12-03T09:00:00Z', 'appointment-a2', 'appointment-a1', 'acting-u_ada']);
  });

  it('lists projects and goals to decide, opened for review, with church goals in one row per year (29 Dec 2026)', () => {
    const d = (kind: string, item_id: string, waiting_since: string, over = {}) =>
      ({ kind, item_id, title: `Title ${item_id}`, unit_id: null, owner_user_id: 'u_ada', goal_year: null, starts_at: null, waiting_since, ...over });
    const items = buildAttention(
      {
        ...base,
        unitName: () => 'Team A',
        decisions: [
          d('project', 'p1', '2026-12-03T09:00:00Z'),
          d('team_goal', 'g1', '2026-12-02T09:00:00Z', { unit_id: 'unit_a', goal_year: 2027 }),
          d('church_goal', 'c1', '2026-12-05T09:00:00Z', { goal_year: 2027 }),
          d('church_goal', 'c2', '2026-12-01T09:00:00Z', { goal_year: 2027 }),
        ],
      },
      viewer({}),
    );
    expect(items.map((i) => [i.tag, i.text, i.link])).toEqual([
      ['Church goals', '2 church goals for 2027', '/goals?year=2027'],
      ['Team goal', 'Title g1', '/goals?year=2027'],
      ['Project', 'Title p1', '/projects/p1'],
    ]);
    // Read first, then decided on its own page: never approved from the list.
    expect(items.every((i) => i.priority === 0 && i.tab === 'approvals' && i.actions.length === 1 && i.actions[0].do === 'open')).toBe(true);
    expect(items[1].meta).toBe('Team A');
  });

  it('counts rows per tab', () => {
    const src: AttentionSources = {
      ...base,
      serving: [serving('waiting', '2026-12-03T09:00:00Z')],
      actingFor: [{ user_id: 'u_ada', display_name: 'Ada', ends_on: '2026-12-10' }],
      appointments: [{ id: 'a1', text: 'x', change: 'appointed', created_at: '2026-12-01T09:00:00Z' }],
    };
    expect(attentionCounts(buildAttention(src, viewer({ isCoordinator: true })))).toEqual({ all: 3, approvals: 1, away: 1, notices: 1 });
  });

  it('writes dates the same way in every browser', () => {
    expect(dayMonth('2026-12-04T23:30:00Z')).toBe('4 Dec');
    expect(dayMonth('2027-01-15')).toBe('15 Jan');
  });
});

// Migration 71: naming a Deputy Team Lead is a to-do for the Operations Lead.
describe('Deputy Team Lead to-do', () => {
  const m = '11111111-2222-4333-8444-555555555555';
  const u = '66666666-7777-4888-9999-000000000000';
  const notice = (over: Record<string, unknown> = {}) => ({
    id: 'n1', kind: 'deputy_named', subject_name: null, changed_by_name: 'Ben', created_at: '2026-12-17T20:23:00Z', seen_at: null,
    detail: { member: 'Ada Obi', member_id: m, unit: 'Ushers', unit_id: u, has_login: false, ...over },
  });
  it('sits with the decisions for the Operations Lead, with Invite opening the filled-in form', () => {
    const [row] = buildAttention({ ...base, notices: [notice()] }, viewer({ isOps: true }));
    expect(row.tab).toBe('approvals');
    expect(row.priority).toBe(0);
    expect(row.actions).toEqual([
      { do: 'open', source: 'link', to: `/admin/leaders?invite=${m}&unit=${u}`, label: 'Invite' },
      { do: 'seen', source: 'notice', id: 'n1' },
    ]);
  });
  it('says Add role when the member already has a login, and is left out of Mark all notices seen', () => {
    const items = buildAttention({ ...base, notices: [notice({ has_login: true })] }, viewer({ isOps: true }));
    expect(items[0].actions[0]).toMatchObject({ do: 'open', label: 'Add role' });
    expect(attentionCounts(items).notices).toBe(0);
  });
});
