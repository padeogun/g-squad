// -------------------------------------------------------------------------------------
// What the congress-link Edge Function accepts from a member's page. Pure TypeScript with no
// Deno code, so Vitest checks it too (src/lib/congress-link.test.ts). The database checks
// everything again (public.congress_member, migration 95).
// -------------------------------------------------------------------------------------

// 64 hex characters, as public.congress_make_links writes them.
const isToken = (t: unknown): t is string => typeof t === 'string' && /^[0-9a-f]{64}$/.test(t);

// Each thing a page can ask for, with the only fields passed on for it.
const ACTIONS: Record<string, readonly string[]> = {
  see: [],
  coming: ['coming', 'part'],
  here: [],
  huddle: ['team', 'attempt', 'strengthen'],
  step: ['step'],
  unshare: [],
  progress: ['progress'],
  care: ['care'],
  feedback: ['rate', 'team', 'ashlie', 'keep', 'change'],
};

export interface Ask {
  token: string;
  action: string;
  data: Record<string, string | number | boolean>;
}

// The cleaned request; 'invalid' for a link that can't be one of ours; null for anything else wrong.
export function readAsk(body: unknown): Ask | 'invalid' | null {
  if (typeof body !== 'object' || body === null) return null;
  const { token, action = 'see', data = {} } = body as { token?: unknown; action?: unknown; data?: unknown };
  if (typeof action !== 'string' || !Object.hasOwn(ACTIONS, action) || typeof data !== 'object' || data === null) return null;
  if (!isToken(token)) return 'invalid';
  const clean: Ask['data'] = {};
  for (const key of ACTIONS[action]) {
    const v = (data as Record<string, unknown>)[key];
    // Plain values only, never lists or objects.
    if (typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean') clean[key] = v;
  }
  return { token, action, data: clean };
}
