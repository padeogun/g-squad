// -------------------------------------------------------------------------------------
// Pastoral care (/pastoral-care; Paul, 29 Dec 2026). For the Pastoral Lead, Resident Pastor
// and G-Squad Coordinator, who had the rights in the database but no page:
//   * Check-ins: members the nightly job or a leader has flagged. Longest waiting first. Close
//     one once the conversation has happened; "Closed" shows the latest, and can open one again.
//   * Pastoral notes for one member, from a check-in's row or by searching a name. They open
//     only when asked for, because the database logs every view, and are dropped from memory
//     when closed. New notes are added; nobody edits or deletes one here.
// The database decides who may do each of these; this page only mirrors it.
// -------------------------------------------------------------------------------------
import { useEffect, useRef, useState, type ChangeEvent, type FormEvent, type RefObject } from 'react';
import { Link, useBlocker } from 'react-router-dom';
import { useMutation } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { AutoText } from '../../components/AutoText';
import { useConfirm } from '../../components/ConfirmDialog';
import { DataTable } from '../../components/DataTable';
import { LoadingState } from '../../components/LoadingState';
import { Tabs } from '../../components/Tabs';
import { friendlyError } from '../../data/errors';
import { fullName, useMemberships, usePersonNames } from '../../data/people';
import {
  addPastoralNote, CHECKIN_REASONS, CLOSED_SHOWN, fetchPastoralNotes, PASTORAL_NOTE_MAX, PASTORAL_ROLES, useCheckins, useSetCheckin,
  type CheckinFlag, type PastoralNote,
} from '../../data/pastoral';
import { byId, useLeaders, useUnits } from '../../data/reference';
import { shortDate, todayIso } from '../../data/sundays';
import { hasRole, useMe } from '../../auth/useMe';
import { getSupportView } from '../../lib/supportView';
import { MemberPicker, type PickedMember } from '../admin/MemberPicker';

const { SectionHeading, Card, Notice, Button, TextField } = TEC;

type View = 'open' | 'closed';

const DROP_NOTE = { title: 'Leave this note?', message: 'The note you are writing has not been added.', confirmLabel: 'Leave without adding', cancelLabel: 'Keep writing', tone: 'danger' as const };

export function PastoralCare() {
  const me = useMe();
  const allowed = hasRole(me.data, ...PASTORAL_ROLES);
  // A Super-Admin's "view as" hides this content in the database (migration 73): say so, or an
  // empty list would read as "no check-ins".
  const hidden = !!getSupportView();

  if (me.isPending) return <LoadingState variant="page" />;
  return (
    <>
      <SectionHeading eyebrow="People and Teams" title="Pastoral care" rule>
        Members who need a conversation, and pastoral notes about them.
      </SectionHeading>
      {!allowed ? (
        <Notice tone="info">Pastoral care is for the Pastoral Lead, the Resident Pastor and the G-Squad Coordinator.</Notice>
      ) : hidden ? (
        <Notice tone="info" title="Hidden in support view">Check-ins and pastoral notes are never shown in a support view.</Notice>
      ) : (
        <Care />
      )}
    </>
  );
}

