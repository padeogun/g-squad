// -------------------------------------------------------------------------------------
// One Sunday's service grid, or (migration 32) one event's run of show: the order of service
// with times worked out from each start and duration, gaps and overlaps flagged, the units and
// roles a Sunday needs (which set its rota), attached text blocks, and the PDF for leaders.
// Who does what is decided in the database (migration 8, R11; migration 32):
//   * a Sunday: the Operations Lead builds and finalises, the Resident Pastor approves;
//   * an event: its owner (or the Operations Lead) builds and finalises, the event's approver
//     (Purpose Head for a team event, Operations Lead for a church event) approves;
//   * any change to a finalised or approved one makes a new version to approve again.
// The screen asks the database what this leader may do (run_of_show_rights) and offers only those buttons.
// -------------------------------------------------------------------------------------
import { useState, type FormEvent } from 'react';
import { useParams } from 'react-router-dom';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { PageHeader } from '../../components/PageHeader';
import { useConfirm } from '../../components/ConfirmDialog';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { byId, useChurchRoles, isServingUnit, useUnits } from '../../data/reference';
import { teamNeedRoles } from '../../data/teamRoles';
import {
  endOf,
  finaliseDeadline,
  formatDuration,
  gaps,
  longDate,
  parsePoints,
  serviceSpan,
  shortDate,
  toMinutes,
  toTime,
  todayIso,
  useBlocks,
  useDemand,
  useGrid,
  useGridBlocks,
  useRunOfShowRights,
  useSegmentLeaders,
  useSegments,
  useSundays,
  useTemplateSegments,
  useTemplates,
  type Grid,
  type Segment,
} from '../../data/sundays';
import { useProject } from '../../data/projects';
import { SpecialSunday } from './SpecialSunday';
import { NotFound } from '../NotFound';
import { GridStatus } from './GridStatus';
import { LoadingState } from '../../components/LoadingState';
import { MemberPicker, type PickedMember } from '../admin/MemberPicker';
import { hasRole, useMe, viewedUnitIds } from '../../auth/useMe';
import { AutoText } from '../../components/AutoText';
import { useBoundedRows } from '../../components/useBoundedRows';

const { Card, Button, TextField, SelectField, Checkbox, Notice, Chip } = TEC;

export function ServiceGrid() {
  const { gridId } = useParams();
  const grid = useGrid(gridId);
  if (grid.isPending) return <LoadingState variant="page" />;
  if (!grid.data) return <NotFound />;
  return <GridScreen key={grid.data.id} grid={grid.data} />;
}

