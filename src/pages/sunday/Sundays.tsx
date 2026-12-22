// -------------------------------------------------------------------------------------
// Sunday Operations (Bento Command layout): asymmetric hero highlighting the next
// upcoming Sunday alongside status summary tiles, a toggleable Set-up card, a 2-column
// Coming Sundays DateBlock bento grid, and Past Sundays in a paginated DataTable.
// -------------------------------------------------------------------------------------
import { useState, type FormEvent } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { finaliseDeadline, mediumDate, nextSunday, shortDate, todayIso, useSundays, type Grid } from '../../data/sundays';
import { hasRole, useMe } from '../../auth/useMe';
import { GridStatus } from './GridStatus';
import { LoadingState } from '../../components/LoadingState';
import { ResourcesHere } from '../../components/ResourcesHere';

const { Card, Button, TextField, Notice, DateBlock, StatTile } = TEC;

const MONTHS_SHORT = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'] as const;

function dateParts(isoDate: string): { day: number; month: string } {
  const [, m, d] = isoDate.split('-').map(Number);
  return { day: d || 1, month: MONTHS_SHORT[(m || 1) - 1] ?? '' };
}

export function Sundays() {
  const me = useMe();
  const sundays = useSundays();
  const canBuild = hasRole(me.data, 'operations_lead');
  // Read once per screen visit (React render functions must not read the clock directly).
  const [today] = useState(todayIso);
  const [setupOpen, setSetupOpen] = useState(false);
  const coming = (sundays.data ?? []).filter((g) => g.service_date >= today).reverse(); // soonest first
  const past = (sundays.data ?? []).filter((g) => g.service_date < today);

  // Open the set-up card automatically when the Operations Lead has no coming Sundays yet.
  const showSetup = canBuild && (setupOpen || (sundays.isSuccess && coming.length === 0));
  const nextGrid = coming[0] ?? null;
  const approvedCount = coming.filter((g) => g.status === 'approved').length;
  const draftCount = coming.filter((g) => g.status === 'draft').length;
  const awaitingCount = coming.filter((g) => g.status === 'finalised').length;

  const table = (list: Grid[]) => (
    <DataTable
      columns={[
        { key: 'date', label: 'Sunday' },
        { key: 'theme', label: 'Theme' },
        { key: 'status', label: 'Status' },
        { key: 'deadline', label: 'Finalise by' },
        { key: 'open', label: '' },
      ]}
      rows={list.map((g) => ({
        id: g.id,
        date: (
          <Link to={`/sundays/${g.id}`} className="app-row-link">
            {mediumDate(g.service_date)}
          </Link>
        ),
        theme: g.theme ?? '',
        status: <GridStatus grid={g} />,
        deadline: shortDate(finaliseDeadline(g.service_date)),
        open: (
          <Link to={`/sundays/${g.id}`} className="app-open-link">
            Open →
          </Link>
        ),
      }))}
    />
  );

  return (
    <>
      <section className="bento-hero-grid" aria-label="Sunday Operations overview">
        <div className="bento-hero-card">
          <div className="bento-hero-copy">
            <span className="bento-hero-eyebrow">Sundays and events</span>
            <h1 className="bento-hero-title">Sunday Operations</h1>
            <p className="bento-hero-sub">
              One service each Sunday. Build the grid, finalise by Thursday, and approve.
            </p>
          </div>

          {nextGrid && (
            <div className="bento-hero-sunday">
              <div className="bento-hero-sunday-head">
                <span className="bento-hero-sunday-label">
                  Next · {mediumDate(nextGrid.service_date)}
                </span>
                <GridStatus grid={nextGrid} />
              </div>
              {nextGrid.theme && <p className="bento-hero-sunday-note">{nextGrid.theme}</p>}
              <p className="bento-hero-sunday-note">
                Finalise by {shortDate(finaliseDeadline(nextGrid.service_date))}
              </p>
            </div>
          )}

          <div className="bento-hero-actions">
            {nextGrid && (
              <Link to={`/sundays/${nextGrid.id}`} className="tec-btn tec-btn-lime tec-btn-sm">
                Open next grid →
              </Link>
            )}
            {canBuild && (
              <button
                type="button"
                className="bento-hero-ghost"
                aria-expanded={showSetup}
                onClick={() => setSetupOpen((open) => !open)}
              >
                {showSetup ? 'Hide set-up' : '+ Set up a Sunday'}
              </button>
            )}
            <Link to="/rota" className="bento-hero-ghost">
              Rota
            </Link>
            <Link to="/attendance" className="bento-hero-ghost">
              Attendance
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <div className="bento-signals">
            <StatTile label="Coming Sundays" value={sundays.data ? coming.length : '–'} note="scheduled ahead" />
            <StatTile
              label="Approved"
              value={sundays.data ? approvedCount : '–'}
              note={awaitingCount ? `${awaitingCount} awaiting approval` : 'ready for Sunday'}
            />
            <StatTile
              label="Drafts"
              value={sundays.data ? draftCount : '–'}
              note="still being built"
            />
          </div>
          <ResourcesHere place="sunday_operations" />
        </div>
      </section>

      {showSetup && <SetUpSunday existing={(sundays.data ?? []).map((g) => g.service_date)} />}

      <Card title={`Coming Sundays (${coming.length})`}>
        {sundays.isPending && <LoadingState variant="table" />}
        {sundays.error && <Notice tone="danger">{friendlyError(sundays.error)}</Notice>}
        {sundays.data && coming.length === 0 && (
          <div className="app-empty">
            <p className="app-empty-title">No Sundays set up yet</p>
            <p className="app-empty-body">Coming Sunday service grids will appear here once set up.</p>
          </div>
        )}
        {coming.length > 0 && (
          <ul className="bento-sunday-grid" aria-label="Coming Sundays">
            {coming.map((g) => {
              const { day, month } = dateParts(g.service_date);
              return (
                <li key={g.id} className="app-sunday-item bento-sunday-card">
                  <DateBlock day={day} month={month} />
                  <div className="app-sunday-main">
                    <div className="app-sunday-top">
                      <Link to={`/sundays/${g.id}`} className="app-sunday-title">
                        {mediumDate(g.service_date)}
                      </Link>
                      <GridStatus grid={g} />
                    </div>
                    {g.theme && <p className="app-sunday-theme">{g.theme}</p>}
                    <p className="type-caption app-sunday-meta">
                      Finalise by {shortDate(finaliseDeadline(g.service_date))}
                    </p>
                  </div>
                  <div className="app-sunday-action">
                    <Link to={`/sundays/${g.id}`} className="tec-btn tec-btn-secondary tec-btn-sm">
                      Open grid →
                    </Link>
                  </div>
                </li>
              );
            })}
          </ul>
        )}
      </Card>
      {past.length > 0 && <Card title={`Past Sundays (${past.length})`}>{table(past)}</Card>}
    </>
  );
}

