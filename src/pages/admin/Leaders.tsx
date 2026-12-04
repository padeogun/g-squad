// -------------------------------------------------------------------------------------
// Admin > Leaders: invite leaders and manage their roles.
// Who sees and does what is decided by the database (migration 13):
//   * the Operations Lead, G-Squad Coordinator and Resident Pastor invite leaders;
//   * senior roles are given only by the Resident Pastor; the Operations Lead role only by the
//     Resident Pastor or an Operations Lead; nobody changes their own roles.
// Decisions of 23 Oct 2026 (migration 22): one Team Lead per team (no co-leads); a Deputy Team
// Lead per team is view-only; the G-Squad Coordinator and Operations Lead functions are given
// only to someone who already holds Purpose Head or Resident Pastor.
// Migration 52: the Resident Pastor or G-Squad Coordinator links a login to its member record
// ("Member record" column), which is how the app knows who is in the Maturity Purpose.
// This screen mirrors those rules in what it offers, and shows the database's message if a
// change is refused anyway.
// -------------------------------------------------------------------------------------
import { useMemo, useState, type FormEvent } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { byId, usePurposes, isServingUnit, useUnits, useLeaders } from '../../data/reference';
import {
  grantableRoles,
  hasRole,
  INVITERS,
  NEEDS_SENIOR_HOLDER,
  ROLE_LABELS,
  SENIOR_HOLDERS,
  clashesWithHeld,
  heldBySomeoneElse,
  useMe,
  type AppRole,
} from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';
import { LINKERS, useLinkedPeople } from '../../data/linkedMember';
import { LinkedMember } from './LinkedMember';
import { MemberPicker, type PickedMember } from './MemberPicker';
import { LeaderDetailsForm } from './LeaderDetailsForm';
import { AskToDelete, DeletionRequests } from './DeletionRequests';
import { SigninRequests } from './SigninRequests';
import { useDeletionActions } from '../../data/leaderAccount';

const { SectionHeading, Card, Button, TextField, SelectField, Notice, Chip, DataTable } = TEC;

// Status values for the leader filter.
type StatusFilter = 'all' | 'active' | 'invited' | 'off';

interface RoleRow {
  id: string;
  user_id: string;
  role: AppRole;
  unit_id: string | null;
  purpose_id: string | null;
}

