// -------------------------------------------------------------------------------------
// Leader resources (migration 63, Paul 7 Dec 2026): the library.
//   Grow          tools and resources for leaders to develop themselves and their teams.
//   Team toolkit  documents, SOPs and templates for carrying out team tasks.
//   Waiting       SOP versions waiting for the Leadership (Operations Lead, Resident Pastor).
// Readers see published resources for the whole church and for their own purpose or team;
// editors also see their drafts and retired resources. The G-Squad Coordinator keeps the
// category list at the foot of the page. RLS decides every row; this page only arranges them.
// -------------------------------------------------------------------------------------
import { useMemo, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { byId, usePurposes, useUnits } from '../../data/reference';
import { londonToday } from '../../data/serviceAttendance';
import { shortDate } from '../../data/sundays';
import {
  editableScopes,
  isResourceApprover,
  isReviewDue,
  KIND_LABELS,
  SHELF_KINDS,
  useResourceCategories,
  useResourceLibrary,
  useSaveCategory,
  useWaitingForLeadership,
  type LibraryRow,
  type ResourceKind,
  type ResourceShelf,
} from '../../data/resources';
import { OpenResource } from '../../components/ResourcesHere';
import { LoadingState } from '../../components/LoadingState';
import { Tabs, type TabItem } from '../../components/Tabs';

const { Card, Notice, Chip, Button, TextField, SelectField, Checkbox } = TEC;

type View = 'grow' | 'toolkit' | 'waiting';

export function Resources() {
  const me = useMe();
  const navigate = useNavigate();
  const library = useResourceLibrary();
  const categories = useResourceCategories();
  const units = useUnits();
  const purposes = usePurposes();
  const approver = isResourceApprover(me.data);
  const waiting = useWaitingForLeadership(approver);

  const [view, setView] = useState<View>('grow');
  const [search, setSearch] = useState('');
  const [category, setCategory] = useState('');
  const [kind, setKind] = useState('');
  const [showRetired, setShowRetired] = useState(false);

  const scopes = editableScopes(me.data, units.data ?? []);
  const sopScopes = editableScopes(me.data, units.data ?? [], 'sop');
  const canAdd = [scopes, sopScopes].some((x) => x.church || x.purposeIds.length > 0 || x.unitIds.length > 0);
  const today = londonToday();

  // The rows for this shelf after the filters (search is on title, summary and who prepared it).
  const rows = useMemo(() => {
    if (view === 'waiting') return [];
    const q = search.trim().toLowerCase();
    return (library.data ?? []).filter(
      (r) =>
        r.shelf === view &&
        (showRetired || !r.is_retired) &&
        (!category || r.category_id === category) &&
        (!kind || r.kind === kind) &&
        (!q || [r.title, r.summary, r.prepared_by].some((t) => t?.toLowerCase().includes(q))),
    );
  }, [library.data, view, search, category, kind, showRetired]);

  if (me.isPending || library.isPending) return <LoadingState variant="page" />;

  const unitsById = byId(units.data);
  const purposesById = byId(purposes.data);
  // Who a resource is for, in words.
  const forWhom = (r: LibraryRow) =>
    r.unit_id ? (unitsById.get(r.unit_id)?.name ?? 'A team') : r.purpose_id ? (purposesById.get(r.purpose_id)?.name ?? 'A purpose') : 'Whole church';

  const allResources = library.data ?? [];
  const growCount = allResources.filter((r) => r.shelf === 'grow' && !r.is_retired).length;
  const toolkitCount = allResources.filter((r) => r.shelf === 'toolkit' && !r.is_retired).length;
  const reviewDueCount = allResources.filter((r) => !r.is_retired && r.version_id && isReviewDue(r.review_due_on, today)).length;
  const waitingCount = waiting.data?.length ?? 0;

  const shelfTabs: TabItem<View>[] = [
    { id: 'grow', label: 'Grow', count: growCount },
    { id: 'toolkit', label: 'Team toolkit', count: toolkitCount },
    ...(approver ? [{ id: 'waiting' as View, label: 'Waiting', count: waitingCount }] : []),
  ];

  const switchShelf = (next: View) => {
    setView(next);
    setKind('');
  };

  return (
    <>
      <section className="bento-hero-grid" aria-label="Leader resources overview">
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">Leader resources</span>
              <h1 className="bento-hero-title">Resource library</h1>
              <p className="bento-hero-sub">
                Tools to grow as a leader and to grow your team, plus the documents, SOPs and templates your team needs.
              </p>
            </div>
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>Grow</dt>
              <dd>{growCount}</dd>
              <span>guides &amp; tools</span>
            </div>
            <div>
              <dt>Team toolkit</dt>
              <dd>{toolkitCount}</dd>
              <span>SOPs &amp; templates</span>
            </div>
            {approver ? (
              <div>
                <dt>Waiting</dt>
                <dd>{waitingCount}</dd>
                <span>for Leadership</span>
              </div>
            ) : (
              <div>
                <dt>Review due</dt>
                <dd>{reviewDueCount}</dd>
                <span>to check</span>
              </div>
            )}
          </dl>

          <div className="bento-hero-actions">
            {canAdd && (
              <Button type="button" icon="plus" variant="lime" size="sm" onClick={() => navigate('/resources/new')}>
                Add a resource
              </Button>
            )}
            <Link to="/sundays" className="bento-hero-ghost">
              Sunday Operations
            </Link>
            <Link to="/rota" className="bento-hero-ghost">
              Rota
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <Card title="Browse & filter">
            <div className="bento-control-group">
              <span className="bento-control-label">Shelf</span>
              <Tabs label="Shelf" items={shelfTabs} value={view} onChange={switchShelf} idPrefix="res-shelf" />
            </div>
            {view === 'waiting' ? (
              <p className="type-caption" style={{ margin: 0 }}>
                SOP versions submitted by Purpose Heads waiting for a Leadership decision.
              </p>
            ) : (
              <div className="bento-filter-grid">
                <TextField id="res-search" label="Search" value={search} maxLength={100} onChange={(e) => setSearch(e.target.value)} />
                <SelectField
                  id="res-category"
                  label="Category"
                  value={category}
                  onChange={(e) => setCategory(e.target.value)}
                  options={[{ value: '', label: 'All categories' }, ...(categories.data ?? []).map((c) => ({ value: c.id, label: c.name }))]}
                />
                <SelectField
                  id="res-kind"
                  label="Kind"
                  value={kind}
                  onChange={(e) => setKind(e.target.value)}
                  options={[{ value: '', label: 'All kinds' }, ...SHELF_KINDS[view as ResourceShelf].map((k) => ({ value: k, label: KIND_LABELS[k] }))]}
                />
                {canAdd && (
                  <div className="bento-filter-check">
                    <Checkbox label="Show retired" checked={showRetired} onChange={(e) => setShowRetired(e.target.checked)} />
                  </div>
                )}
              </div>
            )}
          </Card>
        </div>
      </section>

      {library.isError && <Notice tone="danger">{friendlyError(library.error)}</Notice>}

      {view === 'waiting' ? (
        <WaitingList rows={waiting.data ?? []} error={waiting.error} />
      ) : (
        <>
          {rows.length === 0 ? (
            <Card title={view === 'grow' ? 'Grow' : 'Team toolkit'}>
              <p style={{ margin: 0 }}>
                {view === 'grow' ? 'No resources for growing yet.' : 'No team toolkit resources yet.'}
                {canAdd ? ' Add one with "Add a resource".' : ''}
              </p>
            </Card>
          ) : (
            <Card title={`${view === 'grow' ? 'Grow' : 'Team toolkit'} (${rows.length})`}>
              <div className="app-table-scroll">
                <DataTable
                  caption={view === 'grow' ? 'Grow' : 'Team toolkit'}
                  columns={[
                    { key: 'title', label: 'Resource' },
                    { key: 'kind', label: 'Kind' },
                    { key: 'category', label: 'Category' },
                    { key: 'for', label: 'For' },
                    { key: 'state', label: 'State' },
                    { key: 'open', label: 'Open' },
                  ]}
                  rows={rows.map((r) => ({
                    id: r.id ?? undefined,
                    title: (
                      <span>
                        <Link to={`/resources/${r.id}`}>{r.title}</Link>
                        {r.summary && (
                          <>
                            <br />
                            <span className="type-caption">{r.summary.length > 140 ? `${r.summary.slice(0, 140)}…` : r.summary}</span>
                          </>
                        )}
                      </span>
                    ),
                    kind: KIND_LABELS[r.kind as ResourceKind],
                    category: r.category_name,
                    for: forWhom(r),
                    state: <ResourceState r={r} today={today} />,
                    open: r.version_id ? <OpenResource link={r.link_url} filePath={r.file_path} fileName={r.file_name} /> : '',
                  }))}
                />
              </div>
            </Card>
          )}
        </>
      )}

      {hasRole(me.data, 'gsquad_coordinator') && me.data && <CategoriesCard churchId={me.data.churchId} />}
    </>
  );
}

// Chips for a row: not yet published (editors only see these), retired, or review due.
function ResourceState({ r, today }: { r: LibraryRow; today: string }) {
  if (r.is_retired) return <Chip tone="neutral">Retired</Chip>;
  if (!r.version_id) return <Chip tone="warn">Not published yet</Chip>;
  if (isReviewDue(r.review_due_on, today)) return <Chip tone="danger">Review due</Chip>;
  return <Chip tone="ok">{`v${r.version_no}`}</Chip>;
}

// SOP versions waiting for the Leadership, oldest first. The decision is recorded on the
// resource's own page, where the version can be opened first.
function WaitingList({ rows, error }: { rows: NonNullable<ReturnType<typeof useWaitingForLeadership>['data']>; error: unknown }) {
  const navigate = useNavigate();
  if (error) return <Notice tone="danger">{friendlyError(error)}</Notice>;
  if (rows.length === 0) {
    return (
      <Card>
        <p style={{ margin: 0 }}>Nothing is waiting for the Leadership.</p>
      </Card>
    );
  }
  return (
    <>
      <Notice tone="info">
        SOPs come from the Purpose Heads. Once the Leadership has reviewed one, record its decision here: open the SOP, then accept it (it is then filed for every leader it is for) or send it back with a note. You cannot record a decision on a version you wrote, changed or submitted.
      </Notice>
      {rows.map((w) => (
        <Card key={w.id} title={w.resources?.title ?? 'SOP'}>
          <p style={{ margin: 0 }}>
            Version {w.version_no}
            {w.resources?.prepared_by ? `, prepared by ${w.resources.prepared_by}` : ''}
            {w.submitted_at ? `, submitted ${shortDate(w.submitted_at.slice(0, 10))}` : ''}
          </p>
          {w.change_note && <p style={{ margin: 0, whiteSpace: 'pre-wrap' }}>{w.change_note}</p>}
          <div className="tec-row" style={{ padding: 0 }}>
            <Button type="button" size="sm" variant="secondary" onClick={() => navigate(`/resources/${w.resource_id}`)}>
              Open and decide
            </Button>
          </div>
        </Card>
      ))}
    </>
  );
}

// The G-Squad Coordinator's category list: add, rename, reorder, stop offering.
function CategoriesCard({ churchId }: { churchId: string }) {
  const categories = useResourceCategories();
  const save = useSaveCategory();
  const [name, setName] = useState('');
  const list = categories.data ?? [];
  return (
    <Card title="Categories">
      <p className="type-caption" style={{ margin: 0 }}>
        The categories leaders choose from. A category no longer offered stays on the resources already in it.
      </p>
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      {list.map((c) => (
        <div key={c.id} className="tec-row" style={{ padding: 0, alignItems: 'center' }}>
          <span style={{ flex: 1 }}>{c.name}</span>
          {!c.is_active && <Chip tone="neutral">Not offered</Chip>}
          <Button
            type="button"
            size="sm"
            variant="quiet"
            disabled={save.isPending}
            onClick={() => save.mutate({ id: c.id, church_id: churchId, name: c.name, position: c.position, is_active: !c.is_active })}
          >
            {c.is_active ? 'Stop offering' : 'Offer again'}
          </Button>
        </div>
      ))}
      <form
        className="app-inline-form"
        onSubmit={(e) => {
          e.preventDefault();
          if (!name.trim()) return;
          const position = Math.min(999, (list.reduce((m, c) => Math.max(m, c.position), 0) || 0) + 10);
          save.mutate({ church_id: churchId, name, position, is_active: true }, { onSuccess: () => setName('') });
        }}
      >
        <TextField id="res-cat-new" label="New category" value={name} maxLength={60} onChange={(e) => setName(e.target.value)} />
        <Button type="submit" size="sm" icon="plus" disabled={save.isPending || !name.trim()}>
          Add
        </Button>
      </form>
    </Card>
  );
}
