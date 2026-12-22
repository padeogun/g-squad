// -------------------------------------------------------------------------------------
// Deletion requests (migration 54). The Operations Lead approves or declines; whoever asked
// may withdraw a waiting one. A member is anonymised on approval; a leader's roles end, the
// account is switched off and sign-in blocked (they stay a member), and the Resident Pastor
// is told. Row-level security shows the Operations Lead and Coordinator every request and
// others only their own; the card shows nothing when there is nothing to see.
// -------------------------------------------------------------------------------------
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { byId, useLeaders } from '../../data/reference';
import { useDeletionActions, useDeletionRequests, type DeletionRequest } from '../../data/leaderAccount';
import { useBoundedRows } from '../../components/useBoundedRows';
import { useConfirm, usePrompt } from '../../components/ConfirmDialog';

const { Card, Notice, Button, Chip } = TEC;

const STATUS: Record<DeletionRequest['status'], { label: string; tone: 'warn' | 'ok' | 'neutral' | 'danger' }> = {
  pending: { label: 'Waiting for the Operations Lead', tone: 'warn' },
  approved: { label: 'Approved, finishing', tone: 'warn' },
  applied: { label: 'Done', tone: 'ok' },
  declined: { label: 'Declined', tone: 'danger' },
  withdrawn: { label: 'Withdrawn', tone: 'neutral' },
  expired: { label: 'Lapsed (30 days)', tone: 'neutral' },
};

export function DeletionRequests() {
  const me = useMe();
  const list = useDeletionRequests();
  const leaders = byId(useLeaders().data);
  const { decide, withdraw } = useDeletionActions();
  const confirm = useConfirm();
  const isOps = hasRole(me.data, 'operations_lead');
  // Four rows, then 'Show all' (cards across the app, 4 Dec 2026).
  const b = useBoundedRows(
    // Review 61 X08: waiting requests first, so a decision is never hidden below finished ones.
    [...(list.data ?? [])].sort((a, b) => Number(b.status === 'pending' || b.status === 'approved') - Number(a.status === 'pending' || a.status === 'approved')), { noun: 'requests' });
  if (!list.data || list.data.length === 0) return null;
  const name = (id: string | null) => (id ? leaders.get(id)?.display_name ?? 'A leader' : '—');

  return (
    <Card title="Deletion requests">
      <p className="type-caption" style={{ margin: 0 }}>
        A deleted member is anonymised: their name, contact and faith details are erased; counts stay. A deleted leader
        loses their roles and sign-in but stays a G-Squad member. The Operations Lead approves; the Resident Pastor is told of
        every leader deleted.
      </p>
      <DataTable
        columns={[
          { key: 'who', label: 'Who' },
          { key: 'kind', label: 'Type' },
          { key: 'asked', label: 'Asked by' },
          { key: 'reason', label: 'Reason' },
          { key: 'status', label: 'Status' },
          { key: 'act', label: '' },
        ]}
        rows={b.shown.map((r) => {
          const waiting = r.status === 'pending';
          const mine = r.requested_by === me.data?.id;
          // An approved leader deletion that did not finish (e.g. a network failure) can be finished by its approver.
          const unfinished = r.status === 'approved' && r.decided_by === me.data?.id;
          return {
            id: r.id,
            who: r.subject_name ?? (r.status === 'applied' ? 'Deleted' : '—'),
            kind: r.kind === 'leader' ? 'Leader' : 'Member',
            asked: name(r.requested_by),
            reason: r.reason ?? '—',
            status: <Chip tone={STATUS[r.status].tone}>{STATUS[r.status].label}</Chip>,
            act: (
              <div className="tec-row" style={{ padding: 0 }}>
                {((waiting && isOps && !mine) || unfinished) && (
                  <Button size="sm" disabled={decide.isPending}
                    onClick={async () => {
                      const what = r.kind === 'leader'
                        ? 'This ends their roles, switches their account off and blocks sign-in. The Resident Pastor is told.'
                        : 'This anonymises their member record for good. It cannot be undone.';
                      if (
                        await confirm({
                          title: `Approve deleting ${r.subject_name ?? 'them'}?`,
                          message: what,
                          confirmLabel: unfinished ? 'Finish deletion' : 'Approve deletion',
                          tone: 'danger',
                        })
                      ) {
                        decide.mutate({ request: r, approve: true });
                      }
                    }}>
                    {unfinished ? 'Finish' : 'Approve'}
                  </Button>
                )}
                {waiting && isOps && !mine && (
                  <Button size="sm" variant="quiet" disabled={decide.isPending} onClick={() => decide.mutate({ request: r, approve: false })}>
                    Decline
                  </Button>
                )}
                {waiting && mine && (
                  <Button size="sm" variant="quiet" disabled={withdraw.isPending} onClick={() => withdraw.mutate(r.id)}>
                    Withdraw
                  </Button>
                )}
              </div>
            ),
          };
        })}
      />
      {b.foot}
      {list.isError && <Notice tone="danger">{friendlyError(list.error)}</Notice>}
      {decide.isError && <Notice tone="danger">{friendlyError(decide.error)}</Notice>}
      {withdraw.isError && <Notice tone="danger">{friendlyError(withdraw.error)}</Notice>}
    </Card>
  );
}

// "Ask to delete" with a short optional reason through the accessible prompt dialog.
export function AskToDelete({ label, onAsk, pending, error, done }: {
  label: string;
  onAsk: (reason: string) => void;
  pending: boolean;
  error: unknown;
  done: boolean;
}) {
  const prompt = usePrompt();
  return (
    <div className="tec-row" style={{ padding: 0 }}>
      <Button size="sm" variant="quiet" disabled={pending || done}
        onClick={async () => {
          const reason = await prompt({
            title: label,
            message: 'Optional short reason — the Operations Lead sees this.',
            label: 'Reason (optional)',
            maxLength: 300,
            confirmLabel: 'Send request',
          });
          if (reason !== null) onAsk(reason.slice(0, 300));
        }}>
        {done ? 'Deletion asked for' : label}
      </Button>
      {!!error && <Notice tone="danger">{friendlyError(error)}</Notice>}
    </div>
  );
}
