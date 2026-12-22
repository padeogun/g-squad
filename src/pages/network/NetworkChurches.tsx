// -------------------------------------------------------------------------------------
// Churches (migrations 67 and 74): the Network Admin adds a church and asks for its first
// Resident Pastor; a second network leader (another Network Admin or the Network Pastor)
// approves; the Network Admin then sends the invitation. The database refuses the person
// asking (or the person named) approving their own request.
// Migration 77 (Paul, 22 Dec 2026, "Network Admin sets it"): the Network Admin can also mark
// a church's Resident Pastor as the network's Network Pastor (one pastor in both roles, on one
// sign-in with a Church / Network switch), and end it. The database checks every rule.
// -------------------------------------------------------------------------------------
import { useState, type FormEvent } from 'react';
import { TEC } from '../../design-system';
import { PageHeader } from '../../components/PageHeader';
import { DataTable } from '../../components/DataTable';
import { LoadingState } from '../../components/LoadingState';
import { useConfirm } from '../../components/ConfirmDialog';
import { friendlyError } from '../../data/errors';
import {
  hasNetworkRole,
  REQUEST_STATUS_LABELS,
  slugFromName,
  useAddChurch,
  useAppointNetworkPastor,
  useChurchCover,
  useEndNetworkRole,
  useNetworkLeaders,
  useNetworkTeam,
  useDecideFirstPastor,
  useFirstPastorRequests,
  useRequestFirstPastor,
  useSendFirstPastor,
  useWithdrawFirstPastor,
  type FirstPastorRequest,
} from '../../data/network';
import { mediumDate } from '../../data/sundays';
import { useAuth } from '../../auth/AuthProvider';
import { useNetworkContext } from './NetworkShell';

const { Card, Notice, Button, TextField, SelectField, Chip } = TEC;

function AddChurch() {
  const add = useAddChurch();
  const [name, setName] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'danger'; text: string } | null>(null);
  const slug = slugFromName(name);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setMsg(null);
    try {
      await add.mutateAsync({ name, slug });
      setMsg({ tone: 'ok', text: `${name.trim()} is added, with TEC's standard lists. Now ask for its first Resident Pastor.` });
      setName('');
    } catch (err) {
      setMsg({ tone: 'danger', text: friendlyError(err) });
    }
  }

  return (
    <Card title="Add a church">
      <form className="app-form" onSubmit={onSubmit}>
        <TextField
          id="church-name"
          label="Church name"
          hint={slug ? `Short name: ${slug}` : 'For example TEC Leeds'}
          value={name}
          maxLength={100}
          onChange={(e) => setName(e.target.value)}
        />
        {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        <div>
          <Button type="submit" variant="primary" disabled={!name.trim() || slug.length < 3 || add.isPending}>
            {add.isPending ? 'Adding…' : 'Add church'}
          </Button>
        </div>
      </form>
    </Card>
  );
}

