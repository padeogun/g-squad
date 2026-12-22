// -------------------------------------------------------------------------------------
// G-Squad Members: everyone this leader may see (row-level security decides: a Unit Lead
// sees their own unit's members), with their units and team roles, and a search box.
// 17 Dec 2026 (Paul: "lists shouldn't just run endlessly ... group where efficient"): the
// table pages itself (DataTable) and can be grouped by team or by status. Grouped by team,
// someone in two teams is listed under each, since that is how a Team Lead reads the list.
// -------------------------------------------------------------------------------------
import { useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { byId, useChurchRoles, useUnits } from '../../data/reference';
import { fullName, useMemberships, usePeople } from '../../data/people';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';
import { PageHeader } from '../../components/PageHeader';

const { Card, TextField, SelectField, Chip, Notice, StatTile } = TEC;

const STATUS_CHIP = {
  active: <Chip tone="ok">Active</Chip>,
  paused: <Chip tone="warn">Paused</Chip>,
  left: <Chip tone="neutral">Left</Chip>,
} as const;

// Status groups in the order a leader works through them.
const STATUS_ORDER = { active: 0, paused: 1, left: 2 } as const;
const STATUS_GROUP = { active: 'Active', paused: 'Paused', left: 'Left' } as const;

const memberInitials = (first: string, surname: string) =>
  `${first.trim().charAt(0)}${surname.trim().charAt(0)}`.toUpperCase() || '?';

export function Members() {
  const me = useMe();
  const people = usePeople();
  const memberships = useMemberships();
  const unitMap = byId(useUnits().data);
  const roleMap = byId(useChurchRoles().data);
  const [query, setQuery] = useState('');
  const [groupBy, setGroupBy] = useState<'none' | 'team' | 'status'>('none');
  // Team Leads, the Operations Lead and the G-Squad Coordinator add members one at a time
  // (people_insert policy, migration 23). Uploading a spreadsheet is the G-Squad Coordinator's
  // alone (migration 60; public.import_members refuses everyone else).
  const canAdd = hasRole(me.data, 'unit_lead', 'operations_lead', 'gsquad_coordinator');
  const canUpload = hasRole(me.data, 'gsquad_coordinator');

  // Each person's live memberships, as "Production · Camera (lead)" labels.
  const unitsByPerson = useMemo(() => {
    const m = new Map<string, string[]>();
    for (const ms of memberships.data ?? []) {
      const label =
        (unitMap.get(ms.unit_id)?.name ?? 'Unit') +
        (ms.church_role_id ? ` · ${roleMap.get(ms.church_role_id)?.name ?? ''}` : '') +
        (ms.is_team_leader ? ' (lead)' : '') +
        (ms.status === 'pending_approval' ? ' – awaiting approval' : '');
      m.set(ms.person_id, [...(m.get(ms.person_id) ?? []), label]);
    }
    return m;
  }, [memberships.data, unitMap, roleMap]);

  // Search by name, email, area or unit, ignoring case.
  const q = query.trim().toLowerCase();
  const shown = (people.data ?? []).filter((p) =>
    !q
      ? true
      : [fullName(p), p.other_names, p.email, p.area, ...(unitsByPerson.get(p.id) ?? [])]
          .filter(Boolean)
          .some((s) => s!.toLowerCase().includes(q)),
  );
  const active = (people.data ?? []).filter((p) => p.status === 'active').length;

  // The rows to show, with a group name when grouping. Sorted by group, then as before (the
  // database's name order), so each group is one run of rows under its heading.
  const grouped = (() => {
    if (groupBy === 'status')
      return [...shown]
        .sort((a, b) => STATUS_ORDER[a.status] - STATUS_ORDER[b.status])
        .map((p) => ({ p, key: p.id, group: STATUS_GROUP[p.status] }));
    if (groupBy === 'team') {
      const out: { p: (typeof shown)[number]; key: string; group: string }[] = [];
      for (const p of shown) {
        const teams = [...new Set((memberships.data ?? []).filter((m) => m.person_id === p.id && m.status !== 'ended').map((m) => m.unit_id))];
        if (teams.length === 0) out.push({ p, key: `${p.id}:none`, group: 'No unit' });
        for (const t of teams) out.push({ p, key: `${p.id}:${t}`, group: unitMap.get(t)?.name ?? 'Unit' });
      }
      // "No unit" goes last; teams in alphabetical order. The sort is stable, so names keep their order.
      return out.sort((a, b) => (a.group === 'No unit' ? 1 : 0) - (b.group === 'No unit' ? 1 : 0) || a.group.localeCompare(b.group));
    }
    return shown.map((p) => ({ p, key: p.id, group: '' }));
  })();

  return (
    <>
      <PageHeader
        eyebrow="People and Teams"
        title="G-Squad members"
        actions={
          canAdd ? (
            <>
              {canUpload && (
                <Link to="/members/import" className="tec-btn tec-btn-secondary tec-btn-sm">
                  Upload members
                </Link>
              )}
              <Link to="/members/new" className="tec-btn tec-btn-primary tec-btn-sm">
                Add a member
              </Link>
            </>
          ) : undefined
        }
      />
      <div className="tec-stats">
        <StatTile label="Members you can see" value={people.data?.length ?? '–'} />
        <StatTile label="Active" value={people.data ? active : '–'} tone="brand" />
      </div>

      <Card title="Members">
        <div className="app-filter-bar">
          <TextField
            id="member-search"
            label="Search"
            hint="name, email, area or unit"
            type="search"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
          <SelectField
            id="member-group"
            label="Group by"
            options={[
              { value: 'none', label: 'No grouping' },
              { value: 'team', label: 'Team' },
              { value: 'status', label: 'Status' },
            ]}
            value={groupBy}
            onChange={(e) => setGroupBy(e.target.value as typeof groupBy)}
          />
        </div>
        {people.isPending && <LoadingState variant="table" />}
        {people.error && <Notice tone="danger">{friendlyError(people.error)}</Notice>}
        {people.data && shown.length === 0 && (
          <div className="app-empty">
            <p className="app-empty-title">{q ? 'No matching members' : 'No members yet'}</p>
            <p className="app-empty-body">
              {q ? 'Try a different name, email, area or unit.' : 'Add the first member to get started.'}
            </p>
          </div>
        )}
        {shown.length > 0 && (
          <DataTable
            columns={[
              { key: 'name', label: 'Name' },
              { key: 'units', label: 'Units and roles' },
              { key: 'area', label: 'Area' },
              // The first phone number, for a quick call (up to 3 are on the member's page).
              { key: 'phone', label: 'Phone' },
              { key: 'status', label: 'Status' },
              { key: 'open', label: '' },
            ]}
            label="Members"
            groupBy={groupBy === 'none' ? undefined : 'group'}
            rows={grouped.map(({ p, key, group }) => ({
              id: key,
              group,
              name: (
                <span className="app-member-who">
                  <span
                    className={`app-member-avatar${p.status !== 'active' ? ' is-muted' : ''}`}
                    aria-hidden="true"
                  >
                    {memberInitials(p.first_name, p.surname)}
                  </span>
                  <Link to={`/members/${p.id}`} className="app-row-link">
                    {fullName(p)}
                  </Link>
                </span>
              ),
              units: (unitsByPerson.get(p.id) ?? []).join(', ') || <span className="type-caption">No unit</span>,
              area: p.area ?? '',
              phone: p.phones?.[0] ? <a href={`tel:${p.phones[0].replace(/[^+0-9]/g, '')}`}>{p.phones[0]}</a> : '',
              status: STATUS_CHIP[p.status],
              open: (
                <Link to={`/members/${p.id}`} className="app-open-link">
                  Open →
                </Link>
              ),
            }))}
          />
        )}
      </Card>
    </>
  );
}
