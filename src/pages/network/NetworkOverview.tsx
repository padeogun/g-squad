// -------------------------------------------------------------------------------------
// Network overview (migration 74): each church in the network, whether it has a Resident
// Pastor (and who is interim if not), and what is waiting for the network.
// -------------------------------------------------------------------------------------
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { PageHeader } from '../../components/PageHeader';
import { DataTable } from '../../components/DataTable';
import { LoadingState } from '../../components/LoadingState';
import { friendlyError } from '../../data/errors';
import {
  hasNetworkRole,
  useChurchCover,
  useFirstPastorRequests,
  useWaitingDecisions,
} from '../../data/network';
import { useNetworkContext } from './NetworkShell';

const { Notice, StatTile, Chip } = TEC;

export function NetworkOverview() {
  const st = useNetworkContext();
  const isPastor = hasNetworkRole(st, 'network_pastor');
  const seesRequests = hasNetworkRole(st, 'network_admin', 'network_pastor');
  const cover = useChurchCover();
  const decisions = useWaitingDecisions(isPastor);
  const requests = useFirstPastorRequests(seesRequests);

  const churches = cover.data ?? [];
  const withoutPastor = churches.filter((c) => !c.has_resident_pastor).length;
  const openRequests = (requests.data ?? []).filter((r) => r.status === 'waiting' || r.status === 'approved').length;

  return (
    <>
      <PageHeader eyebrow={st.network_name ?? 'Network'} title="Overview">
        Every church in the network at a glance. Network pages show leaders&apos; names and counts, never members&apos;
        details.
      </PageHeader>

      <div className="tec-stats">
        <StatTile label="Churches" value={cover.isPending ? '…' : churches.length} />
        <StatTile
          label="Without a Resident Pastor"
          value={cover.isPending ? '…' : withoutPastor}
          tone={withoutPastor > 0 ? 'danger' : 'default'}
        />
        {isPastor && <StatTile label="Decisions waiting for you" value={decisions.isPending ? '…' : (decisions.data ?? []).length} />}
        {seesRequests && <StatTile label="First Resident Pastor requests open" value={requests.isPending ? '…' : openRequests} />}
      </div>

      {cover.isPending && <LoadingState />}
      {cover.isError && <Notice tone="danger">{friendlyError(cover.error)}</Notice>}
      {cover.data && (
        <DataTable
          caption="Churches"
          columns={[
            { key: 'church', label: 'Church' },
            { key: 'pastor', label: 'Resident Pastor' },
            { key: 'interim', label: 'Interim' },
          ]}
          rows={churches.map((c) => ({
            id: c.church_id,
            church: c.church_name,
            pastor: c.has_resident_pastor ? <Chip tone="ok">In post</Chip> : <Chip tone="danger">None</Chip>,
            interim: c.has_resident_pastor ? '–' : (c.interim_name ?? 'No Operations Lead'),
          }))}
        />
      )}
      {isPastor && (decisions.data ?? []).length > 0 && (
        <Notice tone="warn" title="Waiting for the Network Pastor">
          {(decisions.data ?? []).length} decision(s) wait in churches without a Resident Pastor.{' '}
          <Link to="/network/decisions">See them</Link>.
        </Notice>
      )}
    </>
  );
}
