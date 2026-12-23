// -------------------------------------------------------------------------------------
// Decisions waiting for the Network Pastor (migration 69): in a church with no Resident
// Pastor, the church goals, goal-based projects, Sunday runs of show and Resident-Pastor-route
// time off that the interim cannot approve. The database runs every normal check and logs
// each decision in the church's log and the network's.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { TEC } from '../../design-system';
import { PageHeader } from '../../components/PageHeader';
import { DataTable } from '../../components/DataTable';
import { LoadingState } from '../../components/LoadingState';
import { usePrompt } from '../../components/ConfirmDialog';
import { friendlyError } from '../../data/errors';
import {
  DECISION_KIND_LABELS,
  decisionNeedsNote,
  hasNetworkRole,
  useDecide,
  useWaitingDecisions,
  type WaitingDecision,
} from '../../data/network';
import { mediumDate } from '../../data/sundays';
import { useNetworkContext } from './NetworkShell';

const { Notice, Button } = TEC;

export function NetworkDecisions() {
  const st = useNetworkContext();
  const isPastor = hasNetworkRole(st, 'network_pastor');
  const list = useWaitingDecisions(isPastor);
  const decide = useDecide();
  const prompt = usePrompt();
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  async function act(d: WaitingDecision, approve: boolean) {
    setError(null);
    setDone(null);
    let note: string | undefined;
    if (decisionNeedsNote(d.kind, approve)) {
      const typed = await prompt({
        title: d.kind === 'time_off' ? 'Decline time off' : 'Send back',
        message: 'Say why. The leader sees this.',
        label: 'Reason',
        maxLength: 500,
        confirmLabel: d.kind === 'time_off' ? 'Decline' : 'Send back',
      });
      if (typed === null) return;
      if (!typed.trim()) return setError('Say why it is sent back.');
      note = typed;
    }
    setBusy(d.item_id);
    try {
      await decide.mutateAsync({ kind: d.kind, id: d.item_id, approve, note });
      setDone(`${DECISION_KIND_LABELS[d.kind]} for ${d.church_name}: ${approve ? 'approved' : 'sent back'}.`);
    } catch (e) {
      setError(friendlyError(e));
    } finally {
      setBusy(null);
    }
  }

  if (!isPastor) {
    return (
      <>
        <PageHeader title="Decisions waiting" />
        <Notice tone="info">Only the Network Pastor decides for a church without a Resident Pastor.</Notice>
      </>
    );
  }

  return (
    <>
      <PageHeader eyebrow="Network Pastor" title="Decisions waiting">
        While a church has no Resident Pastor, its Operations Lead is interim, but cannot approve work they prepared. These
        wait for you. The same rules apply as for a Resident Pastor.
      </PageHeader>
      {/* Migration 77: a Resident Pastor with no other church role may decide on the same sign-in;
          only a sign-in with other church roles is refused, so only that one is warned. */}
      {st.has_church_account && !st.can_decide_for_churches && (
        <Notice tone="warn" title="This sign-in cannot decide here">
          This sign-in also holds church roles other than Resident Pastor, so the database will refuse these decisions.
          Ask TEC Manchester to end those roles or to set up a network-only sign-in.
        </Notice>
      )}
      {list.isPending && <LoadingState />}
      {list.isError && <Notice tone="danger">{friendlyError(list.error)}</Notice>}
      {error && <Notice tone="danger">{error}</Notice>}
      {done && <Notice tone="ok">{done}</Notice>}
      {list.data && list.data.length === 0 && <Notice tone="ok">Nothing is waiting. Every church has a Resident Pastor, or nothing is due.</Notice>}
      {list.data && list.data.length > 0 && (
        <DataTable
          caption="Waiting for the Network Pastor"
          groupBy="group"
          columns={[
            { key: 'kind', label: 'What' },
            { key: 'title', label: 'Item' },
            { key: 'date', label: 'Date' },
            { key: 'leader', label: 'Leader' },
            { key: 'actions', label: 'Decide' },
          ]}
          rows={list.data.map((d) => ({
            id: `${d.kind}-${d.item_id}`,
            group: d.church_name,
            kind: DECISION_KIND_LABELS[d.kind],
            title: d.title,
            date: d.item_date ? mediumDate(d.item_date) : '–',
            leader: d.leader_name ?? '–',
            actions: (
              <span style={{ display: 'flex', gap: 'var(--space-2)', flexWrap: 'wrap' }}>
                <Button size="sm" variant="primary" disabled={busy !== null} onClick={() => void act(d, true)}>
                  {busy === d.item_id ? 'Saving…' : 'Approve'}
                </Button>
                {d.kind !== 'sunday' && (
                  <Button size="sm" variant="secondary" disabled={busy !== null} onClick={() => void act(d, false)}>
                    {d.kind === 'time_off' ? 'Decline' : 'Send back'}
                  </Button>
                )}
              </span>
            ),
          }))}
        />
      )}
    </>
  );
}
