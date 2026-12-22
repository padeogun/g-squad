// -------------------------------------------------------------------------------------
// Super-Admin start page (migration 73, Paul 18 Dec 2026).
// Shown to a sign-in that is a Super-Admin (it has no leader account of its own):
//   1. two-step sign-in (an authenticator app code), set up here the first time;
//   2. choose a leader to view the app as, read-only.
// Everything is checked again by the database; this page only guides.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { TwoStep } from '../../components/TwoStep';
import { useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { useAuth } from '../../auth/AuthProvider';
import { ROLE_LABELS, type AppRole } from '../../auth/useMe';
import { NETWORK_ROLE_LABELS, useNetworkStatus, type NetworkRole } from '../../data/network';
import { friendlyError } from '../../data/errors';
import { filterTargets, startSupportView, useSupportTargets, type SupportAdmin, type SupportTarget } from '../../data/support';
import { LoadingState } from '../../components/LoadingState';

const { Card, Notice, Button, TextField, SectionHeading } = TEC;

function roleText(t: SupportTarget): string {
  if (!t.roles.length) return 'No roles';
  // Network leaders carry network roles (migration 75); church leaders carry church roles.
  return t.roles
    .map((r) => (t.kind === 'network' ? NETWORK_ROLE_LABELS[r as NetworkRole] : ROLE_LABELS[r as AppRole]) ?? r)
    .join(', ');
}

// Groups for the list: network leaders first, then each church (as the database orders them).
function groupTargets(list: SupportTarget[]): { label: string; items: SupportTarget[] }[] {
  const groups: { label: string; items: SupportTarget[] }[] = [];
  for (const t of list) {
    const label = t.kind === 'network' ? `Network leaders (${t.place})` : t.place;
    const g = groups.find((x) => x.label === label);
    if (g) g.items.push(t);
    else groups.push({ label, items: [t] });
  }
  return groups.sort((a, b) => Number(b.label.startsWith('Network leaders')) - Number(a.label.startsWith('Network leaders')));
}

export function SupportStart({ admin }: { admin: SupportAdmin }) {
  const { signOut } = useAuth();
  const qc = useQueryClient();
  const targets = useSupportTargets(admin.two_step);
  // Migration 76: the same sign-in may also be a network leader (Ayoola: Super-Admin and
  // Network Admin). Then the network screens are one click away, outside any view.
  const network = useNetworkStatus();
  const isNetworkLeader = !!network.data?.is_network_user && network.data.roles.length > 0;
  const [typed, setTyped] = useState('');
  const [starting, setStarting] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function viewAs(t: SupportTarget) {
    setStarting(`${t.kind}-${t.user_id}`);
    setError(null);
    try {
      await startSupportView(t);
    } catch (e) {
      setError(friendlyError(e));
      setStarting(null);
    }
  }

  return (
    <main className="auth-page" id="main">
      <div className="auth-card">
        <SectionHeading
          eyebrow={admin.scope === 'network' ? `${admin.network_name ?? 'Network'}: every church` : admin.church_name}
          title="Super-Admin support view"
          rule
        >
          See the app exactly as one leader{admin.scope === 'network' ? ' (of any church, or of the network)' : ''} does, to find a fault. Nothing can be changed, approved or given, and restricted
          content (faith, pastoral notes, one-to-ones, time off, safeguarding, contact details, the audit log) stays hidden.
          Each view lasts up to an hour and is recorded for that church&apos;s Resident Pastor
          {admin.scope === 'network' ? ', or in the network log for a network leader' : ''}.
        </SectionHeading>

        {!admin.two_step ? (
          <TwoStep onDone={() => void qc.invalidateQueries({ queryKey: ['support'] })} />
        ) : (
          <Card title="Choose a leader">
            <TextField id="support-filter" label={admin.scope === 'network' ? 'Name or church' : 'Name'} value={typed} onChange={(e) => setTyped(e.target.value)} autoComplete="off" />
            {targets.isPending && <LoadingState />}
            {targets.isError && <Notice tone="danger">{friendlyError(targets.error)}</Notice>}
            {error && <Notice tone="danger">{error}</Notice>}
            {groupTargets(filterTargets(targets.data ?? [], typed)).map((g) => (
              <section key={g.label} aria-label={g.label}>
                {/* Only a network Super-Admin sees more than one place, so headings show then. */}
                {admin.scope === 'network' && <h3 className="type-caption">{g.label}</h3>}
                <ul style={{ listStyle: 'none', margin: 0, padding: 0, display: 'grid', gap: 'var(--space-2)' }}>
                  {g.items.map((t) => (
                    <li
                      key={`${t.kind}-${t.user_id}`}
                      style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 'var(--space-3)' }}
                    >
                      <span>
                        <strong>{t.display_name}</strong>
                        <br />
                        <span className="type-caption">{roleText(t)}</span>
                      </span>
                      <Button size="sm" variant="secondary" disabled={starting !== null} onClick={() => void viewAs(t)}>
                        {starting === `${t.kind}-${t.user_id}` ? 'Opening…' : 'View as'}
                      </Button>
                    </li>
                  ))}
                </ul>
              </section>
            ))}
          </Card>
        )}
        <div style={{ display: 'flex', gap: 'var(--space-2)', flexWrap: 'wrap' }}>
          {isNetworkLeader && (
            <Button variant="secondary" onClick={() => window.location.assign('/network')}>
              Network screens (your own role)
            </Button>
          )}
          <Button variant="quiet" onClick={() => void signOut()}>
            Sign out
          </Button>
        </div>
      </div>
    </main>
  );
}