// Who is the Network Pastor, and (for the Network Admin) mark a Resident Pastor as one, or end it.
function NetworkPastorCard({ me }: { me: string | undefined }) {
  const team = useNetworkTeam();
  const leaders = useNetworkLeaders();
  const appoint = useAppointNetworkPastor();
  const end = useEndNetworkRole();
  const confirm = useConfirm();
  const [pick, setPick] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'danger'; text: string } | null>(null);

  // The current Network Pastor, if any (one per network; the database enforces it).
  const current = (team.data ?? [])
    .filter((m) => m.is_active)
    .flatMap((m) => m.roles.filter((r) => r.role === 'network_pastor').map((r) => ({ member: m, assignment: r.id })))[0];
  // Candidates: each church's Resident Pastor, never the Network Admin themself.
  const candidates = (leaders.data ?? []).filter((l) => l.role === 'resident_pastor' && l.user_id !== me);

  async function onAppoint() {
    const who = candidates.find((c) => c.user_id === pick);
    if (!who) return;
    setMsg(null);
    const ok = await confirm({
      title: 'Make Network Pastor',
      message: `Make ${who.display_name} (Resident Pastor, ${who.church_name}) the Network Pastor as well? They keep their church role and use the same sign-in, with a Church / Network switch. Network rights need their two-step code.`,
      confirmLabel: 'Make Network Pastor',
    });
    if (!ok) return;
    try {
      await appoint.mutateAsync(who.user_id);
      setMsg({ tone: 'ok', text: `${who.display_name} is now the Network Pastor.` });
      setPick('');
    } catch (e) {
      setMsg({ tone: 'danger', text: friendlyError(e) });
    }
  }

  async function onEnd() {
    if (!current) return;
    setMsg(null);
    const ok = await confirm({
      title: 'End Network Pastor role',
      message: `End ${current.member.display_name}'s Network Pastor role? Any church role they hold stays.`,
      confirmLabel: 'End role',
    });
    if (!ok) return;
    try {
      await end.mutateAsync(current.assignment);
      setMsg({ tone: 'ok', text: 'The Network Pastor role is ended.' });
    } catch (e) {
      setMsg({ tone: 'danger', text: friendlyError(e) });
    }
  }

  return (
    <Card title="Network Pastor">
      {(team.isPending || leaders.isPending) && <LoadingState />}
      {team.isError && <Notice tone="danger">{friendlyError(team.error)}</Notice>}
      {current ? (
        <div className="app-form">
          <p>
            <strong>{current.member.display_name}</strong> is the Network Pastor.
          </p>
          <div>
            <Button variant="secondary" onClick={() => void onEnd()} disabled={end.isPending}>
              End Network Pastor role
            </Button>
          </div>
        </div>
      ) : (
        team.data && (
          <div className="app-form">
            <SelectField
              id="np-pick"
              label="Make a Resident Pastor the Network Pastor"
              hint="They keep their church role and use one sign-in for both."
              value={pick}
              onChange={(e) => setPick(e.target.value)}
              options={[
                { value: '', label: 'Choose a Resident Pastor' },
                ...candidates.map((c) => ({ value: c.user_id, label: `${c.display_name} (${c.church_name})` })),
              ]}
            />
            <div>
              <Button variant="primary" onClick={() => void onAppoint()} disabled={!pick || appoint.isPending}>
                {appoint.isPending ? 'Saving…' : 'Make Network Pastor'}
              </Button>
            </div>
          </div>
        )
      )}
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </Card>
  );
}

function AskFirstPastor({ churches }: { churches: { church_id: string; church_name: string }[] }) {
  const ask = useRequestFirstPastor();
  const [church, setChurch] = useState('');
  const [first, setFirst] = useState('');
  const [surname, setSurname] = useState('');
  const [email, setEmail] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'danger'; text: string } | null>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setMsg(null);
    try {
      await ask.mutateAsync({ church, first, surname, email });
      setMsg({ tone: 'ok', text: 'Asked. Another Network Admin or the Network Pastor now approves it.' });
      setFirst('');
      setSurname('');
      setEmail('');
    } catch (err) {
      setMsg({ tone: 'danger', text: friendlyError(err) });
    }
  }

  if (churches.length === 0) {
    return (
      <Card title="Ask for a first Resident Pastor">
        <p style={{ margin: 0 }}>Every church has a Resident Pastor.</p>
      </Card>
    );
  }
  return (
    <Card title="Ask for a first Resident Pastor">
      <form className="app-form" onSubmit={onSubmit}>
        <SelectField
          id="fp-church"
          label="Church"
          value={church}
          onChange={(e) => setChurch(e.target.value)}
          options={[{ value: '', label: 'Choose a church' }, ...churches.map((c) => ({ value: c.church_id, label: c.church_name }))]}
        />
        <TextField id="fp-first" label="First name" value={first} maxLength={100} onChange={(e) => setFirst(e.target.value)} />
        <TextField id="fp-surname" label="Surname" value={surname} maxLength={100} onChange={(e) => setSurname(e.target.value)} />
        <TextField id="fp-email" label="Email" type="email" value={email} maxLength={254} onChange={(e) => setEmail(e.target.value)} />
        {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        <div>
          <Button type="submit" variant="primary" disabled={!church || !first.trim() || !surname.trim() || !email.trim() || ask.isPending}>
            {ask.isPending ? 'Asking…' : 'Ask for approval'}
          </Button>
        </div>
      </form>
    </Card>
  );
}

function statusChip(s: FirstPastorRequest['status']) {
  const tone = s === 'done' ? 'ok' : s === 'approved' ? 'info' : s === 'waiting' ? 'warn' : 'neutral';
  return <Chip tone={tone}>{REQUEST_STATUS_LABELS[s]}</Chip>;
}

