// -------------------------------------------------------------------------------------
// "A new version is ready": shown when a new release is live but updating by itself could lose
// something the leader is doing (src/lib/appUpdate.ts decides). In both shells. It sits at the
// foot of the screen, clear of the "Changes saved" message at the top.
// -------------------------------------------------------------------------------------
import { useState, useSyncExternalStore } from 'react';
import { TEC } from '../design-system';
import { closeUpdateNote, isUpdateNoteOpen, subscribeUpdate, updateNow } from '../lib/appUpdate';

const { Button } = TEC;

export function UpdateNote() {
  const open = useSyncExternalStore(subscribeUpdate, isUpdateNoteOpen);
  const [updating, setUpdating] = useState(false); // waiting for a save to finish
  // The live region is always on the page, so screen readers announce the note when it appears.
  return (
    <div className="app-update-slot app-no-print" role="status">
      {open && (
        <div className="app-update-note tec-notice tec-notice-info">
          <div className="app-update-text">
            <b>A new version is ready</b>
            Save anything you are working on first.
          </div>
          <div className="app-update-actions">
            <Button
              size="sm"
              disabled={updating}
              onClick={() => {
                setUpdating(true);
                void updateNow().finally(() => setUpdating(false));
              }}
            >
              {updating ? 'Updating…' : 'Update now'}
            </Button>
            <Button size="sm" variant="secondary" onClick={closeUpdateNote}>
              Later
            </Button>
          </div>
        </div>
      )}
    </div>
  );
}
