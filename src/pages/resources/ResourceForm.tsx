// -------------------------------------------------------------------------------------
// Add a leader resource, or change its details (migration 63). The shelf and kind are chosen
// once (the database keeps them, so an SOP can never become a kind that skips approval).
// "For" offers only the scopes this leader looks after: the whole church (Coordinator,
// Operations Lead), their purpose (Purpose Head), or a team (its Team Lead or Purpose Head).
// The file or link itself is added on the next screen as version 1.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { useMe } from '../../auth/useMe';
import { byId, usePurposes, useUnits } from '../../data/reference';
import { useProjectTypes } from '../../data/projects';
import {
  editableScopes,
  KIND_LABELS,
  RESOURCE_PLACES,
  SHELF_KINDS,
  SHELF_LABELS,
  useCreateResource,
  useResourceCategories,
  useUpdateResource,
  type ResourceKind,
  type ResourcePlace,
  type ResourceRow,
  type ResourceShelf,
} from '../../data/resources';
import { AutoText } from '../../components/AutoText';
import { LoadingState } from '../../components/LoadingState';

const { SectionHeading, Card, Notice, Button, TextField, SelectField, Checkbox, Segmented } = TEC;

// "For" as one value: 'church', 'p:<purpose id>' or 'u:<unit id>'.
const scopeValue = (r: { purpose_id: string | null; unit_id: string | null }) =>
  r.unit_id ? `u:${r.unit_id}` : r.purpose_id ? `p:${r.purpose_id}` : 'church';

