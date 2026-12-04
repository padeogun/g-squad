// -------------------------------------------------------------------------------------
// Notices for the Resident Pastor and the Operations Lead (migration 53): the plain-English
// line for each kind. Kept apart from the card so it can be unit-tested.
// -------------------------------------------------------------------------------------
export interface LeaderNotice {
  id: string;
  kind: string;
  subject_name: string | null;
  changed_by_name: string | null;
  detail: { member?: string | null; previous_member?: string | null; anonymised?: boolean; invited?: boolean; rows?: number; service_date?: string; section?: string } | null;
  created_at: string;
  seen_at: string | null;
}

// One line of plain English per notice.
export function leaderNoticeText(n: LeaderNotice): { tag: string; tone: 'ok' | 'warn' | 'neutral' | 'danger'; text: string; link?: string } {
  const who = n.subject_name ?? 'A leader';
  const by = n.changed_by_name ? ` by ${n.changed_by_name}` : '';
  const d = n.detail ?? {};
  switch (n.kind) {
    case 'member_linked':
      if (d.invited)
        return { tag: 'Member link', tone: 'neutral', text: `${who} was invited${by} and linked to the member record "${d.member ?? 'a member'}".` };
      return { tag: 'Member link', tone: 'neutral',
        text: `${who}'s login was linked to the member record "${d.member ?? 'a member'}"${d.previous_member ? ` (was "${d.previous_member}")` : ''}${by}.` };
    case 'member_unlinked':
      return { tag: 'Member link', tone: 'warn',
        text: d.anonymised
          ? `${who}'s login was unlinked because their member record was anonymised.`
          : `${who}'s login was unlinked from "${d.previous_member ?? 'their member record'}"${by}.` };
    case 'restore_requested':
      return { tag: 'Restore', tone: 'warn', link: '/admin/backup',
        text: `${who} asked to restore attendance from a backup (${d.rows ?? 0} records). It needs your approval.` };
    case 'restore_applied':
      return { tag: 'Restore', tone: 'ok', link: '/admin/backup',
        text: `The attendance restore asked for by ${who} was approved by both and has run (${d.rows ?? 0} records).` };
    case 'restore_declined':
      return { tag: 'Restore', tone: 'danger', link: '/admin/backup', text: `The attendance restore asked for by ${who} was declined${by}.` };
    case 'restore_withdrawn':
      return { tag: 'Restore', tone: 'neutral', link: '/admin/backup', text: `${who} withdrew their attendance restore request.` };
    case 'attendance_deleted':
      return { tag: 'Attendance', tone: 'warn', link: '/attendance',
        text: `${who} removed an attendance record more than a week old (${d.service_date ?? ''}, ${(d.section ?? '').replace(/_/g, ' ')}). It is in the audit log.` };
    default:
      return { tag: 'Notice', tone: 'neutral', text: `${who}: ${n.kind}` };
  }
}

