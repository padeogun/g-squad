// -------------------------------------------------------------------------------------
// The "Changes saved" / "Changes not saved" banner at the top of the app (Paul, 26 Dec
// 2026): light green when a change is saved, light red when it is not.
//
// Every save in the app is a TanStack mutation, so the banner is driven from one place (the
// mutation cache, src/lib/queryClient.ts) and new screens get it without doing anything. A
// mutation can adjust it with `meta: { banner: ... }`:
//   banner: false              not a save (reads restricted text, sends a test email)
//   banner: { saved: '...' }   its own wording
//   banner: { check: fn }      the call can succeed without everything being saved
//
// This file holds the state only; components/SaveBanner.tsx shows it. Nothing is stored or
// sent anywhere: the message lives in memory until it is closed or the leader signs out.
// -------------------------------------------------------------------------------------

export interface BannerMessage {
  id: number; // new for each message, so the same words twice still restart the timer
  tone: 'ok' | 'danger';
  title: string;
  detail?: string;
}

// What a mutation's own check may answer: 'none' = say nothing (nothing was saved yet, and
// the screen is asking the leader something); a problem = show red; null = it was saved.
export type BannerCheck = 'none' | { title: string; detail?: string } | null;

export interface BannerOptions {
  saved?: string;
  notSaved?: string;
  check?: (data: unknown) => BannerCheck;
}

// Lets TypeScript check `meta.banner` on every useMutation in the app.
declare module '@tanstack/react-query' {
  interface Register {
    mutationMeta: { banner?: false | BannerOptions; [key: string]: unknown };
  }
}

let current: BannerMessage | null = null;
let shownAt = 0;
let nextId = 1;
const listeners = new Set<() => void>();

function set(next: BannerMessage | null) {
  current = next;
  listeners.forEach((l) => l());
}

export const getBanner = () => current;

export function subscribeBanner(listener: () => void): () => void {
  listeners.add(listener);
  return () => void listeners.delete(listener);
}

export const clearBanner = () => set(null);

// Which sign-in a save belongs to. A save still running when someone signs out must not
// report to the next person at the same computer (security review 106, B3).
let signIn = 0;
export const currentSignIn = () => signIn;
export function endBannerSession() {
  signIn += 1;
  clearBanner();
}

export function showNotSaved(title: string, detail?: string) {
  shownAt = Date.now();
  set({ id: nextId++, tone: 'danger', title, detail });
}

// `startedAt` is when this save was sent. When two saves run together and one fails, the
// other's success must not wipe the failure off the screen before anyone has read it: only a
// save started after the failure was shown (a retry, or the next change) replaces it.
export function showSaved(title: string, startedAt: number) {
  if (current?.tone === 'danger' && startedAt < shownAt) return;
  set({ id: nextId++, tone: 'ok', title });
}

// Saves made of several steps: a failure after the first step has already kept something, so
// "Changes not saved" would be untrue. The step marks its error on the way out
// (`throw partlySaved(error)`); the error itself is unchanged, so screens still read its code.
const partly = new WeakSet<object>();

export function partlySaved<E extends object>(error: E): E {
  partly.add(error);
  return error;
}

export const isPartlySaved = (error: unknown) => typeof error === 'object' && error !== null && partly.has(error);

// Requests lapse if nobody decides in time: the database then answers 'expired' (not an
// error) and does nothing, so a decision on one must not show green.
export const lapsedCheck = (data: unknown): BannerCheck =>
  data === 'expired' ? { title: 'Nothing was changed', detail: 'This request had lapsed. It needs to be asked for again.' } : null;

// A record was deleted but its uploaded file may not have been.
export const fileLeftCheck = (data: unknown): BannerCheck =>
  (data as { fileLeft?: boolean } | undefined)?.fileLeft
    ? { title: 'Removed, but its file may still be stored', detail: 'It no longer shows in the app. Send feedback so the file can be deleted.' }
    : null;