function GridScreen({ grid }: { grid: Grid }) {
  const qc = useQueryClient();
  const confirm = useConfirm();
  const segments = useSegments(grid.id);
  const units = useUnits();
  const unitMap = byId(units.data);
  const rights = useRunOfShowRights(grid.id);
  const canBuild = rights.data?.can_edit ?? false;
  const canApprove = rights.data?.can_approve ?? false;
  const sunday = grid.is_sunday;
  // An event's run of show shows the event's name and links back to it.
  const project = useProject(sunday ? undefined : grid.project_id);
  const eventName = project.data?.name;
  // null = no form open; 'new' = adding; otherwise the id of the segment being edited.
  const [editing, setEditing] = useState<string | null>(null);

  const list = segments.data ?? [];
  const span = serviceSpan(list);
  const gapMap = gaps(list);
  const deadline = finaliseDeadline(grid.service_date);
  const [today] = useState(todayIso); // read once per visit (render must not read the clock)
  const lateToFinalise = sunday && grid.status === 'draft' && today > deadline;

  // Everything that changes the grid refreshes the grid (its version may have gone up) and its parts.
  const refresh = () => {
    qc.invalidateQueries({ queryKey: ['grids'] });
    qc.invalidateQueries({ queryKey: ['segments', grid.id] });
    qc.invalidateQueries({ queryKey: ['grid_blocks', grid.id] });
    qc.invalidateQueries({ queryKey: ['segment_leaders', grid.id] });
    qc.invalidateQueries({ queryKey: ['projects'] });
  };

  // Status changes: finalise, back to draft, approve. The database checks who may.
  const setStatus = useMutation({
    mutationFn: async (status: Grid['status']) => {
      const { error } = await supabase.from('service_grids').update({ status }).eq('id', grid.id).select('id').single();
      if (error) throw error;
    },
    onSuccess: refresh,
  });

  // Move a segment up or down: the whole new order is sent in one call (reorder_segments).
  const move = useMutation({
    mutationFn: async ({ index, by }: { index: number; by: -1 | 1 }) => {
      const ids = list.map((s) => s.id);
      const j = index + by;
      [ids[index], ids[j]] = [ids[j], ids[index]];
      const { error } = await supabase.rpc('reorder_segments', { p_grid: grid.id, p_segments: ids });
      if (error) throw error;
    },
    onSuccess: refresh,
  });

  const remove = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('service_segments').delete().eq('id', id).select('id').single();
      if (error) throw error;
    },
    onSuccess: refresh,
  });

  // Migration 57: a member leading a segment is shown by name (looked up; never stored in the grid).
  const leaders = useSegmentLeaders(grid.id);
  const ledBy = (s: Segment) =>
    [
      s.led_by_unit_id ? unitMap.get(s.led_by_unit_id)?.name : null,
      s.led_by_person_id ? leaders.data?.get(s.id) ?? null : null,
      s.led_by_text,
    ].filter(Boolean).join(' · ') || '–';
  const me = useMe();
  const managesTemplates = hasRole(me.data, 'operations_lead', 'gsquad_coordinator');

  const actionError = setStatus.error ?? move.error ?? remove.error;

  return (
    <>
      <PageHeader
        eyebrow={sunday ? 'Sunday Operations' : 'Run of show'}
        title={sunday ? longDate(grid.service_date) : (eventName ?? 'Event')}
        breadcrumb={
          sunday
            ? [{ label: 'Sunday Operations', to: '/sundays' }, { label: shortDate(grid.service_date) }]
            : [
                { label: 'Projects and events', to: '/projects' },
                { label: eventName ?? 'Event', to: `/projects/${grid.project_id}` },
                { label: 'Run of show' },
              ]
        }
      >
        {[sunday ? null : longDate(grid.service_date), grid.theme ? `Theme: ${grid.theme}` : null].filter(Boolean).join(' · ') ||
          undefined}
      </PageHeader>
      {/* Migration 37: a special Sunday (Resident Pastor's or Operations Lead's call) has a planning committee. */}
      {sunday && <SpecialSunday projectId={grid.project_id} />}

      <Card
        title="Status"
        action={<PdfButton grid={grid} segments={list} ledBy={ledBy} leadersReady={!list.some((s) => s.led_by_person_id) || leaders.isSuccess} eventName={sunday ? undefined : eventName} />}
      >
        <div className="tec-row" style={{ padding: 0 }}>
          <GridStatus grid={grid} />
          {sunday && <span className="type-caption">Finalise by {shortDate(deadline)}</span>}
          {span && (
            <span className="type-caption">
              {sunday ? 'Service' : 'Runs'} {span.start} – {span.end} · {formatDuration(span.minutes)}
            </span>
          )}
        </div>
        {lateToFinalise && (
          <Notice tone="warn" title="Past the finalise deadline">
            Grids are finalised by the Thursday before the service.
          </Notice>
        )}
        {grid.status !== 'draft' && canBuild && (
          <p className="type-caption" style={{ margin: 0 }}>
            Any change now makes a new version that {sunday ? 'the Resident Pastor' : "the event's approver"} approves again.
          </p>
        )}
        <div className="tec-row" style={{ padding: 0 }}>
          {canBuild && grid.status === 'draft' && (
            <Button variant="primary" disabled={setStatus.isPending || list.length === 0} onClick={() => setStatus.mutate('finalised')}>
              {sunday ? 'Finalise grid' : 'Finalise run of show'}
            </Button>
          )}
          {canApprove && grid.status === 'finalised' && (
            <Button variant="lime" icon="check" disabled={setStatus.isPending} onClick={() => setStatus.mutate('approved')}>
              {sunday ? 'Approve grid' : 'Approve run of show'}
            </Button>
          )}
          {canBuild && grid.status !== 'draft' && (
            <Button variant="quiet" disabled={setStatus.isPending} onClick={() => setStatus.mutate('draft')}>
              Back to draft
            </Button>
          )}
        </div>
        {actionError && (
          <Notice tone="danger" title="That change wasn't made">
            {friendlyError(actionError)}
          </Notice>
        )}
      </Card>

      <Card
        title={`Order of service (${list.length})`}
        action={
          canBuild && editing === null ? (
            <Button size="sm" variant="primary" icon="plus" onClick={() => setEditing('new')}>
              Add segment
            </Button>
          ) : undefined
        }
      >
        {segments.isPending && <LoadingState />}
        {segments.error && <Notice tone="danger">{friendlyError(segments.error)}</Notice>}
        {segments.data && list.length === 0 && (
          <>
            <p>No segments yet.</p>
            {canBuild && <FromTemplate grid={grid} onDone={refresh} />}
            {canBuild && sunday && <CopyFromSunday grid={grid} onDone={refresh} />}
          </>
        )}
        {managesTemplates && list.length > 0 && editing === null && <SaveAsTemplate grid={grid} />}
        {editing === 'new' && (
          <SegmentForm
            grid={grid}
            pickTemplate
            position={list.length + 1}
            // A new segment starts where the last one ends.
            defaultStart={list.length ? endOf(list[list.length - 1]) : '10:00'}
            onDone={() => {
              setEditing(null);
              refresh();
            }}
          />
        )}
        {list.length > 0 && (
          <DataTable
            // The order of service is read top to bottom as one running order, so it is never
            // split into pages (SECURITY REVIEW 88 P06; lists page from 17 Dec 2026).
            paginate={false}
            columns={[
              { key: 'time', label: 'Time' },
              { key: 'activity', label: 'Activity' },
              { key: 'led', label: 'Led by' },
              { key: 'dur', label: 'Duration', align: 'right' },
              ...(canBuild ? [{ key: 'actions', label: 'Actions' }] : []),
            ]}
            rows={list.map((s, i) => {
              const gap = gapMap.get(i);
              return {
                id: s.id,
                time: `${toTime(toMinutes(s.starts_at))} – ${endOf(s)}`,
                activity:
                  editing === s.id ? (
                    <SegmentForm
                      grid={grid}
                      segment={s}
                      leaderName={leaders.data?.get(s.id)}
                      position={s.position}
                      defaultStart={s.starts_at.slice(0, 5)}
                      onDone={() => {
                        setEditing(null);
                        refresh();
                      }}
                    />
                  ) : (
                    <div>
                      <strong>{s.title}</strong>
                      {s.sub_points.length > 0 && (
                        <ul className="app-points">
                          {s.sub_points.map((p, k) => (
                            <li key={k}>{p}</li>
                          ))}
                        </ul>
                      )}
                      {gap !== undefined && (
                        <Chip tone="warn">{gap > 0 ? `${gap}-minute gap before this` : `Overlaps the one before by ${-gap} min`}</Chip>
                      )}
                    </div>
                  ),
                led: ledBy(s),
                dur: `${s.duration_minutes} min`,
                ...(canBuild
                  ? {
                      actions: (
                        <div className="tec-row" style={{ padding: 0 }}>
                          {/* SECURITY REVIEW FIX Q11: Edit and Remove name their segment, as Up and Down
                              already did, so a screen reader user removes the segment they mean. */}
                          <button
                            type="button"
                            className="app-link-button"
                            aria-label={`Edit ${s.title}`}
                            disabled={editing !== null}
                            onClick={() => setEditing(s.id)}
                          >
                            Edit
                          </button>
                          <button
                            type="button"
                            className="app-link-button"
                            aria-label={`Move ${s.title} up`}
                            disabled={i === 0 || move.isPending}
                            onClick={() => move.mutate({ index: i, by: -1 })}
                          >
                            Up
                          </button>
                          <button
                            type="button"
                            className="app-link-button"
                            aria-label={`Move ${s.title} down`}
                            disabled={i === list.length - 1 || move.isPending}
                            onClick={() => move.mutate({ index: i, by: 1 })}
                          >
                            Down
                          </button>
                          <button
                            type="button"
                            className="app-link-button"
                            aria-label={`Remove ${s.title}`}
                            disabled={remove.isPending}
                            onClick={async () => {
                              if (
                                await confirm({
                                  title: 'Remove segment?',
                                  message: `Remove "${s.title}" from the grid?`,
                                  confirmLabel: 'Remove',
                                  tone: 'danger',
                                })
                              ) {
                                remove.mutate(s.id);
                              }
                            }}
                          >
                            Remove
                          </button>
                        </div>
                      ),
                    }
                  : {}),
              };
            })}
          />
        )}
      </Card>

      {/* An event's volunteers are asked for on its project page (Volunteers needed). */}
      {sunday && <UnitsNeeded grid={grid} canEdit={canBuild} />}
      <AttachedBlocks grid={grid} canEdit={canBuild} onChange={refresh} />
    </>
  );
}

