// -------------------------------------------------------------------------------------
// My Unit: a Team Lead's view of their team. Lists the unit's live members with their team
// role and leadership stage, and lets the lead change those two in place.
// A Deputy Team Lead sees the same page view-only, without one-to-ones (decision of
// 23 Oct 2026; the database enforces both). Someone with several teams picks one at the top.
// The "team leader" flag now follows the Team Lead role label (migration 22: no co-leads).
// Slice 3 adds the unit dashboard (public.unit_dashboard): headline tiles, the engagement mix,
// the leadership pipeline and, per member, hours this month (all serving), engagement, holiday and last
// one-to-one. Those figures are checked in the database to be this unit's lead (or seniors).
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { byId, useChurchRoles, useLeadershipStages, useUnits } from '../../data/reference';
import { fullName, useMemberships, usePeople, type Membership } from '../../data/people';
import { hasRole, LEADERSHIP_GIVERS, ledUnitIds, viewedUnitIds, useMe } from '../../auth/useMe';
import { isSeniorOnlyRole, membershipRoleChoices } from '../../data/teamRoles';
import { useUnitDashboard } from '../../data/dashboards';
import { londonToday, needsFor, useMonthNeeds } from '../../data/teamMonths';
import { shortDate } from '../../data/sundays';
import { EngagementBar } from '../dashboard/EngagementBar';
import { ShortfallsCard } from '../dashboard/Shortfalls';
import { TeamConversation } from './TeamConversation';
import { SettlingInCard } from './SettlingInCard';
import { TeamEngagementCard } from './TeamEngagementCard';
import { ProgrammesCard } from './ProgrammesCard';
import { LoadingState } from '../../components/LoadingState';
import { useBoundedRows } from '../../components/useBoundedRows';

const { SectionHeading, Card, SelectField, Notice, StatTile, Chip } = TEC;

export function MyUnit() {
  const me = useMe();
  const units = useUnits();
  // Units they lead come first, then units they deputise for.
  const myUnits = viewedUnitIds(me.data);
  const [chosen, setChosen] = useState<string>('');
  const unitId = chosen || myUnits[0] || '';
  const unit = byId(units.data).get(unitId);
  // Migration 60: this month's target size (the month's own, else the usual).
  const monthNeeds = useMonthNeeds();
  const target = unit ? needsFor(unit, monthNeeds.data ?? [], londonToday()).target_headcount : null;
  // Only the Team Lead changes the team; the Deputy's view is read-only.
  const canEdit = ledUnitIds(me.data).includes(unitId);

  if (me.isPending) return <LoadingState />;
  if (myUnits.length === 0)
    return (
      <>
        <SectionHeading eyebrow="Overview" title="My Unit" rule />
        <Notice tone="info" title="For Team Leads">
          My Unit shows a Team Lead or Deputy Team Lead their team. You don't lead a team; see{' '}
          <Link to="/members">G-Squad members</Link> instead.
        </Notice>
      </>
    );

  return (
    <>
      <SectionHeading eyebrow="Overview" title={unit ? `My Unit: ${unit.name}` : 'My Unit'} rule>
        {unit?.objectives ?? undefined}
      </SectionHeading>
      {myUnits.length > 1 && (
        <SelectField
          id="my-unit-pick"
          label="Unit"
          value={unitId}
          onChange={(e) => setChosen(e.target.value)}
          options={myUnits.map((id) => ({
            value: id,
            label: `${byId(units.data).get(id)?.name ?? 'Unit'}${ledUnitIds(me.data).includes(id) ? '' : ' (deputy)'}`,
          }))}
        />
      )}
      {unitId && !canEdit && (
        <Notice tone="info" title="View only">
          You are the Deputy Team Lead here: you can see the team, but changes are made by the Team Lead. One-to-ones are
          not shown.
        </Notice>
      )}
      {/* Migration 58: the Leadership team's places follow leaders' roles, so they are not edited here. */}
      {unit?.is_leadership && (
        <Notice tone="info" title="Every leader, by default">
          Leaders join this team automatically when they are given a role, and leave it when their last role ends. Change a
          leader's roles on <Link to="/admin/leaders">Leaders</Link>. A leader appears here once their login is linked to their
          member record.
        </Notice>
      )}
      {unitId && (
        <Team
          key={unitId}
          unitId={unitId}
          target={target}
          canEdit={canEdit}
          isLeadership={!!unit?.is_leadership}
        />
      )}
    </>
  );
}

