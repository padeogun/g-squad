// -------------------------------------------------------------------------------------
// Companion: what came back (migration 95).
//   Next steps       only those a member chose to share, for their Team Lead and the Coordinator
//   Teams' answers   one per team, with the leadership's reply
//   Results          counts; nothing of feedback until it closes three days after, then from five or more.
//                    ASHLIE cards are shown as written, never counted or compared (R20)
//   Pastor requests  opened by a button, because every opening is logged
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { useCare, useChange, useHuddles, useResults, useSteps } from '../../data/congress';
import { STEPS, isStep, type ProgressKey } from '../../data/congressVisit';
import { AutoText } from '../../components/AutoText';
import { BoundedList } from '../../components/BoundedList';
import { DataTable } from '../../components/DataTable';
import { useConfirm } from '../../components/ConfirmDialog';
import { LoadingState } from '../../components/LoadingState';

const { Card, Notice, Button, Chip, StatTile, RestrictedPanel } = TEC;

const PROGRESS: Record<ProgressKey, { label: string; tone: 'ok' | 'neutral' | 'warn' }> = {
  done: { label: 'Done', tone: 'ok' },
  yet: { label: 'Not yet', tone: 'neutral' },
  help: { label: 'Would like help', tone: 'warn' },
};
const day = (iso: string) => new Date(iso).toLocaleDateString('en-GB', { timeZone: 'Europe/London', day: 'numeric', month: 'short' });

export function StepsTab({ project, canRemove }: { project: string; canRemove: boolean }) {
  const confirm = useConfirm();
  const remove = async (id: string, name: string) => {
    if (await confirm({ title: `Remove everything held about ${name} here?`, message: 'Their shared step, answers, links and any request for a pastor are deleted for good.', confirmLabel: 'Remove', tone: 'danger' }))
      change.mutate({ fn: 'congress_remove_guest', args: { p_project: project, p_person: id } });
  };
  const steps = useSteps(project);
  const change = useChange(project);
  return (
    <Card title="Next steps shared with you">
      <p className="type-caption" style={{ margin: 0 }}>
        Members choose whether to share a step. Those who kept theirs private aren't listed, so please don't ask who. A good time to check in is about 30 days after the day.
      </p>
      {steps.error && <Notice tone="danger">{friendlyError(steps.error)}</Notice>}
      {steps.isPending && <LoadingState />}
      {steps.data?.length === 0 && <p style={{ margin: 0 }}>No one you look after has shared a step yet.</p>}
      {!!steps.data?.length && (
        <DataTable
          label="Next steps"
          columns={[{ key: 'name', label: 'Member' }, { key: 'step', label: 'Next step' }, { key: 'going', label: 'How it is going' }, { key: 'follow', label: 'Follow-up' }, ...(canRemove ? [{ key: 'remove', label: 'Remove' }] : [])]}
          rows={steps.data.map((s) => {
            const g = PROGRESS[s.progress as ProgressKey];
            return {
              id: s.id,
              name: <Link to={`/members/${s.person_id}`}>{s.display_name}</Link>,
              step: isStep(s.step) ? STEPS[s.step].title : s.step,
              going: g ? <Chip tone={g.tone}>{g.label}</Chip> : 'No word yet',
              follow: (
                <Button size="sm" variant={s.followed_at ? 'quiet' : 'secondary'} disabled={change.isPending} aria-label={`${s.followed_at ? 'Undo followed up' : 'Followed up'}: ${s.display_name}`} onClick={() => change.mutate({ fn: 'congress_step_followed', args: { p_step: s.id, p_done: !s.followed_at } })}>
                  {s.followed_at ? `Followed up ${day(s.followed_at)} · Undo` : 'Mark followed up'}
                </Button>
              ),
              remove: canRemove && <Button size="sm" variant="quiet" disabled={change.isPending} aria-label={`Remove ${s.display_name}`} onClick={() => void remove(s.person_id, s.display_name)}>Remove</Button>,
            };
          })}
        />
      )}
      {change.error && <Notice tone="danger">{friendlyError(change.error)}</Notice>}
    </Card>
  );
}