// ---------- Add or edit a segment ----------
function SegmentForm({
  grid,
  segment,
  leaderName,
  pickTemplate = false,
  position,
  defaultStart,
  onDone,
}: {
  grid: Grid;
  segment?: Segment;
  leaderName?: string;
  // Migration 57: a new segment can be filled in from a template's segment.
  pickTemplate?: boolean;
  position: number;
  defaultStart: string;
  onDone: () => void;
}) {
  const units = useUnits();
  const templates = useTemplates();
  const templateSegs = useTemplateSegments();
  const [person, setPerson] = useState<PickedMember | null>(
    segment?.led_by_person_id ? { id: segment.led_by_person_id, name: leaderName ?? 'A member' } : null,
  );
  const [title, setTitle] = useState(segment?.title ?? '');
  const [points, setPoints] = useState((segment?.sub_points ?? []).join('\n'));
  const [start, setStart] = useState(defaultStart);
  const [duration, setDuration] = useState(String(segment?.duration_minutes ?? 5));
  const [unitId, setUnitId] = useState(segment?.led_by_unit_id ?? '');
  const [ledText, setLedText] = useState(segment?.led_by_text ?? '');
  const [error, setError] = useState('');

  const save = useMutation({
    mutationFn: async () => {
      const row = {
        title: title.trim(),
        sub_points: parsePoints(points),
        starts_at: start,
        duration_minutes: Number(duration),
        led_by_unit_id: unitId || null,
        led_by_person_id: person?.id ?? null,
        led_by_text: ledText.trim() || null,
      };
      const q = segment
        ? supabase.from('service_segments').update(row).eq('id', segment.id)
        : supabase.from('service_segments').insert({ ...row, grid_id: grid.id, position });
      const { error } = await q.select('id').single();
      if (error) throw error;
    },
    onSuccess: onDone,
  });

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    // The same limits as the database, shown here first.
    const mins = Number(duration);
    if (!title.trim()) return setError('Give the segment a title.');
    if (!Number.isInteger(mins) || mins < 1 || mins > 600) return setError('Duration is 1 to 600 minutes.');
    if (!unitId && !person && !ledText.trim()) return setError('Say who leads it: a unit, a member, a name, or more than one.');
    setError('');
    save.mutate();
  }

  return (
    <form className="app-form app-segment-form" onSubmit={onSubmit} noValidate>
      {pickTemplate && (templateSegs.data?.length ?? 0) > 0 && (
        <SelectField
          id="seg-template"
          label="Fill in from a template segment"
          hint="(optional)"
          value=""
          onChange={(e) => {
            const t = templateSegs.data!.find((x) => x.id === e.target.value);
            if (!t) return;
            setTitle(t.title);
            setPoints(t.sub_points.join('\n'));
            setDuration(String(t.duration_minutes));
            setUnitId(t.led_by_unit_id ?? '');
            // "[name to add]" is a reminder in the template, not a name.
            setLedText(t.led_by_text && t.led_by_text !== '[name to add]' ? t.led_by_text : '');
          }}
          options={[
            { value: '', label: 'Choose a segment' },
            ...templateSegs.data!.map((t) => ({
              value: t.id,
              label: `${templates.data?.find((x) => x.id === t.template_id)?.name ?? 'Template'} · ${t.title}`,
            })),
          ]}
        />
      )}
      <div className="tec-fields" style={{ padding: 0 }}>
        <TextField id="seg-title" label="Activity" required maxLength={200} value={title} onChange={(e) => setTitle(e.target.value)} />
        <TextField id="seg-start" label="Starts" type="time" required value={start} onChange={(e) => setStart(e.target.value)} />
        <TextField
          id="seg-dur"
          label="Minutes"
          type="number"
          inputMode="numeric"
          min={1}
          max={600}
          required
          value={duration}
          onChange={(e) => setDuration(e.target.value)}
        />
        <SelectField
          id="seg-unit"
          label="Led by unit"
          hint="(optional)"
          value={unitId}
          onChange={(e) => setUnitId(e.target.value)}
          options={[{ value: '', label: 'None' }, ...(units.data ?? []).filter(isServingUnit).map((u) => ({ value: u.id, label: u.name }))]}
        />
        <MemberPicker
          id="seg-person"
          label="Led by (member)"
          hint="(optional) type 2 letters of their name"
          value={person}
          onChange={setPerson}
        />
        <TextField id="seg-led" label="Led by (other name)" hint="(optional), e.g. a guest speaker" maxLength={200} value={ledText} onChange={(e) => setLedText(e.target.value)} />
        <label className="tec-field app-field-wide" htmlFor="seg-points">
          <span>
            Points <span className="tec-hint">(optional, one per line)</span>
          </span>
          <AutoText id="seg-points" minRows={3} value={points} onChange={(e) => setPoints(e.target.value)} />
        </label>
      </div>
      {(error || save.isError) && (
        <Notice tone="danger" title="Not saved">
          {error || friendlyError(save.error)}
        </Notice>
      )}
      <div className="tec-row" style={{ padding: 0 }}>
        <Button type="submit" size="sm" variant="primary" disabled={save.isPending}>
          {save.isPending ? 'Saving…' : 'Save segment'}
        </Button>
        <Button type="button" size="sm" variant="quiet" onClick={onDone}>
          Cancel
        </Button>
      </div>
    </form>
  );
}

