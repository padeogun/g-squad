// -------------------------------------------------------------------------------------
// Pure checks for the network-admin Edge Function (no Deno or network calls), so they can
// be unit-tested with the app's tests (src/lib/network-admin-logic.test.ts).
// The database has the final say on who may do what; these only refuse malformed requests
// before any email is sent.
// -------------------------------------------------------------------------------------

export type NetworkRole = 'network_admin' | 'network_pastor' | 'network_portfolio';
const NETWORK_ROLES: readonly NetworkRole[] = ['network_admin', 'network_pastor', 'network_portfolio'];

export type NetworkRequest =
  | { action: 'add_church'; name: string; slug: string }
  | { action: 'invite_leader'; email: string; display_name: string; role: NetworkRole; portfolio: string | null }
  | { action: 'send_first_pastor'; request_id: string };

const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SLUG = /^[a-z0-9-]{2,60}$/;

// Trimmed string field, or null when missing, not a string, empty, or longer than max.
function str(o: Record<string, unknown>, key: string, max: number): string | null {
  const v = o[key];
  if (typeof v !== 'string') return null;
  const t = v.trim();
  return t.length >= 1 && t.length <= max ? t : null;
}

export function validateNetworkRequest(body: unknown): { ok: true; value: NetworkRequest } | { ok: false; error: string } {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'Body must be an object' };
  const o = body as Record<string, unknown>;
  switch (o.action) {
    case 'add_church': {
      const name = str(o, 'name', 200);
      const slug = str(o, 'slug', 60)?.toLowerCase() ?? null;
      if (!name) return { ok: false, error: 'Give the church a name' };
      if (!slug || !SLUG.test(slug)) return { ok: false, error: 'The short name can use only small letters, numbers and dashes' };
      return { ok: true, value: { action: 'add_church', name, slug } };
    }
    case 'invite_leader': {
      const email = str(o, 'email', 254)?.toLowerCase() ?? null;
      const display_name = str(o, 'display_name', 200);
      const role = o.role as NetworkRole;
      const portfolio = o.portfolio == null || o.portfolio === '' ? null : str(o, 'portfolio', 100);
      if (!email || !EMAIL.test(email)) return { ok: false, error: 'Give a valid email address' };
      if (!display_name) return { ok: false, error: 'Give the leader\'s name' };
      if (!NETWORK_ROLES.includes(role)) return { ok: false, error: 'Choose a network role' };
      // Security review 79 P01: Network Admin and Network Pastor are appointed by the host.
      if (role !== 'network_portfolio') return { ok: false, error: 'Network Admin and Network Pastor roles are appointed by the host, not in the app' };
      // A portfolio role names its portfolio; the other roles carry none (as the database checks).
      if ((role === 'network_portfolio') !== (portfolio !== null)) {
        return { ok: false, error: role === 'network_portfolio' ? 'Name the portfolio' : 'Only a portfolio role names a portfolio' };
      }
      return { ok: true, value: { action: 'invite_leader', email, display_name, role, portfolio } };
    }
    case 'send_first_pastor': {
      const id = str(o, 'request_id', 36);
      if (!id || !UUID.test(id)) return { ok: false, error: 'Unknown request' };
      return { ok: true, value: { action: 'send_first_pastor', request_id: id } };
    }
    default:
      return { ok: false, error: 'Unknown action' };
  }
}
