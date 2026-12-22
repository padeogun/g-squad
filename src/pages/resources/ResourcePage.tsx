// -------------------------------------------------------------------------------------
// One leader resource (migration 63): its details, the current version to open, its version
// history, and the steps open to this leader:
//   editors    change the details, add a version (a link or an uploaded file), publish it, or
//              for an SOP submit it to the Leadership; take a waiting SOP back; retire it.
//   approvers  (Operations Lead or Resident Pastor) record the Leadership's decision on a
//              waiting SOP version: approved, or sent back with a note. Never on their own.
// /resources/new shows the form for a new resource. The database (RLS and
// app.resource_version_guard) decides every step; its message is shown when it says no.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { useMe } from '../../auth/useMe';
import { byId, usePurposes, useUnits } from '../../data/reference';
import { useProjectTypes } from '../../data/projects';
import { shortDate } from '../../data/sundays';
import {
  canEditResource,
  FILE_ACCEPT,
  fileProblem,
  fileSizeLabel,
  isResourceApprover,
  KIND_LABELS,
  linkProblem,
  RESOURCE_PLACES,
  SHELF_LABELS,
  STATUS_LABELS,
  useAddVersion,
  useDeleteResource,
  useDeleteVersion,
  useResource,
  useUpdateResource,
  useVersionStep,
  type ResourcePlace,
  type ResourceRow,
  type VersionRow,
} from '../../data/resources';
import { OpenResource } from '../../components/ResourcesHere';
import { LoadingState } from '../../components/LoadingState';
import { AutoText } from '../../components/AutoText';
import { NotFound } from '../NotFound';
import { ResourceForm } from './ResourceForm';
import { PageHeader } from '../../components/PageHeader';

const { Card, Notice, Chip, Button, TextField, Segmented } = TEC;

export function ResourcePage() {
  const { id } = useParams();
  if (id === 'new') return <ResourceForm />;
  return <ExistingResource id={id} />;
}

function ExistingResource({ id }: { id: string | undefined }) {
  const me = useMe();
  const res = useResource(id);
  const units = useUnits();
  const purposes = usePurposes();
  const types = useProjectTypes();
  const update = useUpdateResource();
  const remove = useDeleteResource();
  const navigate = useNavigate();
  const [editing, setEditing] = useState(false);

  if (res.isPending || me.isPending) return <LoadingState variant="page" />;
  if (res.isError) return <Notice tone="danger">{friendlyError(res.error)}</Notice>;
  if (!res.data) return <NotFound />;

  const { resource: r, versions } = res.data;
  const unitsById = byId(units.data);
  const canEdit = canEditResource(me.data, r, (u) => unitsById.get(u)?.purpose_id ?? null);
  const current = versions.find((v) => v.status === 'published');
  const open = versions.find((v) => v.status === 'draft' || v.status === 'submitted' || v.status === 'returned');
  const forWhom = r.unit_id
    ? (unitsById.get(r.unit_id)?.name ?? 'A team')
    : r.purpose_id
      ? (byId(purposes.data).get(r.purpose_id)?.name ?? 'A purpose')
      : 'Whole church';

  if (editing) return <ResourceForm existing={r} onDone={() => setEditing(false)} />;

  return (
    <>
      <PageHeader
        eyebrow={`Leader resources · ${SHELF_LABELS[r.shelf]}`}
        title={r.title}
        breadcrumb={[{ label: 'Leader resources', to: '/resources' }, { label: r.title }]}
      >
        {r.summary}
      </PageHeader>

      <div className="tec-row" style={{ padding: 0, flexWrap: 'wrap', gap: 'var(--space-2)' }}>
        <Chip tone="info">{KIND_LABELS[r.kind]}</Chip>
        <Chip tone="neutral">{forWhom}</Chip>
        {r.is_retired && <Chip tone="warn">Retired</Chip>}
        {r.prepared_by && <span className="type-caption">Prepared by {r.prepared_by}</span>}
        {r.review_every_months && <span className="type-caption">Reviewed every {r.review_every_months} months</span>}
      </div>
      {r.places.length > 0 && (
        <p className="type-caption">
          Also shown on: {r.places.map((p) => RESOURCE_PLACES[p as ResourcePlace] ?? p).join(', ')}
          {r.project_type_id ? ` (${byId(types.data).get(r.project_type_id)?.name ?? 'one event type'} only)` : ''}
        </p>
      )}

      <Card title="Current version">
        {current ? (
          <>
            <p style={{ margin: 0 }}>
              Version {current.version_no}
              {current.published_at ? `, published ${shortDate(current.published_at.slice(0, 10))}` : ''}
            </p>
            <OpenResource link={current.link_url} filePath={current.file_path} fileName={current.file_name} />
          </>
        ) : (
          <p style={{ margin: 0 }}>Not published yet.</p>
        )}
      </Card>

      {canEdit && (
        <Card title="Look after this resource">
          {(update.isError || remove.isError) && <Notice tone="danger">{friendlyError(update.error ?? remove.error)}</Notice>}
          <div className="tec-row" style={{ padding: 0 }}>
            <Button type="button" size="sm" variant="secondary" onClick={() => setEditing(true)}>
              Change details
            </Button>
            <Button
              type="button"
              size="sm"
              variant="quiet"
              disabled={update.isPending}
              onClick={() => update.mutate({ id: r.id, patch: { is_retired: !r.is_retired } })}
            >
              {r.is_retired ? 'Bring back' : 'Retire'}
            </Button>
            {!current && !versions.some((v) => v.status === 'submitted') && (
              <Button
                type="button"
                size="sm"
                variant="quiet"
                disabled={remove.isPending}
                onClick={() => remove.mutate(r.id, { onSuccess: () => navigate('/resources') })}
              >
                Delete
              </Button>
            )}
          </div>
          {!open && !r.is_retired && me.data && <NewVersionForm r={r} churchId={me.data.churchId} />}
        </Card>
      )}

      <Card title="Versions">
        {versions.length === 0 && <p style={{ margin: 0 }}>No versions yet.</p>}
        {versions.map((v) => (
          <VersionItem key={v.id} r={r} v={v} canEdit={canEdit} myId={me.data?.id} approver={isResourceApprover(me.data)} />
        ))}
      </Card>
    </>
  );
}

