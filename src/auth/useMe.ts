// -------------------------------------------------------------------------------------
// The signed-in leader's own account and roles, for deciding what to SHOW (buttons, menu
// items, form sections). It never decides what data may be read or changed: row-level
// security in the database does that, so hiding a button here is a courtesy, not a control.
// -------------------------------------------------------------------------------------
import { useQuery } from '@tanstack/react-query';
import type { Database } from '../lib/database.types';
import { supabase } from '../lib/supabase';
import { useAuth } from './AuthProvider';
import { getSupportView } from '../lib/supportView';

export type AppRole = Database['public']['Enums']['app_role'];

export interface Me {
  id: string;
  displayName: string;
  churchId: string;
  roles: { role: AppRole; unit_id: string | null; purpose_id: string | null }[];
  // Migration 58: the church's Leadership team. The Resident Pastor leads it by role (not by
  // a Team Lead assignment), so ledUnitIds adds it for them.
  leadershipUnitId: string | null;
}

// Plain-English names for roles, used across the app.
export const ROLE_LABELS: Record<AppRole, string> = {
  resident_pastor: 'Resident Pastor',
  purpose_head: 'Purpose Head',
  gsquad_coordinator: 'G-Squad Coordinator',
  teci_coordinator: 'TECi Coordinator',
  unit_lead: 'Team Lead',
  deputy_unit_lead: 'Deputy Team Lead',
  operations_lead: 'Operations Lead',
  pastoral_lead: 'Pastoral Lead',
  safeguarding_lead: 'Safeguarding Lead',
  newsletter_editor: 'Newsletter editor',
  finance: 'Finance',
};

export function useMe() {
  const { session } = useAuth();
  // Migration 73: in a Super-Admin's "view as a leader" the database answers as that leader,
  // so their own account and roles are the ones to load (and to show in menus).
  const view = session ? getSupportView() : null;
  const userId = view?.targetId ?? session?.user.id;

  return useQuery({
    queryKey: ['me', userId],
    enabled: !!userId,
    // Roles change rarely; refresh every few minutes rather than on every screen.
    staleTime: 5 * 60_000,
    queryFn: async (): Promise<Me | null> => {
      const [account, roles, leadership] = await Promise.all([
        supabase.from('app_users').select('id, display_name, church_id').eq('id', userId!).maybeSingle(),
        supabase.from('role_assignments').select('role, unit_id, purpose_id').eq('user_id', userId!).eq('is_active', true),
        supabase.from('units').select('id').eq('is_leadership', true).maybeSingle(),
      ]);
      if (account.error) throw account.error;
      if (roles.error) throw roles.error;
      if (leadership.error) throw leadership.error;
      // Signed in to Supabase but no active G-Squad account (not invited, or switched off).
      if (!account.data) return null;
      return {
        id: account.data.id,
        displayName: account.data.display_name,
        churchId: account.data.church_id,
        roles: roles.data,
        leadershipUnitId: leadership.data?.id ?? null,
      };
    },
  });
}

// Small helpers for "should this be shown?" checks.
export function hasRole(me: Me | null | undefined, ...roles: AppRole[]): boolean {
  return !!me && me.roles.some((r) => roles.includes(r.role));
}

// Units this leader leads (Team Lead role): the units they may CHANGE (members, rota, check-in).
export function ledUnitIds(me: Me | null | undefined): string[] {
  const teams = (me?.roles ?? []).filter((r) => r.role === 'unit_lead' && r.unit_id).map((r) => r.unit_id!);
  // Migration 58: the Resident Pastor leads the Leadership team (app.is_unit_lead_of agrees).
  if (me?.leadershipUnitId && hasRole(me, 'resident_pastor')) teams.push(me.leadershipUnitId);
  return teams;
}

// Units this leader may VIEW as a team leader: those they lead, then those they deputise for
// (Deputy Team Lead: view-only, no one-to-ones; decision of 23 Oct 2026, migration 22).
export function viewedUnitIds(me: Me | null | undefined): string[] {
  const deputy = (me?.roles ?? []).filter((r) => r.role === 'deputy_unit_lead' && r.unit_id).map((r) => r.unit_id!);
  return [...new Set([...ledUnitIds(me), ...deputy])];
}

