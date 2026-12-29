// -------------------------------------------------------------------------------------
// "Needs your attention" (Paul, 4 Dec 2026: Option B of the bounded-cards design). One list
// that merges what used to be six cards on the Church Dashboard: serving approvals, deletion
// requests, sign-in email changes, time off to decide (or cover), notices for the Resident
// Pastor and Operations Lead, and new appointments.
// Migration 64: budget alerts (a project's forecast cost over its budget by more than the
// tolerance Finance set) for the project's managers, Finance and the Resident Pastor.
// Migration 89 (Paul, 29 Dec 2026): projects and goals waiting for this leader's decision. They
// are read before they are decided, so the button opens them instead of approving here.
//
// This file only shapes rows that the database has already chosen to show. Who may see or
// decide anything is still decided by row-level security and the database functions; the
// buttons offered here mirror those rules so nobody is shown a button that would be refused.
// Kept free of React so it can be unit-tested.
// -------------------------------------------------------------------------------------
import type { DeletionRequest, SigninRequest } from './leaderAccount';
import type { LeaderNotice } from './leaderNotices';
import { leaderNoticeText } from './leaderNotices';
import type { ServingApproval } from './dashboards';
import { approvalSubject } from './dashboards';
import type { AbsenceRow } from './absences';
import { periodLabel } from './absences';
import { gbp, type BudgetAlert } from './money';

// Tabs, in the order shown. "all" is every row.
export type AttentionTab = 'all' | 'approvals' | 'away' | 'notices';
export const ATTENTION_TABS: { key: AttentionTab; label: string }[] = [
  { key: 'all', label: 'All' },
  { key: 'approvals', label: 'Approvals' },
  { key: 'away', label: 'Time off' },
  { key: 'notices', label: 'Notices' },
];

// A project or goal this leader may decide now (public.my_waiting_decisions).
export interface WaitingDecision {
  kind: string;
  item_id: string;
  title: string;
  unit_id: string | null;
  owner_user_id: string | null;
  goal_year: number | null;
  starts_at: string | null;
  waiting_since: string;
}

// What a button in a row does. The card maps each to the existing mutation.
export type AttentionAction =
  | { do: 'seen'; source: 'appointment' | 'notice'; id: string }
  // Migration 71: a to-do done on another page (the Deputy invitation); the button opens it.
  | { do: 'open'; source: 'link'; to: string; label: string }
  | { do: 'approve' | 'decline'; source: 'serving'; id: string; servingKind: 'team' | 'project' }
  | { do: 'approve' | 'decline' | 'finish'; source: 'deletion'; request: DeletionRequest }
  | { do: 'withdraw'; source: 'deletion'; id: string }
  | { do: 'approve' | 'decline'; source: 'signin'; id: string; leader: string }
  | { do: 'approve' | 'decline'; source: 'absence'; id: string };

export interface AttentionItem {
  key: string;
  tab: Exclude<AttentionTab, 'all'>;
  tag: string;
  tone: 'ok' | 'warn' | 'danger' | 'info' | 'neutral';
  text: string;
  // Short name for button labels (review 60 W06: never the free-text reason).
  subject: string;
  meta: string;
  link?: string;
  // 0: waits for you to decide; 1: for you to tick as seen; 2: for information.
  priority: 0 | 1 | 2;
  // Used for sorting: a decision waits oldest first, everything else newest first.
  at: string;
  actions: AttentionAction[];
}

// The signed-in leader, as far as these rows care.
export interface AttentionViewer {
  id: string | undefined;
  isRp: boolean;
  isOps: boolean;
  isCoordinator: boolean;
}

export interface AttentionSources {
  appointments?: { id: string; text: string; change: string; created_at: string }[];
  notices?: LeaderNotice[];
  serving?: ServingApproval[];
  deletions?: DeletionRequest[];
  signins?: SigninRequest[];
  absences?: AbsenceRow[];
  // Migration 89: the database lists only what this leader may decide (as a proxy too).
  decisions?: WaitingDecision[];
  // Team names by id, for team goals and team projects.
  unitName?: (id: string | null) => string | null;
  actingFor?: { user_id: string; display_name: string; ends_on: string }[];
  // Migration 64: worked out live by public.budget_alerts(); `today` dates them for sorting.
  budgetAlerts?: BudgetAlert[];
  today?: string;
  // Leader names by id (requested_by and user_id are ids).
  leaderName: (id: string | null) => string;
}

// "4 Dec" from an ISO date or timestamp, the same in every browser.
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
export function dayMonth(iso: string): string {
  const [, m, d] = iso.slice(0, 10).split('-').map(Number);
  return `${d} ${MONTHS[m - 1]}`;
}

