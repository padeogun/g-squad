// -------------------------------------------------------------------------------------
// Time off (/absences, migration 50). Every signed-in leader can:
//   * book time off and name a proxy from their own team (migration 60: a Team Lead's Deputy,
//     or a Deputy's Team Lead, is suggested first; senior leaders choose any leader);
//   * see who is away: purpose / team, person, period, proxy and status (all leaders see all);
//   * decide time off waiting for them (a proxy never decides time off: review 53, P02);
//   * cancel their own time off.
// The database decides every step (routes, who decides, acting as proxy); this screen only
// shows what it allows.
// Migration 66 (Paul, 8 Dec 2026): an optional reason (at most 500 characters), shown only to
// the leader and to whoever decides it, and cleared once the time off ends (it could be health
// information); a decline needs a comment, which the leader sees; the number of days and
// Sundays is shown beside each period; each change is emailed (see data/absences.ts).
// -------------------------------------------------------------------------------------
import { useMemo, useState, type ChangeEvent, type FormEvent } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { hasRole, useMe } from '../../auth/useMe';
import { friendlyError } from '../../data/errors';
import { todayIso } from '../../data/sundays';
import { LoadingState } from '../../components/LoadingState';
import { AutoText } from '../../components/AutoText';
import {
  NOTE_MAX,
  STATUS_WORDS,
  isAwayOn,
  lengthWords,
  periodLabel,
  roleWords,
  useAbsenceList,
  useActingFor,
  useCancelAbsence,
  useClearReason,
  useRevokeAbsence,
  useDecideAbsence,
  useProxyOptions,
  useRotaCover,
  useRequestAbsence,
  type AbsenceRow,
} from '../../data/absences';
import { useBoundedRows } from '../../components/useBoundedRows';

const { Card, Notice, Button, TextField, SelectField, Chip, Segmented, StatTile, Icon } = TEC;

const VIEWS = ['Away now and coming up', 'Waiting for approval', 'Past 30 days'] as const;
type View = (typeof VIEWS)[number];