// One version: what it is, its state, and the step this leader may take.
function VersionItem({ r, v, canEdit, myId, approver }: { r: ResourceRow; v: VersionRow; canEdit: boolean; myId: string | undefined; approver: boolean }) {
  const step = useVersionStep();
  const del = useDeleteVersion();
  const [note, setNote] = useState('');
  const sop = r.kind === 'sop';
  // The Leadership's decision is recorded by someone who neither wrote, changed nor submitted it
  // (security review 72, AB01: content_by lists everyone who changed the content).
  const mayDecide = approver && v.status === 'submitted' && !!myId && myId !== v.created_by && myId !== v.submitted_by && !v.content_by.includes(myId);
  const tone = v.status === 'published' ? 'ok' : v.status === 'returned' ? 'danger' : v.status === 'submitted' ? 'warn' : 'neutral';
  return (
    <div className="app-issue-item" style={{ display: 'grid', gap: 'var(--space-2)', paddingBottom: 'var(--space-3)' }}>
      <div className="tec-row" style={{ padding: 0, alignItems: 'center', gap: 'var(--space-2)' }}>
        <strong>Version {v.version_no}</strong>
        <Chip tone={tone}>{STATUS_LABELS[v.status]}</Chip>
        <OpenResource link={v.link_url} filePath={v.file_path} fileName={v.file_name} />
        {v.file_size ? <span className="type-caption">{fileSizeLabel(v.file_size)}</span> : null}
      </div>
      {v.change_note && <p style={{ margin: 0, whiteSpace: 'pre-wrap' }}>{v.change_note}</p>}
      {v.decision_note && (
        <p style={{ margin: 0, whiteSpace: 'pre-wrap' }}>
          <strong>{v.status === 'returned' ? 'Sent back: ' : 'Leadership: '}</strong>
          {v.decision_note}
        </p>
      )}
      <p className="type-caption" style={{ margin: 0 }}>
        Added {shortDate(v.created_at.slice(0, 10))}
        {v.submitted_at ? ` · submitted ${shortDate(v.submitted_at.slice(0, 10))}` : ''}
        {v.published_at ? ` · published ${shortDate(v.published_at.slice(0, 10))}` : ''}
      </p>
      {(step.isError || del.isError) && <Notice tone="danger">{friendlyError(step.error ?? del.error)}</Notice>}

      {canEdit && (v.status === 'draft' || v.status === 'returned') && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Button type="button" size="sm" variant="lime" icon="check" disabled={step.isPending} onClick={() => step.mutate({ id: v.id, status: sop ? 'submitted' : 'published' })}>
            {sop ? 'Submit to the Leadership' : 'Publish'}
          </Button>
          <Button type="button" size="sm" variant="quiet" disabled={del.isPending} onClick={() => del.mutate({ id: v.id, filePath: v.file_path })}>
            Delete this version
          </Button>
        </div>
      )}
      {canEdit && v.status === 'submitted' && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Button type="button" size="sm" variant="quiet" disabled={step.isPending} onClick={() => step.mutate({ id: v.id, status: 'draft' })}>
            Take back to draft
          </Button>
        </div>
      )}
      {mayDecide && (
        <form className="app-form" onSubmit={(e) => e.preventDefault()}>
          <label className="tec-field" htmlFor={`dec-${v.id}`}>
            <span>
              The Leadership's decision <span className="tec-hint">(a note is needed to send it back, e.g. what to change)</span>
            </span>
            <AutoText id={`dec-${v.id}`} maxLength={1000} value={note} onChange={(e) => setNote(e.target.value)} />
          </label>
          <div className="tec-row" style={{ padding: 0 }}>
            <Button type="button" size="sm" variant="lime" icon="check" disabled={step.isPending} onClick={() => step.mutate({ id: v.id, status: 'published', note })}>
              Approved by the Leadership
            </Button>
            <Button type="button" size="sm" variant="secondary" disabled={step.isPending || !note.trim()} onClick={() => step.mutate({ id: v.id, status: 'returned', note })}>
              Send back
            </Button>
          </div>
        </form>
      )}
      {approver && v.status === 'submitted' && !mayDecide && (
        <p className="type-caption" style={{ margin: 0 }}>
          You wrote, changed or submitted this version, so someone else records the Leadership's decision.
        </p>
      )}
    </div>
  );
}

