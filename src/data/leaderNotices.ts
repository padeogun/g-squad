// -------------------------------------------------------------------------------------
// Notices for the Resident Pastor and the Operations Lead (migration 53): the plain-English
// line for each kind. Kept apart from the card so it can be unit-tested.
// -------------------------------------------------------------------------------------
export interface LeaderNotice {
  id: string;
  kind: string;
  subject_name: string | null;
  changed_by_name: string | null;
  detail: { member?: string | null; previous_member?: string | null; anonymised?: boolean; invited?: boolean; rows?: number; service_date?: string; section?: string; kind?: string; reason?: string | null } | null;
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
    case 'deletion_requested':
      return { tag: 'Deletion', tone: 'warn', link: '/admin/leaders',
        text: d.kind === 'leader'
          ? `${n.changed_by_name ?? 'The G-Squad Coordinator'} asked to delete the leader ${who}. The Operations Lead approves; the Resident Pastor is told.`
          : `${n.changed_by_name ?? 'A leader'} asked to delete a member. It needs your approval.` };
    case 'leader_deleted':
      return { tag: 'Leader deleted', tone: 'warn',
        text: `The leader ${who} was deleted${by}: roles ended and sign-in blocked; they stay a G-Squad member.${d.reason ? ` Reason: ${d.reason}` : ''}` };
    case 'signin_email_changed':
      return { tag: 'Sign-in email', tone: 'neutral',
        text: `The change of ${who}'s sign-in email was approved${by} and the confirmation link sent. It changes when the new address confirms.` };
    case 'signin_email_requested':
      return { tag: 'Sign-in email', tone: 'warn', link: '/admin/leaders',
        text: `${n.changed_by_name ?? 'The G-Squad Coordinator'} asked to change ${who}'s sign-in email. The Deputy Resident Pastor approves (only if they know ${who} asked for it); the Resident Pastor is told.` };
    default:
      return { tag: 'Notice', tone: 'neutral', text: `${who}: ${n.kind}` };
  }
}

