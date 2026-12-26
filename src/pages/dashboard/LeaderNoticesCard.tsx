// -------------------------------------------------------------------------------------
// Notices for the Resident Pastor and the Operations Lead (migration 53, Paul 4 Dec 2026):
// a leader's login linked to or unlinked from a member record (Resident Pastor), and
// attendance restore requests and their outcome (both). Inform only; each reader ticks
// their own as seen. Row-level security shows each reader only the notices meant for
// their role, so the card is empty for everyone else.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError, mustChange } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';
import { leaderNoticeText, type LeaderNotice } from '../../data/leaderNotices';

const { Card, Button, Notice, Chip } = TEC;

// history: the /attention page lists those already seen (unseen ones are in the inbox).
export function LeaderNoticesCard({ history = false }: { history?: boolean } = {}) {
  const me = useMe();
  const qc = useQueryClient();
  // Review 75 (B05): Finance reads its notices (new costs on approved projects) too.
  const reads = hasRole(me.data, 'resident_pastor', 'operations_lead', 'finance');
  const [showSeen, setShowSeen] = useState(history);
  const notices = useQuery({
    queryKey: ['leader-notices', showSeen, history],
    enabled: reads,
    queryFn: async () => {
      let q = supabase.from('leader_notices')
        .select('id, kind, subject_name, changed_by_name, detail, created_at, seen_at')
        .order('created_at', { ascending: false }).limit(50);
      if (history) q = q.not('seen_at', 'is', null);
      else if (!showSeen) q = q.is('seen_at', null);
      const { data, error } = await q;
      if (error) throw error;
      return (data ?? []) as LeaderNotice[];
    },
  });
  // The database records who ticked it and when, whatever is sent.
  const seen = useMutation({
    mutationFn: async (ids: string[]) => {
      const { data, error } = await supabase.from('leader_notices')
        .update({ seen_by: me.data?.id ?? null, seen_at: new Date().toISOString() }).in('id', ids).select('id');
      if (error) throw error;
      mustChange(data);
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['leader-notices'] }),
  });

  if (!reads) return null;
  const list = notices.data ?? [];
  const unseen = list.filter((n) => !n.seen_at);
  return (
    <Card title={history ? 'Notices already seen' : 'Notices for you'} action={unseen.length ? <Chip tone="warn">{unseen.length} new</Chip> : undefined}>
      <p className="type-caption" style={{ margin: 0 }}>
        Member-record links, attendance restore requests and new costs on approved projects. Tick each one when you have seen it.
      </p>
      {notices.error && <Notice tone="danger">{friendlyError(notices.error)}</Notice>}
      {notices.isPending && <LoadingState />}
      {!notices.isPending && list.length === 0 && <p style={{ margin: 0 }}>Nothing new.</p>}
      {list.length > 0 && (
        <ul className="app-checks">
          {list.map((n) => {
            const t = leaderNoticeText(n);
            return (
              <li key={n.id}>
                <Chip tone={t.tone}>{t.tag}</Chip>
                <span>
                  {t.text} {t.link && <Link to={t.link}>Open</Link>}
                </span>
                {!n.seen_at && (
                  <Button variant="quiet" disabled={seen.isPending} onClick={() => seen.mutate([n.id])}>
                    Seen
                  </Button>
                )}
              </li>
            );
          })}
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
