// -------------------------------------------------------------------------------------
// Leaders across the network (migration 74): names and roles only (Paul, 9 Dec 2026),
// never email, phone or anything else about them. Grouped by church.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { TEC } from '../../design-system';
import { PageHeader } from '../../components/PageHeader';
import { DataTable } from '../../components/DataTable';
import { LoadingState } from '../../components/LoadingState';
import { friendlyError } from '../../data/errors';
import { ROLE_LABELS } from '../../auth/useMe';
import { useNetworkLeaders } from '../../data/network';
import { useNetworkContext } from './NetworkShell';

const { Notice, TextField } = TEC;

export function NetworkLeaders() {
  const st = useNetworkContext();
  const leaders = useNetworkLeaders();
  const [typed, setTyped] = useState('');
  const t = typed.trim().toLowerCase();
  const rows = (leaders.data ?? []).filter(
    (l) => !t || l.display_name.toLowerCase().includes(t) || l.church_name.toLowerCase().includes(t),
  );

  return (
    <>
      <PageHeader eyebrow={st.network_name ?? 'Network'} title="Leaders">
        Who leads what in each church. Names and roles only.
      </PageHeader>
      <TextField id="leader-filter" label="Find a leader or church" value={typed} onChange={(e) => setTyped(e.target.value)} autoComplete="off" />
      {leaders.isPending && <LoadingState />}
      {leaders.isError && <Notice tone="danger">{friendlyError(leaders.error)}</Notice>}
      {leaders.data && (
        <DataTable
          caption="Leaders by church"
          label="Leaders"
          groupBy="group"
          columns={[
            { key: 'name', label: 'Leader' },
            { key: 'role', label: 'Role' },
            { key: 'where', label: 'Team or purpose' },
          ]}
          rows={rows.map((l) => ({
            id: `${l.user_id}-${l.role}-${l.team_name ?? ''}-${l.purpose_name ?? ''}`,
            group: l.church_name,
            name: l.display_name,
            role: ROLE_LABELS[l.role] ?? l.role,
            where: l.team_name ?? l.purpose_name ?? '–',
          }))}
        />
      )}
    </>
  );
}
