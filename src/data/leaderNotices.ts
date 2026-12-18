// -------------------------------------------------------------------------------------
// Notices for the Resident Pastor and the Operations Lead (migration 53): the plain-English
// line for each kind. Kept apart from the card so it can be unit-tested.
// Migration 64: Finance reads them too, for one kind: a new cost on an approved project.
// -------------------------------------------------------------------------------------
import { gbp } from './money';

export interface LeaderNotice {
  id: string;
  kind: string;
  subject_name: string | null;
  changed_by_name: string | null;
  detail: { member?: string | null; previous_member?: string | null; anonymised?: boolean; invited?: boolean; rows?: number; service_date?: string; section?: string; kind?: string; reason?: string | null;
    // Migration 64 (unplanned_cost): the project, the line and what it adds, in pounds.
    project?: string; project_name?: string; line?: string; amount?: number; closed?: boolean;
    // Migration 70 (deputy_named): the member named Deputy Team Lead, their team, and whether
    // they already have a login.
    member_id?: string; unit?: string; unit_id?: string; has_login?: boolean;
    // Migration 71: why a Deputy to-do closed by itself (the role was given, or the member is
    // no longer that team's Deputy).
    outcome?: 'role_given' | 'no_longer_deputy' | string } | null;
  created_at: string;
  seen_at: string | null;
}

// A database id (uuid), so a value that reached the table some other way never becomes a link.
const isId = (v: unknown): v is string => typeof v === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);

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
        text: `The change of ${who}'s sign-in email was approved${by}. ${who} has been emailed to make it themselves on My profile.` };
    case 'signin_email_requested':
      return { tag: 'Sign-in email', tone: 'warn', link: '/admin/leaders',
        text: `${n.changed_by_name ?? 'The G-Squad Coordinator'} asked to change ${who}'s sign-in email. The Deputy Resident Pastor approves; the Resident Pastor may decline; ${who} then makes the change themselves.` };
    case 'unplanned_cost':
      // The link is only made from an id that looks like one, so a value that reached the
      // table some other way never becomes a link elsewhere.
      return { tag: 'New cost', tone: 'warn',
        link: d.project && /^[0-9a-f-]{36}$/i.test(d.project) ? `/projects/${d.project}` : undefined,
        text: `${d.project_name ?? 'A project'}${d.closed ? ' (closed)' : ''}: a new cost of ${gbp(d.amount ?? null)} was added${by}${d.line ? ` ("${d.line}")` : ''}. Reassess the project's budget if needed.` };
    case 'deputy_named': {
      // Migration 70: a Team Lead named a Deputy Team Lead; the Operations Lead invites them as a
      // leader with that role (which also puts them in the Leadership team). The invite form is
      // filled in from the link, built only from ids that look like ids.
      const member = d.member ?? 'A member';
      const team = d.unit ?? 'their team';
      const prefill = !d.has_login && isId(d.member_id) && isId(d.unit_id);
      // Migration 71: closed by itself once the work was done; shown in the history only.
      if (d.outcome === 'role_given')
        return { tag: 'Deputy Team Lead', tone: 'ok', text: `${member} was named Deputy Team Lead of ${team}${by}, and now has the Deputy Team Lead role.` };
      if (d.outcome === 'no_longer_deputy')
        return { tag: 'Deputy Team Lead', tone: 'neutral', text: `${member} was named Deputy Team Lead of ${team}${by}, but is no longer its Deputy, so no invitation is needed.` };
      return { tag: 'Deputy Team Lead', tone: 'warn',
        link: prefill ? `/admin/leaders?invite=${d.member_id}&unit=${d.unit_id}` : '/admin/leaders',
        text: d.has_login
          ? `${member} was named Deputy Team Lead of ${team}${by}. Give their login the Deputy Team Lead role for ${team} (Leaders, Add role).`
          : `${member} was named Deputy Team Lead of ${team}${by}. Invite them as a leader with the Deputy Team Lead role for ${team}.` };
    }
    case 'setup_handed_over':
      // Migration 72: the G-Squad Coordinator finished the go-live set-up and handed over;
      // every leader added during set-up has now been emailed their invitation.
      return { tag: 'Go-live', tone: 'ok', link: '/admin/leaders',
        text: `${n.subject_name ?? 'The G-Squad Coordinator'} handed over the go-live set-up. Leaders added during set-up are now being sent their invitations.` };
    default:
      return { tag: 'Notice', tone: 'neutral', text: `${who}: ${n.kind}` };
  }
}