export function Leaders() {
  const me = useMe();
  const qc = useQueryClient();
  const leaders = useLeaders();
  const units = useUnits();
  const purposes = usePurposes();
  const roles = useQuery({
    queryKey: ['role_assignments'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('role_assignments')
        .select('id, user_id, role, unit_id, purpose_id')
        .eq('is_active', true);
      if (error) throw error;
      return data as RoleRow[];
    },
  });

  // Migration 40: leaders who haven't accepted their invitation (inviters only; the database
  // returns no rows to anyone else, so the query is simply skipped for them).
  const canInvite = hasRole(me.data, ...INVITERS);
  const pending = useQuery({
    queryKey: ['pending_invitations'],
    enabled: canInvite,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('pending_invitations');
      if (error) throw error;
      return new Map(data.map((p) => [p.user_id, p.invited_at]));
    },
  });

  // Sends a fresh invitation link (invite-leader, resend mode). The function finds the email
  // address itself and refuses anyone who has already accepted.
  const resend = useMutation({
    mutationFn: async (userId: string) => {
      const { error } = await supabase.functions.invoke('invite-leader', { body: { resend_user_id: userId } });
      if (error) {
        const body = await (error as { context?: Response }).context?.json?.().catch(() => null);
        throw new Error(body?.error ?? 'The invitation could not be resent');
      }
      return userId;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['pending_invitations'] }),
  });

  // Migration 42: accounts still holding two of the three senior roles (held over from before
  // the rule, e.g. for testing). Go-live is refused until none is left, so they are flagged.
  const combined = useQuery({
    queryKey: ['combined_senior_roles'],
    enabled: canInvite,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('combined_senior_roles');
      if (error) throw error;
      return new Set(data.map((d) => d.user_id));
    },
  });

  // Migration 52: names of the member records linked to logins, and who may change links.
  const linkedIds = useMemo(() => (leaders.data ?? []).map((l) => l.person_id).filter((x): x is string => !!x), [leaders.data]);
  const linkedPeople = useLinkedPeople(linkedIds);
  const canLink = hasRole(me.data, ...LINKERS);
  // Migration 54: the G-Squad Coordinator edits other leaders' details and asks to delete leaders.
  const isCoordinator = hasRole(me.data, 'gsquad_coordinator');
  const [editing, setEditing] = useState<string | null>(null);
  const deletion = useDeletionActions();
  // Migration 53: every leader is a G-Squad member. Leaders holding roles but not linked are
  // flagged; go-live (sending to members) waits until none is left.
  const unlinked = useQuery({
    queryKey: ['unlinked-leaders'],
    enabled: canInvite,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('unlinked_leaders');
      if (error) throw error;
      return new Set((data ?? []).map((d) => d.user_id));
    },
  });
  const isResidentPastor = hasRole(me.data, 'resident_pastor');

  const unitMap = byId(units.data);
  const purposeMap = byId(purposes.data);
  const offer = grantableRoles(me.data);

  // Teams that already have a Team Lead (offered no second one).
  const ledTeams = new Set((roles.data ?? []).filter((r) => r.role === 'unit_lead' && r.unit_id).map((r) => r.unit_id!));

  // Labels a role with its scope, e.g. "Team Lead · Production".
  const roleLabel = (r: { role: AppRole; unit_id: string | null; purpose_id: string | null }) =>
    ROLE_LABELS[r.role] +
    (r.unit_id ? ` · ${unitMap.get(r.unit_id)?.name ?? 'unit'}` : '') +
    (r.purpose_id ? ` · ${purposeMap.get(r.purpose_id)?.name ?? 'purpose'}` : '');

  // Remove one role. The database refuses if this leader may not.
  const removeRole = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('role_assignments').delete().eq('id', id);
      if (error) throw error;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['role_assignments'] });
      qc.invalidateQueries({ queryKey: ['combined_senior_roles'] });
    },
  });

  // Switch an account off or back on (switched-off leaders cannot sign in to any data).
  const setActive = useMutation({
    mutationFn: async ({ id, active }: { id: string; active: boolean }) => {
      const { error } = await supabase.from('app_users').update({ is_active: active }).eq('id', id).select('id').single();
      if (error) throw error;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['leaders'] }),
  });

  const rolesByUser = useMemo(() => {
    const m = new Map<string, RoleRow[]>();
    for (const r of roles.data ?? []) m.set(r.user_id, [...(m.get(r.user_id) ?? []), r]);
    return m;
  }, [roles.data]);

  const actionError = removeRole.error ?? setActive.error ?? resend.error;

  // Filter state for the leaders table.
  const [nameFilter, setNameFilter] = useState('');
  const [roleFilter, setRoleFilter] = useState<AppRole | ''>('');
  const [statusFilter, setStatusFilter] = useState<StatusFilter>('all');

  // Apply filters: name substring, role membership, and account status.
  const filteredLeaders = useMemo(() => {
    const q = nameFilter.trim().toLowerCase();
    return (leaders.data ?? []).filter((l) => {
      if (q && !l.display_name.toLowerCase().includes(q)) return false;
      if (roleFilter) {
        const theirRoles = rolesByUser.get(l.id) ?? [];
        if (!theirRoles.some((r) => r.role === roleFilter)) return false;
      }
      if (statusFilter !== 'all') {
        if (statusFilter === 'off' && l.is_active) return false;
        if (statusFilter === 'invited' && (!l.is_active || !pending.data?.has(l.id))) return false;
        if (statusFilter === 'active' && (!l.is_active || pending.data?.has(l.id))) return false;
      }
      return true;
    });
  }, [leaders.data, nameFilter, roleFilter, statusFilter, rolesByUser, pending.data]);

  return (
    <>
      <SectionHeading eyebrow="Administration" title="Leaders" rule>
        People who sign in to the G-Squad Planner, and what each can do. Volunteers do not sign in.
      </SectionHeading>

      {canInvite ? (
        <InviteForm offer={offer} ledTeams={ledTeams} />
      ) : (
        <Notice tone="info" title="View only">
          The Operations Lead, the G-Squad Coordinator or the Resident Pastor invite leaders.
        </Notice>
      )}

      {(combined.data?.size ?? 0) > 0 && (
        <Notice tone="warn" title="Two senior roles on one account">
          Nobody may hold two of Resident Pastor, G-Squad Coordinator and Operations Lead. The accounts marked below
          still do. End one of the roles before go-live: sending the Greatness Brief to members can't be switched on
          until then.
        </Notice>
      )}

      {resend.isSuccess && (
        <Notice tone="ok" title="Invitation sent again">
          The new link works for one hour. Ask them to open it soon after it arrives.
        </Notice>
      )}

      {(unlinked.data?.size ?? 0) > 0 && (
        <Notice tone="warn" title={`${unlinked.data!.size} leader${unlinked.data!.size === 1 ? ' is' : 's are'} not linked to a member record`}>
          Every leader is a G-Squad member. Link each one under Member record below. Until they are linked they
          can't be given another role, and sending the Greatness Brief to members can't be switched on at go-live.
        </Notice>
      )}

      {actionError && (
        <Notice tone="danger" title="That change wasn't made">
          {friendlyError(actionError)}
        </Notice>
      )}

      <Card title={`Leaders (${filteredLeaders.length}${leaders.data && filteredLeaders.length !== leaders.data.length ? ` of ${leaders.data.length}` : ''})`}>
        {/* Filter bar: name search, role and status selects. */}
        <div className="app-filter-bar">
          <TextField
            id="leader-search"
            label="Search by name"
            value={nameFilter}
            onChange={(e) => setNameFilter(e.target.value)}
            placeholder="Name…"
          />
          <SelectField
            id="leader-role-filter"
            label="Role"
            value={roleFilter}
            onChange={(e) => setRoleFilter(e.target.value as AppRole | '')}
            options={[
              { value: '', label: 'All roles' },
              ...Object.entries(ROLE_LABELS).map(([v, label]) => ({ value: v, label })),
            ]}
          />
          {/* Chip-based toggle filter — instant colour change, no transition (TEC motion rule). */}
          <div style={{ display: 'flex', flexDirection: 'column', gap: 'var(--space-1)', minWidth: '160px', flex: '1 1 160px' }}>
            <span className="type-caption">Status</span>
            <div role="group" aria-label="Filter by account status" style={{ display: 'flex', flexWrap: 'wrap', gap: 'var(--space-2)' }}>
              {([
                { value: 'all', label: 'All' },
                { value: 'active', label: 'Active' },
                { value: 'invited', label: 'Invited' },
                { value: 'off', label: 'Inactive' },
              ] as Array<{ value: StatusFilter; label: string }>).map((opt) => (
                <button
                  key={opt.value}
                  type="button"
                  className="app-chip-filter"
                  aria-pressed={statusFilter === opt.value}
                  onClick={() => setStatusFilter(opt.value)}
                >
                  {opt.label}
                </button>
              ))}
            </div>
          </div>
        </div>
        {(leaders.isPending || roles.isPending) && <LoadingState />}
        {(leaders.error || roles.error) && <Notice tone="danger">{friendlyError(leaders.error ?? roles.error)}</Notice>}
        {leaders.data && filteredLeaders.length === 0 && (
          <p className="type-caption">No leaders match these filters.</p>
        )}
        {leaders.data && filteredLeaders.length > 0 && (
          <DataTable
            columns={[
              { key: 'name', label: 'Name' },
              { key: 'roles', label: 'Roles' },
              { key: 'member', label: 'Member record' },
              { key: 'status', label: 'Account' },
              { key: 'actions', label: 'Actions' },
            ]}
            rows={filteredLeaders.map((l) => {
              const isMe = l.id === me.data?.id;
              const theirRoles = rolesByUser.get(l.id) ?? [];
              return {
                id: l.id,
                name: (
                  <span>
                    {l.display_name}
                    {isMe && <span className="type-caption"> (you)</span>}
                  </span>
                ),
                roles: (
                  <div className="tec-row" style={{ padding: 0 }}>
                    {theirRoles.length === 0 && <span className="type-caption">No roles</span>}
                    {theirRoles.map((r) => (
                      <span key={r.id} style={{ display: 'inline-flex', alignItems: 'center', gap: 'var(--space-1)' }}>
                        <Chip tone="info">{roleLabel(r)}</Chip>
                        {canInvite && !isMe && offer.includes(r.role) && (
                          <button
                            type="button"
                            className="app-link-button"
                            aria-label={`Remove ${roleLabel(r)} from ${l.display_name}`}
                            disabled={removeRole.isPending}
                            onClick={() => {
                              if (window.confirm(`Remove ${roleLabel(r)} from ${l.display_name}?`)) removeRole.mutate(r.id);
                            }}
                          >
                            Remove
                          </button>
                        )}
                      </span>
                    ))}
                  </div>
                ),
                // Migration 52: never your own; the Resident Pastor's login only by the Resident Pastor.
                member: (
                  <LinkedMember
                    userId={l.id}
                    displayName={l.display_name}
                    personId={l.person_id}
                    personName={l.person_id ? linkedPeople.data?.get(l.person_id) : undefined}
                    needsLink={!!unlinked.data?.has(l.id)}
                    // A leader with roles stays linked (migration 53): change the link instead.
                    canUnlink={theirRoles.length === 0}
                    canLink={canLink && !isMe && (isResidentPastor || !theirRoles.some((r) => r.role === 'resident_pastor'))}
                  />
                ),
                // SECURITY REVIEW 41 C02: a switched-off account still holding two also stops
                // go-live, so it is marked as well.
                status: !l.is_active ? (
                  <Chip tone={combined.data?.has(l.id) ? 'warn' : 'neutral'}>
                    {combined.data?.has(l.id) ? 'Switched off, two senior roles' : 'Switched off'}
                  </Chip>
                ) : combined.data?.has(l.id) ? (
                  <Chip tone="warn">Two senior roles</Chip>
                ) : pending.data?.has(l.id) ? (
                  // Never accepted: the link may have expired, so they can't sign in yet.
                  <Chip tone="warn">Invited, not accepted</Chip>
                ) : (
                  <Chip tone="ok">Active</Chip>
                ),
                actions:
                  canInvite && !isMe ? (
                    <div className="tec-row" style={{ padding: 0 }}>
                      {isCoordinator && (
                        <Button size="sm" variant="quiet" onClick={() => setEditing(editing === l.id ? null : l.id)}>
                          Edit details
                        </Button>
                      )}
                      {isCoordinator && l.is_active && !theirRoles.some((r) => r.role === 'resident_pastor') && (
                        <AskToDelete
                          label="Ask to delete leader"
                          pending={deletion.askLeader.isPending}
                          error={deletion.askLeader.variables?.userId === l.id ? deletion.askLeader.error : null}
                          done={deletion.askLeader.isSuccess && deletion.askLeader.variables?.userId === l.id}
                          onAsk={(reason) => deletion.askLeader.mutate({ userId: l.id, reason })}
                        />
                      )}
                      <AddRole
                        userId={l.id}
                        // The two functions are offered only to a Purpose Head or the Resident Pastor.
                        offer={offer.filter(
                          (r) =>
                            (!NEEDS_SENIOR_HOLDER.includes(r) || theirRoles.some((t) => SENIOR_HOLDERS.includes(t.role))) &&
                            // Migration 42: never a second of Resident Pastor, Coordinator, Operations Lead.
                            !clashesWithHeld(
                              theirRoles.map((t) => t.role),
                              r,
                            ) &&
                            // Migration 56: never a second Coordinator or Operations Lead.
                            !heldBySomeoneElse(roles.data ?? [], l.id, r),
                        )}
                        ledTeams={ledTeams}
                      />
                      {l.is_active && pending.data?.has(l.id) && (
                        <Button
                          size="sm"
                          variant="secondary"
                          icon="mail"
                          disabled={resend.isPending}
                          onClick={() => resend.mutate(l.id)}
                        >
                          {resend.isPending && resend.variables === l.id ? 'Sending…' : 'Resend invitation'}
                        </Button>
                      )}
                      <Button
                        size="sm"
                        variant="quiet"
                        disabled={setActive.isPending}
                        onClick={() => setActive.mutate({ id: l.id, active: !l.is_active })}
                      >
                        {l.is_active ? 'Switch off' : 'Switch on'}
                      </Button>
                    </div>
                  ) : null,
              };
            })}
          />
        )}
      </Card>

      {/* Migration 54: the Coordinator edits another leader's details here. */}
      {editing && (
        <LeaderDetailsForm
          key={editing}
          userId={editing}
          isSelf={false}
          name={leaders.data?.find((x) => x.id === editing)?.display_name ?? ''}
          onClose={() => setEditing(null)}
        />
      )}

      <DeletionRequests />
      <SigninRequests />
    </>
  );
}

