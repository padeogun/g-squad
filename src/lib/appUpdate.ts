// -------------------------------------------------------------------------------------
// Moves an open copy of the app onto each new release by itself (Paul, 30 Dec 2026).
//
// How it knows: built files carry a fingerprint of their contents in their names, and the
// site's front page lists them. If the front page now lists a file this copy did not load, a
// new release is live. Nothing extra has to be published, and a deployment that does not
// change the app (documents, database only) disturbs nobody.
//
// When it updates: only when nothing can be lost.
//   1. As the leader moves to another page of the app.
//   2. When they come back to the app and have not touched the page since it opened.
//   3. When they press "Update now" in the note (components/UpdateNote.tsx).
// The first two never while a save is running, its message is still showing, a dialog is open or
// something holds updates (holdUpdates). The third waits for a running save, then updates.
//
// It asks this site for its own front page and nothing else: no data is sent, and nothing in
// the answer is run or followed. All it can do is reload the page.
// -------------------------------------------------------------------------------------
import { getBanner } from './saveBanner';

const CHECK_EVERY_MS = 10 * 60_000; // while the app is on screen
const CHECK_GAP_MS = 60_000; // at most once a minute, however often the leader switches apps
const TRIED = 'gsquad-update-tried';

// Pages used before signing in. A one-time sign-in link is held in memory there, so a reload
// would lose it. A copy left open there updates at the second move after signing in.
const isPublicPath = (path: string) => /^\/(sign-in|auth|e)(\/|$)/.test(path);

// The scripts and styles a page asks for, by address.
export function builtFiles(doc: Document): string[] {
  return [...doc.querySelectorAll('script[type="module"][src], link[rel="stylesheet"][href]')]
    .map((el) => el.getAttribute('src') ?? el.getAttribute('href') ?? '')
    .filter((path) => path.startsWith('/assets/'));
}

// The release now on the site, if it is not the one running here; otherwise null. The page may
// have loaded more files since it opened, so only files it does NOT have count. An answer
// that is not the app's front page (an error page, a Wi-Fi sign-in page) lists none.
export function newRelease(frontPage: string, running: Document): string | null {
  const latest = builtFiles(new DOMParser().parseFromString(frontPage, 'text/html'));
  const have = new Set(builtFiles(running));
  return latest.some((file) => !have.has(file)) ? latest.join(' ') : null;
}

// ---- What the note shows ----
let waiting: string | null = null; // the new release, until this copy is replaced by it
let noteClosed = false;
const listeners = new Set<() => void>();
const tell = () => listeners.forEach((l) => l());

export const isUpdateNoteOpen = () => waiting !== null && !noteClosed;
export function subscribeUpdate(listener: () => void): () => void {
  listeners.add(listener);
  return () => void listeners.delete(listener);
}
// "Later" closes the note only: the update still happens at the next safe moment.
export function closeUpdateNote() {
  noteClosed = true;
  tell();
}

// ---- What must not be cut short ----
let isSaving = () => false; // set by startAppUpdates
let holds = 0;
// For steps that are not saves but would break if the page reloaded (signing out, setting up
// two-step sign-in). Returns the function that lets go.
export function holdUpdates(): () => void {
  holds += 1;
  let held = true;
  return () => {
    if (held) holds -= 1;
    held = false;
  };
}

// Alone in an object so the tests can watch it; a browser's own reload can't be replaced.
export const page = { reload: () => window.location.reload() };

// A release is tried by itself once per tab. If the site briefly serves old and new copies side
// by side, this stops the page reloading over and over; the note is still there to press.
function firstTry(release: string): boolean {
  try {
    if (sessionStorage.getItem(TRIED) === release) return false;
    sessionStorage.setItem(TRIED, release);
    return true;
  } catch {
    return false; // Storage blocked, so a loop could not be noticed: leave it to the note.
  }
}

// A page holding unsaved words objects to being closed (Pastoral care does). Asked quietly
// first, so the leader never meets the browser's "Leave site?" box because of an update.
function pageObjects(): boolean {
  const ask = new Event('beforeunload', { cancelable: true });
  window.dispatchEvent(ask);
  return ask.defaultPrevented;
}

const wait = (ms: number) => new Promise((done) => setTimeout(done, ms));

interface Router {
  state: { location: { pathname: string } };
  subscribe: (listener: (state: { location: { pathname: string } }) => void) => () => void;
}

