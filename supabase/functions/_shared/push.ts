// -------------------------------------------------------------------------------------
// Phone notifications (migration 94), shared by the send-push Edge Function and its tests.
// Pure TypeScript: no Deno or network code.
// -------------------------------------------------------------------------------------

export interface PushRow {
  id: string;
  kind: string;
  endpoint: string;
  p256dh: string;
  auth: string;
}

// What each kind says. A notification can show on a locked phone, so it never names a person
// or a team, and `path` only opens a page of the app.
const TEXT: Record<string, { title: string; body: string; path: string }> = {
  team_roles: {
    title: 'Team roles to fill',
    body: 'A team of yours still needs a Deputy Team Lead or a Welfare and Pastoral Coordinator.',
    path: '/my-unit',
  },
  test: { title: 'Notifications are on', body: 'G-Squad reminders will show here.', path: '/profile' },
};

export function pushPayload(kind: string): string | null {
  const t = TEXT[kind];
  return t ? JSON.stringify({ ...t, tag: kind }) : null;
}

// Only the browser makers' push services (the same list as push_devices.endpoint), so this
// server can never be made to call another address.
const HOSTS = /^(fcm\.googleapis\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)*push\.services\.mozilla\.com|([a-z0-9-]+\.)+notify\.windows\.com)$/;
export function allowedEndpoint(endpoint: string): boolean {
  try {
    const u = new URL(endpoint);
    return u.protocol === 'https:' && u.port === '' && !u.username && !u.password && HOSTS.test(u.hostname);
  } catch {
    return false;
  }
}

// 404 and 410 mean the device has gone for good (app removed, or notifications switched off).
export const isGone = (status: number) => status === 404 || status === 410;