// Teams under the purposes this leader heads (Paul, 27 Dec 2026: Purpose Heads see their teams
// and members in My Unit). View-only: app.can_view_unit lets a Purpose Head read them already.
export function purposeUnitIds(
  me: Me | null | undefined,
  units: { id: string; purpose_id: string | null; is_active: boolean; is_leadership: boolean }[],
): string[] {
  const purposes = new Set((me?.roles ?? []).filter((r) => r.role === 'purpose_head').map((r) => r.purpose_id));
  return units.filter((u) => u.is_active && !u.is_leadership && u.purpose_id && purposes.has(u.purpose_id)).map((u) => u.id);
}

// The G-Squad Coordinator and Operations Lead are functions held by a Purpose Head or the
// Resident Pastor (decision of 23 Oct 2026). The database refuses them otherwise (migration 22).
export const NEEDS_SENIOR_HOLDER: AppRole[] = ['gsquad_coordinator', 'operations_lead'];
export const SENIOR_HOLDERS: AppRole[] = ['purpose_head', 'resident_pastor'];
// Finance is given only to a Purpose Head (migration 51), so nobody else is offered it.
export const canHoldFinance = (held: AppRole[]) => held.includes('purpose_head');

// Migration 42 (Paul, 2 Dec 2026): these three check one another, so one leader holds only so
// many of them at once. Migration 86 (26 Dec 2026): the G-Squad Coordinator sets how many
// (church_settings.senior_roles_max, 1 unless raised). The database refuses more; the screens
// just don't offer it.
export const NOT_COMBINED: AppRole[] = ['resident_pastor', 'gsquad_coordinator', 'operations_lead'];
export function clashesWithHeld(held: AppRole[], role: AppRole, max = 1): boolean {
  if (!NOT_COMBINED.includes(role)) return false;
  const others = new Set(held.filter((h) => h !== role && NOT_COMBINED.includes(h)));
  return others.size + 1 > max;
}

// Migration 56 (Paul, 4 Dec 2026): one G-Squad Coordinator and one Operations Lead per church
// at a time. The database refuses a second; the screens don't offer a role someone else holds.
export const ONE_HOLDER: AppRole[] = ['gsquad_coordinator', 'operations_lead'];
export function heldBySomeoneElse(active: { user_id: string; role: AppRole }[], userId: string, role: AppRole): boolean {
  return ONE_HOLDER.includes(role) && active.some((a) => a.role === role && a.user_id !== userId);
}

// Roles that may read faith fields (the database checks this, plus "the person's Team Lead or Deputy").
export const FAITH_READERS: AppRole[] = ['resident_pastor', 'gsquad_coordinator', 'teci_coordinator'];
// Roles that may invite leaders (decision of 23 Oct 2026; migration 13).
export const INVITERS: AppRole[] = ['operations_lead', 'gsquad_coordinator', 'resident_pastor'];

// Migration 70: who gives leadership roles on a team membership (Team Lead, church-wide
// leadership roles). A Team Lead gives only Deputy Team Lead. Mirrors app.gives_leadership_roles.
// (Review 85 L8: the Coordinator adds places but does not change existing ones; row-level
// security still decides which places each of them may change.)
export const LEADERSHIP_GIVERS: AppRole[] = ['operations_lead', 'gsquad_coordinator', 'resident_pastor'];

// Roles in the order they are offered, with who may give them (mirrors the database guard).
const SENIOR: AppRole[] = ['resident_pastor', 'gsquad_coordinator', 'teci_coordinator', 'pastoral_lead', 'safeguarding_lead', 'purpose_head'];
const ROLE_ORDER: AppRole[] = [
  'unit_lead',
  'deputy_unit_lead',
  'newsletter_editor',
  'finance',
  'operations_lead',
  'purpose_head',
  'gsquad_coordinator',
  'teci_coordinator',
  'pastoral_lead',
  'safeguarding_lead',
  'resident_pastor',
];

// Which roles this leader may give, so the form only offers those (mirrors migration 18:
// senior roles by the Resident Pastor or G-Squad Coordinator, the Resident Pastor role by the
// Resident Pastor only, the Operations Lead role also by an Operations Lead) and migration 51
// (Finance by the Resident Pastor only; app.limited_role_rules).
export function grantableRoles(me: Me | null | undefined): AppRole[] {
  const rp = hasRole(me, 'resident_pastor');
  const coord = hasRole(me, 'gsquad_coordinator');
  const ops = hasRole(me, 'operations_lead');
  return ROLE_ORDER.filter((r) => {
    if (r === 'resident_pastor' || r === 'finance') return rp;
    if (SENIOR.includes(r)) return rp || coord;
    if (r === 'operations_lead') return rp || coord || ops;
    return true;
  });
}