// ---------- Role picker shared by the invite form and "Add role" ----------
function RoleFields({
  idPrefix,
  offer,
  value,
  onChange,
  ledTeams,
}: {
  idPrefix: string;
  offer: AppRole[];
  value: { role: AppRole; unit_id: string; purpose_id: string };
  onChange: (v: { role: AppRole; unit_id: string; purpose_id: string }) => void;
  ledTeams: Set<string>;
}) {
  const units = useUnits();
  const purposes = usePurposes();
  return (
    <>
      <SelectField
        id={`${idPrefix}-role`}
        label="Role"
        value={value.role}
        onChange={(e) => onChange({ role: e.target.value as AppRole, unit_id: '', purpose_id: '' })}
        options={offer.map((r) => ({ value: r, label: ROLE_LABELS[r] }))}
      />
      {(value.role === 'unit_lead' || value.role === 'deputy_unit_lead') && (
        <SelectField
          id={`${idPrefix}-unit`}
          label="Unit"
          required
          value={value.unit_id}
          onChange={(e) => onChange({ ...value, unit_id: e.target.value })}
          options={[
            { value: '', label: 'Choose a unit' },
            ...(units.data ?? [])
              // No co-leads: a team that has a Team Lead isn't offered for another.
              .filter((u) => isServingUnit(u) && (value.role !== 'unit_lead' || !ledTeams.has(u.id)))
              .map((u) => ({ value: u.id, label: u.name })),
          ]}
        />
      )}
      {value.role === 'purpose_head' && (
        <SelectField
          id={`${idPrefix}-purpose`}
          label="Purpose"
          required
          value={value.purpose_id}
          onChange={(e) => onChange({ ...value, purpose_id: e.target.value })}
          options={[{ value: '', label: 'Choose a purpose' }, ...(purposes.data ?? []).map((p) => ({ value: p.id, label: p.name }))]}
        />
      )}
    </>
  );
}

