// -------------------------------------------------------------------------------------
// Capacity calendar: spare serving slots per unit per month for a year (slots members offer,
// split across their units and reduced by holidays, minus the unit's regular monthly need and
// project demand). Negative means a shortfall to plan for (R6 asks for an action before a
// project with a shortfall is approved). Figures only; no names.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { CAPACITY_ROLES, useCapacity } from '../../data/dashboards';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';
import { BentoRing } from '../../components/BentoRing';

const { SectionHeading, Card, Notice, StatTile } = TEC;

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

export function Capacity() {
  const me = useMe();
  const allowed = hasRole(me.data, ...CAPACITY_ROLES);
  const [year, setYear] = useState(() => new Date().getFullYear() + 1);
  const cap = useCapacity(year, allowed);

  // unit -> 12 monthly figures
  const byUnit = new Map<string, (number | null)[]>();
  for (const r of cap.data ?? []) {
    const row = byUnit.get(r.unit_name) ?? Array<number | null>(12).fill(null);
    row[Number(r.month.slice(5, 7)) - 1] = Math.round(Number(r.spare) * 10) / 10;
    byUnit.set(r.unit_name, row);
  }

  if (me.isPending) return <LoadingState variant="page" />;

  if (!allowed) {
    return (
      <>
        <SectionHeading eyebrow="Planning" title="Capacity calendar" rule>
          Spare serving slots per unit each month. A minus figure is a shortfall to plan for.
        </SectionHeading>
        <Notice tone="info">The capacity calendar is for the leadership group and the Operations Lead.</Notice>
      </>
    );
  }

  const unitCount = byUnit.size;
  const rowsList = [...byUnit.values()];
  const shortfallMonths = rowsList.reduce((n, row) => n + row.filter((v) => v !== null && v < 0).length, 0);
  const tightMonths = rowsList.reduce((n, row) => n + row.filter((v) => v !== null && v >= 0 && v < 2).length, 0);
  const unitsWithShortfall = rowsList.filter((row) => row.some((v) => v !== null && v < 0)).length;
  const healthyPct = unitCount > 0 ? Math.round(((unitCount - unitsWithShortfall) / unitCount) * 100) : 0;

  return (
    <>
      <section className="bento-hero-grid" aria-label={`Capacity calendar ${year}`}>
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">Planning</span>
              <h1 className="bento-hero-title">Capacity · {year}</h1>
              <p className="bento-hero-sub">
                Spare serving slots per unit each month. A minus figure is a shortfall to plan for before approving projects.
              </p>
            </div>
            {unitCount > 0 && <BentoRing pct={healthyPct} label="Clear" />}
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>Units tracked</dt>
              <dd>{unitCount}</dd>
              <span>active serving</span>
            </div>
            <div>
              <dt>Shortfall mos</dt>
              <dd>{shortfallMonths}</dd>
              <span>below zero</span>
            </div>
            <div>
              <dt>Tight months</dt>
              <dd>{tightMonths}</dd>
              <span>under 2 spare</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            <button type="button" className="bento-hero-ghost" aria-label={`Show ${year - 1}`} onClick={() => setYear(year - 1)}>
              ‹ {year - 1}
            </button>
            <button type="button" className="bento-hero-ghost" aria-label={`Show ${year + 1}`} onClick={() => setYear(year + 1)}>
              {year + 1} ›
            </button>
            <Link to="/rota" className="tec-btn tec-btn-lime tec-btn-sm">
              Rota
            </Link>
            <Link to="/year-plan" className="bento-hero-ghost">
              Year plan
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <div className="bento-signals">
            <StatTile label="Units clear" value={unitCount - unitsWithShortfall} note={`no shortfall in ${year}`} />
            <StatTile
              label="Units short"
              value={unitsWithShortfall}
              note="at least one month short"
              tone={unitsWithShortfall ? 'danger' : 'default'}
            />
            <StatTile
              label="Tight months"
              value={tightMonths}
              note="under 2 slots spare"
              tone={tightMonths ? 'brand' : 'default'}
            />
          </div>
          <Card title="Reading the grid">
            <p className="type-caption" style={{ margin: 0 }}>
              <strong>Red</strong> marks a shortfall; <strong>amber</strong> marks under 2 spare slots; <strong>green</strong>{' '}
              means healthy headroom. Figures update automatically as rotas, holidays and project demand change.
            </p>
          </Card>
        </div>
      </section>

      <Card title={`Spare slots by month · ${year}`}>
        {cap.isPending && <LoadingState variant="table" />}
        {cap.error && <Notice tone="danger">{friendlyError(cap.error)}</Notice>}
        {cap.data && byUnit.size === 0 && <p>No active units yet.</p>}
        {byUnit.size > 0 && (
          <div className="tec-table-wrap">
            <table className="tec-table app-capacity">
              <caption className="type-caption">Spare slots by month, {year}</caption>
              <thead>
                <tr>
                  <th scope="col">Unit</th>
                  {MONTHS.map((m) => (
                    <th scope="col" key={m}>
                      {m}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {[...byUnit].map(([unit, row]) => (
                  <tr key={unit}>
                    <th scope="row">{unit}</th>
                    {row.map((v, i) => (
                      <td key={i} className={v === null ? '' : v < 0 ? 'app-cap-short' : v < 2 ? 'app-cap-tight' : 'app-cap-ok'}>
                        {v === null ? '–' : v}
                      </td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>
    </>
  );
}