function Team({
  unitId,
  target,
  canEdit,
  isLeadership,
}: {
  unitId: string;
  target: number | null;
  canEdit: boolean;
  isLeadership: boolean;
}) {
  // Migration 58: the Leadership team is led by the Resident Pastor (one-to-ones as usual) but
  // its places are kept by the database, and it has no rota, so serving parts are left out.
  const editPlaces = canEdit && !isLeadership;
  const qc = useQueryClient();
  const people = usePeople();
  const memberships = useMemberships();
  const roles = useChurchRoles();
  const stages = useLeadershipStages();
  // Migration 70: who may give leadership roles (the database decides; this is what is shown).
  const givesLeadership = hasRole(useMe().data, ...LEADERSHIP_GIVERS);
  const personMap = byId(people.data);
  const dash = useUnitDashboard(unitId);
  // person_id -> that member's unit figures (absent while loading or if the call failed).
  const figures = new Map((dash.data?.members ?? []).map((m) => [m.person_id, m]));

  const team = (memberships.data ?? [])
    .filter((m) => m.unit_id === unitId)
    .sort((a, b) => (personMap.get(a.person_id)?.surname ?? '').localeCompare(personMap.get(b.person_id)?.surname ?? ''));

  // Change one membership's role or stage. The database checks it is this unit's Team Lead.
  const update = useMutation({
    mutationFn: async ({ id, patch }: { id: string; patch: Partial<Membership> }) => {
      const { error } = await supabase.from('unit_memberships').update(patch).eq('id', id).select('id').single();
      if (error) throw error;
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['memberships'] }),
  });

  // Standing team roles are operational ones (project roles are for project teams). The
  // Team Lead label is offered only while no one else in the team holds it (no co-leads).
  // Migration 70: a team sees only its own team roles; a Team Lead also gives Deputy Team Lead
  // but no other leadership role (the Operations Lead and others who give them see them all).
  const leadTaken = (memberId: string) => team.some((t) => t.id !== memberId && t.is_team_leader);
  const roleOptionsFor = (memberId: string) => [
    { value: '', label: 'None' },
    ...membershipRoleChoices(roles.data, unitId, { givesLeadership, leadTaken: leadTaken(memberId) }).map((r) => ({
      value: r.id,
      label: r.name,
    })),
  ];
  // A member holding a leadership role this leader may not give (for example Team Lead) is
  // shown as text: only the Operations Lead and others who give it change it.
  const lockedRole = (id: string | null) => {
    const r = (roles.data ?? []).find((x) => x.id === id);
    return !givesLeadership && !!r && isSeniorOnlyRole(r);
  };
  const roleName = (id: string | null) => (roles.data ?? []).find((r) => r.id === id)?.name ?? '–';
  const stageName = (id: string | null) => (stages.data ?? []).find((s) => s.id === id)?.name ?? '–';
  // Four rows, then 'Show all' (cards across the app, 4 Dec 2026).
  const bTeam = useBoundedRows(team, { noun: 'members' });
  const stageOptions = [{ value: '', label: 'None' }, ...(stages.data ?? []).map((s) => ({ value: s.id, label: s.name }))];

  return (
    <>
      {dash.isPending && <p>Loading unit figures…</p>}
      {dash.error && (
        <Notice tone="danger" title="Unit figures could not be loaded">
          {friendlyError(dash.error)}
        </Notice>
      )}
      {dash.data && (
        <>
          <div className="tec-stats">
            <StatTile
              label="Headcount"
              value={target ? `${dash.data.headcount} / ${target}` : dash.data.headcount}
              note={target ? 'of the target headcount' : 'no target set'}
              tone="brand"
            />
            <StatTile label="Active" value={dash.data.engagement.active} note="served 2+ times in 8 weeks" />
            {!isLeadership && (
              <StatTile
                label="Next 8 weeks"
                value={dash.data.open_8_weeks}
                note="slots still unfilled"
                tone={dash.data.open_8_weeks ? 'danger' : 'default'}
              />
            )}
            {/* Only one-to-ones this leader may read (the ones they wrote; R01). */}
            {dash.data.one_to_ones_visible && (
              <StatTile label="One-to-ones" value={dash.data.one_to_ones_quarter ?? 0} note={`yours this quarter, of ${dash.data.headcount}`} />
            )}
            <StatTile label="Check-ins raised" value={dash.data.checkins_open} note="open, needing a conversation" />
          </div>
          {/* Coming projects short of volunteers from this team (decision of 25 Oct 2026). */}
          {!isLeadership && <ShortfallsCard unitId={unitId} />}
          {/* Paul, 4 Dec 2026: engagement and the leadership pipeline are about serving teams,
              so the Leadership team leaves them out. */}
          {!isLeadership && (
            <div className="app-card-grid">
              <Card title="Engagement mix">
                <EngagementBar mix={dash.data.engagement} />
              </Card>
              <Card title="Leadership pipeline">
                {dash.data.pipeline.length === 0 ? (
                  <p>No leadership stages recorded yet.</p>
                ) : (
                  <ul className="app-candidates">
                    {dash.data.pipeline.map((s) => (
                      <li key={s.stage}>
                        <span>{s.stage}</span>
                        <strong>{s.count}</strong>
                      </li>
                    ))}
                  </ul>
                )}
              </Card>
            </div>
          )}
        </>
      )}
      {/* Migration 33: the team's quarterly conversation on the four focus areas. */}
      {/* Migration 34: new members settling in (steps are ticked on each member's record). */}
      {!isLeadership && <SettlingInCard unitId={unitId} />}
      {/* Migration 36: attending and serving at events as team engagement. */}
      <TeamEngagementCard key={`te-${unitId}`} unitId={unitId} />
      {/* Migration 37: the team's programmes; reporting ones feed the monthly programme report. */}
      {!isLeadership && <ProgrammesCard key={`pg-${unitId}`} unitId={unitId} canEdit={canEdit} />}
      <TeamConversation key={unitId} unitId={unitId} canEdit={canEdit} />
      {update.isError && (
        <Notice tone="danger" title="That change wasn't made">
          {friendlyError(update.error)}
        </Notice>
      )}
      <Card
        title="Team"
        action={
          editPlaces ? (
            <Link to="/members/new" className="tec-btn tec-btn-primary tec-btn-sm">
              Add a member
            </Link>
          ) : undefined
        }
      >
        {(people.isPending || memberships.isPending) && <LoadingState />}
        {(people.error || memberships.error) && <Notice tone="danger">{friendlyError(people.error ?? memberships.error)}</Notice>}
        {memberships.data && team.length === 0 && <p>No one in this unit yet.</p>}
        {team.length > 0 && (
          <DataTable
            columns={[
              { key: 'name', label: 'Name' },
              { key: 'role', label: 'Team role' },
              { key: 'stage', label: 'Leadership stage' },
              { key: 'slots', label: 'Hours this month', align: 'right' },
              { key: 'engagement', label: 'Engagement' },
              { key: 'holiday', label: 'Holiday' },
              // The Deputy never sees one-to-ones, so the column is left out for them.
              ...(canEdit ? [{ key: 'oto', label: 'Your last one-to-one' }] : []),
            ]}
            rows={bTeam.shown.map((m) => {
              const p = personMap.get(m.person_id);
              const name = p ? fullName(p) : 'Member';
              const f = figures.get(m.person_id);
              return {
                id: m.id,
                name: (
                  <span>
                    <Link to={`/members/${m.person_id}`}>{name}</Link>
                    {m.status === 'pending_approval' && <Chip tone="warn">Awaiting approval</Chip>}
                    {p?.status === 'paused' && <Chip tone="warn">Paused</Chip>}
                  </span>
                ),
                role: !editPlaces || lockedRole(m.church_role_id) ? (
                  roleName(m.church_role_id)
                ) : (
                  <SelectField
                    id={`role-${m.id}`}
                    label={`Team role for ${name}`}
                    className="app-cell-field"
                    value={m.church_role_id ?? ''}
                    disabled={update.isPending}
                    options={roleOptionsFor(m.id)}
                    onChange={(e) => update.mutate({ id: m.id, patch: { church_role_id: e.target.value || null } })}
                  />
                ),
                stage: !editPlaces ? (
                  stageName(m.leadership_stage_id)
                ) : (
                  <SelectField
                    id={`stage-${m.id}`}
                    label={`Leadership stage for ${name}`}
                    className="app-cell-field"
                    value={m.leadership_stage_id ?? ''}
                    disabled={update.isPending}
                    options={stageOptions}
                    onChange={(e) => update.mutate({ id: m.id, patch: { leadership_stage_id: e.target.value || null } })}
                  />
                ),
                // Over the member's own limit shows as a warning: R-limits protect volunteers.
                slots: f ? (
                  f.hours_this_month > f.hours_limit ? (
                    <Chip tone="danger">{`${f.hours_this_month} / ${f.hours_limit} h`}</Chip>
                  ) : (
                    `${f.hours_this_month} / ${f.hours_limit} h`
                  )
                ) : (
                  '–'
                ),
                engagement: f ? ENGAGEMENT_LABELS[f.engagement] : '–',
                holiday: f?.holiday_from ? `${shortDate(f.holiday_from)} – ${shortDate(f.holiday_to ?? f.holiday_from)}` : '–',
                // '–' while the figures are missing (loading or refused), so an error never reads
                // as "no one-to-one held"; 'None yet' only when the database says so (R05).
                oto: !f ? '–' : f.last_one_to_one ? shortDate(f.last_one_to_one) : 'None yet',
              };
            })}
          />
        )}
        {bTeam.foot}
      </Card>
    </>
  );
}

// Plain-English engagement labels (the database returns the v_engagement codes).
const ENGAGEMENT_LABELS: Record<string, string> = {
  active: 'Active',
  occasional: 'Occasional',
  new: 'New',
  inactive: 'Inactive',
  paused: 'Paused',
  left: 'Left',
};