// ---------- Migration 57: start from a template ----------
function FromTemplate({ grid, onDone }: { grid: Grid; onDone: () => void }) {
  const templates = useTemplates();
  const [from, setFrom] = useState('');
  const apply = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase.from('service_template_segments').select('*').eq('template_id', from).order('position');
      if (error) throw error;
      if (!data.length) throw new Error('That template has no segments.');
      // One insert: every segment or none. A segment needs a leader, so a template's reminder
      // "[name to add]" is kept as the name until it is changed.
      const { error: insErr } = await supabase.from('service_segments').insert(
        data.map((s) => ({
          grid_id: grid.id,
          position: s.position,
          title: s.title,
          sub_points: s.sub_points,
          starts_at: s.starts_at,
          duration_minutes: s.duration_minutes,
          led_by_unit_id: s.led_by_unit_id,
          led_by_text: s.led_by_text,
        })),
      );
      if (insErr) throw insErr;
    },
    onSuccess: onDone,
  });
  if (!templates.data?.length) return null;
  return (
    <div className="tec-row" style={{ padding: 0, alignItems: 'flex-end' }}>
      <SelectField
        id="from-template"
        label="Start from a template"
        value={from}
        onChange={(e) => setFrom(e.target.value)}
        options={[{ value: '', label: 'Choose a template' }, ...templates.data.map((t) => ({ value: t.id, label: t.name }))]}
      />
      <Button variant="secondary" disabled={!from || apply.isPending} onClick={() => apply.mutate()}>
        Use template
      </Button>
      {apply.isError && <Notice tone="danger">{friendlyError(apply.error)}</Notice>}
    </div>
  );
}

