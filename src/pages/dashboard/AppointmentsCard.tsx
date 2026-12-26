// -------------------------------------------------------------------------------------
// New appointments, for the Resident Pastor (migration 39, decisions of 29 Nov 2026). Whenever
// someone is appointed, or stops being, a Purpose Head, a Team Lead or a Deputy Team Lead, the
// database writes a notice; this card lists those not yet seen, and the Pastor ticks them off.
// It informs only: appointments take effect at once. Only the Resident Pastor reads or ticks
// notices (row-level security), so the card shows nothing to anyone else. Email is to follow
// once the Resend key is set.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError, mustChange } from '../../data/errors';
import { byId, useLeaders, usePurposes, useUnits } from '../../data/reference';
import { hasRole, useMe } from '../../auth/useMe';
import { noticeText } from '../../data/notices';
import { LoadingState } from '../../components/LoadingState';

const { Card, Button, Notice, Chip } = TEC;

// history: the /attention page lists those already seen (unseen ones are in the inbox).
export function AppointmentsCard({ history = false }: { history?: boolean } = {}) {
  const me = useMe();
  const qc = useQueryClient();
  const isRp = hasRole(me.data, 'resident_pastor');
  const [showSeen, setShowSeen] = useState(history);
  const leaders = useLeaders();
  const units = useUnits();
  const purposes = usePurposes();
  const notices = useQuery({
    queryKey: ['leadership-notices', showSeen, history],
    enabled: isRp,
    queryFn: async () => {
      let q = supabase.from('leadership_notices').select('*').order('created_at', { ascending: false }).limit(50);
      if (history) q = q.not('seen_at', 'is', null);
      else if (!showSeen) q = q.is('seen_at', null);
      const { data, error } = await q;
      if (error) throw error;
      return data;
    },
  });
  // Ticks one notice, or every unseen one, as seen (the database records who and when).
  const seen = useMutation({
    mutationFn: async (ids: string[]) => {
      const { data, error } = await supabase.from('leadership_notices').update({ seen_at: new Date().toISOString() }).in('id', ids).select('id');
      if (error) throw error;
      mustChange(data);
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['leadership-notices'] }),
  });

  if (!isRp) return null;
  const leaderMap = byId(leaders.data);
  const unitMap = byId(units.data);
  const purposeMap = byId(purposes.data);
  const name = (id: string | null) => (id ? (leaderMap.get(id)?.display_name ?? 'A leader') : 'the system');
  const place = (n: { unit_id: string | null; purpose_id: string | null }) =>
    n.unit_id ? (unitMap.get(n.unit_id)?.name ?? 'a team') : n.purpose_id ? (purposeMap.get(n.purpose_id)?.name ?? 'a purpose') : 'the church';
  const list = notices.data ?? [];
  const unseen = list.filter((n) => !n.seen_at);
  return (
    <Card title={history ? 'Appointments already seen' : 'New appointments'} action={unseen.length ? <Chip tone="warn">{unseen.length} new</Chip> : undefined}>
      <p className="type-caption" style={{ margin: 0 }}>
        Purpose Heads, Team Leads and Deputies appointed or stepping down. They take effect at once; tick each one when you have seen it.
      </p>
      {notices.error && <Notice tone="danger">{friendlyError(notices.error)}</Notice>}
      {notices.isPending && <LoadingState />}
      {!notices.isPending && list.length === 0 && <p style={{ margin: 0 }}>Nothing new.</p>}
      {list.length > 0 && (
        <ul className="app-checks">
          {list.map((n) => (
            <li key={n.id}>
              <Chip tone={n.change === 'appointed' ? 'ok' : 'neutral'}>{n.change === 'appointed' ? 'Appointed' : 'Ended'}</Chip>
              <span>{noticeText(n, name, place)}</span>
              {!n.seen_at && (
                <Button variant="quiet" disabled={seen.isPending} onClick={() => seen.mutate([n.id])}>
                  Seen
                </Button>
              )}
            </li>
          ))}
        </ul>
      )}
      {seen.isError && <Notice tone="danger">{friendlyError(seen.error)}</Notice>}
      {!history && (
      <div className="tec-row" style={{ padding: 0 }}>
        {unseen.length > 1 && (
          <Button variant="secondary" disabled={seen.isPending} onClick={() => seen.mutate(unseen.map((n) => n.id))}>
            Mark all seen
          </Button>
        )}
        <Button variant="quiet" onClick={() => setShowSeen(!showSeen)}>
          {showSeen ? 'Show only new' : 'Show seen too'}
        </Button>
      </div>
      )}
    </Card>
  );
}
