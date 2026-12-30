// -------------------------------------------------------------------------------------
// Two-step sign-in (an authenticator app code, Supabase Auth TOTP). Used by the Super-Admin
// start page (migration 73) and the network screens (migration 74): both kinds of sign-in
// need two-step (JWT aal2) before the database gives them anything.
// -------------------------------------------------------------------------------------
import { useEffect, useState, type FormEvent } from 'react';
import { TEC } from '../design-system';
import { friendlyError } from '../data/errors';
import { holdUpdates } from '../lib/appUpdate';
import { supabase } from '../lib/supabase';
import { LoadingState } from './LoadingState';

const { Card, Notice, Button, TextField } = TEC;

// Two-step sign-in with an authenticator app (Supabase Auth TOTP). First time: shows a QR code
// to scan; after that: asks for the 6-digit code.
export function TwoStep({ onDone }: { onDone: () => void }) {
  const [factorId, setFactorId] = useState<string | null>(null);
  const [qr, setQr] = useState<string | null>(null);
  const [code, setCode] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  // SECURITY REVIEW 114 Q03: leaders switch to their authenticator app and back here. An update
  // reloading the page then would make a new QR code, and the one just scanned would not work.
  useEffect(() => holdUpdates(), []);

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
        friendlyName: `G-Squad ${new Date().toISOString().slice(0, 16)}`,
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
          id="two-step-code"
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

