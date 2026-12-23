// -------------------------------------------------------------------------------------
// Network team (migrations 65 and 67): who holds a network role. The host appoints the
// Network Admin by hand; a Network Admin invites portfolio leaders and ends portfolio roles
// and (migration 77) the Network Pastor role here (the database and the Edge Function check).
// -------------------------------------------------------------------------------------
import { useState, type FormEvent } from 'react';
import { TEC } from '../../design-system';
import { PageHeader } from '../../components/PageHeader';
import { DataTable } from '../../components/DataTable';
import { LoadingState } from '../../components/LoadingState';
import { useConfirm } from '../../components/ConfirmDialog';
import { friendlyError } from '../../data/errors';
import {
  hasNetworkRole,
  NETWORK_ROLE_LABELS,
  useEndNetworkRole,
  useInvitePortfolioLeader,
  useNetworkTeam,
} from '../../data/network';
import { useNetworkContext } from './NetworkShell';

const { Card, Notice, Button, TextField, Chip } = TEC;

function InvitePortfolio() {
  const invite = useInvitePortfolioLeader();
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [portfolio, setPortfolio] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'danger'; text: string } | null>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setMsg(null);
    try {
      await invite.mutateAsync({ name, email, portfolio });
      setMsg({ tone: 'ok', text: `Invitation sent to ${email.trim()}. They set up two-step sign-in when they first sign in.` });
      setName('');
      setEmail('');
      setPortfolio('');
    } catch (err) {
      setMsg({ tone: 'danger', text: friendlyError(err) });
    }
  }

  return (
    <Card title="Invite a portfolio leader">
      <form className="app-form" onSubmit={onSubmit}>
        <TextField id="pl-name" label="Name" value={name} maxLength={100} onChange={(e) => setName(e.target.value)} />
        <TextField id="pl-email" label="Email" type="email" value={email} maxLength={254} onChange={(e) => setEmail(e.target.value)} />
        <TextField
          id="pl-portfolio"
          label="Portfolio"
          hint="For example Discipleship & Maturity"
          value={portfolio}
          maxLength={100}
          onChange={(e) => setPortfolio(e.target.value)}
        />
        {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        <div>
          <Button type="submit" variant="primary" disabled={!name.trim() || !email.trim() || !portfolio.trim() || invite.isPending}>
            {invite.isPending ? 'Sending…' : 'Send invitation'}
          </Button>
        </div>
      </form>
    </Card>
  );
}

export function NetworkTeam() {
  const st = useNetworkContext();
  const isAdmin = hasNetworkRole(st, 'network_admin');
  const team = useNetworkTeam();
  const end = useEndNetworkRole();
  const confirm = useConfirm();
  const [error, setError] = useState<string | null>(null);

  async function onEnd(id: string, who: string, portfolio: string | null) {
    setError(null);
    const what = portfolio ?? 'Network Pastor';
    const ok = await confirm({
      title: `End ${portfolio ? 'portfolio' : 'Network Pastor'} role`,
      message: `End ${who}'s ${what} role? They lose network access unless they hold another role. Any church role stays.`,
      confirmLabel: 'End role',
    });
    if (!ok) return;
    try {
      await end.mutateAsync(id);
    } catch (e) {
      setError(friendlyError(e));
    }
  }

  return (
    <>
      <PageHeader eyebrow={st.network_name ?? 'Network'} title="Network team">
        Everyone with a network sign-in. The Network Admin is appointed by TEC Manchester as host; the Network Admin marks a
        Resident Pastor as Network Pastor on the Churches page.
      </PageHeader>
      {isAdmin && <InvitePortfolio />}
      {team.isPending && <LoadingState />}
      {team.isError && <Notice tone="danger">{friendlyError(team.error)}</Notice>}
      {error && <Notice tone="danger">{error}</Notice>}
      {team.data && (
        <DataTable
          caption="Network team"
          label="People"
          columns={[
            { key: 'name', label: 'Name' },
            { key: 'roles', label: 'Roles' },
          ]}
          rows={team.data.map((m) => ({
            id: m.id,
            name: m.is_active ? m.display_name : `${m.display_name} (switched off)`,
            roles: m.roles.length ? (
              <span style={{ display: 'flex', gap: 'var(--space-2)', flexWrap: 'wrap', alignItems: 'center' }}>
                {m.roles.map((r) => (
                  <span key={r.id} style={{ display: 'inline-flex', gap: 'var(--space-1)', alignItems: 'center' }}>
                    <Chip tone="neutral">{r.portfolio ? `${NETWORK_ROLE_LABELS[r.role]}: ${r.portfolio}` : NETWORK_ROLE_LABELS[r.role]}</Chip>
                    {/* Portfolio roles, and (migration 77) the Network Pastor role, can be ended here;
                        a Network Admin's role stays with the host. */}
                    {isAdmin && (r.role === 'network_portfolio' || r.role === 'network_pastor') && (
                      <Button size="sm" variant="quiet" onClick={() => void onEnd(r.id, m.display_name, r.portfolio)}>
                        End
                      </Button>
                    )}
                  </span>
                ))}
              </span>
            ) : (
              'No role'
            ),
          }))}
        />
      )}
    </>
  );
}
