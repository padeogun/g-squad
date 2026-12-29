// -------------------------------------------------------------------------------------
// Gathers the rows for "Needs your attention" (see attention.ts) and runs their buttons.
// Each read is the one the old card made, with the same query key, so other pages that show
// the same data (Leaders, Time off, Backup) stay in step after a decision. Reads are only
// switched on for roles the database would answer anyway; row-level security still decides.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { mustChange } from './errors';
import { hasRole, useMe } from '../auth/useMe';
import { byId, useLeaders, usePurposes, useUnits } from './reference';
import { noticeText } from './notices';
import type { LeaderNotice } from './leaderNotices';
import { APPROVAL_READERS, useDecideServingApproval, useServingApprovals } from './dashboards';
import { useDeletionActions, useDeletionRequests, useSigninDecision, useSigninRequests } from './leaderAccount';
import { useAbsenceCounts, useAbsenceList, useActingFor, useDecideAbsence } from './absences';
import { buildAttention, type AttentionAction, type AttentionItem } from './attention';
import { useWaitingDecisions } from './decisions';
import { useBudgetAlerts } from './money';
import { todayIso } from './sundays';

export function useAttention() {
  const me = useMe();
  const qc = useQueryClient();
  const isRp = hasRole(me.data, 'resident_pastor');
  const isOps = hasRole(me.data, 'operations_lead');
  const isCoordinator = hasRole(me.data, 'gsquad_coordinator');
  const isFinance = hasRole(me.data, 'finance');
  const readsServing = hasRole(me.data, ...APPROVAL_READERS);

  const leaders = useLeaders();
  const units = useUnits();
  const purposes = usePurposes();

  // New appointments (migration 39): the Resident Pastor only.
  const appointments = useQuery({
    queryKey: ['leadership-notices', false],
    enabled: isRp,
    queryFn: async () => {
      const { data, error } = await supabase.from('leadership_notices').select('*').is('seen_at', null)
        .order('created_at', { ascending: false }).limit(50);
      if (error) throw error;
      return data ?? [];
    },
  });
  // Notices for the Resident Pastor and the Operations Lead (migration 53), and Finance
  // (migration 64: new costs on approved projects).
  const notices = useQuery({
    queryKey: ['leader-notices', false],
    enabled: isRp || isOps || isFinance,
    queryFn: async () => {
      const { data, error } = await supabase.from('leader_notices')
        .select('id, kind, subject_name, changed_by_name, detail, created_at, seen_at')
        .is('seen_at', null).order('created_at', { ascending: false }).limit(50);
      if (error) throw error;
      return (data ?? []) as LeaderNotice[];
    },
  });
  const serving = useServingApprovals(readsServing);
  const deletions = useDeletionRequests();
  const signins = useSigninRequests();
  const absences = useAbsenceList();
  const acting = useActingFor();
  const absenceCounts = useAbsenceCounts();
  // Migration 64: budget alerts. Every leader may manage a project, so every leader asks; the
  // database answers only with the projects they manage (all of them for Finance and the Resident Pastor).
  const budgetAlerts = useBudgetAlerts(!!me.data);
  // Migration 89: projects and goals to decide. Every leader asks (a proxy may hold no deciding
  // role of their own); the database answers with what they may decide.
  const decisions = useWaitingDecisions(!!me.data);

  // ---- buttons -------------------------------------------------------------------------
  const seen = useMutation({
    mutationFn: async (v: { source: 'appointment' | 'notice'; ids: string[] }) => {
      const now = new Date().toISOString();
      const { data, error } = v.source === 'appointment'
        ? await supabase.from('leadership_notices').update({ seen_at: now }).in('id', v.ids).select('id')
        : await supabase.from('leader_notices').update({ seen_by: me.data?.id ?? null, seen_at: now }).in('id', v.ids).select('id');
      if (error) throw error;
      mustChange(data);
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['leadership-notices'] });
      void qc.invalidateQueries({ queryKey: ['leader-notices'] });
    },
  });
  const decideServing = useDecideServingApproval();
  const deletion = useDeletionActions();
  const signin = useSigninDecision();
  const decideAbsence = useDecideAbsence();

  // One place that turns a row's button into the existing mutation. The confirmations are
  // the ones the old cards asked, word for word, for the two that cannot be undone.
  async function run(a: AttentionAction): Promise<string | null> {
    switch (a.source) {
      // Migration 71: opening another page is done by the card itself (it can navigate).
      case 'link':
        return null;
      case 'appointment':
      case 'notice':
        await seen.mutateAsync({ source: a.source, ids: [a.id] });
        return 'Marked as seen.';
      case 'serving':
        if (a.do !== 'approve' && a.do !== 'decline') return null;
        await decideServing.mutateAsync({ kind: a.servingKind, id: a.id, approve: a.do === 'approve' });
        return a.do === 'approve' ? 'Approved.' : 'Declined.';
      case 'deletion': {
        if (a.do === 'withdraw') {
          await deletion.withdraw.mutateAsync(a.id);
          return 'Request withdrawn.';
        }
        const r = a.request;
        if (a.do !== 'decline') {
          const what = r.kind === 'leader'
            ? 'This ends their roles, switches their account off and blocks sign-in. The Resident Pastor is told.'
            : 'This anonymises their member record for good. It cannot be undone.';
          if (!window.confirm(`Approve deleting ${r.subject_name ?? 'them'}? ${what}`)) return null;
        }
        const outcome = await deletion.decide.mutateAsync({ request: r, approve: a.do !== 'decline' });
        if (outcome === 'expired') return 'This request had lapsed, so nothing was changed.';
        return a.do === 'decline' ? 'Declined.' : 'Approved: deletion done.';
      }
      case 'signin':
        if (a.do === 'approve') {
          if (!window.confirm(`Approve changing ${a.leader}'s sign-in email? Only approve if you know they asked for it.`)) return null;
          await signin.approve.mutateAsync(a.id);
          return 'Approved: the leader has been emailed to make the change themselves.';
        }
        await signin.decline.mutateAsync(a.id);
        return 'Declined.';
      case 'absence': {
        // Migration 66: a decline says why (the leader sees it and is emailed it).
        let comment: string | undefined;
        if (a.do === 'decline') {
          comment = window.prompt('Why is this time off declined? The leader sees this and is emailed it, so do not repeat their reason. (Up to 500 characters)')?.trim().slice(0, 500);
          if (!comment) return null;
        }
        await decideAbsence.mutateAsync({ id: a.id, approve: a.do === 'approve', comment });
        return a.do === 'approve' ? 'Time off approved.' : 'Time off declined.';
      }
    }
  }
  const markAllSeen = (items: AttentionItem[]) => {
    const pick = (src: 'appointment' | 'notice') =>
      items.flatMap((i) => i.actions).filter((x): x is Extract<AttentionAction, { do: 'seen' }> => x.do === 'seen' && x.source === src).map((x) => x.id);
    const a = pick('appointment');
    const n = pick('notice');
    return Promise.all([
      a.length ? seen.mutateAsync({ source: 'appointment', ids: a }) : null,
      n.length ? seen.mutateAsync({ source: 'notice', ids: n }) : null,
    ]);
  };

  // ---- rows ----------------------------------------------------------------------------
  const leaderMap = byId(leaders.data);
  const unitMap = byId(units.data);
  const purposeMap = byId(purposes.data);
  const leaderName = (id: string | null) => (id ? (leaderMap.get(id)?.display_name ?? 'A leader') : 'the system');
  const place = (n: { unit_id: string | null; purpose_id: string | null }) =>
    n.unit_id ? (unitMap.get(n.unit_id)?.name ?? 'a team') : n.purpose_id ? (purposeMap.get(n.purpose_id)?.name ?? 'a purpose') : 'the church';

  const items = buildAttention(
    {
      appointments: (appointments.data ?? []).map((n) => ({ id: n.id, change: n.change, created_at: n.created_at, text: noticeText(n, leaderName, place) })),
      notices: notices.data,
      serving: serving.data,
      deletions: deletions.data,
      signins: signins.data,
      absences: absences.data,
      actingFor: acting.data,
      budgetAlerts: budgetAlerts.data,
      decisions: decisions.data,
      unitName: (id) => (id ? (unitMap.get(id)?.name ?? null) : null),
      today: todayIso(),
      leaderName,
    },
    { id: me.data?.id, isRp, isOps, isCoordinator },
  );

  const sources = [appointments, notices, serving, deletions, signins, absences, acting, budgetAlerts, decisions];
  return {
    items,
    // Still loading only while nothing has come back yet, so a slow source never blanks the card.
    isPending: items.length === 0 && sources.some((s) => s.isPending && s.isFetching),
    error: sources.find((s) => s.error)?.error ?? null,
    awayToday: absenceCounts.data?.away_today ?? 0,
    run,
    markAllSeen,
    busy: seen.isPending || decideServing.isPending || deletion.decide.isPending || deletion.withdraw.isPending
      || signin.approve.isPending || signin.decline.isPending || decideAbsence.isPending,
  };
}
