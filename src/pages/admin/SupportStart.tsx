// -------------------------------------------------------------------------------------
// Super-Admin start page (migration 73, Paul 18 Dec 2026).
// Shown to a sign-in that is a Super-Admin (it has no leader account of its own):
//   1. two-step sign-in (an authenticator app code), set up here the first time;
//   2. choose a leader to view the app as, read-only.
// Everything is checked again by the database; this page only guides.
// -------------------------------------------------------------------------------------
import { useEffect, useState, type FormEvent } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { useAuth } from '../../auth/AuthProvider';
import { ROLE_LABELS, type AppRole } from '../../auth/useMe';
import { friendlyError } from '../../data/errors';
import { filterTargets, startSupportView, useSupportTargets, type SupportAdmin, type SupportTarget } from '../../data/support';
import { supabase } from '../../lib/supabase';
import { LoadingState } from '../../components/LoadingState';

const { Card, Notice, Button, TextField, SectionHeading } = TEC;

// Two-step sign-in with an authenticator app (Supabase Auth TOTP). First time: shows a QR code
// to scan; after that: asks for the 6-digit code.
function TwoStep({ onDone }: { onDone: () => void }) {
  const [factorId, setFactorId] = useState<string | null>(null);
  const [qr, setQr] = useState<string | null>(null);
  const [code, setCode] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      const { data, error: listError } = await supabase.auth.mfa.listFactors();
      if (cancelled) return;
      if (listError) return setError(friendlyError(listError));
      const verified = data.totp[0];
      if (verified) return setFactorId(verified.id);
      // None yet: enrol one. Unfinished earlier attempts are left to expire.
      const { data: enrolled, error: enrolError } = await supabase.auth.mfa.enroll({
        factorType: 'totp',
        friendlyName: `G-Squad support ${new Date().toISOString().slice(0, 16)}`,
      });
      if (cancelled) return;
      if (enrolError) return setError(friendlyError(enrolError));
      setFactorId(enrolled.id);
      // Supabase returns the QR code as an SVG data URL (shown as an image, never as HTML).
      setQr(enrolled.totp.qr_code.startsWith('data:image/svg+xml') ? enrolled.totp.qr_code : null);
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (!factorId) return;
    setBusy(true);
    setError(null);
    const { error: verifyError } = await supabase.auth.mfa.challengeAndVerify({ factorId, code: code.trim() });
    setBusy(false);
    if (verifyError) return setError('That code did not work. Check the time on your phone and try the newest code.');
    onDone();
  }

  return (
    <Card title="Two-step sign-in">
      {qr && (
        <>
          <p style={{ margin: 0 }}>Scan this with an authenticator app (for example Microsoft or Google Authenticator), then type the code it shows.</p>
          <img src={qr} alt="QR code for your authenticator app" width={180} height={180} />
        </>
      )}
      {!qr && factorId && <p style={{ margin: 0 }}>Type the 6-digit code from your authenticator app.</p>}
      {!factorId && !error && <LoadingState />}
      <form onSubmit={onSubmit} className="app-form">
        <TextField
          id="support-code"
          label="Code"
          inputMode="numeric"
          autoComplete="one-time-code"
          maxLength={6}
          value={code}
          onChange={(e) => setCode(e.target.value.replace(/\D/g, ''))}
        />
        {error && <Notice tone="danger">{error}</Notice>}
        <div>
          <Button type="submit" variant="primary" disabled={!factorId || code.length !== 6 || busy}>
            {busy ? 'Checking…' : 'Continue'}
          </Button>
        </div>
      </form>
    </Card>
  );
}

function roleText(roles: string[]): string {
  return roles.length ? roles.map((r) => ROLE_LABELS[r as AppRole] ?? r).join(', ') : 'No roles';
}

export function SupportStart({ admin }: { admin: SupportAdmin }) {
  const { signOut } = useAuth();
  const qc = useQueryClient();
  const targets = useSupportTargets(admin.two_step);
  const [typed, setTyped] = useState('');
  const [starting, setStarting] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function viewAs(t: SupportTarget) {
    setStarting(t.user_id);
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
        <SectionHeading eyebrow={admin.church_name} title="Super-Admin support view" rule>
          See the app exactly as one leader does, to find a fault. Nothing can be changed, approved or given, and restricted
          content (faith, pastoral notes, one-to-ones, time off, safeguarding, contact details, the audit log) stays hidden.
          Each view lasts up to an hour and is recorded for the Resident Pastor.
        </SectionHeading>

        {!admin.two_step ? (
          <TwoStep onDone={() => void qc.invalidateQueries({ queryKey: ['support'] })} />
        ) : (
          <Card title="Choose a leader">
            <TextField id="support-filter" label="Name" value={typed} onChange={(e) => setTyped(e.target.value)} autoComplete="off" />
            {targets.isPending && <LoadingState />}
            {targets.isError && <Notice tone="danger">{friendlyError(targets.error)}</Notice>}
            {error && <Notice tone="danger">{error}</Notice>}
            <ul style={{ listStyle: 'none', margin: 0, padding: 0, display: 'grid', gap: 'var(--space-2)' }}>
              {filterTargets(targets.data ?? [], typed).map((t) => (
                <li key={t.user_id} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 'var(--space-3)' }}>
                  <span>
                    <strong>{t.display_name}</strong>
                    <br />
                    <span className="type-caption">{roleText(t.roles)}</span>
                  </span>
                  <Button size="sm" variant="secondary" disabled={starting !== null} onClick={() => void viewAs(t)}>
                    {starting === t.user_id ? 'Opening…' : 'View as'}
                  </Button>
                </li>
              ))}
            </ul>
          </Card>
        )}
        <Button variant="quiet" onClick={() => void signOut()}>
          Sign out
        </Button>
      </div>
    </main>
  );
}
