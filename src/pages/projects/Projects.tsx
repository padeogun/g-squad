// -------------------------------------------------------------------------------------
// Projects and events: every project and event in the church (Sunday services are under
// Sunday Operations), soonest first. At the top: inputs asked of this leader, and projects
// waiting for their decision (the Operations Lead for church projects, a Purpose Head for
// units in their purpose). Anyone who may create projects sees "New project"; the database
// decides who may create which (projects_insert, migration 7).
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
import { PageHeader } from '../../components/PageHeader';

const { Card, Notice, Chip, SelectField } = TEC;

export function Projects() {
  const me = useMe();
  const projects = useProjects();
  const units = useUnits();
  const types = useProjectTypes();
  const leaders = useLeaders();
  const mine = useMyInputs(me.data?.id);
  const [show, setShow] = useState('coming');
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
  const awaiting = (projects.data ?? []).filter(
    (p) =>
      p.status === 'submitted' &&
      // Migration 37: goal-based projects wait for the Resident Pastor (see also the Year plan).
      (p.is_goal
        ? isRp
        : (p.level === 'church' && isOps) || (p.level === 'unit' && myPurposes.includes(unitMap.get(p.unit_id ?? '')?.purpose_id ?? null))),
  );

  const isPast = (p: Project) => isPastProject(p, today);
  const list = (projects.data ?? []).filter((p) =>
    show === 'coming' ? !isPast(p)
    : show === 'mine' ? p.owner_user_id === me.data?.id
    : show === 'past' ? isPast(p)
    : true,
  );
  const ordered = show === 'past' ? [...list].reverse() : list;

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
        // Short form: the long one wrapped over a dozen lines on phones (8 Dec 2026).
        when: formatWhenShort(p.starts_at, p.ends_at),
        level: p.level === 'church' ? 'Whole church' : unitMap.get(p.unit_id ?? '')?.name ?? 'A unit',
        owner: leaderMap.get(p.owner_user_id)?.display_name ?? '–',
        status: <Chip tone={STATUS_TONE[p.status]}>{STATUS_LABEL[p.status]}</Chip>,
      }))}
    />
  );

  // Four rows, then 'Show all' (cards across the app, 4 Dec 2026).
  const bMine = useBoundedRows(mine.data ?? []);
  return (
    <>
      <PageHeader
        eyebrow="Sundays and events"
        title="Projects and events"
        actions={
          hasRole(me.data, ...PROJECT_CREATORS) ? (
            <Link to="/projects/new" className="tec-btn tec-btn-primary tec-btn-sm">
              New project
            </Link>
          ) : undefined
        }
      >
        Events and projects that need volunteers, from draft to approved and done. Sunday services are under Sunday
        Operations.
      </PageHeader>

      {mine.data && mine.data.length > 0 && (
        <Card title="Requested from you">
          <ul className="app-candidates">
            {bMine.shown.map((i) => (
              <li key={i.id!}>
                <span>
                  <Link to={`/projects/${i.project_id}#inputs`}>{i.title}</Link>
                  <span className="type-caption"> · {projectMap.get(i.project_id!)?.name ?? 'a project'}, due {shortDate(i.due_on!)}</span>
                </span>
                {i.display_status === 'overdue' ? <Chip tone="danger">Overdue</Chip> : <Chip tone="neutral">Requested</Chip>}
              </li>
            ))}
          </ul>
          {bMine.foot}
        </Card>
      )}

      {awaiting.length > 0 && <Card title="Waiting for your decision">{table(awaiting)}</Card>}

      <Card
        title="Projects"
        action={
          <SelectField
            id="projects-show"
            label="Show"
            className="app-inline-select"
            value={show}
            onChange={(e) => setShow(e.target.value)}
            options={[
              { value: 'coming', label: 'Coming up' },
              { value: 'mine', label: 'Mine' },
              { value: 'past', label: 'Past, done or cancelled' },
              { value: 'all', label: 'All' },
            ]}
          />
        }
      >
        {projects.isPending && <LoadingState variant="table" />}
        {projects.error && <Notice tone="danger">{friendlyError(projects.error)}</Notice>}
        {projects.data && ordered.length === 0 && (
          <div className="app-empty">
            <p className="app-empty-title">No projects to show</p>
            <p className="app-empty-body">Try changing the filter or start a new project.</p>
          </div>
        )}
        {ordered.length > 0 && table(ordered)}
      </Card>
    </>
  );
}
