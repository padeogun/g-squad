// -------------------------------------------------------------------------------------
// TECi: the TECi Coordinator's list of G-Squad members who are in or have been through TECi,
// with each member's stage and whether it has been verified. The TECi Coordinator verifies
// stages and adds new members who have completed a TECi level but are not in a team yet
// (decision of 23 Oct 2026). Others who can open the page (G-Squad Coordinator, Resident
// Pastor, Operations Lead) see it read-only; the Operations Lead may also add a graduate.
// The database decides every change (migration 22); this screen only offers what it allows.
// -------------------------------------------------------------------------------------
import { useState, type FormEvent } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { byId, useTeciStages } from '../../data/reference';
import { teciOrder, useAddGraduate, useTeciPeople, useVerifyTeci, type TeciPerson } from '../../data/teci';
import { shortDate } from '../../data/sundays';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';
import { BentoRing } from '../../components/BentoRing';
import { Tabs, type TabItem } from '../../components/Tabs';

const { SectionHeading, Card, Notice, StatTile, Chip, SelectField, TextField, Button } = TEC;

type TeciFilter = 'teci' | 'unverified' | 'none' | 'all';

// A timestamp's calendar day in London (YYYY-MM-DD), so a verification made just after
// midnight in summer time is not shown as the day before.
const londonDay = (ts: string) => new Date(ts).toLocaleDateString('en-CA', { timeZone: 'Europe/London' });

export function Teci() {
  const me = useMe();
  const people = useTeciPeople();
  const stages = useTeciStages();
  const verify = useVerifyTeci();
  const [show, setShow] = useState<TeciFilter>('teci');
  const [addOpen, setAddOpen] = useState(false);
  // Stage picked per person before pressing Verify (defaults to their current stage).
  const [picked, setPicked] = useState<Record<string, string>>({});

  const isTeci = hasRole(me.data, 'teci_coordinator');
  const mayAdd = hasRole(me.data, 'teci_coordinator', 'operations_lead');
  const allowed = hasRole(me.data, 'teci_coordinator', 'gsquad_coordinator', 'resident_pastor', 'operations_lead');
  const stageMap = byId(stages.data);
  const stageLabel = (id: string | null) => {
    const s = id ? stageMap.get(id) : undefined;
    return s ? `${s.stage_no}. ${s.name}` : '–';
  };

  const all = people.data ?? [];
  const inTeci = all.filter((p) => p.teci_stage_id);
  const unverified = inTeci.filter((p) => !p.teci_verified_at);
  const verifiedCount = inTeci.length - unverified.length;
  const verifiedPct = inTeci.length > 0 ? Math.round((verifiedCount / inTeci.length) * 100) : 0;
  const shown = all
    .filter((p) =>
      show === 'teci' ? !!p.teci_stage_id : show === 'unverified' ? !!p.teci_stage_id && !p.teci_verified_at : show === 'none' ? !p.teci_stage_id : true,
    )
    .sort(teciOrder);

  const filterTabs: TabItem<TeciFilter>[] = [
    { id: 'teci', label: 'In TECi', count: people.data ? inTeci.length : undefined },
    { id: 'unverified', label: 'Awaiting', count: people.data ? unverified.length : undefined },
    { id: 'none', label: 'Not started', count: people.data ? all.length - inTeci.length : undefined },
    { id: 'all', label: 'Everyone', count: people.data ? all.length : undefined },
  ];

  if (me.isPending) return <LoadingState variant="page" />;
  if (!allowed)
    return (
      <>
        <SectionHeading eyebrow="People and Teams" title="TECi" rule />
        <Notice tone="info">The TECi list is kept by the TECi Coordinator.</Notice>
      </>
    );

  return (
    <>
      <section className="bento-hero-grid" aria-label="TECi overview">
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">People and Teams</span>
              <h1 className="bento-hero-title">TECi</h1>
              <p className="bento-hero-sub">
                G-Squad members in or through TEC&apos;s training programme, and whether each stage has been verified.
              </p>
            </div>
            {/* SECURITY REVIEW 13 (S08): counts appear only once the list has loaded. */}
            {people.data && <BentoRing pct={verifiedPct} label="Verified" />}
          </div>

          {people.data && (
            <dl className="bento-hero-metrics">
              <div>
                <dt>In TECi</dt>
                <dd>{inTeci.length}</dd>
                <span>in or through</span>
              </div>
              <div>
                <dt>Verified</dt>
                <dd>{verifiedCount}</dd>
                <span>stages confirmed</span>
              </div>
              <div>
                <dt>Awaiting</dt>
                <dd>{unverified.length}</dd>
                <span>need check</span>
              </div>
            </dl>
          )}

          <div className="bento-hero-actions">
            {mayAdd && (
              <button
                type="button"
                className="tec-btn tec-btn-lime tec-btn-sm"
                aria-expanded={addOpen}
                onClick={() => setAddOpen((open) => !open)}
              >
                {addOpen ? 'Hide add graduate' : '+ Add a graduate'}
              </button>
            )}
            <Link to="/teci/invite" className="bento-hero-ghost">
              KYC invites
            </Link>
            <Link to="/members" className="bento-hero-ghost">
              Members
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          {people.data && (
            <div className="bento-signals">
              <StatTile
                label="Awaiting verification"
                value={unverified.length}
                note="stages to verify"
                tone={unverified.length ? 'danger' : 'default'}
              />
              <StatTile label="Not started" value={all.length - inTeci.length} note="no TECi stage yet" />
              <StatTile label="Total members" value={all.length} note="in scope" />
            </div>
          )}
          <Card title="Filter list">
            <Tabs label="Show TECi members" items={filterTabs} value={show} onChange={setShow} idPrefix="teci-filter" />
          </Card>
        </div>
      </section>

      {mayAdd && addOpen && <AddGraduate stages={stages.data ?? []} />}

      {verify.isError && (
        <Notice tone="danger" title="Not verified">
          {friendlyError(verify.error)}
        </Notice>
      )}
      <Card title={`Members (${shown.length})`}>
        {people.isPending && <LoadingState variant="table" />}
        {people.error && <Notice tone="danger">{friendlyError(people.error)}</Notice>}
        {people.data && shown.length === 0 && (
          <div className="app-empty">
            <p className="app-empty-title">No one to show</p>
            <p className="app-empty-body">Try another filter tab above.</p>
          </div>
        )}
        {shown.length > 0 && (
          <DataTable
            columns={[
              { key: 'name', label: 'Name' },
              { key: 'stage', label: 'TECi stage' },
              { key: 'verified', label: 'Verified' },
              ...(isTeci ? [{ key: 'action', label: 'Verify' }] : []),
            ]}
            rows={shown.map((p: TeciPerson) => {
              const name = `${p.first_name} ${p.surname}`;
              const choice = picked[p.id] ?? p.teci_stage_id ?? '';
              return {
                id: p.id,
                name: <Link to={`/members/${p.id}`}>{name}</Link>,
                stage: stageLabel(p.teci_stage_id),
                verified: !p.teci_stage_id ? (
                  <span className="type-caption">–</span>
                ) : p.teci_verified_at ? (
                  <Chip tone="ok">{`Verified ${shortDate(londonDay(p.teci_verified_at))}`}</Chip>
                ) : (
                  <Chip tone="warn">Not verified</Chip>
                ),
                action: (
                  <div className="app-inline-row">
                    <SelectField
                      id={`teci-stage-${p.id}`}
                      label={`TECi stage for ${name}`}
                      className="app-cell-field"
                      value={choice}
                      onChange={(e) => setPicked((cur) => ({ ...cur, [p.id]: e.target.value }))}
                      options={[{ value: '', label: 'Choose a stage' }, ...(stages.data ?? []).map((s) => ({ value: s.id, label: `${s.stage_no}. ${s.name}` }))]}
                    />
                    <Button
                      size="sm"
                      variant="secondary"
                      aria-label={`Verify ${name}'s TECi stage`}
                      // Nothing to do when this exact stage is already verified.
                      disabled={!choice || verify.isPending || (choice === p.teci_stage_id && !!p.teci_verified_at)}
                      onClick={() => verify.mutate({ personId: p.id, stageId: choice })}
                    >
                      Verify
                    </Button>
                  </div>
                ),
              };
            })}
          />
        )}
      </Card>
    </>
  );
}

