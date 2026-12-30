// -------------------------------------------------------------------------------------
// Phone notifications on this device (migration 94). The browser asks the leader's permission
// and gives an address for this device; the database keeps it for the signed-in leader. Used by
// the My profile card, the team roles note and sign-out.
// -------------------------------------------------------------------------------------
import { supabase } from './supabase';

// on/off: this device, for this leader. install: an iPhone or iPad opened in the browser, where
// notifications work only from the Home Screen app. blocked: refused in the device's settings.
export type PushState = 'on' | 'off' | 'install' | 'blocked' | 'unsupported';

let turningOn = false;

const supported = () => 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window;

// iPadOS calls itself a Mac; a Mac has no touch screen.
export const isAppleMobile = (ua: string, touchPoints: number) =>
  /iPhone|iPad|iPod/.test(ua) || (/Macintosh/.test(ua) && touchPoints > 1);

const isInstalled = () =>
  window.matchMedia?.('(display-mode: standalone)').matches || (navigator as { standalone?: boolean }).standalone === true;

async function currentSubscription(): Promise<PushSubscription | null> {
  if (!supported()) return null;
  const reg = await navigator.serviceWorker.getRegistration('/');
  return (await reg?.pushManager.getSubscription()) ?? null;
}

export async function pushState(): Promise<PushState> {
  if (isAppleMobile(navigator.userAgent, navigator.maxTouchPoints) && !isInstalled()) return 'install';
  if (!supported()) return 'unsupported';
  if (Notification.permission === 'denied') return 'blocked';
  const sub = await currentSubscription();
  if (!sub || Notification.permission !== 'granted') return 'off';
  // The device may still be set up for someone who used it before, so the database is asked.
  const { data, error } = await supabase.rpc('push_device_on', { p_endpoint: sub.endpoint });
  if (error) throw error;
  if (data) return 'on';
  // SECURITY REVIEW 113 P02: left by a leader whose session ended without "Sign out". Dropping
  // it stops their reminders on this device. Not while turnPushOn is between its two steps.
  if (!turningOn) await sub.unsubscribe();
  return 'off';
}

// The signing key arrives as base64url text; browsers want bytes.
export function keyBytes(key: string): Uint8Array<ArrayBuffer> {
  const raw = atob(key.replace(/-/g, '+').replace(/_/g, '/'));
  const out = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i += 1) out[i] = raw.charCodeAt(i);
  return out;
}

export async function turnPushOn(): Promise<void> {
  // First, straight from the press: iPhones refuse to ask later than that.
  if ((await Notification.requestPermission()) !== 'granted') {
    throw new Error('Notifications were not allowed. You can allow them in your device’s settings.');
  }
  const { data, error } = await supabase.functions.invoke('send-push', { body: { action: 'key' } });
  if (error || typeof data?.key !== 'string') throw new Error('Notifications could not be set up. Try again in a few minutes.');
  await navigator.serviceWorker.register('/sw.js', { scope: '/' });
  const reg = await navigator.serviceWorker.ready;
  turningOn = true;
  try {
    await subscribe(reg, data.key);
  } finally {
    turningOn = false;
  }
}

async function subscribe(reg: ServiceWorkerRegistration, key: string): Promise<void> {
  // A fresh address each time: an old one may be tied to an old key or to the last leader.
  await (await reg.pushManager.getSubscription())?.unsubscribe();
  const sub = await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: keyBytes(key) });
  const { p256dh, auth } = sub.toJSON().keys ?? {};
  const saved = await supabase.rpc('save_push_device', { p_endpoint: sub.endpoint, p_p256dh: p256dh ?? '', p_auth: auth ?? '' });
  if (saved.error) {
    await sub.unsubscribe();
    throw saved.error;
  }
}

export async function turnPushOff(): Promise<void> {
  const sub = await currentSubscription();
  if (!sub) return;
  // Both at once, so a slow connection can't hold up the browser's side (P03). If the database
  // is not reached, the address answers "gone" and the server forgets it at the next message.
  const [{ error }] = await Promise.all([supabase.rpc('remove_push_device', { p_endpoint: sub.endpoint }), sub.unsubscribe()]);
  if (error) throw error;
}

// At sign-out, so a shared phone stops getting the last leader's reminders. Never holds up
// signing out: it gives up quietly after three seconds.
export async function forgetPushOnSignOut(): Promise<void> {
  await Promise.race([turnPushOff().catch(() => undefined), new Promise((done) => setTimeout(done, 3000))]);
}

export async function sendTestPush(): Promise<void> {
  const sub = await currentSubscription();
  if (!sub) throw new Error('Turn notifications on for this device first.');
  const { error } = await supabase.rpc('queue_test_push', { p_endpoint: sub.endpoint });
  if (error) throw error;
  const sent = await supabase.functions.invoke('send-push', { body: { action: 'tick' } });
  const went = sent.error ? null : await supabase.rpc('push_test_sent', { p_endpoint: sub.endpoint });
  if (!went?.data) throw new Error('The test could not be sent. Try again in a few minutes.');
}
