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

export function friendlyError(err: unknown): string {
  const e = (err ?? {}) as ErrorLike;
  const msg = e.message ?? '';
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
  // 23505 = unique violation, e.g. two units with the same name.
  if (e.code === '23505') return 'That name is already in use. Choose a different one.';
  // Migration 59: 23P01 = exclusion constraint; a team's seasons may not share a month.
  if (e.code === '23P01' && /unit_need_seasons_no_overlap/.test(msg))
    return 'That team already has a season in some of these months. Change or remove that season first.';
  // 23503 = foreign key: something still uses this record.
  if (e.code === '23503') return "This is still in use elsewhere, so it can't be removed. Switch it off instead.";
  // 23514 = check constraint or a business rule raised by a trigger.
  if (e.code === '23514' || e.code === 'P0001') return msg || 'That value is not allowed.';
  if (/Failed to fetch|NetworkError|Load failed/i.test(msg)) return 'No connection. Check your internet and try again.';
  return msg || 'Something went wrong. Please try again.';
}