// Is the role choice complete (scoped roles need their unit or purpose)?
const roleReady = (v: { role: AppRole; unit_id: string; purpose_id: string }) =>
  ((v.role !== 'unit_lead' && v.role !== 'deputy_unit_lead') || !!v.unit_id) && (v.role !== 'purpose_head' || !!v.purpose_id);

// ---------- Invite a new leader (Edge Function invite-leader) ----------
function InviteForm({ offer: all, ledTeams }: { offer: AppRole[]; ledTeams: Set<string> }) {
  // The invitation carries one role. The two functions need Purpose Head first, so they are
  // given afterwards with "Add role".
  const offer = all.filter((r) => !NEEDS_SENIOR_HOLDER.includes(r));
  const qc = useQueryClient();
  const [email, setEmail] = useState('');
  const [name, setName] = useState('');
  const [role, setRole] = useState<{ role: AppRole; unit_id: string; purpose_id: string }>({
    role: 'unit_lead',
    unit_id: '',
    purpose_id: '',
  });
  // Migration 53: their member record, linked to the new login (every leader is a member).
  const [member, setMember] = useState<PickedMember | null>(null);

  const invite = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase.functions.invoke('invite-leader', {
        body: {
          email: email.trim(),
          display_name: name.trim(),
          roles: [{ role: role.role, unit_id: role.unit_id || null, purpose_id: role.purpose_id || null }],
          person_id: member?.id ?? null,
        },
      });
      if (error) {
        // The function returns { error: "..." } with a non-2xx status; show that sentence.
        const body = await (error as { context?: Response }).context?.json?.().catch(() => null);
        throw new Error(body?.error ?? 'The invitation could not be sent');
      }
      return data as { id: string };
    },
    onSuccess: () => {
      setEmail('');
      setName('');
      setMember(null);
      qc.invalidateQueries({ queryKey: ['leaders'] });
      qc.invalidateQueries({ queryKey: ['pending_invitations'] });
      qc.invalidateQueries({ queryKey: ['role_assignments'] });
    },
  });

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    invite.mutate();
  }

  const ready = email.includes('@') && name.trim().length > 0 && roleReady(role) && !!member;

  return (
    <Card title="Invite a leader">
      <form onSubmit={onSubmit} className="app-form">
        <p className="type-caption" style={{ margin: 0 }}>
          They get an email with a link. After opening it, they sign in with their email address each time.
        </p>
        <div className="tec-fields">
          <TextField id="inv-name" label="Name" required autoComplete="off" value={name} onChange={(e) => setName(e.target.value)} />
          <TextField
            id="inv-email"
            label="Email address"
            type="email"
            required
            autoComplete="off"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
          <RoleFields idPrefix="inv" offer={offer} value={role} onChange={setRole} ledTeams={ledTeams} />
          <MemberPicker id="inv-member" value={member} onChange={setMember} />
        </div>
        <p className="type-caption" style={{ margin: 0 }}>
          {/* SECURITY REVIEW 41 C05: the Resident Pastor can no longer hold either (migration 42). */}
          G-Squad Coordinator and Operations Lead are functions of a Purpose Head: invite them with that role, then use
          Add role.
        </p>
        {invite.isError && <Notice tone="danger" title="Not sent">{friendlyError(invite.error)}</Notice>}
        {invite.isSuccess && <Notice tone="ok" title="Invitation sent">
            The link works for one hour. They show below as "Invited, not accepted" until they open it.
          </Notice>}
        <div>
          <Button type="submit" variant="primary" icon="mail" disabled={!ready || invite.isPending}>
            {invite.isPending ? 'Sending…' : 'Send invitation'}
          </Button>
        </div>
      </form>
    </Card>
  );
}