// ---------- Migration 57: save this order of service as a template (Operations Lead, Coordinator) ----------
function SaveAsTemplate({ grid }: { grid: Grid }) {
  const qc = useQueryClient();
  const [name, setName] = useState('');
  const [open, setOpen] = useState(false);
  const save = useMutation({
    mutationFn: async () => {
      const { error } = await supabase.rpc('save_grid_as_template', { p_grid: grid.id, p_name: name.trim() });
      if (error) throw error;
    },
    onSuccess: () => {
      setOpen(false);
      setName('');
      void qc.invalidateQueries({ queryKey: ['service_templates'] });
      void qc.invalidateQueries({ queryKey: ['service_template_segments'] });
    },
  });
  if (!open)
    return (
      <div className="tec-row" style={{ padding: 0 }}>
        <Button size="sm" variant="quiet" onClick={() => setOpen(true)}>
          Save as a template
        </Button>
        {save.isSuccess && <span className="type-caption" role="status">Saved as a template.</span>}
      </div>
    );
  return (
    <div className="tec-row" style={{ padding: 0, alignItems: 'flex-end' }}>
      <TextField id="tpl-name" label="Template name" hint="e.g. Regular Sunday" maxLength={100} value={name} onChange={(e) => setName(e.target.value)} />
      <Button size="sm" variant="secondary" disabled={!name.trim() || save.isPending} onClick={() => save.mutate()}>
        Save template
      </Button>
      <Button size="sm" variant="quiet" onClick={() => setOpen(false)}>
        Cancel
      </Button>
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      <p className="type-caption" style={{ margin: 0, flexBasis: '100%' }}>
        Members named as leaders are not kept: the template says "[name to add]" instead.
      </p>
    </div>
  );
}

