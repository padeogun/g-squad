// -------------------------------------------------------------------------------------
// KYC session invites: the TECi Coordinator (or Operations Lead) selects a Know Your
// Church session from the year plan, adds invitees from existing members or as new
// contacts, picks channels (email and/or WhatsApp), and sends the invites.
//
// Duplicate checking warns when a contact is already serving in a unit or has already
// started TECi — the coordinator decides whether to invite them anyway.
//
// After the KYC session, attendees are recorded as TECi Stage 1 via the existing
// Add a TECi graduate form on the /teci page.
//
// WhatsApp sending uses the Meta WhatsApp Cloud API: WHATSAPP_TOKEN and WHATSAPP_PHONE_ID
// (optionally WHATSAPP_TEMPLATE_ID / WHATSAPP_TEMPLATE_LANG) as Edge Function secrets.
// -------------------------------------------------------------------------------------
import { useState, type FormEvent, type ChangeEvent } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import {
  useKycPeople,
  useKycProjects,
  useKycInvitations,
  useSendKycInvites,
  checkKycDuplicates,
  type InviteeInput,
  type DuplicateMatch,
} from '../../data/kyc';
import { shortDate } from '../../data/sundays';
import { LoadingState } from '../../components/LoadingState';

const {
  SectionHeading, Card, Notice, Button, SelectField, TextField, Chip, DataTable,
} = TEC;

type Channel = 'email' | 'whatsapp';

// A pending invitee on the form — not yet saved to the DB.
interface PendingInvitee {
  key: string;         // client-side unique key (timestamp-based)
  person_id?: string;  // set for existing people
  name: string;
  email: string;
  phone: string;
  channels: Channel[];
  duplicate: DuplicateMatch | null;  // populated after the check
}

const CHANNEL_LABELS: Record<Channel, string> = { email: 'Email', whatsapp: 'WhatsApp' };

function channelLabel(channels: string[]) {
  return channels.map((c) => CHANNEL_LABELS[c as Channel] ?? c).join(' + ');
}

function formatDate(iso: string | null) {
  if (!iso) return 'TBC';
  return new Date(iso).toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' });
}

