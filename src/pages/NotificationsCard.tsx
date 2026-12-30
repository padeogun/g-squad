// -------------------------------------------------------------------------------------
// My profile: phone notifications for this device (migration 94). Each leader turns them on
// themselves, on each phone or computer; nobody can do it for them.
// -------------------------------------------------------------------------------------
import { TEC } from '../design-system';
import { friendlyError } from '../data/errors';
import { usePushActions, usePushState } from '../data/push';
import { getSupportView } from '../lib/supportView';

const { Card, Button, Notice } = TEC;

export function NotificationsCard() {
  // In a support view the device is the Super-Admin's, not the leader's.
  const viewing = !!getSupportView();
  const state = usePushState(!viewing);
  const { on, off, test } = usePushActions();
  if (viewing) return null;
  const busy = on.isPending || off.isPending || test.isPending;
  const error = on.error ?? off.error ?? test.error ?? state.error;
  // One message at a time: a new press clears what the last one said.
  const press = (action: typeof on) => {
    [on, off, test].forEach((m) => m.reset());
    action.mutate();
  };

  return (
    <Card title="Notifications on this device">
      <p>A weekly reminder, Mondays from 6pm, while a team of yours needs a Deputy Team Lead or a Welfare and Pastoral Coordinator.</p>
      {state.data === 'install' && (
        <Notice tone="info" title="Add the app to your Home Screen first">
          In Safari, press Share, then Add to Home Screen. Open G-Squad from there, sign in with the code in your email, and come back to this page.
        </Notice>
      )}
      {state.data === 'blocked' && (
        <Notice tone="warn" title="Notifications are blocked">
          Allow them for this app in your device or browser settings, then open this page again.
        </Notice>
      )}
      {state.data === 'unsupported' && <p>This browser can’t show notifications.</p>}
      {error && <Notice tone="danger">{friendlyError(error)}</Notice>}
      {test.isSuccess && state.data === 'on' && <p role="status">Sent. It should show in a moment.</p>}
      {state.data === 'off' && (
        <Button variant="primary" disabled={busy} onClick={() => press(on)}>
          Turn on notifications
        </Button>
      )}
      {state.data === 'on' && (
        <div className="app-role-note-actions">
          <Button variant="secondary" disabled={busy} onClick={() => press(test)}>
            Send a test
          </Button>
          <Button variant="quiet" disabled={busy} onClick={() => press(off)}>
            Turn off
          </Button>
        </div>
      )}
    </Card>
  );
}
