// -------------------------------------------------------------------------------------
// Backup and restore: the restore requests (migration 53). Shows the waiting request with
// who has approved, and lets the Resident Pastor and Operations Lead approve or decline, and
// the person who asked withdraw. The database decides who may do each and runs the restore
// once both have approved.
// -------------------------------------------------------------------------------------
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { useLeaders, byId } from '../../data/reference';
import { hasRole, useMe } from '../../auth/useMe';
import { useRestoreActions, useRestoreRequests, type RestoreRequest } from '../../data/restore';
import { LoadingState } from '../../components/LoadingState';
import { useBoundedRows } from '../../components/useBoundedRows';
import { useConfirm } from '../../components/ConfirmDialog';

const { Card, Notice, Button, Chip } = TEC;

const STATUS: Record<RestoreRequest['status'], { label: string; tone: 'warn' | 'ok' | 'neutral' | 'danger' }> = {
  pending: { label: 'Waiting for approval', tone: 'warn' },
  applying: { label: 'Running', tone: 'warn' },
  applied: { label: 'Restored', tone: 'ok' },
  declined: { label: 'Declined', tone: 'danger' },
  withdrawn: { label: 'Withdrawn', tone: 'neutral' },
  expired: { label: 'Lapsed (7 days)', tone: 'neutral' },
};

const when = (iso: string) =>
  new Date(iso).toLocaleString('en-GB', { timeZone: 'Europe/London', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });

export function RestoreRequests() {
  const me = useMe();
  const list = useRestoreRequests();
  const leaders = byId(useLeaders().data);
  const { decide, withdraw } = useRestoreActions();
  const confirm = useConfirm();
  const isRp = hasRole(me.data, 'resident_pastor');
  const isOps = hasRole(me.data, 'operations_lead');
  const name = (id: string | null) => (id ? leaders.get(id)?.display_name ?? 'A leader' : '—');

  // Four rows, then 'Show all' (cards across the app, 4 Dec 2026).
  const b = useBoundedRows(
    // Review 61 X08: waiting requests first, so a decision is never hidden below finished ones.
    [...(list.data ?? [])].sort((a, b) => Number(b.status === 'pending') - Number(a.status === 'pending')), { noun: 'requests' });
  return (
    <Card title="Restore requests">
      <p className="type-caption" style={{ margin: 0 }}>
        A restore replaces all attendance records, so it runs only after both the Resident Pastor and the Operations Lead
        approve. Both are told when one is asked for. A request lapses after 7 days.
      </p>
      {list.isPending && <LoadingState />}
      {list.isError && <Notice tone="danger">{friendlyError(list.error)}</Notice>}
      {list.data && list.data.length === 0 && <p className="type-caption">No restore has been asked for.</p>}
      {list.data && list.data.length > 0 && (
        <DataTable
          columns={[
            { key: 'asked', label: 'Asked' },
            { key: 'rows', label: 'Records' },
            { key: 'rp', label: 'Resident Pastor' },
            { key: 'ops', label: 'Operations Lead' },
            { key: 'status', label: 'Status' },
            { key: 'act', label: '' },
          ]}
          rows={b.shown.map((r) => {
            const waiting = r.status === 'pending';
            const mine = r.requested_by === me.data?.id;
            // Mirrors the database: each approves their own part once; never the RP part of one's own request.
            const canRp = waiting && isRp && !r.rp_approved_by && !mine;
            const canOps = waiting && isOps && !r.ops_approved_by;
            return {
              id: r.id,
              asked: `${when(r.created_at)} by ${name(r.requested_by)}`,
              // Review 56 S07: approvers see what they are approving: how many and which dates.
              rows: `${r.status === 'applied' ? r.applied_count ?? r.row_count : r.row_count}${
                r.first_date && r.last_date ? ` (${r.first_date} to ${r.last_date})` : ''}`,
              rp: r.rp_approved_by ? `Approved (${name(r.rp_approved_by)})` : waiting ? 'Waiting' : '—',
              ops: r.ops_approved_by ? `Approved (${name(r.ops_approved_by)})` : waiting ? 'Waiting' : '—',
              status: <Chip tone={STATUS[r.status].tone}>{STATUS[r.status].label}</Chip>,
              act: (
                <div className="tec-row" style={{ padding: 0 }}>
                  {(canRp || canOps) && (
                    <Button
                      size="sm"
                      disabled={decide.isPending}
                      onClick={async () => {
                        if (
                          await confirm({
                            title: 'Approve this restore?',
                            message: 'Once both have approved, all current attendance records are replaced by the backup.',
                            confirmLabel: 'Approve restore',
                            tone: 'danger',
                          })
                        ) {
                          decide.mutate({ id: r.id, approve: true });
                        }
                      }}
                    >
                      Approve
                    </Button>
                  )}
                  {waiting && (isRp || isOps) && (
                    <Button size="sm" variant="quiet" disabled={decide.isPending} onClick={() => decide.mutate({ id: r.id, approve: false })}>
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
      )}
      {b.foot}
      {decide.isError && <Notice tone="danger">{friendlyError(decide.error)}</Notice>}
      {withdraw.isError && <Notice tone="danger">{friendlyError(withdraw.error)}</Notice>}
      {decide.data === 'applied' && <Notice tone="ok" title="Restored">Both approved: the backup has replaced the attendance records.</Notice>}
    </Card>
  );
}