// For the Resident Pastor and the Coordinator: words that name someone, or that a member asks us to remove.
function Remove({ project, kind, words }: { project: string; kind: 'team' | 'ashlie' | 'keep' | 'change'; words: string }) {
  const change = useChange(project);
  const confirm = useConfirm();
  const ask = async () => {
    if (await confirm({ title: 'Remove these words?', message: 'They are deleted for good.', confirmLabel: 'Remove', tone: 'danger' }))
      change.mutate({ fn: 'congress_remove_words', args: { p_project: project, p_kind: kind, p_words: words } });
  };
  return <Button size="sm" variant="quiet" disabled={change.isPending} onClick={() => void ask()}>Remove</Button>;
}

export function HuddlesTab({ project, canReply, canRemove }: { project: string; canReply: boolean; canRemove: boolean }) {
  const huddles = useHuddles(project);
  if (huddles.isPending) return <LoadingState />;
  if (huddles.error) return <Notice tone="danger">{friendlyError(huddles.error)}</Notice>;
  if (!huddles.data.length) return <Card title="Teams' answers"><p style={{ margin: 0 }}>No team has answered yet.</p></Card>;
  return (
    <>
      {huddles.data.map((h) => (
        <Card key={h.id} title={h.team} action={<Chip tone={h.reply ? 'ok' : 'neutral'}>{h.reply ? 'Replied' : 'No reply yet'}</Chip>}>
          <dl className="app-goal-notes">
            <dt>Would attempt</dt>
            <dd>{h.attempt}</dd>
            <dt>Must strengthen first</dt>
            <dd>{h.strengthen}</dd>
            {!canReply && h.reply && <><dt>The leadership's reply</dt><dd>{h.reply}</dd></>}
          </dl>
          {canReply && <Reply key={h.reply ?? ''} project={project} id={h.id} team={h.team} attempt={h.attempt} strengthen={h.strengthen} reply={h.reply ?? ''} />}
          {canRemove && <div><Remove project={project} kind="team" words={h.id} /></div>}
        </Card>
      ))}
    </>
  );
}

function Reply({ project, id, team, attempt, strengthen, reply }: { project: string; id: string; team: string; attempt: string; strengthen: string; reply: string }) {
  const change = useChange(project);
  const [text, setText] = useState(reply);
  return (
    <>
      <label className="tec-field" htmlFor={`reply-${id}`}>
        <span>The leadership's reply to {team} <span className="tec-hint">The team sees this on their pages, and can no longer change their answer</span></span>
        <AutoText id={`reply-${id}`} maxLength={1000} value={text} onChange={(e) => setText(e.target.value)} />
      </label>
      <div><Button variant="secondary" disabled={change.isPending || text.trim() === reply} onClick={() => change.mutate({ fn: 'congress_reply', args: { p_huddle: id, p_reply: text, p_attempt: attempt, p_strengthen: strengthen } })}>Save reply</Button></div>
      {change.error && <Notice tone="danger">{friendlyError(change.error)}</Notice>}
    </>
  );
}

export function ResultsTab({ project, canRemove }: { project: string; canRemove: boolean }) {
  const results = useResults(project);
  if (results.isPending) return <LoadingState />;
  if (results.error) return <Notice tone="danger">{friendlyError(results.error)}</Notice>;
  const r = results.data;
  return (
    <>
      <Card title="In numbers">
        <div className="tec-stats">
          <StatTile label="Invited" value={r.invited} />
          <StatTile label="Coming" value={r.coming} />
          <StatTile label="Came" value={r.here} />
          <StatTile label="Shared a next step" value={r.steps_shared} note={`${r.steps_followed} followed up`} />
          <StatTile label="Gave feedback" value={r.feedback ?? '–'} note={r.closed ? undefined : 'Counted once it closes'} />
        </div>
        <p className="type-caption" style={{ margin: 0 }}>
          Of those who answered: {r.parts.new ?? 0} new, {r.parts.serving ?? 0} serving, {r.parts.leading ?? 0} helping to lead. Invited and coming clear 45 days after the event.
          {r.late_links > 0 && ` ${r.late_links} ${r.late_links === 1 ? 'link was' : 'links were'} made after the day began; whoever makes a link could answer with it.`}
        </p>
      </Card>
      {!r.shown ? (
        <Card title="What people said"><p style={{ margin: 0 }}>{r.closed ? 'Fewer than five people answered, so nothing is shown.' : 'Feedback stays open until three days after the event, then shows all at once if five people or more answered. That way nobody can be picked out.'}</p></Card>
      ) : (
        <>
          <Card title="Was the day worth it?">
            <DataTable
              paginate={false}
              columns={[{ key: 'rate', label: 'Rating of the day' }, { key: 'n', label: 'People', align: 'right' }]}
              rows={(r.rates ?? []).map((n, i) => ({ id: String(i), rate: `${i + 1}${i === 0 ? ' (not really)' : i === 4 ? ' (very much)' : ''}`, n }))}
            />
          </Card>
          <Said project={project} kind="keep" canRemove={canRemove} title="What to keep" items={r.keep ?? []} />
          <Said project={project} kind="change" canRemove={canRemove} title="What to change" items={r.change ?? []} />
          {(r.ashlie ?? []).map((a) => (
            <Said key={a.team ?? ''} project={project} kind="ashlie" canRemove={canRemove} title={`ASHLIE in their words: ${a.team ?? 'other teams'}`} items={a.cards} none={a.people < 5 ? 'Fewer than five people, so not shown.' : undefined} />
          ))}
        </>
      )}
    </>
  );
}

function Said({ project, kind, canRemove, title, items, none = 'Nothing written.' }: { project: string; kind: 'ashlie' | 'keep' | 'change'; canRemove: boolean; title: string; items: string[]; none?: string }) {
  return (
    <Card title={title}>
      {items.length === 0 ? <p style={{ margin: 0 }}>{none}</p> : <BoundedList label={title} items={items.map((text, i) => ({ text, i }))} keyOf={(x) => String(x.i)} render={(x) => <><span className="app-congress-said">{x.text}</span>{canRemove && <Remove project={project} kind={kind} words={x.text} />}</>} />}
    </Card>
  );
}

export function CareTab({ project }: { project: string }) {
  const [open, setOpen] = useState(false);
  return (
    <RestrictedPanel title="Asked for a pastor" audience="Those who may read pastoral notes">
      {open ? <CareList project={project} /> : (
        <>
          <p style={{ margin: 0 }}>Members who asked for a pastor to contact them. Each time this list is opened, it is recorded.</p>
          <div><Button variant="secondary" onClick={() => setOpen(true)}>Open the list</Button></div>
        </>
      )}
    </RestrictedPanel>
  );
}

function CareList({ project }: { project: string }) {
  const care = useCare(project);
  const change = useChange(project);
  const qc = useQueryClient();
  if (care.isPending) return <LoadingState />;
  if (care.error) return <Notice tone="danger">{friendlyError(care.error)}</Notice>;
  return (
    <>
      {care.data.length === 0 && <p style={{ margin: 0 }}>Nobody is waiting.</p>}
      <ul className="app-journey">
        {care.data.map((x) => (
          <li key={x.id}>
            <span><Link to={`/members/${x.person_id}`}>{x.display_name}</Link><span className="type-caption"> · asked {day(x.asked_at)}</span></span>
            <Button
              size="sm"
              variant="secondary"
              disabled={change.isPending}
              aria-label={`Contacted: ${x.display_name}`}
              // Taken off the list here rather than read again, which would be logged as another opening.
              onClick={() => change.mutate({ fn: 'congress_care_done', args: { p_id: x.id } }, { onSuccess: () => qc.setQueryData(['congress', project, 'care'], care.data.filter((o) => o.id !== x.id)) })}
            >
              Contacted
            </Button>
          </li>
        ))}
      </ul>
      <p className="type-caption" style={{ margin: 0 }}>"Contacted" removes the request. Anything worth keeping belongs in the member's pastoral notes.</p>
      {change.error && <Notice tone="danger">{friendlyError(change.error)}</Notice>}
    </>
  );
}