function Care() {
  const [view, setView] = useState<View>('open');
  // Whose notes are on the page. Chosen from a check-in's row, or by name.
  const [member, setMember] = useState<PickedMember | null>(null);
  const open = useCheckins('open', true);
  const closed = useCheckins('closed', view === 'closed');
  const list = view === 'open' ? open : closed;
  const units = useUnits();
  const leaders = useLeaders();
  const memberships = useMemberships();
  const people = usePersonNames((list.data ?? []).map((f) => f.person_id));
  const set = useSetCheckin();
  const confirm = useConfirm();
  // True while a note is half-written, so nothing on the page drops it without asking.
  const unsavedRef = useRef(false);
  const notesRef = useRef<HTMLDivElement>(null);

  const personMap = byId(people.data);
  const unitMap = byId(units.data);
  const leaderMap = byId(leaders.data);
  const nameOf = (id: string) => {
    const p = personMap.get(id);
    return p ? fullName(p) : 'Member';
  };
  const teamsOf = (id: string) =>
    (memberships.data ?? [])
      .filter((m) => m.person_id === id && !unitMap.get(m.unit_id)?.is_leadership)
      .map((m) => unitMap.get(m.unit_id)?.name)
      .filter(Boolean)
      .join(', ') || 'No team';
  const leaderName = (id: string | null) => (id ? (leaderMap.get(id)?.display_name ?? 'A leader') : 'The app');

  // Opening someone's notes from a row brings the notes into view, for the keyboard too.
  async function change(m: PickedMember | null) {
    if (m?.id === member?.id) return true;
    if (unsavedRef.current && !(await confirm(DROP_NOTE))) return false;
    unsavedRef.current = false;
    setMember(m);
    return true;
  }
  async function showNotes(m: PickedMember) {
    if (!(await change(m))) return;
    requestAnimationFrame(() => {
      notesRef.current?.scrollIntoView({ block: 'nearest' });
      notesRef.current?.focus({ preventScroll: true });
    });
  }

  const row = (f: CheckinFlag) => ({
    who: <Link to={`/members/${f.person_id}`} className="app-row-link">{nameOf(f.person_id)}</Link>,
    team: teamsOf(f.person_id),
    why: CHECKIN_REASONS[f.source],
    raised: (
      <span>
        {shortDate(f.raised_at.slice(0, 10))}
        <span className="type-caption"> · {leaderName(f.raised_by)}</span>
      </span>
    ),
    closed: f.closed_at ? (
      <span>
        {shortDate(f.closed_at.slice(0, 10))}
        <span className="type-caption"> · {leaderName(f.closed_by)}</span>
      </span>
    ) : null,
    acts: (
      <span className="app-inline-row">
        <Button size="sm" variant="secondary" aria-label={`Notes: ${nameOf(f.person_id)}`} onClick={() => void showNotes({ id: f.person_id, name: nameOf(f.person_id) })}>
          Notes
        </Button>
        <Button size="sm" variant={view === 'open' ? 'primary' : 'quiet'} disabled={set.isPending}
          aria-label={`${view === 'open' ? 'Close check-in' : 'Open again'}: ${nameOf(f.person_id)}`}
          onClick={() => set.mutate({ id: f.id, status: view === 'open' ? 'closed' : 'open' })}>
          {view === 'open' ? 'Close check-in' : 'Open again'}
        </Button>
      </span>
    ),
  });

  const error = list.error ?? people.error ?? set.error;
  return (
    <>
      <Card
        title="Check-ins"
        action={
          <Tabs
            label="Check-ins shown"
            items={[{ id: 'open', label: 'Open', count: open.data?.length }, { id: 'closed', label: 'Closed' }]}
            value={view}
            onChange={(v) => { set.reset(); setView(v); }}
            idPrefix="checkins"
          />
        }
      >
        <div role="tabpanel" id={`checkins-panel-${view}`} aria-labelledby={`checkins-tab-${view}`}>
          <p className="type-caption" style={{ margin: '0 0 var(--space-3)' }}>
            {view === 'open'
              ? 'Longest waiting first. Close a check-in once you have spoken with the member. It holds no details: write those as a pastoral note.'
              : `The latest ${CLOSED_SHOWN} closed.`}
          </p>
          {error && <Notice tone="danger">{friendlyError(error)}</Notice>}
          {list.isPending && <LoadingState variant="table" />}
          {list.data && list.data.length === 0 && (
            <div className="app-empty">
              <p className="app-empty-title">{view === 'open' ? 'No open check-ins' : 'None closed yet'}</p>
              <p className="app-empty-body">
                {view === 'open' ? 'Check-ins appear here when a leader asks for one, or when the app finds a member who may need care.' : 'Closed check-ins will show here.'}
              </p>
            </div>
          )}
          {list.data && list.data.length > 0 && (
            <DataTable
              label="Check-ins"
              columns={[
                { key: 'who', label: 'Member' },
                { key: 'team', label: 'Team' },
                { key: 'why', label: 'Why' },
                { key: 'raised', label: 'Raised' },
                ...(view === 'closed' ? [{ key: 'closed', label: 'Closed' }] : []),
                { key: 'acts', label: 'Action' },
              ]}
              rows={list.data.map(row)}
            />
          )}
        </div>
      </Card>

      <div ref={notesRef} tabIndex={-1} className="app-focus-target">
        <Card title="Pastoral notes">
          <MemberPicker id="care-member" label="Member" hint="Type 2 letters of their name, or press Notes beside a check-in" value={member} onChange={(m) => void change(m)} anyStatus />
          {/* The key drops the last member's notes and any half-written one when the member changes. */}
          {member && <Notes key={member.id} member={member} leaderName={leaderName} unsavedRef={unsavedRef} />}
        </Card>
      </div>
    </>
  );
}