export function Absences() {
  const list = useAbsenceList();
  const acting = useActingFor();
  const decide = useDecideAbsence();
  const cover = useRotaCover();
  const cancel = useCancelAbsence();
  const revoke = useRevokeAbsence();
  const [view, setView] = useState<View>(VIEWS[0]);
  const [bookingOpen, setBookingOpen] = useState(false);
  // Migration 66: the request being declined (its comment is asked for below the table).
  const [declining, setDeclining] = useState<string | null>(null);
  const [comment, setComment] = useState('');
  const decliningRow = (list.data ?? []).find((a) => a.id === declining && a.can_decide) ?? null;
  // Today in the browser, read once (render must not read the clock).
  const [today] = useState(() => todayIso());

  const rows = list.data ?? [];
  const waitingForMe = rows.filter((a) => a.can_decide);
  const mine = rows.filter((a) => a.mine && a.status !== 'cancelled');
  const awayToday = rows.filter((a) => a.status === 'approved' && isAwayOn(a, today));
  const upcomingApproved = rows.filter((a) => a.ends_on >= today && a.status === 'approved');
  const shown = useMemo(() => {
    const all = list.data ?? [];
    if (view === 'Waiting for approval') return all.filter((a) => a.status === 'pending');
    if (view === 'Past 30 days') return all.filter((a) => a.ends_on < today && a.status === 'approved');
    return all.filter((a) => a.ends_on >= today && a.status === 'approved');
  }, [list.data, view, today]);

  const bWait = useBoundedRows(waitingForMe, { noun: 'requests' });
  const bMine = useBoundedRows(mine);
  const bAway = useBoundedRows(shown);

  return (
    <>
      <section className="bento-hero-grid" aria-label="Time off overview">
        <div className="bento-hero-card">
          <div className="bento-hero-copy">
            <span className="bento-hero-eyebrow">People and Teams</span>
            <h1 className="bento-hero-title">Time off</h1>
            <p className="bento-hero-sub">
              Book time off for your lead to approve and name a proxy from your team to cover for you while you are away.
            </p>
          </div>
          <dl className="bento-hero-metrics">
            <div>
              <dt>Away today</dt>
              <dd>{list.data ? awayToday.length : '–'}</dd>
              <span>leaders off</span>
            </div>
            <div>
              <dt>Coming up</dt>
              <dd>{list.data ? upcomingApproved.length : '–'}</dd>
              <span>approved</span>
            </div>
            <div>
              <dt>To decide</dt>
              <dd>{list.data ? waitingForMe.length : '–'}</dd>
              <span>waiting on you</span>
            </div>
          </dl>
          <div className="bento-hero-actions">
            <button
              type="button"
              className="tec-btn tec-btn-lime tec-btn-sm"
              aria-expanded={bookingOpen}
              onClick={() => setBookingOpen((open) => !open)}
            >
              {bookingOpen ? 'Hide booking form' : '+ Book time off'}
            </button>
          </div>
        </div>

        <div className="bento-hero-side">
          <div className="bento-signals">
            <StatTile label="Away today" value={list.data ? awayToday.length : '–'} note="covered by proxies" />
            <StatTile label="Your bookings" value={list.data ? mine.length : '–'} note="active & upcoming" />
            <StatTile
              label="Waiting for you"
              value={list.data ? waitingForMe.length : '–'}
              note="approvals"
              tone={waitingForMe.length ? 'danger' : 'default'}
            />
          </div>
          {/* Migration 89: a Deputy covering their Team Lead. Said once, whoever else they cover. */}
          {(cover.data ?? []).length > 0 && (
            <Notice tone="info" title="You are covering your team's rota">
              While your Team Lead is away you fill the <Link to="/rota">rota</Link> and mark <Link to="/check-in">Sunday check-in</Link>.
            </Notice>
          )}
          {(acting.data ?? []).length > 0 ? (
            (acting.data ?? []).map((a) => (
              <Notice key={a.user_id} tone="info" title={`You are covering for ${a.display_name}`}>
                Until {periodLabel(a.ends_on, a.ends_on)} you can approve what they normally approve on projects, events, runs of
                show, goals and serving (a Team Lead approves none of these). Time off is not included: it stays with whoever
                normally decides it. You do not see their restricted notes.
              </Notice>
            ))
          ) : awayToday.length === 0 ? (
            <div className="app-allclear" role="status">
              <span className="app-allclear-icon"><Icon name="check" /></span>
              <strong>Everyone is in today</strong>
              <span className="type-caption">No leaders are currently away on approved time off.</span>
            </div>
          ) : (
            <Notice tone="info" title={`${awayToday.length} leader${awayToday.length === 1 ? '' : 's'} away today`}>
              {awayToday.map((a) => `${a.person_name}${a.proxy_name ? ` (covered by ${a.proxy_name})` : ''}`).join(' · ')}
            </Notice>
          )}
        </div>
      </section>

      {bookingOpen && <BookTimeOff today={today} />}

      {waitingForMe.length > 0 && (
        <Card title={`Waiting for your decision (${waitingForMe.length})`}>
          <DataTable
            columns={[
              { key: 'who', label: 'Leader' },
              { key: 'when', label: 'Period' },
              { key: 'proxy', label: 'Proxy' },
              { key: 'reason', label: 'Reason' },
              { key: 'act', label: '' },
            ]}
            rows={bWait.shown.map((a) => ({
              id: a.id,
              who: <Who a={a} />,
              when: <Period a={a} />,
              proxy: a.proxy_name ?? 'No proxy',
              // Seen only by the leader and whoever decides it (migration 66).
              reason: a.reason ? <span className="app-prewrap">{a.reason}</span> : <span className="type-caption">None given</span>,
              act: (
                <div className="app-inline-row">
                  <Button size="sm" variant="primary" disabled={decide.isPending} onClick={() => decide.mutate({ id: a.id, approve: true })}>
                    Approve
                  </Button>
                  <Button size="sm" variant="secondary" disabled={decide.isPending} onClick={() => { setDeclining(a.id); setComment(''); }}>
                    Decline
                  </Button>
                </div>
              ),
            }))}
          />
          {bWait.foot}
          {/* Migration 66: a decline says why; the leader sees it and is emailed it. */}
          {decliningRow && (
            <form
              className="app-form"
              onSubmit={(e: FormEvent) => {
                e.preventDefault();
                if (!comment.trim()) return;
                decide.mutate({ id: decliningRow.id, approve: false, comment }, { onSuccess: () => { setDeclining(null); setComment(''); } });
              }}
            >
              <label className="tec-field" htmlFor="abs-decline">
                <span>
                  Why is {decliningRow.person_name}'s time off ({periodLabel(decliningRow.starts_on, decliningRow.ends_on)}) declined?{' '}
                  <span className="tec-hint">(required; they see this and are emailed it, so do not repeat their reason)</span>
                </span>
                <AutoText id="abs-decline" required maxLength={NOTE_MAX} value={comment} onChange={(e) => setComment(e.target.value)} />
              </label>
              <p className="type-caption" style={{ margin: 0 }}>{comment.length} of {NOTE_MAX} characters</p>
              <div className="app-inline-row">
                <Button type="submit" size="sm" variant="secondary" disabled={decide.isPending || !comment.trim()}>
                  Decline
                </Button>
                <Button type="button" size="sm" variant="quiet" onClick={() => setDeclining(null)}>
                  Keep it waiting
                </Button>
              </div>
            </form>
          )}
          {decide.isError && <Notice tone="danger">{friendlyError(decide.error)}</Notice>}
        </Card>
      )}

      {mine.length > 0 && (
        <Card title="My time off">
          <DataTable
            columns={[
              { key: 'when', label: 'Period' },
              { key: 'proxy', label: 'Proxy' },
              { key: 'status', label: 'Status' },
              { key: 'note', label: 'Reason and comment' },
              { key: 'act', label: '' },
            ]}
            rows={bMine.shown.map((a) => ({
              id: a.id,
              when: <Period a={a} />,
              proxy: a.proxy_name ?? 'No proxy',
              status: <StatusChip a={a} today={today} />,
              note: <Notes a={a} />,
              act: a.can_cancel ? (
                <Button size="sm" variant="quiet" disabled={cancel.isPending} onClick={() => cancel.mutate(a.id)}>
                  Cancel
                </Button>
              ) : null,
            }))}
          />
          {bMine.foot}
          {cancel.isError && <Notice tone="danger">{friendlyError(cancel.error)}</Notice>}
        </Card>
      )}

      <Card title="Who is away">
        <Segmented label="Show" options={[...VIEWS]} value={view} onChange={(v) => setView(v as View)} />
        {list.isPending && <LoadingState />}
        {list.isError && <Notice tone="danger">{friendlyError(list.error)}</Notice>}
        {list.data && shown.length === 0 && <p className="type-caption">Nobody to show.</p>}
        {shown.length > 0 && (
          <div className="app-table-scroll">
            <DataTable
              columns={[
                { key: 'place', label: 'Purpose / Team' },
                { key: 'who', label: 'Leader' },
                { key: 'when', label: 'Period' },
                { key: 'proxy', label: 'Proxy' },
                { key: 'status', label: 'Status' },
                { key: 'act', label: '' },
              ]}
              rows={bAway.shown.map((a) => ({
                id: a.id,
                place: [a.purposes, a.teams].filter(Boolean).join(' / ') || 'Church-wide',
                who: <Who a={a} />,
                when: <Period a={a} />,
                // The proxy's account may since have been deleted (the link is cleared).
                proxy: !a.proxy_name ? 'No proxy' : a.i_am_proxy ? `${a.proxy_name} (you)` : a.proxy_name,
                status: <StatusChip a={a} today={today} />,
                // Review 53 (P05): end approved time off early, e.g. to take a hand-over back.
                act: a.can_revoke ? (
                  <Button size="sm" variant="quiet" disabled={revoke.isPending} onClick={() => revoke.mutate(a.id)}>
                    End early
                  </Button>
                ) : null,
              }))}
            />
            {bAway.foot}
          </div>
        )}
        {revoke.isError && <Notice tone="danger">{friendlyError(revoke.error)}</Notice>}
      </Card>
    </>
  );
}

