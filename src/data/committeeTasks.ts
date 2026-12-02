// -------------------------------------------------------------------------------------
// Tasks for committee members (migration 43, Paul's decision of 2 Dec 2026, "Option D").
// G-Squad members on a planning committee never sign in. An action point or a milestone can be
// given to a named committee member; the project's managers, or the member's own Team Lead,
// tick it for them. The project page turns each member's tasks into a message to paste into
// WhatsApp or a page to print, so leaders can send it themselves; the app emails nothing.
// -------------------------------------------------------------------------------------
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { hasRole, useMe } from '../auth/useMe';

export interface CommitteeTask {
  kind: 'action' | 'milestone';
  title: string;
  due_on: string | null;
  done: boolean;
}

interface ActionLike {
  person_id: string | null;
  description: string;
  due_on: string | null;
  status: string;
}
interface MilestoneLike {
  person_id: string | null;
  title: string;
  due_on: string;
  done_on: string | null;
}

// One member's tasks on a project: open ones first, soonest due first, then the done ones.
export function tasksFor(personId: string, actions: ActionLike[], milestones: MilestoneLike[]): CommitteeTask[] {
  const all: CommitteeTask[] = [
    ...actions
      .filter((a) => a.person_id === personId)
      .map((a) => ({ kind: 'action' as const, title: a.description, due_on: a.due_on, done: a.status === 'done' })),
    ...milestones
      .filter((m) => m.person_id === personId)
      .map((m) => ({ kind: 'milestone' as const, title: m.title, due_on: m.due_on, done: !!m.done_on })),
  ];
  return all.sort(
    (a, b) => Number(a.done) - Number(b.done) || (a.due_on ?? '9999').localeCompare(b.due_on ?? '9999') || a.title.localeCompare(b.title),
  );
}

// "Tue 5 Jan" for a yyyy-mm-dd date, read as a calendar day (no time-zone shift).
export function dueLabel(iso: string): string {
  const [y, m, d] = iso.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d)).toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', timeZone: 'UTC' });
}

// The message a leader pastes into WhatsApp (or a text). WhatsApp shows *text* in bold.
// Only the member's own open tasks, so nothing about anyone else leaves the app.
export function whatsappText(project: string, member: string, tasks: CommitteeTask[], today: string): string {
  const open = tasks.filter((t) => !t.done);
  const lines = [`*${project}*`, `Your tasks, ${member}:`, ''];
  if (open.length === 0) lines.push('Nothing open right now. Thank you!');
  open.forEach((t, i) => {
    const due = t.due_on ? ` (due ${dueLabel(t.due_on)}${t.due_on < today ? ', overdue' : ''})` : '';
    lines.push(`${i + 1}. ${t.title}${t.kind === 'milestone' ? ' [milestone]' : ''}${due}`);
  });
  if (open.length > 0) lines.push('', 'Reply here when one is done or if you need help.');
  return lines.join('\n');
}

// People whose tasks I may tick for them: members of teams I lead now (the Coordinator may tick
// anyone's). Mirrors app.can_edit_person; the database decides in the end.
export function useLedPeople() {
  const me = useMe();
  const led = (me.data?.roles ?? []).filter((r) => r.role === 'unit_lead' && r.unit_id).map((r) => r.unit_id!);
  const everyone = hasRole(me.data, 'gsquad_coordinator');
  const q = useQuery({
    queryKey: ['led_people', led.join(',')],
    enabled: !everyone && led.length > 0,
    queryFn: async () => {
      const { data, error } = await supabase.from('unit_memberships').select('person_id').in('unit_id', led).neq('status', 'ended');
      if (error) throw error;
      return new Set(data.map((m) => m.person_id));
    },
  });
  return (personId: string | null) => !!personId && (everyone || !!q.data?.has(personId));
}