// A new version: a link (SharePoint, OneDrive, a video...) or a file, and a note of what changed.
function NewVersionForm({ r, churchId }: { r: ResourceRow; churchId: string }) {
  const add = useAddVersion();
  const [source, setSource] = useState<'Link' | 'File'>('Link');
  const [link, setLink] = useState('');
  const [file, setFile] = useState<File | null>(null);
  const [note, setNote] = useState('');
  const sop = r.kind === 'sop';
  const problem = source === 'Link' ? (link ? linkProblem(link) : null) : file ? fileProblem(file) : null;
  const ready = source === 'Link' ? !!link && !problem : !!file && !problem;

  const send = (status: 'draft' | 'submitted' | 'published') =>
    add.mutate(
      { churchId, resourceId: r.id, link: source === 'Link' ? link : null, file: source === 'File' ? file : null, changeNote: note, status },
      {
        onSuccess: () => {
          setLink('');
          setFile(null);
          setNote('');
        },
      },
    );

  return (
    <form className="app-form" onSubmit={(e) => e.preventDefault()}>
      <h3 className="app-subhead">Add a version</h3>
      <Segmented label="Where it is" options={['Link', 'File']} value={source} onChange={(v) => setSource(v as 'Link' | 'File')} />
      {source === 'Link' ? (
        <TextField
          id="res-link"
          label="Link"
          hint="The SharePoint or OneDrive link, or the web page. It starts with https://"
          value={link}
          maxLength={2000}
          onChange={(e) => setLink(e.target.value)}
        />
      ) : (
        <label className="tec-field" htmlFor="res-file">
          <span>
            File <span className="tec-hint">(PDF, Word, Excel, PowerPoint, PNG or JPEG; 20 MB at most)</span>
          </span>
          <input id="res-file" className="app-file-input" type="file" accept={FILE_ACCEPT} onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
        </label>
      )}
      {problem && <Notice tone="warn">{problem}</Notice>}
      <label className="tec-field" htmlFor="res-note">
        <span>
          What is new <span className="tec-hint">(optional, e.g. "Adds the safeguarding step")</span>
        </span>
        <AutoText id="res-note" maxLength={500} value={note} onChange={(e) => setNote(e.target.value)} />
      </label>
      {add.isError && <Notice tone="danger">{friendlyError(add.error)}</Notice>}
      <div className="tec-row" style={{ padding: 0 }}>
        <Button type="button" size="sm" variant="lime" icon="check" disabled={!ready || add.isPending} onClick={() => send(sop ? 'submitted' : 'published')}>
          {sop ? 'Submit to the Leadership' : 'Publish'}
        </Button>
        <Button type="button" size="sm" variant="quiet" disabled={!ready || add.isPending} onClick={() => send('draft')}>
          Save as draft
        </Button>
      </div>
      {sop && (
        <p className="type-caption" style={{ margin: 0 }}>
          Every SOP version is accepted by the Leadership before leaders see it. The G-Squad Coordinator files it (or the Resident Pastor or Operations Lead, if the Coordinator changed it).
        </p>
      )}
    </form>
  );
}
