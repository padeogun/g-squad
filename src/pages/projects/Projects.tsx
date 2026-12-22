// -------------------------------------------------------------------------------------
// Projects and events (Bento Command layout): asymmetric hero with live project/approval/
// input counters and direct actions, paired beside action cards (inputs requested from you
// and approvals waiting for your decision), followed by a tabbed Projects directory.
// Anyone who may create projects sees "New project"; Postgres RLS decides who may create which.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { byId, useLeaders, useUnits } from '../../data/reference';
import { formatWhenShort, isoToLondon, isPastProject, PROJECT_CREATORS, STATUS_LABEL, STATUS_TONE, useMyInputs, useProjects, useProjectTypes, type Project } from '../../data/projects';
import { shortDate } from '../../data/sundays';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';
import { useBoundedRows } from '../../components/useBoundedRows';
import { Tabs, type TabItem } from '../../components/Tabs';

const { Card, Notice, Chip, Icon, StatTile } = TEC;

type ProjectFilter = 'coming' | 'mine' | 'past' | 'all';

export function Projects() {
  const me = useMe();
  const projects = useProjects();
  const units = useUnits();
  const types = useProjectTypes();
  const leaders = useLeaders();
  const mine = useMyInputs(me.data?.id);
  const [show, setShow] = useState<ProjectFilter>('coming');
  // Today in London, whatever the device's time zone (project dates are London dates).
  const [today] = useState(() => isoToLondon(new Date().toISOString()).date);

  const unitMap = byId(units.data);
  const typeMap = byId(types.data);
  const leaderMap = byId(leaders.data);
  const projectMap = byId(projects.data);

  // Waiting for my decision: submitted church projects for the Operations Lead; submitted unit
  // projects in a purpose I head. (A courtesy list; the database checks the approval itself.)
  const myPurposes = (me.data?.roles ?? []).filter((r) => r.role === 'purpose_head').map((r) => r.purpose_id);
  const isOps = hasRole(me.data, 'operations_lead');
  const isRp = hasRole(me.data, 'resident_pastor');
  const allProjects = projects.data ?? [];
  const awaiting = allProjects.filter(
    (p) =>
      p.status === 'submitted' &&
      (p.is_goal
        ? isRp
        : (p.level === 'church' && isOps) || (p.level === 'unit' && myPurposes.includes(unitMap.get(p.unit_id ?? '')?.purpose_id ?? null))),
  );

  const isPast = (p: Project) => isPastProject(p, today);
  const comingCount = allProjects.filter((p) => !isPast(p)).length;
  const mineCount = allProjects.filter((p) => p.owner_user_id === me.data?.id).length;
  const pastCount = allProjects.filter((p) => isPast(p)).length;
  const approvedCount = allProjects.filter((p) => !isPast(p) && (p.status === 'approved' || p.status === 'in_progress')).length;
  const draftCount = allProjects.filter((p) => p.status === 'draft').length;

  const list = allProjects.filter((p) =>
    show === 'coming' ? !isPast(p)
    : show === 'mine' ? p.owner_user_id === me.data?.id
    : show === 'past' ? isPast(p)
    : true,
  );
  const ordered = show === 'past' ? [...list].reverse() : list;

  const filterTabs: TabItem<ProjectFilter>[] = [
    { id: 'coming', label: 'Coming up', count: comingCount },
    { id: 'mine', label: 'Mine', count: mineCount },
    { id: 'past', label: 'Past & done', count: pastCount },
    { id: 'all', label: 'All', count: allProjects.length },
  ];

  const table = (rows: Project[]) => (
    <DataTable
      columns={[
        { key: 'name', label: 'Project' },
        { key: 'when', label: 'When' },
        { key: 'level', label: 'For' },
        { key: 'owner', label: 'Owner' },
        { key: 'status', label: 'Status' },
      ]}
      rows={rows.map((p) => ({
        id: p.id,
        name: (
          <span>
            <Link to={`/projects/${p.id}`} className="app-row-link">{p.name}</Link>
            {p.type_id && <span className="type-caption"> · {typeMap.get(p.type_id)?.name}</span>}
          </span>
        ),
        when: formatWhenShort(p.starts_at, p.ends_at),
        level: p.level === 'church' ? 'Whole church' : unitMap.get(p.unit_id ?? '')?.name ?? 'A unit',
        owner: leaderMap.get(p.owner_user_id)?.display_name ?? '–',
        status: <Chip tone={STATUS_TONE[p.status]}>{STATUS_LABEL[p.status]}</Chip>,
      }))}
    />
  );

  // Four rows, then 'Show all' (cards across the app, 4 Dec 2026).
  const bMine = useBoundedRows(mine.data ?? []);
  const myInputsCount = mine.data?.length ?? 0;
  const overdueInputsCount = (mine.data ?? []).filter((i) => i.display_status === 'overdue').length;
  const hasActionCards = myInputsCount > 0 || awaiting.length > 0;

  return (
    <>
      <section className="bento-hero-grid" aria-label="Projects and events overview">
        <div className="bento-hero-card">
          <div className="bento-hero-copy">
            <span className="bento-hero-eyebrow">Sundays and events</span>
            <h1 className="bento-hero-title">Projects and events</h1>
            <p className="bento-hero-sub">
              Events and projects that need volunteers, from draft to approved and done. Sunday services live under Sunday Operations.
            </p>
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>Coming up</dt>
              <dd>{projects.data ? comingCount : '–'}</dd>
              <span>{approvedCount} approved</span>
            </div>
            <div>
              <dt>To decide</dt>
              <dd>{projects.data ? awaiting.length : '–'}</dd>
              <span>awaiting you</span>
            </div>
            <div>
              <dt>Your inputs</dt>
              <dd>{mine.data ? myInputsCount : '–'}</dd>
              <span>{overdueInputsCount ? `${overdueInputsCount} overdue` : 'on track'}</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            {hasRole(me.data, ...PROJECT_CREATORS) && (
              <Link to="/projects/new" className="tec-btn tec-btn-lime tec-btn-sm">
                + New project
              </Link>
            )}
            <Link to="/year-plan" className="bento-hero-ghost">
              Year plan
            </Link>
            <Link to="/calendar" className="bento-hero-ghost">
              Calendar
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          {myInputsCount > 0 && (
            <Card title="Requested from you" action={overdueInputsCount ? <Chip tone="danger">{`${overdueInputsCount} overdue`}</Chip> : undefined}>
              <ul className="app-candidates">
                {bMine.shown.map((i) => (
                  <li key={i.id!}>
                    <span>
                      <Link to={`/projects/${i.project_id}#inputs`} className="app-row-link">{i.title}</Link>
                      <span className="type-caption"> · {projectMap.get(i.project_id!)?.name ?? 'a project'}, due {shortDate(i.due_on!)}</span>
                    </span>
                    {i.display_status === 'overdue' ? <Chip tone="danger">Overdue</Chip> : <Chip tone="neutral">Requested</Chip>}
                  </li>
                ))}
              </ul>
              {bMine.foot}
            </Card>
          )}

          {awaiting.length > 0 && (
            <Card title="Waiting for your decision" action={<Chip tone="warn">{`${awaiting.length} waiting`}</Chip>}>
              {table(awaiting)}
            </Card>
          )}

          {!hasActionCards && (
            <>
              <div className="bento-signals">
                <StatTile label="Approved" value={projects.data ? approvedCount : '–'} note="upcoming & in progress" />
                <StatTile label="Drafts" value={projects.data ? draftCount : '–'} note="being planned" />
                <StatTile label="Mine" value={projects.data ? mineCount : '–'} note="owned by you" />
              </div>
              <div className="app-allclear" role="status">
                <span className="app-allclear-icon"><Icon name="check" /></span>
                <strong>All caught up</strong>
                <span className="type-caption">No project approvals or requested inputs waiting on you right now.</span>
              </div>
            </>
          )}
        </div>
      </section>

      <Card
        title="Projects"
        action={
          <Tabs
            label="Filter projects"
            items={filterTabs}
            value={show}
            onChange={setShow}
            idPrefix="projects-filter"
          />
        }
      >
        <div role="tabpanel" id={`projects-filter-panel-${show}`} aria-labelledby={`projects-filter-tab-${show}`}>
          {projects.isPending && <LoadingState variant="table" />}
          {projects.error && <Notice tone="danger">{friendlyError(projects.error)}</Notice>}
          {projects.data && ordered.length === 0 && (
            <div className="app-empty">
              <p className="app-empty-title">No projects to show</p>
              <p className="app-empty-body">Try switching tabs or start a new project.</p>
            </div>
          )}
          {ordered.length > 0 && table(ordered)}
        </div>
      </Card>
    </>
  );
}