export function ResourceForm({ existing, onDone }: { existing?: ResourceRow; onDone?: () => void }) {
  const me = useMe();
  const units = useUnits();
  const purposes = usePurposes();
  const types = useProjectTypes();
  const categories = useResourceCategories();
  const create = useCreateResource();
  const update = useUpdateResource();
  const navigate = useNavigate();

  const [shelf, setShelf] = useState<ResourceShelf>(existing?.shelf ?? 'toolkit');
  const [kind, setKind] = useState<ResourceKind>(existing?.kind ?? 'sop');
  const [title, setTitle] = useState(existing?.title ?? '');
  const [summary, setSummary] = useState(existing?.summary ?? '');
  const [categoryId, setCategoryId] = useState(existing?.category_id ?? '');
  const [scope, setScope] = useState(existing ? scopeValue(existing) : '');
  const [preparedBy, setPreparedBy] = useState(existing?.prepared_by ?? '');
  const [review, setReview] = useState(existing?.review_every_months ? String(existing.review_every_months) : '12');
  const [places, setPlaces] = useState<ResourcePlace[]>((existing?.places ?? []) as ResourcePlace[]);
  const [typeId, setTypeId] = useState(existing?.project_type_id ?? '');

  if (me.isPending || units.isPending || categories.isPending) return <LoadingState />;

  // SOPs have their own writers (Purpose Heads and the Coordinator), so the kinds and the "For"
  // list depend on each other: a kind is offered only where this leader may write it.
  const scopesFor = (k: ResourceKind) => editableScopes(me.data, units.data ?? [], k);
  const anyScope = (x: ReturnType<typeof scopesFor>) => x.church || x.purposeIds.length > 0 || x.unitIds.length > 0;
  const kindOptions = SHELF_KINDS[shelf].filter((k) => anyScope(scopesFor(k)));
  const chosenKind = existing?.kind ?? (kindOptions.includes(kind) ? kind : kindOptions[0]);
  const scopes = scopesFor(chosenKind ?? 'guide');
  const unitsById = byId(units.data);
  const purposesById = byId(purposes.data);
  const scopeOptions = [
    ...(scopes.church ? [{ value: 'church', label: 'Whole church (every leader)' }] : []),
    ...scopes.purposeIds.map((p) => ({ value: `p:${p}`, label: `${purposesById.get(p)?.name ?? 'Purpose'} (its leaders)` })),
    ...scopes.unitIds.map((u) => ({ value: `u:${u}`, label: `${unitsById.get(u)?.name ?? 'Team'} (its leaders)` })),
  ];
  // When changing details, keep the current scope listed even if this leader could not add to it.
  if (existing && !scopeOptions.some((o) => o.value === scopeValue(existing))) {
    scopeOptions.unshift({ value: scopeValue(existing), label: 'As now' });
  }
  if (scopeOptions.length === 0) {
    return (
      <>
        <SectionHeading eyebrow="Leader resources" title="Add a resource" rule />
        <Notice tone="info">Resources are added by the G-Squad Coordinator, the Operations Lead, Purpose Heads and Team Leads. SOPs come from the Purpose Heads.</Notice>
      </>
    );
  }
  const chosenScope = scope || scopeOptions[0].value;
  const activeCategories = (categories.data ?? []).filter((c) => c.is_active || c.id === existing?.category_id);
  const chosenCategory = categoryId || activeCategories[0]?.id || '';
  const sop = chosenKind === 'sop';
  const reviewMonths = review.trim() ? Number(review) : null;
  const reviewBad = (sop && !reviewMonths) || (reviewMonths !== null && !(Number.isInteger(reviewMonths) && reviewMonths >= 1 && reviewMonths <= 60));
  const busy = create.isPending || update.isPending;

  const submit = () => {
    const purpose_id = chosenScope.startsWith('p:') ? chosenScope.slice(2) : null;
    const unit_id = chosenScope.startsWith('u:') ? chosenScope.slice(2) : null;
    const fields = {
      title: title.trim(),
      summary: summary.trim() || null,
      category_id: chosenCategory,
      purpose_id,
      unit_id,
      prepared_by: preparedBy.trim() || null,
      review_every_months: reviewMonths,
      places,
      // An event type only goes with the project pages place.
      project_type_id: places.includes('projects') && typeId ? typeId : null,
    };
    if (existing) {
      update.mutate({ id: existing.id, patch: fields }, { onSuccess: () => onDone?.() });
    } else if (me.data) {
      create.mutate(
        { ...fields, shelf, kind: chosenKind, church_id: me.data.churchId },
        { onSuccess: (id) => navigate(`/resources/${id}`) },
      );
    }
  };

  return (
    <>
      <SectionHeading eyebrow="Leader resources" title={existing ? 'Change details' : 'Add a resource'} rule>
        {existing ? existing.title : 'Describe it first; you add the link or file on the next screen.'}
      </SectionHeading>
      <Card>
        <form
          className="app-form"
          onSubmit={(e) => {
            e.preventDefault();
            submit();
          }}
        >
          {!existing && (
            <>
              <Segmented
                label="Shelf"
                options={[SHELF_LABELS.grow, SHELF_LABELS.toolkit]}
                value={SHELF_LABELS[shelf]}
                onChange={(v) => setShelf(v === SHELF_LABELS.grow ? 'grow' : 'toolkit')}
              />
              <SelectField
                id="res-kind"
                label="Kind"
                value={chosenKind}
                onChange={(e) => setKind(e.target.value as ResourceKind)}
                options={kindOptions.map((k) => ({ value: k, label: KIND_LABELS[k] }))}
              />
            </>
          )}
          <TextField id="res-title" label="Title" required maxLength={150} value={title} onChange={(e) => setTitle(e.target.value)} />
          <label className="tec-field" htmlFor="res-summary">
            <span>
              Summary <span className="tec-hint">(optional: what it is for, in a sentence or two)</span>
            </span>
            <AutoText id="res-summary" maxLength={1000} value={summary} onChange={(e) => setSummary(e.target.value)} />
          </label>
          <SelectField
            id="res-category"
            label="Category"
            value={chosenCategory}
            onChange={(e) => setCategoryId(e.target.value)}
            options={activeCategories.map((c) => ({ value: c.id, label: c.name }))}
          />
          <SelectField id="res-scope" label="For" hint="Who can read it" value={chosenScope} onChange={(e) => setScope(e.target.value)} options={scopeOptions} />
          <TextField
            id="res-prepared"
            label="Prepared by"
            hint="Optional, e.g. the Events committee, or the Purpose Head with the Team Leads"
            maxLength={120}
            value={preparedBy}
            onChange={(e) => setPreparedBy(e.target.value)}
          />
          <TextField
            id="res-review"
            label="Review every (months)"
            hint={sop ? 'Needed for an SOP: it shows "Review due" after this long' : 'Optional: leave empty for no review date'}
            inputMode="numeric"
            maxLength={2}
            value={review}
            onChange={(e) => setReview(e.target.value.replace(/[^0-9]/g, ''))}
          />
          {reviewBad && <Notice tone="warn">{sop ? 'An SOP needs a review period of 1 to 60 months.' : 'Use 1 to 60 months, or leave it empty.'}</Notice>}
          <fieldset className="app-fieldset">
            <legend>Also show it on</legend>
            {(Object.keys(RESOURCE_PLACES) as ResourcePlace[]).map((p) => (
              <Checkbox
                key={p}
                label={RESOURCE_PLACES[p]}
                checked={places.includes(p)}
                onChange={(e) => setPlaces((cur) => (e.target.checked ? [...cur, p] : cur.filter((x) => x !== p)))}
              />
            ))}
          </fieldset>
          {places.includes('projects') && (
            <SelectField
              id="res-type"
              label="Only on events of this type"
              value={typeId}
              onChange={(e) => setTypeId(e.target.value)}
              options={[{ value: '', label: 'Every project and event' }, ...(types.data ?? []).filter((t) => t.is_active).map((t) => ({ value: t.id, label: t.name }))]}
            />
          )}
          {(create.isError || update.isError) && <Notice tone="danger">{friendlyError(create.error ?? update.error)}</Notice>}
          <div className="tec-row" style={{ padding: 0 }}>
            <Button type="submit" variant="lime" icon="check" disabled={busy || !title.trim() || !chosenCategory || reviewBad}>
              {existing ? 'Save' : 'Next: add the link or file'}
            </Button>
            <Button type="button" variant="quiet" onClick={() => (existing ? onDone?.() : navigate('/resources'))}>
              Cancel
            </Button>
          </div>
        </form>
      </Card>
    </>
  );
}
