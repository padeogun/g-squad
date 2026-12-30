// -------------------------------------------------------------------------------------
// The notification worker (migration 94): shows a phone notification and opens the app when it
// is tapped. On purpose it does nothing else: no fetch handler and no cache, so it never keeps
// leaders' data on a device or serves an old version of the app.
// Plain JavaScript because the browser loads this file as it is.
// -------------------------------------------------------------------------------------
self.addEventListener('push', (event) => {
  let msg = {};
  try {
    msg = event.data ? event.data.json() : {};
  } catch {
    // Not one of ours: the plain words below are shown, as browsers insist on something.
  }
  event.waitUntil(
    self.registration.showNotification(typeof msg.title === 'string' ? msg.title : 'G-Squad Planner', {
      body: typeof msg.body === 'string' ? msg.body : 'Open the app to see what is new.',
      tag: typeof msg.tag === 'string' ? msg.tag : 'gsquad', // replaces an older one of the same kind
      renotify: true, // still makes a sound when it replaces one nobody has cleared
      icon: '/icon-192.png',
      data: { path: msg.path },
    }),
  );
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  // Only a page of this app, whatever the message says.
  let url = new URL('/', self.location.origin);
  try {
    const asked = new URL(String(event.notification.data?.path ?? '/'), self.location.origin);
    if (asked.origin === self.location.origin) url = asked;
  } catch {
    // Keep the home page.
  }
  // A new tab on a computer. An installed phone app has one window, which goes to the page.
  event.waitUntil(self.clients.openWindow(url.href));
});