export function buildAttention(src: AttentionSources, me: AttentionViewer): AttentionItem[] {
  const out: AttentionItem[] = [];

  // Serving approvals: the Coordinator decides; the Operations Lead and Resident Pastor are kept in the loop.
  for (const r of src.serving ?? []) {
    if (r.state !== 'waiting') continue;
    const kind = r.kind === 'team' ? 'team' : 'project';
    out.push({
      key: `serving-${r.request_id}`,
      tab: 'approvals',
      tag: 'Serving',
      tone: 'warn',
      text: `${r.person_name} · ${approvalSubject(r)}`,
      subject: r.person_name,
      meta: me.isCoordinator ? `Asked ${r.requested_at ? dayMonth(r.requested_at) : ''}`.trim() : 'For the G-Squad Coordinator',
      priority: me.isCoordinator ? 0 : 2,
      at: r.requested_at ?? '',
      actions: me.isCoordinator
        ? [
            { do: 'approve', source: 'serving', id: r.request_id, servingKind: kind },
            { do: 'decline', source: 'serving', id: r.request_id, servingKind: kind },
          ]
        : [],
    });
  }

  // Projects and team goals to decide: one row each. The church's goals wait as drafts, often
  // many at once in planning season, so they share one row per year.
  const churchGoals = new Map<number, WaitingDecision[]>();
  for (const d of src.decisions ?? []) {
    if (d.kind === 'church_goal' && d.goal_year) {
      churchGoals.set(d.goal_year, [...(churchGoals.get(d.goal_year) ?? []), d]);
      continue;
    }
    const isProject = d.kind === 'project';
    const to = isProject ? `/projects/${d.item_id}` : `/goals?year=${d.goal_year}`;
    out.push({
      key: `${d.kind}-${d.item_id}`,
      tab: 'approvals',
      tag: isProject ? 'Project' : 'Team goal',
      tone: 'warn',
      text: d.title,
      subject: d.title,
      meta: (d.unit_id && src.unitName?.(d.unit_id)) || (isProject ? `From ${src.leaderName(d.owner_user_id)}` : `For ${d.goal_year}`),
      link: to,
      priority: 0,
      at: d.waiting_since,
      actions: [{ do: 'open', source: 'link', to, label: 'Review' }],
    });
  }
  for (const [year, list] of churchGoals) {
    const to = `/goals?year=${year}`;
    const text = list.length === 1 ? list[0].title : `${list.length} church goals for ${year}`;
    out.push({
      key: `church-goals-${year}`,
      tab: 'approvals',
      tag: 'Church goals',
      tone: 'warn',
      text,
      subject: text,
      meta: `For ${year}`,
      link: to,
      priority: 0,
      // The longest waiting of them.
      at: list.map((d) => d.waiting_since).sort()[0],
      actions: [{ do: 'open', source: 'link', to, label: 'Review' }],
    });
  }

  // Deletion requests (migration 54): the Operations Lead decides others' requests; the asker may withdraw.
  for (const r of src.deletions ?? []) {
    const mine = !!me.id && r.requested_by === me.id;
    const unfinished = r.status === 'approved' && !!me.id && r.decided_by === me.id;
    if (r.status !== 'pending' && !unfinished) continue;
    const who = r.subject_name ?? 'Someone';
    const decide = r.status === 'pending' && me.isOps && !mine;
    const actions: AttentionAction[] = unfinished
      ? [{ do: 'finish', source: 'deletion', request: r }]
      : decide
        ? [{ do: 'approve', source: 'deletion', request: r }, { do: 'decline', source: 'deletion', request: r }]
        : mine
          ? [{ do: 'withdraw', source: 'deletion', id: r.id }]
          : [];
    out.push({
      key: `deletion-${r.id}`,
      tab: 'approvals',
      tag: r.kind === 'leader' ? 'Delete leader' : 'Delete member',
      tone: 'danger',
      text: `${who}${r.reason ? ` · ${r.reason}` : ''}`,
      subject: who,
      meta: unfinished ? 'Approved, not finished' : decide ? `Asked by ${src.leaderName(r.requested_by)}` : 'Waiting for the Operations Lead',
      priority: decide || unfinished ? 0 : 2,
      at: r.created_at,
      actions,
    });
  }

  // Sign-in email changes (migration 55): the Deputy (Operations Lead) approves; the Resident Pastor may decline.
  for (const r of src.signins ?? []) {
    if (r.status !== 'pending') continue;
    const leader = src.leaderName(r.user_id);
    const deputy = me.isOps && r.requested_by !== me.id;
    const actions: AttentionAction[] = deputy
      ? [{ do: 'approve', source: 'signin', id: r.id, leader }, { do: 'decline', source: 'signin', id: r.id, leader }]
      : me.isRp
        ? [{ do: 'decline', source: 'signin', id: r.id, leader }]
        : [];
    out.push({
      key: `signin-${r.id}`,
      tab: 'approvals',
      tag: 'Sign-in email',
      tone: 'warn',
      text: `${leader}'s sign-in email to change`,
      subject: leader,
      meta: deputy ? `Asked by ${src.leaderName(r.requested_by)}` : 'Waiting for the Deputy Resident Pastor',
      priority: deputy ? 0 : 2,
      at: r.created_at,
      actions,
    });
  }

  // Time off: requests the database says this leader may decide, then whom they cover today.
  for (const a of src.absences ?? []) {
    if (a.status !== 'pending' || !a.can_decide) continue;
    out.push({
      key: `absence-${a.id}`,
      tab: 'away',
      tag: 'Time off',
      tone: 'warn',
      text: `${a.person_name} · ${periodLabel(a.starts_on, a.ends_on)}`,
      subject: a.person_name,
      meta: a.proxy_name ? `Proxy: ${a.proxy_name}` : 'No proxy named',
      priority: 0,
      at: a.starts_on,
      actions: [{ do: 'approve', source: 'absence', id: a.id }, { do: 'decline', source: 'absence', id: a.id }],
    });
  }
  for (const c of src.actingFor ?? []) {
    out.push({
      key: `acting-${c.user_id}`,
      tab: 'away',
      tag: 'Covering',
      tone: 'info',
      text: `You are covering for ${c.display_name}`,
      subject: c.display_name,
      meta: `Until ${dayMonth(c.ends_on)}`,
      link: '/absences',
      priority: 2,
      at: c.ends_on,
      actions: [],
    });
  }

  // Notices to tick as seen (unseen only; the full history is on the attention page).
  for (const n of src.notices ?? []) {
    if (n.seen_at) continue;
    const t = leaderNoticeText(n);
    // Migration 71 (Paul, 17 Dec 2026): a Deputy Team Lead named by a Team Lead is a to-do for
    // the Operations Lead, not just news. It sits with the decisions, with a button that opens
    // the invitation already filled in, and closes by itself once the Deputy has the role (the
    // database marks it done). "Seen" stays for when the Operations Lead decides not to invite.
    if (n.kind === 'deputy_named') {
      out.push({
        key: `notice-${n.id}`,
        tab: 'approvals',
        tag: 'Invite Deputy',
        tone: 'warn',
        text: t.text,
        subject: n.detail?.member ?? t.tag,
        meta: `Named ${dayMonth(n.created_at)}`,
        link: t.link,
        priority: me.isOps ? 0 : 1,
        at: n.created_at,
        actions: [
          ...(t.link ? [{ do: 'open' as const, source: 'link' as const, to: t.link, label: n.detail?.has_login ? 'Add role' : 'Invite' }] : []),
          { do: 'seen', source: 'notice', id: n.id },
        ],
      });
      continue;
    }
    out.push({
      key: `notice-${n.id}`,
      tab: 'notices',
      tag: t.tag,
      tone: t.tone,
      text: t.text,
      subject: n.subject_name ?? t.tag,
      meta: dayMonth(n.created_at),
      link: t.link,
      priority: 1,
      at: n.created_at,
      actions: [{ do: 'seen', source: 'notice', id: n.id }],
    });
  }
  for (const n of src.appointments ?? []) {
    out.push({
      key: `appointment-${n.id}`,
      tab: 'notices',
      tag: n.change === 'appointed' ? 'Appointed' : 'Ended',
      tone: n.change === 'appointed' ? 'ok' : 'neutral',
      text: n.text,
      subject: n.text,
      meta: dayMonth(n.created_at),
      priority: 1,
      at: n.created_at,
      actions: [{ do: 'seen', source: 'appointment', id: n.id }],
    });
  }

  // Migration 64: budget alerts. Nothing to tick: each goes away by itself once the figures
  // are back within the tolerance (or the budget is decided again), so it links to the project.
  for (const b of src.budgetAlerts ?? []) {
    out.push({
      key: `budget-${b.project_id}`,
      tab: 'notices',
      tag: 'Over budget',
      tone: 'warn',
      text: `${b.project_name}: forecast cost ${gbp(b.cost_forecast)}, ${gbp(b.over)} over ${b.kind === 'goal' ? 'its estimates' : 'its budget'}`,
      subject: b.project_name,
      meta: `Budget ${gbp(b.basis)}`,
      link: `/projects/${b.project_id}`,
      priority: 2,
      at: src.today ?? '',
      actions: [],
    });
  }

  // Decisions first (oldest first, as they have waited longest); then the rest, newest first.
  return out.sort((a, b) =>
    a.priority !== b.priority ? a.priority - b.priority : a.priority === 0 ? a.at.localeCompare(b.at) : b.at.localeCompare(a.at),
  );
}

// Counts per tab (for the tab labels).
export function attentionCounts(items: AttentionItem[]): Record<AttentionTab, number> {
  const c: Record<AttentionTab, number> = { all: items.length, approvals: 0, away: 0, notices: 0 };
  for (const i of items) c[i.tab] += 1;
  return c;
}

// The words on a row's button, and its look.
export function actionLabel(a: AttentionAction): { label: string; variant: 'lime' | 'secondary' | 'quiet'; icon?: 'check' } {
  switch (a.do) {
    case 'approve':
      return { label: 'Approve', variant: 'lime', icon: 'check' };
    case 'finish':
      return { label: 'Finish', variant: 'lime', icon: 'check' };
    case 'decline':
      return { label: 'Decline', variant: 'quiet' };
    case 'withdraw':
      return { label: 'Withdraw', variant: 'quiet' };
    case 'seen':
      return { label: 'Seen', variant: 'secondary' };
    case 'open':
      return { label: a.label, variant: 'lime' };
  }
}
