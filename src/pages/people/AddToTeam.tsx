// -------------------------------------------------------------------------------------
// On a member's record, in the Units card: give an existing member a place in one more team
// (Paul, 24 Dec 2026). One person may serve in several teams with a different role in each.
// Shown to the G-Squad Coordinator and Operations Lead only, as the database allows
// (memberships_write, migration 23). Team Leads are left out on purpose: joining a team opens
// the member's details to that team's lead, so a lead may not add someone to their own team
// just to see them (security review F05).
// Over the church's team limit (R3) the database decides: the Coordinator's addition is
// approved at once, the Operations Lead's waits for the Coordinator. Nothing here sets a status.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { TEC } from '../../design-system';
import { useConfirm } from '../../components/ConfirmDialog';
import { friendlyError } from '../../data/errors';
import { fullName, teamsToJoin, useAddToTeam, type Membership, type Person } from '../../data/people';
import { useChurchRoles, useUnits } from '../../data/reference';
import { membershipRoleChoices } from '../../data/teamRoles';

const { Button, SelectField, Notice } = TEC;

export function AddToTeam({ person, memberships }: { person: Person; memberships: Membership[] }) {
  const confirm = useConfirm();
  const units = useUnits();
  const roles = useChurchRoles();
  const add = useAddToTeam();
  const [open, setOpen] = useState(false);
  const [unitId, setUnitId] = useState('');
  const [roleId, setRoleId] = useState('');
  // Kept after the form closes, to say what happened ("added" or "waiting for approval").
  const [done, setDone] = useState<{ team: string; waiting: boolean } | null>(null);

  const theirs = memberships.filter((m) => m.person_id === person.id);
  const choices = teamsToJoin(units.data ?? [], theirs);
  const team = choices.find((u) => u.id === unitId);

  function close() {
    setOpen(false);
    setUnitId('');
    setRoleId('');
    add.reset();
  }

  async function onAdd() {
    if (!team) return;
    // Asked first because it shares the member's details with another leader, and no screen
    // takes a place away again.
    const ok = await confirm({
      title: `Add ${fullName(person)} to ${team.name}?`,
      // Review 101 M1: say plainly what is shared (app.can_see_faith, app.can_edit_person).
      message: `The Team Lead and Deputy of ${team.name} will see this member's record, including faith details, and the Team Lead can change it. The Purpose Head over the team sees the record too. Their other teams stay as they are.`,
      confirmLabel: 'Add to team',
    });
    if (!ok) return;
    add.mutate(
      { personId: person.id, unitId: team.id, roleId: roleId || null },
      {
        onSuccess: (place) => {
          setDone({ team: team.name, waiting: place.status === 'pending_approval' });
          close();
        },
      },
    );
  }

  return (
    <>
      {/* role="status" so a screen reader hears the result once the form has gone. */}
      <div role="status">
        {done && (
          <Notice tone={done.waiting ? 'warn' : 'ok'} title={done.waiting ? 'Waiting for approval' : `Added to ${done.team}`}>
            {done.waiting
              ? `This member is already in as many teams as usual, so the G-Squad Coordinator needs to approve ${done.team}. That team's leaders can already see the record, but not faith details.`
              : 'The team can now see them.'}
          </Notice>
        )}
      </div>
      {!open ? (
        <Button
          type="button"
          variant="secondary"
          size="sm"
          onClick={() => {
            setDone(null);
            setOpen(true);
          }}
        >
          {theirs.length > 0 ? 'Add to another team' : 'Add to a team'}
        </Button>
      ) : (
        <div className="app-form" role="group" aria-label="Add to another team">
          {units.data && choices.length === 0 ? (
            <p style={{ margin: 0 }}>They are already in every team.</p>
          ) : (
            <div className="tec-fields">
              <SelectField
                id="add-team-unit"
                label="Team"
                required
                disabled={add.isPending}
                options={[{ value: '', label: 'Choose a team' }, ...choices.map((u) => ({ value: u.id, label: u.name }))]}
                value={unitId}
                onChange={(e) => {
                  setUnitId(e.target.value);
                  setRoleId(''); // roles belong to a team, so a new team starts again
                }}
              />
              <SelectField
                id="add-team-role"
                label="Team role"
                hint="(optional)"
                disabled={!team || add.isPending}
                options={[
                  { value: '', label: 'None yet' },
                  // Both roles that see this form give leadership roles (migration 70); Team Lead
                  // is left out when that team has one. The database checks both.
                  ...(team
                    ? membershipRoleChoices(roles.data, team.id, {
                        givesLeadership: true,
                        leadTaken: memberships.some((m) => m.unit_id === team.id && m.status !== 'ended' && m.is_team_leader),
                      }).map((r) => ({ value: r.id, label: r.name }))
                    : []),
                ]}
                value={roleId}
                onChange={(e) => setRoleId(e.target.value)}
              />
            </div>
          )}
          {add.isError && (
            <Notice tone="danger" title="Not added">
              {friendlyError(add.error)}
            </Notice>
          )}
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 'var(--space-2)' }}>
            <Button type="button" variant="primary" size="sm" disabled={!team || add.isPending} onClick={onAdd}>
              {add.isPending ? 'Adding…' : 'Add to team'}
            </Button>
            <Button type="button" variant="quiet" size="sm" disabled={add.isPending} onClick={close}>
              Cancel
            </Button>
          </div>
        </div>
      )}
    </>
  );
}