// ---------- Start from an earlier Sunday's order of service ----------
function CopyFromSunday({ grid, onDone }: { grid: Grid; onDone: () => void }) {
  const sundays = useSundays();
  const others = (sundays.data ?? []).filter((g) => g.id !== grid.id);
  const [from, setFrom] = useState('');
  const copy = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase.from('service_segments').select('*').eq('grid_id', from).order('position');
      if (error) throw error;
      if (!data.length) throw new Error('That Sunday has no segments to copy.');
      // One insert, so either every segment is copied or none is.
      const { error: insErr } = await supabase.from('service_segments').insert(
        data.map((s) => ({
          grid_id: grid.id,
          position: s.position,
          title: s.title,
          sub_points: s.sub_points,
          starts_at: s.starts_at,
          duration_minutes: s.duration_minutes,
          led_by_unit_id: s.led_by_unit_id,
          led_by_person_id: s.led_by_person_id,
          led_by_text: s.led_by_text,
        })),
      );
      if (insErr) throw insErr;
    },
    onSuccess: onDone,
  });
  if (others.length === 0) return null;
  return (
    <div className="tec-row" style={{ padding: 0, alignItems: 'flex-end' }}>
      <SelectField
        id="copy-from"
        label="Start from another Sunday's order"
        value={from}
        onChange={(e) => setFrom(e.target.value)}
        options={[{ value: '', label: 'Choose a Sunday' }, ...others.map((g) => ({ value: g.id, label: longDate(g.service_date) }))]}
      />
      <Button variant="secondary" disabled={!from || copy.isPending} onClick={() => copy.mutate()}>
        Copy segments
      </Button>
      {copy.isError && <Notice tone="danger">{friendlyError(copy.error)}</Notice>}
    </div>
  );
}