// ---------- Set up a Sunday (Operations Lead) ----------
function SetUpSunday({ existing }: { existing: string[] }) {
  const qc = useQueryClient();
  const navigate = useNavigate();
  const [date, setDate] = useState(() => {
    let d = nextSunday();
    while (existing.includes(d)) d = nextSunday(new Date(new Date(`${d}T12:00:00Z`).getTime() + 86_400_000));
    return d;
  });
  const [starts, setStarts] = useState('10:00');
  const [ends, setEnds] = useState('12:40');
  const [theme, setTheme] = useState('');
  const [error, setError] = useState('');

  const create = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase.rpc('create_sunday_service', {
        p_date: date,
        p_starts: starts,
        p_ends: ends,
        p_theme: theme.trim() || (null as unknown as string),
      });
      if (error) throw error;
      return data as string;
    },
    onSuccess: (gridId) => {
      qc.invalidateQueries({ queryKey: ['grids'] });
      navigate(`/sundays/${gridId}`);
    },
  });

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (new Date(`${date}T12:00:00Z`).getUTCDay() !== 0) return setError('Choose a Sunday.');
    if (existing.includes(date)) return setError('That Sunday already has a grid.');
    if (ends <= starts) return setError('The service must end after it starts.');
    setError('');
    create.mutate();
  }

  return (
    <Card title="Set up a Sunday" tone="tint">
      <form className="app-form" onSubmit={onSubmit} noValidate>
        <div className="tec-fields">
          <TextField id="sun-date" label="Sunday" type="date" required value={date} onChange={(e) => setDate(e.target.value)} />
          <TextField id="sun-start" label="Starts" type="time" required value={starts} onChange={(e) => setStarts(e.target.value)} />
          <TextField id="sun-end" label="Ends" type="time" required value={ends} onChange={(e) => setEnds(e.target.value)} />
          <TextField id="sun-theme" label="Theme" hint="(optional)" maxLength={200} value={theme} onChange={(e) => setTheme(e.target.value)} />
        </div>
        {(error || create.isError) && (
          <Notice tone="danger" title="Not set up">
            {error || friendlyError(create.error)}
          </Notice>
        )}
        <div>
          <Button type="submit" variant="primary" icon="calendar" disabled={create.isPending}>
            {create.isPending ? 'Setting up…' : 'Set up this Sunday'}
          </Button>
        </div>
      </form>
    </Card>
  );
}
