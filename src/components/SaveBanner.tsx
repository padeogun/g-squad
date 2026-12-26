// -------------------------------------------------------------------------------------
// The light green "Changes saved" / light red "Changes not saved" banner at the top of the
// app. Shown by both shells (church and network). It floats over the page, so nothing jumps
// when it appears, and stays in view however far down the page the leader has scrolled.
// Green goes by itself; red stays until it is closed or the next save works, because a
// change that was lost must not be missed. The words and icon carry the meaning, not colour.
// -------------------------------------------------------------------------------------
import { useEffect, useState, useSyncExternalStore } from 'react';
import { TEC } from '../design-system';
import { clearBanner, getBanner, subscribeBanner } from '../lib/saveBanner';

const { Icon } = TEC;

const SAVED_SHOWN_MS = 5000;

export function SaveBanner() {
  const message = useSyncExternalStore(subscribeBanner, getBanner);

  // The countdown waits while someone is pointing at the message or has tabbed to it.
  const [held, setHeld] = useState(false);

  useEffect(() => {
    if (message?.tone !== 'ok' || held) return;
    const timer = window.setTimeout(clearBanner, SAVED_SHOWN_MS);
    return () => window.clearTimeout(timer);
  }, [message, held]);

  function close() {
    setHeld(false);
    clearBanner();
    // The button that had the keyboard focus is gone: carry on from the page, not the top.
    document.getElementById('main')?.focus({ preventScroll: true });
  }

  // Cleared when the shell closes (signing out) and again when one opens (a save may finish in
  // between), so the next person at a shared computer never sees the last leader's message.
  useEffect(() => {
    clearBanner();
    return clearBanner;
  }, []);

  const box = message && (
    <div
      key={message.id}
      className={`app-save-banner tec-notice tec-notice-${message.tone}`}
      onMouseEnter={() => setHeld(true)}
      onMouseLeave={() => setHeld(false)}
      onFocus={() => setHeld(true)}
      onBlur={() => setHeld(false)}
    >
      <Icon name={message.tone === 'ok' ? 'check' : 'alert'} />
      <div className="app-save-banner-text">
        <b>{message.title}</b>
        {message.detail}
      </div>
      <button type="button" className="app-save-banner-close" aria-label="Close message" onClick={close}>
        <svg width={16} height={16} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2.2} strokeLinecap="round" aria-hidden="true">
          <path d="M6 6l12 12M18 6L6 18" />
        </svg>
      </button>
    </div>
  );

  // Both live regions are always on the page: screen readers announce text added to a region
  // that already exists. Red interrupts (alert); green waits its turn (status).
  return (
    <div className="app-save-banner-slot app-no-print">
      <div role="status">{message?.tone === 'ok' && box}</div>
      <div role="alert">{message?.tone === 'danger' && box}</div>
    </div>
  );
}
