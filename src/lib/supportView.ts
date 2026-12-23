// -------------------------------------------------------------------------------------
// Super-Admin "view as a leader" (migration 73, Paul 18 Dec 2026).
//
// While a support view is on, every database request carries the support session's id in an
// "x-support-session" header (added by the fetch wrapper in supabase.ts). The database's
// pre-request (public.gsquad_pre_request) checks the session, makes the request read-only,
// hides restricted content and answers as the leader being viewed. Nothing here grants
// anything: a wrong or ended id is refused by the database, and the header does nothing for
// anyone who is not that session's Super-Admin.
//
// Kept in sessionStorage (this tab only, gone when the tab closes), never localStorage, so a
// view never outlives the tab or reaches another one.
// -------------------------------------------------------------------------------------

export interface SupportView {
  sessionId: string;
  targetId: string;
  targetName: string;
  expiresAt: string; // ISO time; the database also ends it then
  // Migration 75: a church leader (the church app) or a network leader (the network screens).
  kind: 'church' | 'network';
}

const KEY = 'gsquad-support-view';
const ID = /^[0-9a-f-]{36}$/i;

// Only a well-formed, unexpired record counts; anything else is dropped.
export function parseSupportView(raw: string | null, now = Date.now()): SupportView | null {
  if (!raw) return null;
  try {
    const v = JSON.parse(raw) as Partial<SupportView>;
    if (!v || typeof v !== 'object') return null;
    if (typeof v.sessionId !== 'string' || !ID.test(v.sessionId)) return null;
    if (typeof v.targetId !== 'string' || !ID.test(v.targetId)) return null;
    if (typeof v.targetName !== 'string' || typeof v.expiresAt !== 'string') return null;
    const ends = Date.parse(v.expiresAt);
    if (!Number.isFinite(ends) || ends <= now) return null;
    // Older records (before migration 75) have no kind: they were church views.
    const kind = v.kind === 'network' ? 'network' : 'church';
    return { sessionId: v.sessionId, targetId: v.targetId, targetName: v.targetName.slice(0, 200), expiresAt: v.expiresAt, kind };
  } catch {
    return null;
  }
}

function storage(): Storage | null {
  try {
    return typeof window === 'undefined' ? null : window.sessionStorage;
  } catch {
    return null;
  }
}

export function getSupportView(): SupportView | null {
  const s = storage();
  const v = parseSupportView(s?.getItem(KEY) ?? null);
  if (!v) s?.removeItem(KEY);
  return v;
}

export function setSupportView(v: SupportView | null): void {
  const s = storage();
  if (v) s?.setItem(KEY, JSON.stringify(v));
  else s?.removeItem(KEY);
}

// Adds the header to database (PostgREST) requests only: not to sign-in, storage or Edge
// Functions, which don't use it.
export function withSupportHeader(url: string, init: RequestInit | undefined, view: SupportView | null): RequestInit | undefined {
  if (!view || !url.includes('/rest/v1/')) return init;
  const headers = new Headers(init?.headers);
  headers.set('x-support-session', view.sessionId);
  return { ...init, headers };
}
