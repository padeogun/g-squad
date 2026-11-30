// Wording of the Resident Pastor's appointment notices (migration 39): who was appointed to, or
// left, which leadership role, of which team or purpose, by whom and when. Kept apart from the
// card so it can be tested on its own.
export const ROLE_LABEL: Record<string, string> = {
  purpose_head: 'Purpose Head',
  unit_lead: 'Team Lead',
  deputy_unit_lead: 'Deputy Team Lead',
};

// One line for a notice, e.g. "Ada Obi appointed Team Lead of Ushers by Grace (3 Dec)".
// The names kept in the notice are used (review 33: a notice outlives the account, team or
// purpose it is about); a change with no signed-in leader behind it says "by the system" (K05);
// an account switched off or on says so.
export function noticeText(
  n: {
    change: string;
    role: string;
    user_id: string;
    person_name?: string | null;
    unit_id: string | null;
    purpose_id: string | null;
    place_name?: string | null;
    account_change?: boolean;
    changed_by: string | null;
    created_at: string;
  },
  name: (id: string | null) => string,
  place: (n: { unit_id: string | null; purpose_id: string | null }) => string,
): string {
  const role = `${ROLE_LABEL[n.role] ?? n.role} of ${n.place_name ?? place(n)}`;
  const what = n.account_change
    ? n.change === 'appointed'
      ? `back as ${role} (account switched on)`
      : `no longer ${role} (account switched off or removed)`
    : `${n.change === 'appointed' ? 'appointed' : 'no longer'} ${role}`;
  const when = new Date(n.created_at).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'Europe/London' });
  const by = n.changed_by ? ` by ${name(n.changed_by)}` : ' by the system';
  return `${n.person_name ?? name(n.user_id)} ${what}${by} (${when})`;
}
