// Wording of the Resident Pastor's appointment notices (migration 39): who was appointed to, or
// left, which leadership role, of which team or purpose, by whom and when. Kept apart from the
// card so it can be tested on its own.
export const ROLE_LABEL: Record<string, string> = {
  purpose_head: 'Purpose Head',
  unit_lead: 'Team Lead',
  deputy_unit_lead: 'Deputy Team Lead',
};

// One line for a notice, e.g. "Ada Obi appointed Team Lead of Ushers by Grace (3 Dec)".
export function noticeText(
  n: { change: string; role: string; user_id: string; unit_id: string | null; purpose_id: string | null; changed_by: string | null; created_at: string },
  name: (id: string | null) => string,
  place: (n: { unit_id: string | null; purpose_id: string | null }) => string,
): string {
  const what = n.change === 'appointed' ? 'appointed' : 'no longer';
  const when = new Date(n.created_at).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'Europe/London' });
  const by = n.changed_by ? ` by ${name(n.changed_by)}` : '';
  return `${name(n.user_id)} ${what} ${ROLE_LABEL[n.role] ?? n.role} of ${place(n)}${by} (${when})`;
}