// ---------- Units and roles this Sunday needs (team demand; sets the rota) ----------
// Migration 57 (Paul, 4 Dec 2026): the Operations Lead builds the order of service; each unit's
// Team Lead or Deputy adds their own unit's other work this Sunday here, which sets their rota.
// The Operations Lead can still adjust any unit's. The database checks both.
function UnitsNeeded({ grid, canEdit }: { grid: Grid; canEdit: boolean }) {
  const qc = useQueryClient();
  const me = useMe();
  const myUnits = new Set(viewedUnitIds(me.data));
  const mayEdit = (unit: string) => canEdit || myUnits.has(unit);
  const canAdd = canEdit || myUnits.size > 0;
  const demand = useDemand(grid.project_id);
  const units = useUnits();
  const roles = useChurchRoles();
  const unitMap = byId(units.data);
  const roleMap = byId(roles.data);
  const [unitId, setUnitId] = useState('');
  const [roleId, setRoleId] = useState('');
  const [slots, setSlots] = useState('1');

  const refresh = () => qc.invalidateQueries({ queryKey: ['demand', grid.project_id] });
  const add = useMutation({
    mutationFn: async () => {
      const { error } = await supabase.from('team_demand').insert({
        project_id: grid.project_id,
        unit_id: unitId,
        church_role_id: roleId || null,
        on_date: grid.service_date,
        slots_needed: Number(slots),
      });
      if (error) throw error;
    },
    onSuccess: () => {
      setUnitId('');
      setRoleId('');
      setSlots('1');
      refresh();
    },
  });
  const remove = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('team_demand').delete().eq('id', id).select('id').single();
      if (error) throw error;
    },
    onSuccess: refresh,
  });

  const rows = demand.data ?? [];
  // Four rows, then 'Show all' (cards across the app, 4 Dec 2026).
  const bNeed = useBoundedRows(rows, { noun: 'needs' });
  const slotsOk = Number.isInteger(Number(slots)) && Number(slots) >= 1 && Number(slots) <= 500;

  return (
    <Card title="Units and roles this Sunday needs">
      <p className="type-caption" style={{ margin: 0 }}>
        Each unit's Team Lead adds what their unit needs this Sunday, beyond the order of service. These set each unit's rota for{' '}
        {shortDate(grid.service_date)}.
      </p>
      {rows.length === 0 ? (
        <p>None added yet.</p>
      ) : (
        <DataTable
          columns={[
            { key: 'unit', label: 'Unit' },
            { key: 'role', label: 'Role' },
            { key: 'slots', label: 'People', align: 'right' },
            ...(canAdd ? [{ key: 'x', label: '' }] : []),
          ]}
          rows={bNeed.shown.map((d) => ({
            id: d.id,
            unit: unitMap.get(d.unit_id)?.name ?? 'Unit',
            role: d.church_role_id ? roleMap.get(d.church_role_id)?.name ?? '' : 'Any role',
            slots: String(d.slots_needed),
            ...(canAdd
              ? {
                  x: mayEdit(d.unit_id) && (
                    <button
                      type="button"
                      className="app-link-button"
                      // SECURITY REVIEW FIX Q11: says which unit and role it removes.
                      aria-label={`Remove ${unitMap.get(d.unit_id)?.name ?? 'unit'}, ${d.church_role_id ? roleMap.get(d.church_role_id)?.name ?? 'role' : 'any role'}`}
                      disabled={remove.isPending}
                      onClick={() => remove.mutate(d.id)}
                    >
                      Remove
                    </button>
                  ),
                }
              : {}),
          }))}
        />
      )}
      {bNeed.foot}
      {canAdd && (
        <div className="tec-fields" style={{ padding: 0, alignItems: 'end' }}>
          <SelectField
            id="need-unit"
            label="Unit"
            value={unitId}
            onChange={(e) => {
              setUnitId(e.target.value);
              setRoleId('');
            }}
            options={[
              { value: '', label: 'Choose a unit' },
              ...(units.data ?? []).filter((u) => isServingUnit(u) && mayEdit(u.id)).map((u) => ({ value: u.id, label: u.name })),
            ]}
          />
          <SelectField
            id="need-role"
            label="Role"
            hint="(optional)"
            value={roleId}
            onChange={(e) => setRoleId(e.target.value)}
            options={[
              { value: '', label: 'Any role' },
              // Migration 70: a team's needs ask only for that team's team roles.
              ...teamNeedRoles(roles.data, unitId)
                .filter((r) => r.is_rota_role)
                .map((r) => ({ value: r.id, label: r.name })),
            ]}
          />
          <TextField id="need-slots" label="People needed" type="number" min={1} max={500} value={slots} onChange={(e) => setSlots(e.target.value)} />
          <div>
            <Button variant="secondary" icon="plus" disabled={!unitId || !slotsOk || add.isPending} onClick={() => add.mutate()}>
              Add
            </Button>
          </div>
        </div>
      )}
      {(add.isError || remove.isError) && <Notice tone="danger">{friendlyError(add.error ?? remove.error)}</Notice>}
    </Card>
  );
}