export function NetworkChurches() {
  const st = useNetworkContext();
  const { session } = useAuth();
  const me = session?.user.id;
  const isAdmin = hasNetworkRole(st, 'network_admin');
  const seesRequests = hasNetworkRole(st, 'network_admin', 'network_pastor');
  const cover = useChurchCover();
  const requests = useFirstPastorRequests(seesRequests);
  const decide = useDecideFirstPastor();
  const withdraw = useWithdrawFirstPastor();
  const send = useSendFirstPastor();
  const confirm = useConfirm();
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  const names = new Map((cover.data ?? []).map((c) => [c.church_id, c.church_name]));
  // Churches with no Resident Pastor and no open request can be asked for.
  const open = new Set((requests.data ?? []).filter((r) => r.status === 'waiting' || r.status === 'approved').map((r) => r.church_id));
  const askable = (cover.data ?? []).filter((c) => !c.has_resident_pastor && !open.has(c.church_id));

  async function run(label: string, fn: () => Promise<unknown>, confirmText?: string) {
    setError(null);
    setDone(null);
    if (confirmText && !(await confirm({ title: label, message: confirmText, confirmLabel: label }))) return;
    try {
      await fn();
      setDone(`${label}: done.`);
    } catch (e) {
      setError(friendlyError(e));
    }
  }

  return (
    <>
      <PageHeader eyebrow={st.network_name ?? 'Network'} title="Churches">
        A new church comes with TEC&apos;s standard lists. Its first Resident Pastor is asked for by a Network Admin and
        approved by a second network leader.
      </PageHeader>

      {isAdmin && (
        <div className="app-grid12">
          <div className="app-span-6">
            <AddChurch />
          </div>
          <div className="app-span-6">
            <AskFirstPastor churches={askable} />
          </div>
          <div className="app-span-6">
            <NetworkPastorCard me={me} />
          </div>
        </div>
      )}

      {requests.isPending && seesRequests && <LoadingState />}
      {requests.isError && <Notice tone="danger">{friendlyError(requests.error)}</Notice>}
      {error && <Notice tone="danger">{error}</Notice>}
      {done && <Notice tone="ok">{done}</Notice>}
      {requests.data && (
        <DataTable
          caption="First Resident Pastor requests"
          columns={[
            { key: 'church', label: 'Church' },
            { key: 'person', label: 'Person' },
            { key: 'asked', label: 'Asked' },
            { key: 'status', label: 'Status' },
            { key: 'actions', label: '' },
          ]}
          rows={requests.data.map((r) => {
            const mine = r.requested_by === me;
            return {
              id: r.id,
              church: names.get(r.church_id) ?? 'Church',
              person: `${r.first_name} ${r.surname} (${r.email})`,
              asked: mediumDate(r.requested_at.slice(0, 10)),
              status: statusChip(r.status),
              actions: (
                <span style={{ display: 'flex', gap: 'var(--space-2)', flexWrap: 'wrap' }}>
                  {/* A second leader approves: not the one who asked (the database checks too). */}
                  {r.status === 'waiting' && !mine && (
                    <>
                      <Button size="sm" variant="primary" onClick={() => void run('Approve', () => decide.mutateAsync({ id: r.id, approve: true }))}>
                        Approve
                      </Button>
                      <Button size="sm" variant="secondary" onClick={() => void run('Refuse', () => decide.mutateAsync({ id: r.id, approve: false }), 'Refuse this request?')}>
                        Refuse
                      </Button>
                    </>
                  )}
                  {r.status === 'approved' && isAdmin && (
                    <Button
                      size="sm"
                      variant="primary"
                      onClick={() => void run('Send invitation', () => send.mutateAsync(r.id), `Email ${r.email} an invitation to be Resident Pastor?`)}
                    >
                      Send invitation
                    </Button>
                  )}
                  {(r.status === 'waiting' || r.status === 'approved') && isAdmin && (
                    <Button size="sm" variant="quiet" onClick={() => void run('Withdraw', () => withdraw.mutateAsync(r.id), 'Withdraw this request?')}>
                      Withdraw
                    </Button>
                  )}
                </span>
              ),
            };
          })}
        />
      )}
    </>
  );
}
