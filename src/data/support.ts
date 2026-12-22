// -------------------------------------------------------------------------------------
// Super-Admin "view as a leader" (migration 73, Paul 18 Dec 2026): the start page's calls.
// The database decides everything (who is a Super-Admin, two-step sign-in, which leaders,
// the one-hour session, read-only, what is hidden); these hooks only ask.
// -------------------------------------------------------------------------------------
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { getSupportView, setSupportView } from '../lib/supportView';

export interface SupportAdmin {
  display_name: string;
  church_name: string;
  two_step: boolean; // this sign-in has passed two-step (aal2)
  // Migration 75: 'network' = any church of the network and its network leaders.
  scope: 'church' | 'network';
  network_name: string | null;
}

// Am I a Super-Admin? Asked only for a sign-in with no leader account.
export const useMySupportAdmin = (enabled: boolean) =>
  useQuery({
    queryKey: ['support', 'me'],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('my_support_admin');
      if (error) throw error;
      return (data?.[0] ?? null) as SupportAdmin | null;
    },
  });

export interface SupportTarget {
  user_id: string;
  display_name: string;
  roles: string[];
  kind: 'church' | 'network'; // a church leader, or a network leader (migration 75)
  place: string; // the church's or the network's name
}

export const useSupportTargets = (enabled: boolean) =>
  useQuery({
    queryKey: ['support', 'targets'],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('support_view_targets');
      if (error) throw error;
      return (data ?? []) as SupportTarget[];
    },
  });

// Leaders whose name matches what was typed (letter case ignored), in the order given.
export function filterTargets(list: SupportTarget[], typed: string): SupportTarget[] {
  const t = typed.trim().toLowerCase();
  // Migration 75: a network Super-Admin can also type a church's or the network's name.
  return t ? list.filter((x) => x.display_name.toLowerCase().includes(t) || x.place.toLowerCase().includes(t)) : list;
}

// Start a view: the database opens the session and logs it; the tab then reloads so every
// screen starts fresh as that leader (no cached data from before).
export async function startSupportView(target: SupportTarget): Promise<void> {
  setSupportView(null); // the start call itself goes as the Super-Admin
  const { data, error } = await supabase.rpc('support_view_start', { p_target: target.user_id, p_kind: target.kind });
  if (error) throw error;
  const row = data?.[0];
  if (!row) throw new Error('The view could not be started');
  setSupportView({
    sessionId: row.session_id,
    targetId: target.user_id,
    targetName: row.display_name,
    expiresAt: row.expires_at,
    kind: target.kind,
  });
  // A network leader is seen on the network screens; a church leader in the church app.
  window.location.assign(target.kind === 'network' ? '/network' : '/');
}

// End the view: dropped from this tab first (so the end call goes as the Super-Admin), then
// ended in the database, then a fresh start page.
export async function endSupportView(): Promise<void> {
  const view = getSupportView();
  setSupportView(null);
  if (view) await supabase.rpc('support_view_end', { p_session: view.sessionId });
  window.location.assign('/');
}