// ---------- Reusable text blocks printed after the grid (e.g. Guest Welcome Script) ----------
function AttachedBlocks({ grid, canEdit, onChange }: { grid: Grid; canEdit: boolean; onChange: () => void }) {
  const blocks = useBlocks();
  const attached = useGridBlocks(grid.id);
  const on = new Set((attached.data ?? []).map((b) => b.block_id));
  const toggle = useMutation({
    mutationFn: async ({ blockId, attach }: { blockId: string; attach: boolean }) => {
      const { error } = attach
        ? await supabase
            .from('service_grid_blocks')
            .insert({ grid_id: grid.id, block_id: blockId, position: Math.min(50, (attached.data?.length ?? 0) + 1) })
        : await supabase.from('service_grid_blocks').delete().eq('grid_id', grid.id).eq('block_id', blockId);
      if (error) throw error;
    },
    onSuccess: onChange,
  });
  if (!blocks.data?.length) return null;
  return (
    // Events call their grid a run of show (migration 32); Sundays keep the familiar name.
    <Card title={grid.is_sunday ? 'Printed with the grid' : 'Printed with the run of show'}>
      <div className="tec-fields" style={{ padding: 0 }}>
        {blocks.data.map((b) => (
          <Checkbox
            key={b.id}
            id={`blk-${b.id}`}
            label={b.name}
            checked={on.has(b.id)}
            disabled={!canEdit || toggle.isPending}
            onChange={(e) => toggle.mutate({ blockId: b.id, attach: e.target.checked })}
          />
        ))}
      </div>
      {toggle.isError && <Notice tone="danger">{friendlyError(toggle.error)}</Notice>}
    </Card>
  );
}

// ---------- PDF download ----------
function PdfButton({
  grid,
  segments,
  ledBy,
  leadersReady,
  eventName,
}: {
  grid: Grid;
  segments: Segment[];
  ledBy: (s: Segment) => string;
  // Review 61 X05: never print before members' names have loaded (they would print as "–").
  leadersReady: boolean;
  eventName?: string;
}) {
  const blocks = useBlocks();
  const attached = useGridBlocks(grid.id);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  async function download() {
    setBusy(true);
    setError('');
    try {
      // Loaded only now, so the PDF library doesn't slow the rest of the app.
      const { downloadGridPdf } = await import('../../lib/gridPdf');
      const blockMap = byId(blocks.data);
      // SECURITY REVIEW FIX Q12: never print a grid without a block it should carry (e.g. the
      // Guest Welcome Script). Before, pressing Download while the blocks were still loading,
      // or after they failed to load, silently left them out.
      const attachedBlocks = (attached.data ?? []).map((a) => blockMap.get(a.block_id));
      if (!blocks.data || !attached.data || attachedBlocks.some((b) => !b)) throw new Error('Blocks not loaded');
      if (!leadersReady) throw new Error('Leaders not loaded');
      await downloadGridPdf({
        serviceDate: grid.service_date,
        eventName,
        theme: grid.theme,
        version: grid.version,
        status: grid.status,
        segments: segments.map((s) => ({ ...s, ledBy: ledBy(s) })),
        blocks: attachedBlocks.map((b) => ({ name: b!.name, body: b!.body })),
      });
    } catch {
      setError('The PDF could not be made. Please try again.');
    } finally {
      setBusy(false);
    }
  }
  return (
    <span className="tec-row" style={{ padding: 0 }}>
      <Button size="sm" variant="secondary" icon="download" disabled={busy || segments.length === 0 || blocks.isPending || attached.isPending || !leadersReady} onClick={() => void download()}>
        {busy ? 'Making PDF…' : 'Download PDF'}
      </Button>
      {error && <span className="type-caption">{error}</span>}
    </span>
  );
}
