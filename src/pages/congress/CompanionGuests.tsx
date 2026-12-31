// -------------------------------------------------------------------------------------
// Companion: who is invited, tables, and members' personal links (migration 95).
//
// A link can be made any number of times but shown only once, because the database keeps only its
// hash: the links on screen are gone when this tab closes. Nothing is sent by the app: a leader
// copies the message into WhatsApp, or prints a card with a code for a member without a phone
// message, or for the door.
// -------------------------------------------------------------------------------------
import { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { QRCodeSVG } from 'qrcode.react';
import { TEC, tecMark } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { useUnits } from '../../data/reference';
import { formatWhen, type Project } from '../../data/projects';
import { inviteText, linkUrl, useChange, useGuests, useMakeLinks, type CompanionPage, type NewLink } from '../../data/congress';
import { AutoText } from '../../components/AutoText';
import { useConfirm } from '../../components/ConfirmDialog';
import { DataTable } from '../../components/DataTable';
import { LoadingState } from '../../components/LoadingState';
import { usePaged } from '../../components/usePaged';

const { Card, Notice, Button, Checkbox, TextField, SelectField, StatTile } = TEC;

export function GuestsTab({ p, c }: { p: Project; c: CompanionPage }) {
  const guests = useGuests(p.id);
  const units = useUnits();
  const change = useChange(p.id);
  const make = useMakeLinks(p.id);
  const confirm = useConfirm();
  const [team, setTeam] = useState(p.unit_id ?? '');
  const [tables, setTables] = useState('10');
  const [find, setFind] = useState('');
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [printing, setPrinting] = useState(0); // counts presses, so each opens the dialog again

  const all = guests.data ?? [];
  const rows = all.filter((g) => `${g.display_name} ${g.teams ?? ''}`.toLowerCase().includes(find.trim().toLowerCase()));
  const count = Number(tables);
  const approved = ['approved', 'in_progress'].includes(p.status);
  const own = p.level === 'unit' ? p.unit_id : null; // a team's own event invites that team only
  const toggle = (id: string) => {
    const next = new Set(picked);
    if (!next.delete(id)) next.add(id);
    setPicked(next);
  };
  const makeFor = (ids: string[]) => make.mutate(ids, { onSuccess: () => setPicked(new Set()) });
  const reseat = async () => {
    if (await confirm({ title: 'Mix every table again?', message: 'Everyone gets a new table, including those already told theirs.', confirmLabel: 'Mix again' }))
      change.mutate({ fn: 'congress_tables', args: { p_project: p.id, p_count: count, p_keep: false } });
  };
  // The privacy confirmation covered those invited so far, so adding people while the links are open
  // asks again; the database insists too.
  const invite = async () => {
    if (c.is_open && !(await confirm({ title: 'Add more people while the links are open?', message: 'Confirm that they are sample members, or that the go-live checklist is done and the privacy notice they have been given covers this Congress.', confirmLabel: 'Yes, add them' }))) return;
    change.mutate({ fn: 'congress_invite', args: { p_project: p.id, p_confirmed: !!c.is_open, ...(team ? { p_unit: team } : {}) } });
  };
  const remove = async (id: string, name: string) => {
    if (await confirm({ title: `Remove everything held about ${name} here?`, message: 'Their place, links, shared next step and any request for a pastor are deleted for good, and they will not be invited to this event again. Attendance is not changed. Feedback has no name, so it cannot be found.', confirmLabel: 'Remove', tone: 'danger' }))
      change.mutate({ fn: 'congress_remove_guest', args: { p_project: p.id, p_person: id } });
  };
  const cancel = async (id: string, name: string) => {
    if (await confirm({ title: `Cancel ${name}'s links?`, message: 'Their link and printed code stop working at once. You can make a new one.', confirmLabel: 'Cancel links', cancelLabel: 'Keep them', tone: 'danger' }))
      change.mutate({ fn: 'congress_cancel_links', args: { p_project: p.id, p_person: id } });
  };

  return (
    <>
      {c.can_run && (
        <Card title="Invite and seat">
          <div className="tec-fields">
            <SelectField
              id="congress-invite"
              label="Who to invite"
              value={team}
              onChange={(e) => setTeam(e.target.value)}
              options={[...(own ? [] : [{ value: '', label: 'Every active member' }]), ...(units.data ?? []).filter((u) => u.is_active && (!own || u.id === own)).map((u) => ({ value: u.id, label: u.name }))]}
            />
            <TextField id="congress-tables" label="Number of tables" type="number" min={1} max={100} value={tables} onChange={(e) => setTables(e.target.value)} />
          </div>
          <div className="tec-row app-actions">
            <Button variant="primary" disabled={change.isPending || !approved} onClick={() => void invite()}>
              Add to the guest list
            </Button>
            <Button variant="secondary" disabled={change.isPending || !(count >= 1 && count <= 100) || !all.length} onClick={() => change.mutate({ fn: 'congress_tables', args: { p_project: p.id, p_count: count } })}>
              Seat those without a table
            </Button>
            <Button variant="quiet" disabled={change.isPending || !(count >= 1 && count <= 100) || !all.length} onClick={() => void reseat()}>Mix every table again</Button>
          </div>
          <p className="type-caption" style={{ margin: 0 }}>Adding again only adds new people. Tables spread each team out, and leave out anyone who said they can't come.{!approved && ' Members can be added once the event is approved.'}</p>
        </Card>
      )}
      {change.error && <Notice tone="danger">{friendlyError(change.error)}</Notice>}

      {make.data && <LinksCard links={make.data} p={p} place={c.place} open={!!c.is_open} onPrint={() => setPrinting(printing + 1)} onClose={() => make.reset()} />}
      {make.data && printing > 0 && <PrintCards key={printing} links={make.data} p={p} place={c.place} />}
      {make.error && <Notice tone="danger">{friendlyError(make.error)}</Notice>}

      <Card title="Guests">
        <div className="tec-stats">
          <StatTile label="Invited" value={all.length} />
          <StatTile label="Coming" value={all.filter((g) => g.coming).length} />
          <StatTile label="Not coming" value={all.filter((g) => g.coming === false).length} />
          <StatTile label="Arrived" value={all.filter((g) => g.here).length} />
        </div>
        {guests.error && <Notice tone="danger">{friendlyError(guests.error)}</Notice>}
        {guests.isPending && <LoadingState />}
        {guests.data && all.length === 0 && <p style={{ margin: 0 }}>{c.can_run ? 'Nobody is on the list yet.' : 'None of your members is on the list yet.'}</p>}
        {all.length > 0 && (
          <>
            <TextField id="congress-find" label="Find a member or team" value={find} onChange={(e) => setFind(e.target.value)} />
            <div className="tec-row app-actions">
              <Button variant="primary" disabled={!picked.size || make.isPending} onClick={() => makeFor([...picked])}>Make links for {picked.size} ticked</Button>
              <Button variant="secondary" disabled={!rows.length || rows.length > 500 || make.isPending} onClick={() => makeFor(rows.map((g) => g.person_id))}>
                Make links for {find.trim() ? `these ${rows.length}` : `all ${rows.length}`}
              </Button>
            </div>
            <DataTable
              label="Guests"
              columns={[{ key: 'name', label: 'Member' }, { key: 'teams', label: 'Teams' }, { key: 'coming', label: 'Coming' }, { key: 'table', label: 'Table', align: 'right' }, { key: 'links', label: 'Links' }, ...(c.can_remove_guest ? [{ key: 'remove', label: 'Remove' }] : [])]}
              rows={rows.map((g) => ({
                id: g.person_id,
                name: <Checkbox label={g.display_name} checked={picked.has(g.person_id)} onChange={() => toggle(g.person_id)} />,
                teams: g.teams,
                coming: g.here ? 'Arrived' : g.coming === null ? 'No answer yet' : g.coming ? 'Yes' : 'No',
                table: g.table_no,
                links: g.links ? <Button size="sm" variant="quiet" aria-label={`Cancel ${g.display_name}'s links`} disabled={change.isPending} onClick={() => void cancel(g.person_id, g.display_name)}>Cancel {g.links}</Button> : 'None',
                remove: c.can_remove_guest && <Button size="sm" variant="quiet" aria-label={`Remove ${g.display_name}`} disabled={change.isPending} onClick={() => void remove(g.person_id, g.display_name)}>Remove</Button>,
              }))}
            />
          </>
        )}
      </Card>
    </>
  );
}

// The links just made, once.
function LinksCard({ links, p, place, open, onPrint, onClose }: { links: NewLink[]; p: Project; place?: string | null; open: boolean; onPrint: () => void; onClose: () => void }) {
  const [copied, setCopied] = useState('');
  const [byHand, setByHand] = useState('');
  const paged = usePaged(links, { label: 'New links' });
  const copy = async (l: NewLink) => {
    const text = inviteText(l, p, place);
    try {
      await navigator.clipboard.writeText(text);
      setCopied(l.person_id);
      setByHand('');
    } catch {
      // No clipboard (blocked or an older browser): show the message to copy by hand.
      setByHand(text);
    }
  };
  return (
    <Card title={links.length === 1 ? '1 new link' : `${links.length} new links`} tone="tint">
      <Notice tone="warn" title="Shown once">
        Copy or print these before you leave this tab. Each opens that member's own page, so send it only to them.{!open && ' They work once the links are opened on the Host tab.'}
      </Notice>
      <ul className="app-journey" aria-label="New links">
        {paged.rows.map((l) => (
          <li key={l.person_id}>
            <span>{l.display_name}{l.table_no ? <span className="type-caption"> · Table {l.table_no}</span> : null}</span>
            <Button size="sm" variant="secondary" aria-label={`Copy ${l.display_name}'s message for WhatsApp`} onClick={() => void copy(l)}>{copied === l.person_id ? 'Copied' : 'Copy for WhatsApp'}</Button>
          </li>
        ))}
      </ul>
      {paged.pager}
      {byHand && (
        <label className="tec-field" htmlFor="congress-copy">
          <span>Select this message and copy it</span>
          <AutoText id="congress-copy" minRows={6} readOnly value={byHand} onFocus={(e) => e.target.select()} />
        </label>
      )}
      <div className="tec-row app-actions">
        <Button variant="primary" onClick={onPrint}>Print cards with codes</Button>
        <Button variant="quiet" onClick={onClose}>I've finished with these</Button>
      </div>
    </Card>
  );
}

// Printed cards, outside the app so that only they print (body.app-printing-sheet, app.css). The
// code is drawn here in the browser, so no link goes to an outside service.
function PrintCards({ links, p, place }: { links: NewLink[]; p: Project; place?: string | null }) {
  const [done, setDone] = useState(false);
  const timer = useRef(0);
  useEffect(() => {
    document.body.classList.add('app-printing-sheet');
    const end = () => {
      document.body.classList.remove('app-printing-sheet');
      setDone(true);
    };
    window.addEventListener('afterprint', end, { once: true });
    timer.current = window.setTimeout(() => window.print(), 50);
    return () => {
      window.clearTimeout(timer.current);
      window.removeEventListener('afterprint', end);
      document.body.classList.remove('app-printing-sheet');
    };
  }, []);
  if (done) return null;
  return createPortal(
    <div className="app-print-sheet app-congress-print type-body">
      {links.map((l) => (
        <section key={l.person_id}>
          <div>
            <img src={tecMark} alt="" width={32} height={32} />
            <h2 className="type-heading">{l.display_name}</h2>
            <p>{p.name}</p>
            <p>{formatWhen(p.starts_at, p.ends_at)}{place ? `, ${place}` : ''}</p>
            {l.table_no && <p><strong>Table {l.table_no}</strong></p>}
            <p className="type-caption">Scan for your own page. Please keep this card to yourself.</p>
          </div>
          <QRCodeSVG value={linkUrl(l.token)} size={132} marginSize={2} title={`Code for ${l.display_name}`} />
        </section>
      ))}
    </div>,
    document.body,
  );
}