// "Update now". Some saves are made of several steps, so a running one is always finished first
// (SECURITY REVIEW 114 Q01). Stays on the page if that save failed, so the red message is read,
// or if it is still running after 30 seconds.
export async function updateNow(): Promise<void> {
  const waited = isSaving() || holds > 0;
  for (let i = 0; i < 150 && (isSaving() || holds > 0); i += 1) await wait(200);
  if (isSaving() || holds > 0 || (waited && getBanner()?.tone === 'danger')) return;
  page.reload();
}

// Starts the checks. `saving` says whether a save is on its way. Returns a stop function.
export function startAppUpdates(router: Router, saving: () => boolean): () => void {
  isSaving = saving;
  let path = router.state.location.pathname;
  let touched = false; // has the leader done anything on this page since it opened?
  let checkedAt = Date.now(); // the page has only just been loaded
  let checking: Promise<void> | null = null;

  const updateIfSafe = () => {
    if (!waiting || isPublicPath(path) || isSaving() || holds > 0 || getBanner()) return;
    if (document.querySelector('dialog[open], [role="dialog"]') || pageObjects()) return;
    if (firstTry(waiting)) page.reload();
  };

  const check = () => {
    checking ??= (async () => {
      checkedAt = Date.now();
      try {
        const res = await fetch('/', { cache: 'no-store' });
        const found = res.ok ? newRelease(await res.text(), document) : null;
        // An even newer release brings the note back; a check that found nothing (a rollback
        // to the running one, or an answer that was not the app) takes nothing away.
        if (found && found !== waiting) {
          waiting = found;
          noteClosed = false;
          tell();
        }
      } catch {
        // Offline: the next check will do.
      } finally {
        checking = null;
      }
    })();
    return checking;
  };

  const checkIfDue = async (gap: number) => {
    if (document.visibilityState !== 'visible' || Date.now() - checkedAt < gap) return;
    await check();
  };

  // 1. Moving to another page. The leader has chosen to leave the old one (it is still on screen
  // for a moment), so nothing they wanted is lost. The address is already the new one, so the reload opens where they were going.
  const stopRouter = router.subscribe((state) => {
    if (state.location.pathname === path) return;
    const leftPublic = isPublicPath(path); // signing in is still settling: wait for the next move
    path = state.location.pathname;
    touched = false;
    if (!leftPublic) updateIfSafe();
  });

  // 2. Coming back to the app: from another tab, another app or a locked phone.
  const onReturn = async () => {
    if (document.visibilityState !== 'visible') return;
    await checkIfDue(CHECK_GAP_MS);
    if (!touched) updateIfSafe();
  };

  // Any press, key or change counts: some screens keep choices that are not form fields.
  const onTouch = () => {
    touched = true;
  };

  // A page's own files are fetched when it is first opened. After a release the old ones are
  // gone from the site, so that page can't open in an old copy of the app: move it on.
  const onMissingFile = async () => {
    await check();
    if (!waiting) return;
    const broken = () => !document.getElementById('main');
    // Every screen has a #main; the error shown when a page can't open has not. Mid-page (making
    // a PDF, reading a spreadsheet) it stays, there may be unsaved work, and the note is shown.
    for (let i = 0; i < 10 && !broken(); i += 1) await wait(100);
    if (!broken()) return;
    // Nothing is left on screen to lose, so only a save still on its way is worth waiting for.
    for (let i = 0; i < 50 && (isSaving() || holds > 0); i += 1) await wait(200);
    if (waiting && firstTry(waiting)) page.reload();
  };

  const touches = ['click', 'keydown', 'input', 'change'] as const;
  touches.forEach((t) => window.addEventListener(t, onTouch, true));
  document.addEventListener('visibilitychange', onReturn);
  window.addEventListener('vite:preloadError', onMissingFile);
  const timer = window.setInterval(() => void checkIfDue(CHECK_EVERY_MS - 1000), CHECK_EVERY_MS);

  return () => {
    stopRouter();
    touches.forEach((t) => window.removeEventListener(t, onTouch, true));
    document.removeEventListener('visibilitychange', onReturn);
    window.removeEventListener('vite:preloadError', onMissingFile);
    window.clearInterval(timer);
    waiting = null;
    noteClosed = false;
    tell();
  };
}