export function KycInvite() {
  const me = useMe();
  const allPeople = useKycPeople();
  const projects = useKycProjects();
  const send = useSendKycInvites();

  const [projectId, setProjectId]       = useState('');
  const [tab, setTab]                   = useState<'members' | 'new'>('members');
  const [memberSearch, setMemberSearch] = useState('');
  const [pending, setPending]           = useState<PendingInvitee[]>([]);
  // True when the last duplicate check failed, so "no warning" is not mistaken for "no match".
  const [dupCheckFailed, setDupCheckFailed] = useState(false);

  // New contact form
  const [newName,  setNewName]  = useState('');
  const [newEmail, setNewEmail] = useState('');
  const [newPhone, setNewPhone] = useState('');
  const [newChans, setNewChans] = useState<Channel[]>(['email']);
  const [checking, setChecking] = useState(false);

  const invitations = useKycInvitations(projectId || undefined);

  const allowed = hasRole(me.data, 'teci_coordinator', 'operations_lead');

  if (me.isPending) return <LoadingState />;
  if (!allowed) {
    return (
      <>
        <SectionHeading eyebrow="People and Teams" title="KYC invites" rule />
        <Notice tone="info">KYC invites are managed by the TECi Coordinator or Operations Lead.</Notice>
      </>
    );
  }

  const projectOptions = [
    { value: '', label: 'Choose a session' },
    ...(projects.data ?? []).map((p) => ({
      value: p.id,
      label: `${p.name} — ${formatDate(p.starts_at)}`,
    })),
  ];

  // Filter existing members for the search, excluding those already added.
  const addedPersonIds = new Set(pending.filter((p) => p.person_id).map((p) => p.person_id!));
  const filteredPeople = (allPeople.data ?? []).filter((p) => {
    if (addedPersonIds.has(p.id)) return false;
    if (!memberSearch.trim()) return true;
    const q = memberSearch.toLowerCase();
    return (
      p.first_name.toLowerCase().includes(q) ||
      p.surname.toLowerCase().includes(q) ||
      (p.email ?? '').toLowerCase().includes(q) ||
      (p.phones ?? []).some((ph) => ph.includes(q))
    );
  });

  // Add an existing member to the pending list; run duplicate check.
  // phones is an array; use the first entry for WhatsApp.
  async function addMember(person: { id: string; first_name: string; surname: string; email: string | null; phones: string[] | null }) {
    const phone = person.phones?.[0] ?? null;
    const channels: Channel[] = [];
    if (person.email) channels.push('email');
    if (phone)        channels.push('whatsapp');
    if (channels.length === 0) {
      alert(`${person.first_name} has no email or phone on record — add contact details first.`);
      return;
    }
    setChecking(true);
    let dup: DuplicateMatch | null = null;
    try {
      const matches = await checkKycDuplicates([
        { email: person.email ?? undefined, phone: phone ?? undefined },
      ]);
      dup = matches.find((m) => m.person_id === person.id) ?? null;
      setDupCheckFailed(false);
    } catch {
      // Non-fatal: the invite can still be added, but say the check did not run.
      setDupCheckFailed(true);
    }
    setChecking(false);
    const key = `${person.id}-${Date.now()}`;
    setPending((cur) => [...cur, {
      key,
      person_id: person.id,
      name:  `${person.first_name} ${person.surname}`,
      email: person.email ?? '',
      phone: phone ?? '',
      channels: channels.slice(0, 1) as Channel[],  // default to first available channel
      duplicate: dup,
    }]);
    setMemberSearch('');
  }

  // Add a new contact to the pending list.
  async function addNewContact(e: FormEvent) {
    e.preventDefault();
    if (!newName.trim()) return;
    if (!newEmail.trim() && !newPhone.trim()) {
      alert('Enter at least an email address or phone number.');
      return;
    }
    setChecking(true);
    let dup: DuplicateMatch | null = null;
    try {
      const matches = await checkKycDuplicates([
        { email: newEmail.trim() || undefined, phone: newPhone.trim() || undefined },
      ]);
      dup = matches[0] ?? null;
      setDupCheckFailed(false);
    } catch {
      setDupCheckFailed(true);
    }
    setChecking(false);
    const key = `new-${Date.now()}`;
    setPending((cur) => [...cur, {
      key,
      name:     newName.trim(),
      email:    newEmail.trim(),
      phone:    newPhone.trim(),
      channels: newChans,
      duplicate: dup,
    }]);
    setNewName(''); setNewEmail(''); setNewPhone(''); setNewChans(['email']);
  }

  function removeInvitee(key: string) {
    setPending((cur) => cur.filter((p) => p.key !== key));
  }

  function toggleChannel(key: string, ch: Channel) {
    setPending((cur) => cur.map((p) => {
      if (p.key !== key) return p;
      const has = p.channels.includes(ch);
      // Need at least one channel.
      if (has && p.channels.length === 1) return p;
      const next = has ? p.channels.filter((c) => c !== ch) : [...p.channels, ch];
      return { ...p, channels: next };
    }));
  }

  async function handleSend() {
    if (!projectId || pending.length === 0) return;
    const invitees: InviteeInput[] = pending.map((p) => ({
      person_id:     p.person_id,
      invitee_name:  p.name,
      invitee_email: p.email || null,
      invitee_phone: p.phone || null,
      channels:      p.channels,
    }));
    send.mutate({ projectId, invitees }, {
      onSuccess: () => setPending([]),
    });
  }

  const readyToSend = projectId && pending.length > 0 && !send.isPending;

  return (
    <>
      <SectionHeading eyebrow="People and Teams" title="KYC invites" rule>
        Send WhatsApp and email invitations for a Know Your Church session. After the session,
        record attendees as TECi Stage 1 via the{' '}
        <Link to="/teci">TECi page</Link>.
      </SectionHeading>

      <Notice tone="info" title="WhatsApp prerequisites">
        WhatsApp sending needs the Meta WhatsApp Cloud API set up in the Edge Function
        secrets (<code>WHATSAPP_TOKEN</code>, <code>WHATSAPP_PHONE_ID</code>, and an approved
        template in <code>WHATSAPP_TEMPLATE_ID</code>). Email uses the existing Resend setup.
      </Notice>

      {dupCheckFailed && (
        <Notice tone="warn" title="Duplicate check did not run">
          We could not check the last contact against people already in the G-Squad, so no
          warning was shown. Check by hand before sending, or try adding them again.
        </Notice>
      )}

      {/* Session picker */}
      <Card title="1. Choose a KYC session">
        {projects.isPending && <LoadingState />}
        {projects.isError && (
          <Notice tone="danger">{friendlyError(projects.error)}</Notice>
        )}
        {projects.data?.length === 0 && (
          <Notice tone="info" title="No KYC sessions set up">
            Mark a project type as a KYC session in{' '}
            <Link to="/admin">Reference forms → Project types</Link>, then add an event of
            that type in <Link to="/projects">Projects and events</Link>.
          </Notice>
        )}
        {(projects.data?.length ?? 0) > 0 && (
          <SelectField
            id="kyc-project"
            label="KYC session"
            value={projectId}
            onChange={(e: ChangeEvent<HTMLSelectElement>) => {
              setProjectId(e.target.value);
              setPending([]);
              send.reset();
            }}
            options={projectOptions}
          />
        )}
      </Card>

      {/* Invitee picker — only shown once a session is selected */}
      {projectId && (
        <>
          <Card title="2. Add invitees">
            {/* Tab switcher */}
            <div className="app-inline-row" style={{ marginBottom: 'var(--space-4)' }}>
              <Button
                variant={tab === 'members' ? 'primary' : 'secondary'}
                size="sm"
                onClick={() => setTab('members')}
              >
                From your records
              </Button>
              <Button
                variant={tab === 'new' ? 'primary' : 'secondary'}
                size="sm"
                onClick={() => setTab('new')}
              >
                New contact
              </Button>
            </div>

            {tab === 'members' && (
              <>
                <TextField
                  id="member-search"
                  label="Search members"
                  hint="Search by name or email"
                  value={memberSearch}
                  onChange={(e: ChangeEvent<HTMLInputElement>) => setMemberSearch(e.target.value)}
                />
                {memberSearch.length > 1 && (
                  <div style={{ maxHeight: '300px', overflowY: 'auto', border: '1px solid var(--tec-border)', borderRadius: 'var(--radius-md)' }}>
                    {filteredPeople.slice(0, 20).map((p) => (
                      <button
                        key={p.id}
                        type="button"
                        className="app-search-row"
                        onClick={() => void addMember(p)}
                        disabled={checking}
                      >
                        <span>{p.first_name} {p.surname}</span>
                        {p.teci_stage_id && (
                          <Chip tone="ok">In TECi</Chip>
                        )}
                        {p.email && (
                          <span className="type-caption">{p.email}</span>
                        )}
                      </button>
                    ))}
                    {filteredPeople.length === 0 && (
                      <p className="type-caption" style={{ padding: 'var(--space-3)' }}>No members found.</p>
                    )}
                  </div>
                )}
              </>
            )}

            {tab === 'new' && (
              <form className="app-form" onSubmit={(e) => void addNewContact(e)} noValidate>
                <div className="tec-fields">
                  <TextField
                    id="new-name"
                    label="Full name"
                    required
                    maxLength={100}
                    value={newName}
                    onChange={(e: ChangeEvent<HTMLInputElement>) => setNewName(e.target.value)}
                  />
                  <TextField
                    id="new-email"
                    label="Email address"
                    hint="Required for email channel"
                    type="email"
                    maxLength={254}
                    value={newEmail}
                    onChange={(e: ChangeEvent<HTMLInputElement>) => setNewEmail(e.target.value)}
                  />
                  <TextField
                    id="new-phone"
                    label="Mobile number"
                    hint="Required for WhatsApp channel (include country code, e.g. +447...)"
                    maxLength={30}
                    value={newPhone}
                    onChange={(e: ChangeEvent<HTMLInputElement>) => setNewPhone(e.target.value)}
                  />
                </div>
                <fieldset style={{ border: 'none', padding: 0, margin: 0 }}>
                  <legend className="type-caption" style={{ marginBottom: 'var(--space-2)' }}>
                    Channels
                  </legend>
                  <div className="app-inline-row">
                    {(['email', 'whatsapp'] as Channel[]).map((ch) => (
                      <label key={ch} style={{ display: 'flex', alignItems: 'center', gap: 'var(--space-2)', cursor: 'pointer' }}>
                        <input
                          type="checkbox"
                          checked={newChans.includes(ch)}
                          onChange={(e) => {
                            if (e.target.checked) {
                              setNewChans((c) => [...c, ch]);
                            } else if (newChans.length > 1) {
                              setNewChans((c) => c.filter((x) => x !== ch));
                            }
                          }}
                        />
                        {CHANNEL_LABELS[ch]}
                      </label>
                    ))}
                  </div>
                </fieldset>
                <Button type="submit" variant="secondary" disabled={checking || !newName.trim()}>
                  {checking ? 'Checking…' : 'Add to list'}
                </Button>
              </form>
            )}
          </Card>

          {/* Pending invitees list */}
          {pending.length > 0 && (
            <Card title={`3. Send invites (${pending.length})`}>
              <DataTable
                columns={[
                  { key: 'name',     label: 'Name' },
                  { key: 'channels', label: 'Channels' },
                  { key: 'warning',  label: 'Note' },
                  { key: 'remove',   label: '' },
                ]}
                rows={pending.map((p) => ({
                  id: p.key,
                  name: (
                    <div>
                      <span>{p.name}</span>
                      {p.email && <span className="type-caption" style={{ display: 'block' }}>{p.email}</span>}
                      {p.phone && <span className="type-caption" style={{ display: 'block' }}>{p.phone}</span>}
                    </div>
                  ),
                  channels: (
                    <div className="app-inline-row">
                      {(['email', 'whatsapp'] as Channel[]).map((ch) => {
                        const available = ch === 'email' ? !!p.email : !!p.phone;
                        if (!available) return null;
                        return (
                          <label key={ch} style={{ display: 'flex', alignItems: 'center', gap: 'var(--space-1)', cursor: 'pointer' }}>
                            <input
                              type="checkbox"
                              checked={p.channels.includes(ch)}
                              onChange={() => toggleChannel(p.key, ch)}
                            />
                            {CHANNEL_LABELS[ch]}
                          </label>
                        );
                      })}
                    </div>
                  ),
                  warning: p.duplicate ? (
                    <Chip tone={p.duplicate.has_active_assignment ? 'warn' : 'info'}>
                      {p.duplicate.has_active_assignment
                        ? 'Already serving'
                        : p.duplicate.teci_stage_no
                        ? `In TECi Stage ${p.duplicate.teci_stage_no}`
                        : 'Already in system'}
                    </Chip>
                  ) : null,
                  remove: (
                    <Button
                      variant="quiet"
                      size="sm"
                      aria-label={`Remove ${p.name}`}
                      onClick={() => removeInvitee(p.key)}
                    >
                      Remove
                    </Button>
                  ),
                }))}
              />

              {send.isError && (
                <Notice tone="danger" title="Send failed">
                  {friendlyError(send.error)}
                </Notice>
              )}

              {send.isSuccess && (
                <Notice tone="ok" title="Invites sent">
                  {send.data.results.filter((r) => r.status === 'sent').length} of{' '}
                  {send.data.results.length} sent successfully.{' '}
                  {send.data.results.some((r) => r.status !== 'sent') && (
                    <span>Some messages failed — see the history below for details.</span>
                  )}
                </Notice>
              )}

              {!send.isSuccess && (
                <div>
                  <Button
                    variant="primary"
                    disabled={!readyToSend}
                    onClick={() => void handleSend()}
                  >
                    {send.isPending
                      ? 'Sending…'
                      : `Send ${pending.length} invite${pending.length === 1 ? '' : 's'}`}
                  </Button>
                </div>
              )}
            </Card>
          )}

          {/* Past invitations for this session */}
          <Card title="Invitation history">
            {invitations.isPending && <LoadingState />}
            {invitations.isError && (
              <Notice tone="danger">{friendlyError(invitations.error)}</Notice>
            )}
            {invitations.data?.length === 0 && (
              <p className="type-caption">No invitations sent for this session yet.</p>
            )}
            {(invitations.data?.length ?? 0) > 0 && (
              <DataTable
                columns={[
                  { key: 'name',     label: 'Name' },
                  { key: 'channels', label: 'Channels' },
                  { key: 'status',   label: 'Status' },
                  { key: 'sent',     label: 'Sent' },
                ]}
                rows={(invitations.data ?? []).map((inv) => ({
                  id: inv.id,
                  name: (
                    <div>
                      <span>{inv.invitee_name}</span>
                      {inv.error_detail && (
                        <span className="type-caption" style={{ display: 'block', color: 'var(--tec-danger)' }}>
                          {inv.error_detail}
                        </span>
                      )}
                    </div>
                  ),
                  channels: channelLabel(inv.channels),
                  status: (
                    <Chip
                      tone={
                        inv.status === 'sent'    ? 'ok'
                        : inv.status === 'partial' ? 'warn'
                        : inv.status === 'failed'  ? 'danger'
                        : undefined
                      }
                    >
                      {inv.status.charAt(0).toUpperCase() + inv.status.slice(1)}
                    </Chip>
                  ),
                  sent: inv.sent_at ? shortDate(inv.sent_at.slice(0, 10)) : '–',
                }))}
              />
            )}
          </Card>
        </>
      )}
    </>
  );
}
