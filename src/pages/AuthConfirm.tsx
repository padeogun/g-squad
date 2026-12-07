// -------------------------------------------------------------------------------------
// /auth/confirm: where invitation and sign-in emails now land (see src/lib/email-sign-in.ts).
//
// Opening this page does nothing by itself: email scanners open links, and a one-time link
// used by a scanner is gone before the leader clicks it. The leader presses "Sign in", and
// only then is the link's token hash exchanged for a session. It works on any device, not only
// the one that asked for the link. If the link is no longer valid, the page says so and offers
// the sign-in page, where the 8-digit code from the same email also works. An expired
// invitation is different: only the inviter can send a new one, so the page says that instead.
// -------------------------------------------------------------------------------------
import { useEffect, useRef, useState } from 'react';
import { Link, Navigate } from 'react-router-dom';
import { TEC, tecMark } from '../design-system';
import { supabase } from '../lib/supabase';
import { clearPendingLink, pendingEmailLink } from '../lib/invite-landing';
import { useAuth } from '../auth/AuthProvider';

const { Card, Notice, Button } = TEC;

type State = 'ready' | 'working' | 'failed';

export function AuthConfirm() {
  const { session } = useAuth();
  const [link] = useState(pendingEmailLink);
  const [state, setState] = useState<State>('ready');
  const message = useRef<HTMLDivElement>(null);
  // The button disappears on failure, so focus moves to the explanation (screen readers).
  useEffect(() => {
    if (state === 'failed') message.current?.focus();
  }, [state]);

  // Signed in (just now, or already): into the app.
  // SECURITY REVIEW 22 (L06): a link opened while someone is already signed in is dropped, not
  // kept for later. The link is no longer tied to the browser that asked for it (no PKCE), so a
  // leader can be sent someone else's link; it must never switch the account in use, and must
  // not be waiting in memory to be pressed after signing out.
  if (session && state !== 'failed') {
    clearPendingLink();
    return <Navigate to="/" replace />;
  }
  // No link in memory (page reloaded, or opened by hand): the normal sign-in page.
  if (!link) return <Navigate to="/sign-in" replace />;

  async function signIn() {
    if (!link) return;
    setState('working');
    const { error } = await supabase.auth.verifyOtp({ token_hash: link.tokenHash, type: link.type });
    clearPendingLink(); // used or refused: never offered again
    if (error) setState('failed');
    // On success the auth listener sets the session and the redirect above runs.
  }

  const invited = link.type === 'invite';
  return (
    <main className="auth-page" id="main">
      <div className="auth-card">
        <div className="auth-brand">
          <img src={tecMark} alt="The Elevation Church" width={48} height={48} />
          <div>
            <div className="type-eyebrow">The Elevation Church · Manchester</div>
            <h1 className="type-heading" style={{ margin: 0 }}>
              G-Squad Planner
            </h1>
          </div>
        </div>
        <Card title={invited ? 'Accept your invitation' : 'Sign in'}>
          {state === 'failed' && invited ? (
            // An expired INVITATION can't be replaced from the sign-in page: until a leader has
            // accepted, Supabase treats a sign-in request as a new sign-up and refuses it (sign-ups
            // are off), and the sign-in page deliberately looks the same either way (review J04).
            // Seen 7 Dec 2026: a leader followed the old advice and no email came. Only a resend
            // by the inviter (Leaders page) helps, so say that and don't offer the sign-in page.
            <div ref={message} tabIndex={-1}>
              <Notice tone="warn" title="This invitation link has already been used or has expired">
                Invitation links work once, for an hour. Ask the person who invited you to resend your invitation
                from the Leaders page, then click the link in the newest email within the hour. Older invitation
                emails stop working when a new one is sent.
              </Notice>
              {/* Review 71 I01: someone who already accepted and reopens this old email can sign in normally. */}
              <p style={{ marginTop: 12 }}>
                Already signed in to G-Squad before? <Link to="/sign-in">Go to the sign-in page</Link>
              </p>
            </div>
          ) : state === 'failed' ? (
            <div ref={message} tabIndex={-1}>
              <Notice tone="warn" title="This link has already been used or has expired">
                Each link works once, for an hour. Go to the sign-in page and ask for a new one; you can also type
                the 8-digit code from that email instead of clicking its link.
              </Notice>
              <p style={{ marginTop: 12 }}>
                <Link to="/sign-in">Go to the sign-in page</Link>
              </p>
            </div>
          ) : (
            <div style={{ display: 'grid', gap: 'var(--space-3)' }}>
              <p style={{ margin: 0 }}>
                {invited
                  ? 'Welcome. Press the button to accept your invitation and sign in.'
                  : 'Press the button to finish signing in.'}
              </p>
              <Button variant="primary" onClick={signIn} disabled={state === 'working'}>
                {state === 'working' ? 'Signing in…' : invited ? 'Accept and sign in' : 'Sign in'}
              </Button>
            </div>
          )}
        </Card>
      </div>
    </main>
  );
}
