// -------------------------------------------------------------------------------------
// G-Squad Members (Bento Command layout): asymmetric hero with circular active-ratio
// ring, member counts and primary actions beside a Bento Search & Filter control deck
// (instant search, status pills, group-by pills), followed by the paginated directory.
// Row-level security in Postgres decides which members this leader may see.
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
import { Tabs, type TabItem } from '../../components/Tabs';

const { Card, TextField, Chip, Notice } = TEC;

const STATUS_CHIP = {
  active: <Chip tone="ok">Active</Chip>,
  paused: <Chip tone="warn">Paused</Chip>,
  left: <Chip tone="neutral">Left</Chip>,
} as const;

const STATUS_ORDER = { active: 0, paused: 1, left: 2 } as const;
const STATUS_GROUP = { active: 'Active', paused: 'Paused', left: 'Left' } as const;

type StatusFilter = 'all' | 'active' | 'paused' | 'left';
type GroupMode = 'none' | 'team' | 'status';

const GROUP_TABS: readonly TabItem<GroupMode>[] = [
  { id: 'none', label: 'No grouping' },
  { id: 'team', label: 'By team' },
  { id: 'status', label: 'By status' },
];

const memberInitials = (first: string, surname: string) =>
  `${first.trim().charAt(0)}${surname.trim().charAt(0)}`.toUpperCase() || '?';

export function Members() {
  const me = useMe();
  const people = usePeople();
  const memberships = useMemberships();
  const unitMap = byId(useUnits().data);
  const roleMap = byId(useChurchRoles().data);
  const [query, setQuery] = useState('');
  const [statusFilter, setStatusFilter] = useState<StatusFilter>('all');
  const [groupBy, setGroupBy] = useState<GroupMode>('none');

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

  const allPeople = people.data ?? [];
  const activeCount = allPeople.filter((p) => p.status === 'active').length;
  const pausedCount = allPeople.filter((p) => p.status === 'paused').length;
  const leftCount = allPeople.filter((p) => p.status === 'left').length;
  const activePct = allPeople.length > 0 ? Math.round((activeCount / allPeople.length) * 100) : 0;

  // Search by name, email, area or unit, ignoring case, combined with status filter.
  const q = query.trim().toLowerCase();
  const shown = allPeople.filter((p) => {
    if (statusFilter !== 'all' && p.status !== statusFilter) return false;
    if (!q) return true;
    return [fullName(p), p.other_names, p.email, p.area, ...(unitsByPerson.get(p.id) ?? [])]
      .filter(Boolean)
      .some((s) => s!.toLowerCase().includes(q));
  });

  const statusTabs: TabItem<StatusFilter>[] = [
    { id: 'all', label: 'All', count: allPeople.length },
    { id: 'active', label: 'Active', count: activeCount },
    { id: 'paused', label: 'Paused', count: pausedCount },
    { id: 'left', label: 'Left', count: leftCount },
  ];

  // The rows to show, with a group name when grouping.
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
      return out.sort((a, b) => (a.group === 'No unit' ? 1 : 0) - (b.group === 'No unit' ? 1 : 0) || a.group.localeCompare(b.group));
    }
    return shown.map((p) => ({ p, key: p.id, group: '' }));
  })();

  const r = 36;
  const circ = 2 * Math.PI * r;
  const offset = circ - (activePct / 100) * circ;

  return (
    <>
      <section className="bento-hero-grid" aria-label="G-Squad members overview">
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">People and Teams</span>
              <h1 className="bento-hero-title">G-Squad members</h1>
              <p className="bento-hero-sub">
                Everyone in your scope, with their units, team roles and quick contact.
              </p>
            </div>
            <div className="bento-ring" role="img" aria-label={`${activePct}% Active`}>
              <svg viewBox="0 0 88 88" width={88} height={88} aria-hidden="true">
                <circle className="bento-ring-track" cx="44" cy="44" r={r} />
                <circle
                  className="bento-ring-fill"
                  cx="44"
                  cy="44"
                  r={r}
                  strokeDasharray={circ}
                  strokeDashoffset={offset}
                />
              </svg>
              <div className="bento-ring-center">
                <strong className="bento-ring-pct">{activePct}%</strong>
                <span className="bento-ring-lbl">Active</span>
              </div>
            </div>
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>Visible</dt>
              <dd>{people.data ? allPeople.length : '–'}</dd>
              <span>in your scope</span>
            </div>
            <div>
              <dt>Active</dt>
              <dd>{people.data ? activeCount : '–'}</dd>
              <span>serving now</span>
            </div>
            <div>
              <dt>Paused / Left</dt>
              <dd>{people.data ? pausedCount + leftCount : '–'}</dd>
              <span>{pausedCount} paused</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            {canAdd && (
              <Link to="/members/new" className="tec-btn tec-btn-lime tec-btn-sm">
                + Add a member
              </Link>
            )}
            {canAdd && canUpload && (
              <Link to="/members/import" className="bento-hero-ghost">
                Upload members
              </Link>
            )}
            <Link to="/my-unit" className="bento-hero-ghost">
              My Unit
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <Card title="Find & organise">
            <TextField
              id="member-search"
              label="Search"
              hint="name, email, area or unit"
              type="search"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
            />
            <div className="bento-control-group">
              <span className="bento-control-label">Status</span>
              <Tabs
                label="Filter by status"
                items={statusTabs}
                value={statusFilter}
                onChange={setStatusFilter}
                idPrefix="member-status"
              />
            </div>
            <div className="bento-control-group">
              <span className="bento-control-label">Group list</span>
              <Tabs
                label="Group members"
                items={GROUP_TABS}
                value={groupBy}
                onChange={setGroupBy}
                idPrefix="member-group"
              />
            </div>
          </Card>
        </div>
      </section>

      <Card
        title={`Directory (${shown.length})`}
        action={
          (q || statusFilter !== 'all') ? (
            <button
              type="button"
              className="app-link-button"
              onClick={() => {
                setQuery('');
                setStatusFilter('all');
              }}
            >
              Clear filters
            </button>
          ) : undefined
        }
      >
        {people.isPending && <LoadingState variant="table" />}
        {people.error && <Notice tone="danger">{friendlyError(people.error)}</Notice>}
        {people.data && shown.length === 0 && (
          <div className="app-empty">
            <p className="app-empty-title">{q || statusFilter !== 'all' ? 'No matching members' : 'No members yet'}</p>
            <p className="app-empty-body">
              {q || statusFilter !== 'all' ? 'Try clearing filters or searching a different name, area or unit.' : 'Add the first member to get started.'}
            </p>
          </div>
        )}
        {shown.length > 0 && (
          <DataTable
            columns={[
              { key: 'name', label: 'Name' },
              { key: 'units', label: 'Units and roles' },
              { key: 'area', label: 'Area' },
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
