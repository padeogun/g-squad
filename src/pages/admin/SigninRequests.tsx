// -------------------------------------------------------------------------------------
// Sign-in email changes waiting for approval (migration 54, review 57 T01; migration 55: the
// Deputy Resident Pastor, i.e. the Operations Lead, approves; the Resident Pastor is told).
// The G-Squad Coordinator asks; approving sends the confirmation link
// to the new address (and tells the current one) through the leader-account Edge Function.
// The new address itself is never shown in the app. Empty for everyone else.
// -------------------------------------------------------------------------------------
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { byId, useLeaders } from '../../data/reference';
import { useSigninDecision, useSigninRequests } from '../../data/leaderAccount';
import { useBoundedRows } from '../../components/useBoundedRows';
import { useConfirm } from '../../components/ConfirmDialog';

const { Card, Notice, Button } = TEC;

export function SigninRequests() {
  const me = useMe();
  const list = useSigninRequests();
  const leaders = byId(useLeaders().data);
  const { approve, decline } = useSigninDecision();
  const confirm = useConfirm();
  const isDeputy = hasRole(me.data, 'operations_lead');
  // Review 58 U04: the Resident Pastor may decline (a veto).
  const isRp = hasRole(me.data, 'resident_pastor');
  const waiting = (list.data ?? []).filter((r) => r.status === 'pending');
  // Four rows, then 'Show all' (cards across the app, 4 Dec 2026).
  const b = useBoundedRows(waiting);
  if (waiting.length === 0) return null;
  const name = (id: string | null) => (id ? leaders.get(id)?.display_name ?? 'A leader' : '—');

  return (
    <Card title="Sign-in email changes">
      <p className="type-caption" style={{ margin: 0 }}>
        Asked for by the G-Squad Coordinator and approved by the Deputy Resident Pastor; the Resident Pastor is told and
        may decline. Approving emails the leader at their current address, asking them to make the change on My profile,
        where they confirm from both addresses. Nothing changes without them.
      </p>
      <DataTable
        columns={[
          { key: 'who', label: 'Leader' },
          { key: 'asked', label: 'Asked by' },
          { key: 'act', label: '' },
        ]}
        rows={b.shown.map((r) => ({
          id: r.id,
          who: name(r.user_id),
          asked: name(r.requested_by),
          // U05: never offered to the person who asked.
          act: isDeputy && r.requested_by !== me.data?.id ? (
            <div className="tec-row" style={{ padding: 0 }}>
              <Button size="sm" disabled={approve.isPending}
                onClick={async () => {
                  if (
                    await confirm({
                      title: `Approve sign-in email change?`,
                      message: `Approve changing ${name(r.user_id)}'s sign-in email? Only approve if you know they asked for it.`,
                      confirmLabel: 'Approve',
                    })
                  ) {
                    approve.mutate(r.id);
                  }
                }}>
                Approve
              </Button>
              <Button size="sm" variant="quiet" disabled={decline.isPending} onClick={() => decline.mutate(r.id)}>
                Decline
              </Button>
            </div>
          ) : (
            isRp ? (
              <Button size="sm" variant="quiet" disabled={decline.isPending} onClick={() => decline.mutate(r.id)}>
                Decline
              </Button>
            ) : (
              <span className="type-caption">Waiting for the Deputy Resident Pastor</span>
            )
          ),
        }))}
      />
      {b.foot}
      {approve.isError && <Notice tone="danger">{friendlyError(approve.error)}</Notice>}
      {approve.isSuccess && <Notice tone="ok">Approved: the leader has been emailed to make the change themselves.</Notice>}
      {decline.isError && <Notice tone="danger">{friendlyError(decline.error)}</Notice>}
    </Card>
  );
}
