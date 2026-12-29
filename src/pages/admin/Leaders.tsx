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
// Migration 71: every leader reads the church's current roles, so the Roles column is filled
// in for Team Leads too (before, the database showed them only their own).
// This screen mirrors those rules in what it offers, and shows the database's message if a
// change is refused anyway.
// -------------------------------------------------------------------------------------
import { useMemo, useState, type FormEvent } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { byId, usePurposes, isServingUnit, useUnits, useLeaders } from '../../data/reference';
import {
  canHoldFinance,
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
import { usePaged } from '../../components/usePaged';
import { LINKERS, useLinkedPeople } from '../../data/linkedMember';
import { LinkedMember } from './LinkedMember';
import { MemberPicker, type PickedMember } from './MemberPicker';
import { LeaderDetailsForm } from './LeaderDetailsForm';
import { AskToDelete, DeletionRequests } from './DeletionRequests';
import { SigninRequests } from './SigninRequests';
import { useDeletionActions } from '../../data/leaderAccount';
import { useConfirm } from '../../components/ConfirmDialog';
import { HandoverOpsLead } from './HandoverOpsLead';
import { SeniorRolesLimit } from './SeniorRolesLimit';
import { useSettings } from '../../data/newsletter';

const { Card, Button, TextField, SelectField, Notice, Chip, Segmented, StatTile } = TEC;

// Account filter choices, shown as one segmented control.
const STATUS_OPTIONS: Array<{ value: StatusFilter; label: string }> = [
  { value: 'all', label: 'All' },
  { value: 'active', label: 'Active' },
  { value: 'invited', label: 'Invited' },
  { value: 'off', label: 'Switched off' },
];

// Up to two initials for the small circle beside a leader's name.
const initials = (name: string) =>
  name
    .split(/[\s-]+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((w) => w[0]!.toUpperCase())
    .join('');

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
  const confirm = useConfirm();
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
  // Migration 72: which of them are held until the go-live hand-over (emailed then, so they
  // are not resent by hand). Same database call; its key sits under pending_invitations so
  // every refresh of that list refreshes this too.
  const held = useQuery({
    queryKey: ['pending_invitations', 'held'],
    enabled: canInvite,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('pending_invitations');
      if (error) throw error;
      return new Set(data.filter((p) => p.invite_held).map((p) => p.user_id));
    },
  });

  // Sends a fresh invitation link (invite-leader, resend mode). The function finds the email
  // address itself and refuses anyone who has already accepted.
  const resend = useMutation({
    meta: { banner: { saved: 'Invitation sent', notSaved: 'Invitation not sent' } },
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

  // Migration 86: how many senior roles one leader may hold (the strictest until it loads).
  const seniorMax = useSettings().data?.senior_roles_max ?? 1;
  // Migrations 42 and 86: accounts holding more senior roles than the limit (from before the
  // rule, or since it was lowered). Go-live is refused until none is left, so they are flagged.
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
      const { error } = await supabase.from('role_assignments').delete().eq('id', id).select('id').single();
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
  const [searchParams] = useSearchParams();
  const [inviteOpen, setInviteOpen] = useState(() => searchParams.has('person') || searchParams.has('unit'));
  const [nameFilter, setNameFilter] = useState('');
  const [roleFilter, setRoleFilter] = useState<AppRole | ''>('');
  const [statusFilter, setStatusFilter] = useState<StatusFilter>('all');
  // The one leader whose Manage panel is open (one at a time keeps the table calm).
  const [managing, setManaging] = useState<string | null>(null);

  const allLeaders = leaders.data ?? [];
  const activeCount = allLeaders.filter((l) => l.is_active && !pending.data?.has(l.id)).length;
  const invitedCount = allLeaders.filter((l) => l.is_active && pending.data?.has(l.id)).length;
  const offCount = allLeaders.filter((l) => !l.is_active).length;
  const unlinkedCount = unlinked.data?.size ?? 0;
  const combinedCount = combined.data?.size ?? 0;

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
  // 17 Dec 2026 (Paul: lists shouldn't run endlessly): pages with a rows-per-page choice.
  const pagedLeaders = usePaged(filteredLeaders, { label: 'Leaders' });

  return (
    <>
      <section className="bento-hero-grid" aria-label="Leaders overview">
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">Administration</span>
              <h1 className="bento-hero-title">Leaders</h1>
              <p className="bento-hero-sub">
                People who sign in to the G-Squad Planner, and what each can do. Volunteers do not sign in.
              </p>
            </div>
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>Active</dt>
              <dd>{activeCount}</dd>
              <span>signed in</span>
            </div>
            <div>
              <dt>Invited</dt>
              <dd>{invitedCount}</dd>
              <span>not accepted yet</span>
            </div>
            <div>
              <dt>Switched off</dt>
              <dd>{offCount}</dd>
              <span>inactive accounts</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            {canInvite && (
              <Button
                type="button"
                variant="lime"
                size="sm"
                icon={inviteOpen ? 'close' : 'plus'}
                onClick={() => setInviteOpen((v) => !v)}
                aria-expanded={inviteOpen}
              >
                {inviteOpen ? 'Hide invite form' : 'Invite a leader'}
              </Button>
            )}
            <Link to="/admin" className="bento-hero-ghost">
              Reference forms
            </Link>
            <Link to="/admin/backup" className="bento-hero-ghost">
              Backup &amp; restore
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <div className="bento-signals">
            <StatTile label="Total accounts" value={allLeaders.length} note="leaders recorded" />
            <StatTile
              label="Unlinked"
              value={unlinkedCount}
              note="missing member link"
              tone={unlinkedCount ? 'brand' : 'default'}
            />
            <StatTile
              label="Over senior limit"
              value={combinedCount}
              note="must split before go-live"
              tone={combinedCount ? 'danger' : 'default'}
            />
          </div>
          {!canInvite ? (
            <Notice tone="info" title="View only">
              The Operations Lead, the G-Squad Coordinator or the Resident Pastor invite leaders.
            </Notice>
          ) : (
            <Card title="Governance check">
              <p className="type-caption" style={{ margin: 0 }}>
                {unlinkedCount === 0 && combinedCount === 0
                  ? 'Every active leader is linked to a member record and is within the senior role limit.'
                  : 'Resolve the flagged accounts below before go-live so newsletter sending can be enabled.'}
              </p>
            </Card>
          )}
        </div>
      </section>

      {canInvite && inviteOpen && <InviteForm offer={offer} ledTeams={ledTeams} />}

      {(combined.data?.size ?? 0) > 0 && (
        <Notice tone="warn" title="Too many senior roles on one account">
          Nobody may hold {seniorMax === 1 ? 'two' : `more than ${seniorMax}`} of Resident Pastor, G-Squad Coordinator
          and Operations Lead. The accounts marked below still do. End one of the roles before go-live: sending the Greatness Brief to members can't be switched on
          until then.
        </Notice>
      )}

      {/* Migration 86: the G-Squad Coordinator sets how many senior roles one leader can hold. */}
      {canInvite && <SeniorRolesLimit canEdit={isCoordinator} />}

      {/* Migration 85: while the go-live set-up waits, the Resident Pastor names the next Operations Lead. */}
      <HandoverOpsLead />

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
        {/* Filter bar (redesign of 4 Dec 2026, option A): one grid, every label on one line and
            every control 44px tall, so the three filters share a top and a bottom edge. */}
        <div className="app-leaders-filters">
          <TextField
            id="leader-search"
            label="Search by name"
            value={nameFilter}
            onChange={(e) => setNameFilter(e.target.value)}
            placeholder="Name"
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
          {/* Segmented has no label of its own, so the label is drawn here in the field style. */}
          <div className="app-leaders-seg">
            <span className="app-leaders-seg-label" aria-hidden="true">Account</span>
            <Segmented
              label="Filter by account"
              options={STATUS_OPTIONS.map((o) => o.label)}
              value={STATUS_OPTIONS.find((o) => o.value === statusFilter)?.label}
              onChange={(label) => setStatusFilter(STATUS_OPTIONS.find((o) => o.label === label)?.value ?? 'all')}
            />
          </div>
        </div>
        {(leaders.isPending || roles.isPending) && <LoadingState />}
        {(leaders.error || roles.error) && <Notice tone="danger">{friendlyError(leaders.error ?? roles.error)}</Notice>}
        {leaders.data && filteredLeaders.length === 0 && (
          <p className="type-caption">No leaders match these filters.</p>
        )}
        {leaders.data && filteredLeaders.length > 0 && (
          // One fixed column grid shared by the header and every row, so cells line up;
          // on a narrow screen the table scrolls sideways inside its own box.
          <div className="app-leaders-scroll">
            <div className="app-leaders-table" role="table" aria-label="Leaders">
              <div className="app-leaders-row app-leaders-head" role="row">
                <span role="columnheader">Leader</span>
                <span role="columnheader">Roles</span>
                <span role="columnheader">Member record</span>
                <span role="columnheader">Account</span>
                <span role="columnheader" className="app-leaders-end">Actions</span>
              </div>
              {pagedLeaders.rows.map((l) => {
                const isMe = l.id === me.data?.id;
                const theirRoles = rolesByUser.get(l.id) ?? [];
                // Migration 52: never your own; the Resident Pastor's login only by the Resident Pastor.
                const rowCanLink =
                  canLink && !isMe && (isResidentPastor || !theirRoles.some((r) => r.role === 'resident_pastor'));
                const rowCanManage = canInvite && !isMe;
                const isOpen = managing === l.id;
                // SECURITY REVIEW 41 C02: a switched-off account still holding two also stops
                // go-live, so it is marked as well. One chip per account, never two.
                const status = !l.is_active
                  ? combined.data?.has(l.id)
                    ? { tone: 'warn' as const, label: 'Switched off, too many senior roles' }
                    : { tone: 'neutral' as const, label: 'Switched off' }
                  : combined.data?.has(l.id)
                    ? { tone: 'warn' as const, label: 'Too many senior roles' }
                    : held.data?.has(l.id)
                      ? // Migration 72: added during the go-live set-up; emailed at hand-over.
                        { tone: 'neutral' as const, label: 'Invite held until hand-over' }
                      : pending.data?.has(l.id)
                        ? // Never accepted: the link may have expired, so they can't sign in yet.
                          { tone: 'warn' as const, label: 'Invited, not accepted' }
                        : { tone: 'ok' as const, label: 'Active' };
                const roleNames = theirRoles.map(roleLabel);
                const personName = l.person_id ? linkedPeople.data?.get(l.person_id) : undefined;
                return (
                  <div key={l.id} role="presentation">
                    <div className="app-leaders-row" role="row">
                      {/* Leader: initials and name on one line; long names end in an ellipsis. */}
                      <div role="cell" className="app-leaders-who">
                        <span className="app-leaders-initials" aria-hidden="true">{initials(l.display_name)}</span>
                        <span className="app-one" title={l.display_name}>
                          {l.display_name}
                          {isMe && <span className="app-leaders-you"> (you)</span>}
                        </span>
                      </div>
                      {/* Roles: at most two chips, then +N; the full list is in the title and in Manage. */}
                      <div role="cell" className="app-leaders-roles" title={roleNames.join(', ')}>
                        {roleNames.length === 0 && <span className="type-caption">No roles</span>}
                        {/* SECURITY REVIEW 64 A04: a title is not read by most screen readers and an
                            aria-label on a plain span is ignored, and view-only leaders have no Manage
                            panel, so the roles past two were lost to them. The full list is read out
                            here instead, and the shortened chips are hidden from assistive tech. */}
                        {roleNames.length > 0 && <span className="app-visually-hidden">{roleNames.join(', ')}</span>}
                        {roleNames.slice(0, 2).map((name, i) => (
                          <span key={theirRoles[i].id} aria-hidden="true" style={{ display: 'contents' }}>
                            <Chip tone="info">{name}</Chip>
                          </span>
                        ))}
                        {roleNames.length > 2 && (
                          <span aria-hidden="true" style={{ display: 'contents' }}>
                            <Chip tone="neutral">+{roleNames.length - 2}</Chip>
                          </span>
                        )}
                      </div>
                      {/* Member record: a name, or Not linked, in the same slot. Linking happens in Manage. */}
                      <div role="cell" className="app-leaders-member">
                        {l.person_id ? (
                          <span className="app-one" title={personName}>{personName ?? 'Linked'}</span>
                        ) : unlinked.data?.has(l.id) ? (
                          <Chip tone="warn">Not linked</Chip>
                        ) : (
                          <span className="type-caption">Not linked</span>
                        )}
                        {!l.person_id && rowCanLink && (
                          <button
                            type="button"
                            className="app-link-button"
                            // SECURITY REVIEW 64 A05: this only opens the Manage panel, whose own Link
                            // button had the same name; say so, so the two are told apart.
                            aria-label={`Link the member record for ${l.display_name} (opens Manage)`}
                            onClick={() => setManaging(l.id)}
                          >
                            Link
                          </button>
                        )}
                      </div>
                      <div role="cell" className="app-leaders-status">
                        <Chip tone={status.tone}>{status.label}</Chip>
                      </div>
                      {/* Actions: Manage opens the row's panel; the column never grows. */}
                      <div role="cell" className="app-leaders-end">
                        {(rowCanManage || rowCanLink) && (
                          <Button
                            size="sm"
                            variant={isOpen ? 'primary' : 'secondary'}
                            aria-expanded={isOpen}
                            aria-controls={`manage-${l.id}`}
                            // SECURITY REVIEW 64 A02: the name must contain the visible text
                            // ("Close" when open), or voice control users cannot press it.
                            aria-label={isOpen ? `Close Manage for ${l.display_name}` : `Manage ${l.display_name}`}
                            onClick={() => setManaging(isOpen ? null : l.id)}
                          >
                            {isOpen ? 'Close' : 'Manage'}
                          </Button>
                        )}
                      </div>
                    </div>
                    {isOpen && (
                      // The row's panel holds every change that used to crowd the cells.
                      // It is a full-width row with one cell, so the table semantics stay valid.
                      <div role="row">
                      {/* aria-colspan: the one cell spans all five columns (SECURITY REVIEW 64 A02). */}
                      <div role="cell" aria-colspan={5} id={`manage-${l.id}`} className="app-leaders-panel" aria-label={`Manage ${l.display_name}`}>
                        <section className="app-leaders-panel-col">
                          <h3 className="app-leaders-panel-title">Roles</h3>
                          {theirRoles.length === 0 && <p className="type-caption" style={{ margin: 0 }}>No roles</p>}
                          {theirRoles.map((r) => (
                            <div key={r.id} className="app-leaders-role-line">
                              <span className="app-one" title={roleLabel(r)}>{roleLabel(r)}</span>
                              {rowCanManage && offer.includes(r.role) && (
                                <Button
                                  size="sm"
                                  variant="quiet"
                                  aria-label={`Remove ${roleLabel(r)} from ${l.display_name}`}
                                  disabled={removeRole.isPending}
                                  onClick={async () => {
                                    if (
                                      await confirm({
                                        title: 'Remove role?',
                                        message: `Remove ${roleLabel(r)} from ${l.display_name}?`,
                                        confirmLabel: 'Remove role',
                                        tone: 'danger',
                                      })
                                    ) {
                                      removeRole.mutate(r.id);
                                    }
                                  }}
                                >
                                  Remove
                                </Button>
                              )}
                            </div>
                          ))}
                          {rowCanManage && (
                            <AddRole
                              userId={l.id}
                              // The two functions are offered only to a Purpose Head or the Resident Pastor.
                              offer={offer.filter(
                                (r) =>
                                  (!NEEDS_SENIOR_HOLDER.includes(r) || theirRoles.some((t) => SENIOR_HOLDERS.includes(t.role))) &&
                                  // Finance: only for a Purpose Head (29 Dec 2026).
                                  (r !== 'finance' || canHoldFinance(theirRoles.map((t) => t.role))) &&
                                  // Migrations 42 and 86: never more senior roles than the church's limit.
                                  !clashesWithHeld(
                                    theirRoles.map((t) => t.role),
                                    r,
                                    seniorMax,
                                  ) &&
                                  // Migration 56: never a second Coordinator or Operations Lead.
                                  !heldBySomeoneElse(roles.data ?? [], l.id, r),
                              )}
                              ledTeams={ledTeams}
                            />
                          )}
                        </section>
                        <section className="app-leaders-panel-col">
                          <h3 className="app-leaders-panel-title">Member record</h3>
                          <LinkedMember
                            userId={l.id}
                            displayName={l.display_name}
                            personId={l.person_id}
                            personName={personName}
                            needsLink={!!unlinked.data?.has(l.id)}
                            // A leader with roles stays linked (migration 53): change the link instead.
                            canUnlink={theirRoles.length === 0}
                            canLink={rowCanLink}
                          />
                        </section>
                        {rowCanManage && (
                          <section className="app-leaders-panel-col">
                            <h3 className="app-leaders-panel-title">Account</h3>
                            <div className="app-leaders-panel-actions">
                              {l.is_active && pending.data?.has(l.id) && !held.data?.has(l.id) && (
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
                              {isCoordinator && (
                                <Button
                                  size="sm"
                                  variant="secondary"
                                  aria-label={`Edit details of ${l.display_name}`}
                                  onClick={() => setEditing(editing === l.id ? null : l.id)}
                                >
                                  Edit details
                                </Button>
                              )}
                              <Button
                                size="sm"
                                variant="secondary"
                                disabled={setActive.isPending}
                                // SECURITY REVIEW 64 A03: Switch off acts at once (no confirmation), so its
                                // name says whose account it is; the visible words stay at the start.
                                aria-label={`${l.is_active ? 'Switch off' : 'Switch on'} ${l.display_name}`}
                                onClick={() => setActive.mutate({ id: l.id, active: !l.is_active })}
                              >
                                {l.is_active ? 'Switch off' : 'Switch on'}
                              </Button>
                              {isCoordinator && l.is_active && !theirRoles.some((r) => r.role === 'resident_pastor') && (
                                <AskToDelete
                                  label="Ask to delete leader"
                                  pending={deletion.askLeader.isPending}
                                  error={deletion.askLeader.variables?.userId === l.id ? deletion.askLeader.error : null}
                                  done={deletion.askLeader.isSuccess && deletion.askLeader.variables?.userId === l.id}
                                  onAsk={(reason) => deletion.askLeader.mutate({ userId: l.id, reason })}
                                />
                              )}
                            </div>
                          </section>
                        )}
                      </div>
                      </div>
                    )}
                  </div>
                );
              })}
            </div>
          </div>
        )}
        {pagedLeaders.pager}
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

// A database id (uuid): the only shape accepted from the address bar.
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// ---------- Invite a new leader (Edge Function invite-leader) ----------
function InviteForm({ offer: all, ledTeams }: { offer: AppRole[]; ledTeams: Set<string> }) {
  // The invitation carries one role. The two functions and Finance need Purpose Head first, so
  // they are given afterwards with "Add role".
  const offer = all.filter((r) => !NEEDS_SENIOR_HOLDER.includes(r) && r !== 'finance');
  const qc = useQueryClient();
  // Migration 70: the Operations Lead's "Deputy Team Lead named" notice links here with the
  // member and team, so the form opens filled in. Only values shaped like ids are used.
  const [params, setParams] = useSearchParams();
  const askedMember = UUID.test(params.get('invite') ?? '') ? params.get('invite')! : null;
  const askedUnit = UUID.test(params.get('unit') ?? '') && offer.includes('deputy_unit_lead') ? params.get('unit')! : '';
  const [email, setEmail] = useState('');
  const [role, setRole] = useState<{ role: AppRole; unit_id: string; purpose_id: string }>({
    role: askedUnit ? 'deputy_unit_lead' : 'unit_lead',
    unit_id: askedUnit,
    purpose_id: '',
  });
  // Migration 53: their member record, linked to the new login (every leader is a member).
  // 13 Dec 2026 (Paul): the name IS the member record, so there is one field: search by name,
  // pick the record, and the leader's display name is the member's name.
  const [member, setMember] = useState<PickedMember | null>(null);

  // Security review 85 L2: the email address is always typed by the inviter, never copied from
  // the member record. A Team Lead can edit their members' records, so a copied address could
  // send a leader sign-in to an address the Team Lead chose.

  // Fill in the member asked for by the notice link, once.
  const asked = useQuery({
    queryKey: ['invite-asked-member', askedMember],
    enabled: !!askedMember,
    queryFn: async () => {
      const { data, error } = await supabase.from('people').select('id, first_name, surname').eq('id', askedMember!).maybeSingle();
      if (error) throw error;
      return data;
    },
  });
  const [usedAsked, setUsedAsked] = useState(false);
  if (asked.data && !usedAsked) {
    setUsedAsked(true);
    setMember({ id: asked.data.id, name: `${asked.data.first_name} ${asked.data.surname}` });
  }

  const invite = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase.functions.invoke('invite-leader', {
        body: {
          email: email.trim(),
          // The member's name, as chosen above (the function still checks its length).
          display_name: member?.name.trim() ?? '',
          roles: [{ role: role.role, unit_id: role.unit_id || null, purpose_id: role.purpose_id || null }],
          person_id: member?.id ?? null,
        },
      });
      if (error) {
        // The function returns { error: "..." } with a non-2xx status; show that sentence.
        const body = await (error as { context?: Response }).context?.json?.().catch(() => null);
        throw new Error(body?.error ?? 'The invitation could not be sent');
      }
      return data as { id: string; held?: boolean };
    },
    onSuccess: () => {
      setEmail('');
      setMember(null);
      // Done with the notice's request: clear it so a later invitation starts empty.
      if (askedMember || params.get('unit')) setParams({}, { replace: true });
      qc.invalidateQueries({ queryKey: ['leaders'] });
      qc.invalidateQueries({ queryKey: ['pending_invitations'] });
      qc.invalidateQueries({ queryKey: ['role_assignments'] });
      // Migration 71: giving the Deputy role closes the Operations Lead's to-do in the database.
      qc.invalidateQueries({ queryKey: ['leader-notices'] });
    },
  });

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    invite.mutate();
  }

  const ready = email.includes('@') && roleReady(role) && !!member;

  return (
    <Card title="Invite a leader">
      <form onSubmit={onSubmit} className="app-form">
        <p className="type-caption" style={{ margin: 0 }}>
          They get an email with a link. After opening it, they sign in with their email address each time.
        </p>
        <div className="tec-fields">
          <MemberPicker
            id="inv-member"
            label="Name"
            hint="Type 2 letters of their name and choose their member record (every leader is a G-Squad member)"
            value={member}
            onChange={setMember}
          />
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
        </div>
        <p className="type-caption" style={{ margin: 0 }}>
          {/* SECURITY REVIEW 41 C05: the Resident Pastor can no longer hold either (migration 42). */}
          G-Squad Coordinator and Operations Lead are functions of a Purpose Head: invite them with that role, then use
          Add role.
        </p>
        {invite.isError && <Notice tone="danger" title="Not sent">{friendlyError(invite.error)}</Notice>}
        {invite.isSuccess && invite.data?.held && <Notice tone="ok" title="Leader added; invitation held">
            Their account and role are set up. Their invitation is emailed when the G-Squad Coordinator hands over the
            go-live set-up (Admin, Sample data and go-live).
          </Notice>}
        {invite.isSuccess && !invite.data?.held && <Notice tone="ok" title="Invitation sent">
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
      // Migration 71: a Deputy role given here closes the matching to-do too.
      qc.invalidateQueries({ queryKey: ['leader-notices'] });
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
