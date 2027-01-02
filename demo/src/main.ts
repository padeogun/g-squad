// -------------------------------------------------------------------------------------
// Starts the demo copy: opens the made-up database in this browser, answers the app's requests
// from it (api.ts), signs in the chosen leader, adds the demo bar, then starts the real app.
// Changes made during the demo are kept in this browser (IndexedDB) until "Start again".
// -------------------------------------------------------------------------------------
import { PGlite } from '@electric-sql/pglite';
import { btree_gist } from '@electric-sql/pglite/contrib/btree_gist';
import { createApi, DEMO_ORIGIN, sessionFor } from './api';
import { mountBar } from './bar';

declare const __DEMO_BUILD__: string; // set by vite.config.ts: a new deploy starts with fresh data
const DB_NAME = `gsquad-demo-${__DEMO_BUILD__}`;
const ROLE_KEY = 'gsquad-demo-role';
// supabase-js names its stored session after the first part of the host name ("demo").
const SESSION_KEY = 'sb-demo-auth-token';

const status = document.getElementById('demo-status')!;
const say = (text: string) => (status.textContent = text);

// Older demo databases (an earlier deploy, or before "Start again") are deleted.
async function dropOld(keep?: string) {
  for (const d of await indexedDB.databases()) {
    if (d.name?.includes('gsquad-demo-') && !(keep && d.name.endsWith(keep))) {
      await new Promise((done) => {
        const r = indexedDB.deleteDatabase(d.name!);
        r.onsuccess = r.onerror = r.onblocked = done;
      });
    }
  }
}

async function start() {
  // One tab only: two copies writing to one stored database would damage it.
  const free = await new Promise<boolean>((ok) => {
    void navigator.locks.request('gsquad-demo', { ifAvailable: true }, (lock) => {
      ok(Boolean(lock));
      return lock ? new Promise(() => {}) : undefined; // held until this tab closes
    });
  });
  if (!free) {
    say('The demo is already open in another tab. Use that one, or close it and reload this page.');
    return;
  }

  await dropOld(DB_NAME);
  const stored = (await indexedDB.databases()).some((d) => d.name?.endsWith(DB_NAME));
  const complete = localStorage.getItem('gsquad-demo-ready') === DB_NAME;
  if (stored && !complete) await dropOld(); // an earlier first load was cut short
  let loadDataDir: Blob | undefined;
  if (!complete || !stored) {
    say('Preparing the made-up church. The first time takes a few seconds.');
    const res = await fetch('/demo-db.tar.gz');
    if (!res.ok) throw new Error('The demo database did not download.');
    // Hosts label .gz files differently, or unpack them on the way. The first two bytes say which
    // it is, and PGlite reads the label, so the label is set here rather than trusted.
    const bytes = await res.arrayBuffer();
    const [a, b] = new Uint8Array(bytes);
    const packed = a === 0x1f && b === 0x8b;
    loadDataDir = new Blob([bytes], { type: packed ? 'application/x-gzip' : 'application/x-tar' });
  }
  const db = await PGlite.create(`idb://${DB_NAME}`, { extensions: { btree_gist }, loadDataDir });
  await db.syncToFs();
  localStorage.setItem('gsquad-demo-ready', DB_NAME);

  // Every request the app makes to its "server" is answered from the database above.
  const handle = createApi(db);
  const realFetch = window.fetch.bind(window);
  window.fetch = async (input, init) => {
    const req = new Request(input, init);
    return req.url.startsWith(`${DEMO_ORIGIN}/`) ? handle(req) : realFetch(input, init);
  };

  // The Resident Pastor's view opens first. The session is written before the app starts.
  let role = localStorage.getItem(ROLE_KEY) ?? 'rp';
  if (!sessionFor(role)) role = 'rp';
  localStorage.setItem(SESSION_KEY, JSON.stringify(sessionFor(role)));
  localStorage.setItem(ROLE_KEY, role);
  // The look used in the Guide by Role, so the screens match what the pastor has read.
  if (!localStorage.getItem('gsq.skin')) localStorage.setItem('gsq.skin', 'mist-tec');

  // Changing role reloads the page, so nothing one leader saw can linger for the next.
  const go = async (next: string, path: string) => {
    await db.syncToFs();
    localStorage.setItem(ROLE_KEY, next);
    localStorage.setItem(SESSION_KEY, JSON.stringify(sessionFor(next)));
    window.location.assign(path);
  };
  const restart = async () => {
    localStorage.removeItem('gsquad-demo-ready');
    localStorage.removeItem('gsquad-demo-step');
    localStorage.setItem(ROLE_KEY, 'rp');
    await db.close();
    await dropOld();
    window.location.assign('/');
  };
  mountBar({ role, go, restart });
  document.getElementById('demo-boot')?.remove();
  await import('../../src/main');
}

start().catch((e: unknown) => {
  console.error(e);
  say('The demo could not start in this browser. Use an up-to-date Chrome or Edge, not a private window, and reload.');
});