// The leader's name and roles.
function Who({ a }: { a: AbsenceRow }) {
  return (
    <div>
      <span>{a.person_name}</span>
      {a.roles && <span className="type-caption" style={{ display: 'block' }}>{roleWords(a.roles)}</span>}
    </div>
  );
}

// The period, with its length and Sundays underneath (Sunday cover matters most; migration 66).
function Period({ a }: { a: AbsenceRow }) {
  return (
    <div>
      <span>{periodLabel(a.starts_on, a.ends_on)}</span>
      <span className="type-caption" style={{ display: 'block' }}>{lengthWords(a.starts_on, a.ends_on)}</span>
    </div>
  );
}

// The leader's own reason and the decider's comment (each only when there is one).
function Notes({ a }: { a: AbsenceRow }) {
  const clear = useClearReason();
  if (!a.reason && !a.decision_note) return <span className="type-caption">None</span>;
  return (
    <div>
      {a.reason && <span className="app-prewrap" style={{ display: 'block' }}>Reason: {a.reason}</span>}
      {/* Review 77 (C02): the leader can take their reason back at any time. */}
      {a.reason && a.mine && (
        <Button size="sm" variant="quiet" disabled={clear.isPending} onClick={() => clear.mutate(a.id)}>
          Remove reason
        </Button>
      )}
      {a.decision_note && <span className="app-prewrap" style={{ display: 'block' }}>Comment: {a.decision_note}</span>}
    </div>
  );
}

