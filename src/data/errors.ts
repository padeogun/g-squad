// -------------------------------------------------------------------------------------
// Turns database and network errors into sentences a church volunteer can act on.
// The database's own business-rule messages (raised by our triggers) are already plain
// English, so those pass through; technical ones are replaced.
// -------------------------------------------------------------------------------------

interface ErrorLike {
  message?: string;
  code?: string;
  status?: number;
}

// For a change to several rows by id: row-level security skips rows it refuses without an error,
// so "nothing came back" must be turned into one, or the banner would say it was saved.
export function mustChange(rows: unknown[] | null): void {
  if (!rows?.length) throw Object.assign(new Error('no rows changed'), { code: 'PGRST116' });
}

// The request or its answer was lost on the way (each browser words it differently).
export const isConnectionError = (err: unknown) =>
  /Failed to fetch|NetworkError|Load failed|Failed to send a request to the Edge Function/i.test(((err ?? {}) as ErrorLike).message ?? '');

export function friendlyError(err: unknown): string {
  const e = (err ?? {}) as ErrorLike;
  const msg = e.message ?? '';
  // Migration 73: a Super-Admin's "view as a leader" is read-only; Postgres refuses any change
  // (25006 = read-only transaction).
  if (e.code === '25006' || /read-only transaction/i.test(msg))
    return 'This is a read-only support view: nothing can be changed here.';
  // 42501 = insufficient privilege: row-level security or one of our guards said no.
  if (e.code === '42501' || /row-level security/i.test(msg)) {
    // Our guards explain themselves ("Only the Resident Pastor can ..."); RLS does not.
    return /row-level security/i.test(msg) || !msg ? "You don't have permission to do that." : msg;
  }
  // Migration 56 (review 59 V01): if two people are given the Coordinator or Operations Lead
  // role at the same moment, the database's unique index refuses the second one with 23505.
  // Say what the rule is, not "that name is in use".
  if (e.code === '23505' && /role_assignments_one_(coordinator|ops_lead)/.test(msg))
    return 'Someone already holds that role. Only one person can hold it at a time, so end their role first.';
  // Migration 60 (review 68, Y14): one value per team per month.
  if (e.code === '23505' && /unit_month_needs_one_per_month/.test(msg))
    return 'That month already has a value for this team. Reload the page and try again.';
  // 24 Dec 2026: adding a member to one more team. Someone else may have just added them, or
  // given the team its Team Lead (the trigger's own sentence, or the index if both raced).
  if (e.code === '23505' && /unit_memberships_live/.test(msg)) return 'They already have a place in that team.';
  if (e.code === '23505' && /unit_memberships_one_team_lead|already has a Team Lead/.test(msg)) return 'This team already has a Team Lead.';
  // PGRST116 = one row was expected and none came back: it was removed meanwhile, or row-level
  // security left it out. Either way nothing was changed.
  if (e.code === 'PGRST116') return "This record wasn't found, or you don't have permission to change it. Reload the page and try again.";
  // 23505 = unique violation, e.g. two units with the same name.
  if (e.code === '23505') return 'That name is already in use. Choose a different one.';
  // 23503 = foreign key: something still uses this record.
  if (e.code === '23503') return "This is still in use elsewhere, so it can't be removed. Switch it off instead.";
  // 23514 = check constraint or a business rule raised by a trigger.
  if (e.code === '23514' || e.code === 'P0001') return msg || 'That value is not allowed.';
  if (isConnectionError(err)) return 'No connection. Check your internet and try again.';
  return msg || 'Something went wrong. Please try again.';
}