// ---------- Add a TECi graduate who is not in a team yet ----------
function AddGraduate({ stages }: { stages: { id: string; stage_no: number; name: string }[] }) {
  const add = useAddGraduate();
  const blank = { first_name: '', surname: '', email: '', teci_stage_id: '' };
  const [v, setV] = useState(blank);
  const [open, setOpen] = useState(false);
  const ready = v.first_name.trim() && v.surname.trim() && v.teci_stage_id && (!v.email.trim() || v.email.includes('@'));

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (ready) add.mutate(v, { onSuccess: () => setV(blank) });
  }

  if (!open)
    return (
      <div>
        <Button variant="primary" icon="plus" onClick={() => setOpen(true)}>
          Add a TECi graduate
        </Button>
      </div>
    );
  return (
    <Card title="Add a TECi graduate" tone="tint">
      <form className="app-form" onSubmit={onSubmit} noValidate>
        <p className="type-caption" style={{ margin: 0 }}>
          For someone joining G-Squad after completing a TECi level who is not in a team yet. Only their name, email address and
          stage are recorded here; the Operations Lead adds them to a team, and their Team Lead then completes their details.
        </p>
        <div className="tec-fields">
          <TextField id="g-first" label="First name" required maxLength={100} value={v.first_name} onChange={(e) => setV({ ...v, first_name: e.target.value })} />
          <TextField id="g-surname" label="Surname" required maxLength={100} value={v.surname} onChange={(e) => setV({ ...v, surname: e.target.value })} />
          <TextField id="g-email" label="Email address" hint="(optional)" type="email" maxLength={254} value={v.email} onChange={(e) => setV({ ...v, email: e.target.value })} />
          <SelectField
            id="g-stage"
            label="TECi stage completed"
            required
            value={v.teci_stage_id}
            onChange={(e) => setV({ ...v, teci_stage_id: e.target.value })}
            options={[{ value: '', label: 'Choose a stage' }, ...stages.map((s) => ({ value: s.id, label: `${s.stage_no}. ${s.name}` }))]}
          />
        </div>
        {add.isError && (
          <Notice tone="danger" title="Not added">
            {friendlyError(add.error)}
          </Notice>
        )}
        {add.isSuccess && <Notice tone="ok" title="Added">They now appear in the list below.</Notice>}
        <div className="tec-row" style={{ padding: 0 }}>
          <Button type="submit" variant="primary" disabled={!ready || add.isPending}>
            {add.isPending ? 'Adding…' : 'Add'}
          </Button>
          <Button type="button" variant="quiet" onClick={() => setOpen(false)}>
            Close
          </Button>
        </div>
      </form>
    </Card>
  );
}