// ---------- Give an existing leader another role ----------
function AddRole({ userId, offer, ledTeams }: { userId: string; offer: AppRole[]; ledTeams: Set<string> }) {
  const qc = useQueryClient();
  const [open, setOpen] = useState(false);
  const [role, setRole] = useState<{ role: AppRole; unit_id: string; purpose_id: string }>({
    role: 'unit_lead',
    unit_id: '',
    purpose_id: '',
  });
  const add = useMutation({
    mutationFn: async () => {
      const { error } = await supabase.from('role_assignments').insert({
        user_id: userId,
        role: role.role,
        unit_id: role.unit_id || null,
        purpose_id: role.purpose_id || null,
      });
      if (error) throw error;
    },
    onSuccess: () => {
      setOpen(false);
      qc.invalidateQueries({ queryKey: ['role_assignments'] });
    },
  });

  if (!open)
    return (
      <Button size="sm" variant="secondary" icon="plus" onClick={() => setOpen(true)}>
        Add role
      </Button>
    );
  return (
    <div className="app-inline-form">
      <RoleFields idPrefix={`add-${userId}`} offer={offer} value={role} onChange={setRole} ledTeams={ledTeams} />
      {add.isError && <Notice tone="danger">{friendlyError(add.error)}</Notice>}
      <div className="tec-row" style={{ padding: 0 }}>
        <Button size="sm" variant="primary" disabled={!roleReady(role) || add.isPending} onClick={() => add.mutate()}>
          Save role
        </Button>
        <Button size="sm" variant="quiet" onClick={() => setOpen(false)}>
          Cancel
        </Button>
      </div>
    </div>
  );
}