function Notes({ member, leaderName, unsavedRef }: { member: PickedMember; leaderName: (id: string | null) => string; unsavedRef: RefObject<boolean> }) {
  const confirm = useConfirm();
  const [notes, setNotes] = useState<PastoralNote[] | null>(null);
  const [note, setNote] = useState('');
  const [followUpOn, setFollowUpOn] = useState('');
  const [today] = useState(todayIso);
  // meta.banner false: opening restricted text saves nothing. gcTime 0: not kept afterwards.
  const read = useMutation({ meta: { banner: false }, gcTime: 0, mutationFn: () => fetchPastoralNotes(member.id), onSuccess: setNotes });
  const add = useMutation({
    gcTime: 0,
    mutationFn: () => addPastoralNote({ personId: member.id, note, followUpOn }),
    onSuccess: () => {
      setNote('');
      setFollowUpOn('');
      // Show it with the others, unless they were never opened (adding is not a reason to view).
      if (notes) read.mutate();
    },
  });
  // Review 110 M04: a half-written note is never dropped without asking, whether by another
  // member, another page of the app, or closing the tab.
  const dirty = !!note.trim();
  const blocker = useBlocker(dirty);
  useEffect(() => {
    if (blocker.state !== 'blocked') return;
    void confirm(DROP_NOTE).then((leave) => (leave ? blocker.proceed() : blocker.reset()));
  }, [blocker, confirm]);
  useEffect(() => {
    unsavedRef.current = dirty;
    if (!dirty) return;
    const warn = (e: BeforeUnloadEvent) => e.preventDefault();
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [dirty, unsavedRef]);

  function submit(e: FormEvent) {
    e.preventDefault();
    if (dirty && !add.isPending) add.mutate();
  }

  return (
    <div className="app-form">
      <p className="type-caption" style={{ margin: 0 }}>
        Seen only by the Pastoral Lead, the Resident Pastor and the G-Squad Coordinator, and by the member&rsquo;s Purpose Head if the
        church has allowed it. Every view is recorded.
      </p>
      {notes === null ? (
        <div>
          <Button size="sm" variant="secondary" icon="lock" disabled={read.isPending} onClick={() => read.mutate()}>
            {read.isPending ? 'Opening…' : 'Show pastoral notes'}
          </Button>
        </div>
      ) : (
        <>
          {notes.length === 0 && <p style={{ margin: 0 }}>No notes for {member.name} yet.</p>}
          {notes.length > 0 && (
            <ul className="app-care-notes" aria-label={`Pastoral notes for ${member.name}`}>
              {notes.map((n) => (
                <li key={n.id}>
                  <p className="type-caption" style={{ margin: 0 }}>
                    {shortDate(n.created_at.slice(0, 10))} · {leaderName(n.author_id)}
                    {n.follow_up_on && ` · follow up ${shortDate(n.follow_up_on)}`}
                  </p>
                  <p className="app-care-note">{n.note}</p>
                </li>
              ))}
            </ul>
          )}
          <div>
            <Button size="sm" variant="quiet" onClick={() => { setNotes(null); read.reset(); }}>Hide notes</Button>
          </div>
        </>
      )}
      <form className="app-form" onSubmit={submit} noValidate>
        <label className="tec-field" htmlFor="care-note">
          <span>
            New note <span className="tec-hint">Only what is needed to care for them. Tell the Safeguarding Lead about a safeguarding concern in person or by phone; never write it here</span>
          </span>
          <AutoText id="care-note" minRows={3} maxLength={PASTORAL_NOTE_MAX} value={note} onChange={(e) => setNote(e.target.value)} />
        </label>
        <TextField id="care-follow" label="Follow up on" hint="Optional" type="date" min={today} value={followUpOn}
          onChange={(e: ChangeEvent<HTMLInputElement>) => setFollowUpOn(e.target.value)} />
        <div>
          <Button type="submit" variant="primary" disabled={!dirty || add.isPending}>{add.isPending ? 'Saving…' : 'Add note'}</Button>
        </div>
      </form>
      {(read.error || add.error) && <Notice tone="danger">{friendlyError(read.error ?? add.error)}</Notice>}
    </div>
  );
}
