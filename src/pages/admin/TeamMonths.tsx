// -------------------------------------------------------------------------------------
// Admin > Team needs through the year (/admin/team-needs, migration 60, Paul 5 Dec 2026).
//
// Team slots and team size are not fixed all year. Each team keeps its usual figures (units
// form) and can have its own slots and target size for each month of a year. Every leader can
// read this page; the Operations Lead and G-Squad Coordinator change it. Row-level security
// decides who may change values, and the database checks them; this screen only mirrors those
// rules for clear messages.
// -------------------------------------------------------------------------------------
import { useState, type ChangeEvent } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { byId, isServingUnit, useUnits } from '../../data/reference';
import { checkGrid, londonToday, monthLabel, needsFor, toChanges, useMonthNeeds, useSaveMonthNeeds, yearGrid, type MonthRow } from '../../data/teamMonths';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';

const { SectionHeading, Card, Notice, Button, TextField, SelectField } = TEC;

export function TeamMonths() {
  const me = useMe();
  const units = useUnits();
  const values = useMonthNeeds();
  const save = useSaveMonthNeeds();
  const today = londonToday();
  const thisYear = Number(today.slice(0, 4));
  const [unitId, setUnitId] = useState('');
  const [year, setYear] = useState(thisYear);
  // The grid being edited: null until the leader types, so it shows the saved values.
  const [edited, setEdited] = useState<MonthRow[] | null>(null);
  const [errors, setErrors] = useState<Record<string, string>>({});

  // Display only: unit_month_needs_write lets these two roles in (the database decides).
  const canEdit = hasRole(me.data, 'operations_lead', 'gsquad_coordinator');
  // The Leadership team has no slots (migration 58), so it is never offered.
  const teams = (units.data ?? []).filter(isServingUnit);
  const unit = byId(units.data).get(unitId);

  if (units.isPending || values.isPending) return <LoadingState />;
  if (units.isError || values.isError)
    return <Notice tone="danger" title="Not loaded">{friendlyError(units.error ?? values.error)}</Notice>;

  const saved = values.data ?? [];
  const rows = edited ?? (unit ? yearGrid(unit, saved, year) : []);
  const setCell = (month: string, k: 'monthly_need' | 'target_headcount', val: string) => {
    save.reset();
    setEdited(rows.map((r) => (r.month === month ? { ...r, [k]: val } : r)));
  };
  // Changing team or year starts again from what is saved.
  const pick = (u: string, y: number) => {
    setUnitId(u);
    setYear(y);
    setEdited(null);
    setErrors({});
    save.reset();
  };

  function onSave() {
    if (!unit) return;
    const found = checkGrid(rows);
    setErrors(found);
    if (Object.keys(found).length === 0) save.mutate(toChanges(unit, rows, saved), { onSuccess: () => setEdited(null) });
  }

  return (
    <>
      <SectionHeading eyebrow="Administration" title="Team needs through the year" rule>
        A team's slots a month and target size are not the same all year. Each team keeps its usual figures, and can have its
        own for any month. Spare capacity and the dashboards use the month's own figures.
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
            const n = needsFor(u, saved, today);
            return { id: u.id, team: u.name, need: n.monthly_need, target: n.target_headcount ?? '–', from: n.own ? "This month's own" : 'Usual figures' };
          })}
        />
      </Card>

      <Card title="Month by month">
        <div className="tec-fields">
          <SelectField
            id="tm-unit"
            label="Team"
            value={unitId}
            onChange={(e: ChangeEvent<HTMLSelectElement>) => pick(e.target.value, year)}
            options={[{ value: '', label: 'Choose a team' }, ...teams.map((u) => ({ value: u.id, label: u.name }))]}
          />
          <SelectField
            id="tm-year"
            label="Year"
            value={String(year)}
            onChange={(e: ChangeEvent<HTMLSelectElement>) => pick(unitId, Number(e.target.value))}
            options={[thisYear - 1, thisYear, thisYear + 1, thisYear + 2].map((y) => ({ value: String(y), label: String(y) }))}
          />
        </div>
        {unit && (
          <>
            <p className="type-caption" style={{ margin: 0 }}>
              Usual figures for {unit.name}: {unit.regular_monthly_need} slots a month, target size {unit.target_headcount ?? 'not set'}. A month left at the usual
              figures follows them if they change.
            </p>
            <DataTable
              columns={[
                { key: 'month', label: 'Month' },
                { key: 'need', label: 'Slots a month' },
                { key: 'target', label: 'Target size' },
              ]}
              rows={rows.map((r) => ({
                id: r.month,
                month: monthLabel(r.month),
                need: (
                  <TextField id={`tm-need-${r.month}`} label={`Slots in ${monthLabel(r.month)}`} hint={errors[r.month] ? `– ${errors[r.month]}` : undefined}
                    type="number" min={0} max={500} disabled={!canEdit} value={r.monthly_need}
                    onChange={(e: ChangeEvent<HTMLInputElement>) => setCell(r.month, 'monthly_need', e.target.value)} />
                ),
                target: (
                  <TextField id={`tm-target-${r.month}`} label={`Target size in ${monthLabel(r.month)}`} type="number" min={0} max={500}
                    disabled={!canEdit} value={r.target_headcount}
                    onChange={(e: ChangeEvent<HTMLInputElement>) => setCell(r.month, 'target_headcount', e.target.value)} />
                ),
              }))}
            />
            {save.isError && <Notice tone="danger" title="Not saved">{friendlyError(save.error)}</Notice>}
            {save.isSuccess && <Notice tone="ok" title="Saved">The months for {unit.name} in {year} are saved.</Notice>}
            {canEdit ? (
              <div>
                <Button type="button" variant="primary" disabled={save.isPending || !edited} onClick={onSave}>
                  {save.isPending ? 'Saving…' : 'Save months'}
                </Button>
              </div>
            ) : (
              <Notice tone="info">Monthly figures are kept by the Operations Lead or the G-Squad Coordinator.</Notice>
            )}
          </>
        )}
      </Card>
    </>
  );
}
