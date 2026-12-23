// -------------------------------------------------------------------------------------
// Network log (migration 65): the network's own audit trail, readable by the Network Admin
// and the Network Pastor only (RLS). Shows the last 200 entries in plain words.
// -------------------------------------------------------------------------------------
import { TEC } from '../../design-system';
import { PageHeader } from '../../components/PageHeader';
import { DataTable } from '../../components/DataTable';
import { LoadingState } from '../../components/LoadingState';
import { friendlyError } from '../../data/errors';
import { logActionLabel, useNetworkLog, useNetworkTeam } from '../../data/network';
import { useNetworkContext } from './NetworkShell';

const { Notice } = TEC;

// A short, safe summary of the entry's detail: only plain values, never nested objects.
function detailText(d: Record<string, unknown>): string {
  return Object.entries(d ?? {})
    .filter(([, v]) => ['string', 'number', 'boolean'].includes(typeof v))
    .map(([k, v]) => `${k.replace(/_/g, ' ')}: ${String(v)}`)
    .join(', ');
}

export function NetworkLog() {
  const st = useNetworkContext();
  const log = useNetworkLog();
  const team = useNetworkTeam();
  const names = new Map((team.data ?? []).map((m) => [m.id, m.display_name]));

  return (
    <>
      <PageHeader eyebrow={st.network_name ?? 'Network'} title="Log">
        Everything done at network level, newest first.
      </PageHeader>
      {log.isPending && <LoadingState />}
      {log.isError && <Notice tone="danger">{friendlyError(log.error)}</Notice>}
      {log.data && (
        <DataTable
          caption="Network log"
          label="Entries"
          columns={[
            { key: 'when', label: 'When' },
            { key: 'who', label: 'Who' },
            { key: 'what', label: 'What' },
            { key: 'detail', label: 'Detail' },
          ]}
          rows={log.data.map((r) => ({
            id: String(r.id),
            when: new Date(r.at).toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Europe/London' }),
            who: r.actor_id ? (names.get(r.actor_id) ?? 'Church leader') : 'System',
            what: logActionLabel(r.action),
            detail: detailText(r.detail) || '–',
          }))}
        />
      )}
    </>
  );
}