// Status in words (never colour alone); "Away now" while approved time off is running.
function StatusChip({ a, today }: { a: AbsenceRow; today: string }) {
  if (isAwayOn(a, today)) return <Chip tone="warn">Away now</Chip>;
  const tone = a.status === 'approved' ? 'ok' : a.status === 'pending' ? 'info' : 'neutral';
  return (
    <Chip tone={tone}>
      {STATUS_WORDS[a.status] ?? a.status}
      {a.status === 'pending' ? ` (${a.decider})` : ''}
    </Chip>
  );
}

// Booking form: first day, last day and a proxy from the leader's own team (the database offers
// only those, and checks again on booking; migration 60).
function BookTimeOff({ today }: { today: string }) {
  const proxies = useProxyOptions();
  const book = useRequestAbsence();
  const me = useMe();
  // Migration 89: only a Team Lead's Deputy covers a rota.
  const leadsTeam = hasRole(me.data, 'unit_lead');
  const [starts, setStarts] = useState('');
  const [ends, setEnds] = useState('');
  const [proxy, setProxy] = useState('');
  const [reason, setReason] = useState('');
  const options = proxies.data ?? [];
  // Default proxy: the Team Lead's deputy (Paul, 3 Dec 2026), or a Deputy's Team Lead (migration 60).
  const chosen = proxy || options.find((o) => o.is_my_deputy)?.user_id || '';

  function submit(e: FormEvent) {
    e.preventDefault();
    if (!starts || !ends || !chosen) return;
    book.mutate({ starts, ends, proxy: chosen, reason }, { onSuccess: () => { setStarts(''); setEnds(''); setProxy(''); setReason(''); } });
  }

  return (
    <Card title="Book time off">
      <form className="app-form" onSubmit={submit} noValidate>
        <div className="tec-fields">
          <TextField id="abs-start" label="First day" type="date" min={today} required value={starts}
            onChange={(e: ChangeEvent<HTMLInputElement>) => setStarts(e.target.value)} />
          <TextField id="abs-end" label="Last day" type="date" min={starts || today} required value={ends}
            onChange={(e: ChangeEvent<HTMLInputElement>) => setEnds(e.target.value)} />
          <SelectField
            id="abs-proxy"
            label="Proxy while you are away"
            hint={leadsTeam
              ? 'Someone from your own team. They approve what you normally approve, except time off. Only your Deputy also fills your team’s rota and Sunday check-in'
              : 'Someone from your own team. They approve what you normally approve, except time off. They do not see your restricted notes'}
            value={chosen}
            onChange={(e: ChangeEvent<HTMLSelectElement>) => setProxy(e.target.value)}
            options={[
              { value: '', label: 'Choose a leader' },
              ...options.map((o) => ({ value: o.user_id, label: o.is_my_deputy ? `${o.display_name} (suggested)` : o.display_name })),
            ]}
          />
        </div>
        {/* Migration 66: the length and Sundays, as soon as both days are chosen. */}
        {starts && ends && ends >= starts && (
          <p className="type-caption" style={{ margin: 0 }}>{lengthWords(starts, ends)}</p>
        )}
        <label className="tec-field" htmlFor="abs-reason">
          <span>
            Reason <span className="tec-hint">(optional; no medical details are needed. Only you and the leader who decides it see it. It is not emailed, and it is deleted when the request is declined or cancelled, or your time off ends)</span>
          </span>
          <AutoText id="abs-reason" minRows={2} maxLength={NOTE_MAX} value={reason} onChange={(e) => setReason(e.target.value)} />
        </label>
        {reason.length > 0 && <p className="type-caption" style={{ margin: 0 }}>{reason.length} of {NOTE_MAX} characters</p>}
        {/* Migration 60: a Team Lead or Deputy with nobody else from their team who signs in. */}
        {proxies.isSuccess && options.length === 0 && (
          <Notice tone="warn" title="No one from your team can cover yet">
            Your proxy must come from your own team: your Deputy or Team Lead, or a team member who signs in as a leader.
            Ask the Operations Lead to give someone in your team a sign-in.
          </Notice>
        )}
        <p className="type-caption" style={{ margin: 0 }}>
          Your own lead approves it and is emailed; approved time off keeps you off the rota, and your proxy is emailed.
        </p>
        <div>
          <Button type="submit" variant="primary" disabled={book.isPending || !starts || !ends || !chosen}>
            {book.isPending ? 'Booking…' : 'Book time off'}
          </Button>
        </div>
        {book.isError && <Notice tone="danger">{friendlyError(book.error)}</Notice>}
        {book.isSuccess && <Notice tone="ok">Booked. It shows below as waiting until your lead decides.</Notice>}
      </form>
    </Card>
  );
}
