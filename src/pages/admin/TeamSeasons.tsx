// -------------------------------------------------------------------------------------
// Admin > Team needs through the year (/admin/team-needs, migration 59, Paul 5 Dec 2026).
//
// Team slots and team size are not fixed all year. Each team keeps its usual figures (units
// form), and a season replaces them for the months it covers. Every leader can read this page;
// the Operations Lead and G-Squad Coordinator add and remove seasons. Row-level security
// decides who may change them, and the database checks whole months, the one-year limit and
// overlaps; this screen only mirrors those rules for clear messages.
// -------------------------------------------------------------------------------------
import { useState, type ChangeEvent, type FormEvent } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { byId, isServingUnit, useUnits } from '../../data/reference';
import { checkSeason, londonToday, monthRange, needsFor, useSeasonActions, useTeamSeasons, type SeasonInput } from '../../data/teamSeasons';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';

const { SectionHeading, Card, Notice, Button, TextField, SelectField, DataTable } = TEC;

const EMPTY: SeasonInput = { unit_id: '', label: '', from: '', to: '', monthly_need: '', target_headcount: '' };

export function TeamSeasons() {
  const me = useMe();
  const units = useUnits();
  const seasons = useTeamSeasons();
  const { add, remove } = useSeasonActions();
  const [v, setV] = useState<SeasonInput>(EMPTY);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const set = <K extends keyof SeasonInput>(k: K, val: SeasonInput[K]) => setV((cur) => ({ ...cur, [k]: val }));

  // Display only: unit_need_seasons_write lets these two roles in (the database decides).
  const canEdit = hasRole(me.data, 'operations_lead', 'gsquad_coordinator');
  // The Leadership team has no slots (migration 58), so it is never offered.
  const teams = (units.data ?? []).filter(isServingUnit);
  const unitMap = byId(units.data);
  const today = londonToday();

  if (units.isPending || seasons.isPending) return <LoadingState />;
  if (units.isError || seasons.isError)
    return <Notice tone="danger" title="Not loaded">{friendlyError(units.error ?? seasons.error)}</Notice>;

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    const found = checkSeason(v, seasons.data ?? []);
    setErrors(found);
    if (Object.keys(found).length === 0) add.mutate(v, { onSuccess: () => setV(EMPTY) });
  }
  const hint = (k: string, fallback?: string) => (errors[k] ? `– ${errors[k]}` : fallback);

  return (
    <>
      <SectionHeading eyebrow="Administration" title="Team needs through the year" rule>
        A team's slots a month and target size are not the same all year. Each team keeps its usual figures; a season
        replaces them for the months it covers. Spare capacity and the dashboards use the month's own figures.
      </SectionHeading>
      <p style={{ margin: 0 }}>
        <Link to="/admin">Reference forms</Link>
      </p>

      {/* This month, team by team: the figures in use now, and where they come from. */}
      <Card title="This month">
        <DataTable
          columns={[
            { key: 'team', label: 'Team' },
            { key: 'need', label: 'Slots a month', align: 'right' },
            { key: 'target', label: 'Target size', align: 'right' },
            { key: 'from', label: 'From' },
          ]}
          rows={teams.map((u) => {
            const n = needsFor(u, seasons.data ?? [], today);
            return {
              id: u.id,
              team: u.name,
              need: n.monthly_need,
              target: n.target_headcount ?? '–',
              from: n.season ? `Season: ${n.season.label}` : 'Usual figures',
            };
          })}
        />
      </Card>

      <Card title="Seasons">
        {(seasons.data ?? []).length === 0 ? (
          <p style={{ margin: 0 }}>No seasons yet: every team uses its usual figures all year.</p>
        ) : (
          <DataTable
            columns={[
              { key: 'team', label: 'Team' },
              { key: 'label', label: 'Season' },
              { key: 'months', label: 'Months' },
              { key: 'need', label: 'Slots a month', align: 'right' },
              { key: 'target', label: 'Target size', align: 'right' },
              ...(canEdit ? [{ key: 'actions', label: '' }] : []),
            ]}
            rows={(seasons.data ?? []).map((s) => {
              const u = unitMap.get(s.unit_id);
              return {
                id: s.id,
                team: u?.name ?? 'Team',
                label: s.label,
                months: monthRange(s),
                // The usual figure beside it, so the change is clear.
                need: `${s.monthly_need} (usual ${u?.regular_monthly_need ?? '–'})`,
                target: s.target_headcount === null ? 'Usual' : `${s.target_headcount} (usual ${u?.target_headcount ?? '–'})`,
                actions: canEdit ? (
                  <Button
                    type="button"
                    variant="secondary"
                    size="sm"
                    disabled={remove.isPending}
                    aria-label={`Remove the ${s.label} season for ${u?.name ?? 'this team'}`}
                    onClick={() => remove.mutate(s.id)}
                  >
                    Remove
                  </Button>
                ) : null,
              };
            })}
          />
        )}
        {remove.isError && <Notice tone="danger" title="Not removed">{friendlyError(remove.error)}</Notice>}
      </Card>

      {canEdit ? (
        <Card title="Add a season">
          <form className="app-form" onSubmit={onSubmit} noValidate>
            <div className="tec-fields">
              <SelectField
                id="s-unit"
                label="Team"
                hint={hint('unit_id')}
                required
                value={v.unit_id}
                onChange={(e: ChangeEvent<HTMLSelectElement>) => set('unit_id', e.target.value)}
                options={[{ value: '', label: 'Choose a team' }, ...teams.map((u) => ({ value: u.id, label: u.name }))]}
              />
              <TextField id="s-label" label="Season" hint={hint('label', 'e.g. Christmas, Summer holidays')} required maxLength={60}
                value={v.label} onChange={(e: ChangeEvent<HTMLInputElement>) => set('label', e.target.value)} />
              <TextField id="s-from" label="First month" hint={hint('from')} type="month" required
                value={v.from} onChange={(e: ChangeEvent<HTMLInputElement>) => set('from', e.target.value)} />
              <TextField id="s-to" label="Last month" hint={hint('to', 'Up to 12 months in all')} type="month" required min={v.from || undefined}
                value={v.to} onChange={(e: ChangeEvent<HTMLInputElement>) => set('to', e.target.value)} />
              <TextField id="s-need" label="Slots needed a month" hint={hint('monthly_need')} type="number" min={0} max={500} required
                value={v.monthly_need} onChange={(e: ChangeEvent<HTMLInputElement>) => set('monthly_need', e.target.value)} />
              <TextField id="s-target" label="Target team size" hint={hint('target_headcount', '(optional; empty keeps the usual size)')} type="number" min={0} max={500}
                value={v.target_headcount} onChange={(e: ChangeEvent<HTMLInputElement>) => set('target_headcount', e.target.value)} />
            </div>
            {add.isError && <Notice tone="danger" title="Not saved">{friendlyError(add.error)}</Notice>}
            <div>
              <Button type="submit" variant="primary" disabled={add.isPending}>
                {add.isPending ? 'Saving…' : 'Add season'}
              </Button>
            </div>
          </form>
        </Card>
      ) : (
        <Notice tone="info">Seasons are kept by the Operations Lead or the G-Squad Coordinator.</Notice>
      )}
    </>
  );
}
