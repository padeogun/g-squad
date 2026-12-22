// -------------------------------------------------------------------------------------
// One issue of The Greatness Brief (mockup "Newsletter content manager").
// Left: "This month at a glance" (headline, standfirst, inbox preview text, send date), then
// the issue as CARDS in the order the email shows them (migration 61). Editors drag a card by
// its handle or use Move up / Move down, take a card out, and add one back or add a card of
// their own (a title, words and an optional https button). Cards from the app (gatherings,
// celebrations, baptisms, team updates, Values in Action) let editors leave single items out;
// named items need the person's agreement (R18). Right: the approval steps and this leader's
// next action, team updates received, and after sending, counts only.
// Preview shows the exact email, made by the same code the Edge Function uses, in a sandboxed
// frame (no scripts). The database decides every change (issue_guard, migrations 27, 41, 61).
// -------------------------------------------------------------------------------------
import { useState, type ReactNode } from 'react';
import { Link, useParams } from 'react-router-dom';
import { useMutation } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { PageHeader } from '../../components/PageHeader';
import { useConfirm } from '../../components/ConfirmDialog';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { byId, useUnits } from '../../data/reference';
import { isoToLondon, useInputs } from '../../data/projects';
import { shortDate } from '../../data/sundays';
import {
  CARD_TITLES,
  effectiveLayout,
  isBuiltIn,
  itemKey,
  monthLabel,
  renderHtml,
  safeLink,
  visible,
  whenLabel,
  type IssueContent,
  type Item,
} from '../../../supabase/functions/_shared/newsletter.ts';
import {
  addableSections,
  addCard,
  approvalSteps,
  callSender,
  moveCard,
  removeCard,
  heldForSendNow,
  isSending,
  issueActions,
  STATUS_LABEL,
  STATUS_TONE,
  toggleExcluded,
  useIssue,
  useIssueContent,
  useIssues,
  useIssueStats,
  useRecipientCount,
  useRefreshIssue,
  useSettings,
  type Issue as IssueRow,
} from '../../data/newsletter';
import { useMe, type AppRole } from '../../auth/useMe';
import { NotFound } from '../NotFound';
import { LoadingState } from '../../components/LoadingState';
import { AutoText } from '../../components/AutoText';
// Migration 63: leader resources shown where they are needed.
import { ResourcesHere } from '../../components/ResourcesHere';

const { Card, Notice, Button, TextField, Chip, Stepper, Checkbox, SelectField } = TEC;

export function Issue() {
  const { id } = useParams();
  const me = useMe();
  const confirm = useConfirm();
  const issue = useIssue(id);
  const content = useIssueContent(id);
  const settings = useSettings();
  const recipients = useRecipientCount();
  const refresh = useRefreshIssue();
  const [preview, setPreview] = useState(false);
  const [note, setNote] = useState<string | null>(null);

  const roles = (me.data?.roles ?? []).map((r) => r.role as AppRole);
  const i = issue.data;
  const sendingNow = i ? isSending(i.send_started_at) : false;
  const can = i ? issueActions(i, roles, sendingNow) : null;

  // Status moves (submit, approve, send back) and Send now.
  const move = useMutation({
    mutationFn: async (patch: Partial<IssueRow>) => {
      const { error } = await supabase.from('newsletter_issues').update(patch).eq('id', id!).select('id').single();
      if (error) throw error;
      if (patch.send_now_at) {
        // Ask the sender straight away; if that fails the 15-minute job sends it anyway.
        await callSender({ action: 'tick' }).catch(() => undefined);
      }
    },
    onSuccess: () => refresh(id),
    // The content may have changed under the approver (Y01): show them the current version.
    onError: () => refresh(id),
  });
  const test = useMutation({
    mutationFn: () => callSender({ action: 'test', issue_id: id! }),
    onSuccess: (r) => setNote(`Test sent to ${r.sent ?? 0} address${r.sent === 1 ? '' : 'es'} on the test list.`),
  });

  if (issue.isPending || me.isPending) return <LoadingState variant="page" />;
  if (issue.error) return <Notice tone="danger">{friendlyError(issue.error)}</Notice>;
  if (!i || !can) return <NotFound />;

  const live = settings.data?.newsletter_live ?? false;
  // SECURITY REVIEW 18 (Y02): once sending has started the issue keeps its own mode.
  const mode = i.send_live ?? live;
  const audience = mode
    ? `Goes to ${recipients.data ?? '…'} G-Squad members`
    : `Test list only (${settings.data?.newsletter_test_recipients.length ?? 0} addresses) until sending to members is switched on`;

  return (
    <>
      <PageHeader
        eyebrow="The Greatness Brief · Editor"
        title={`${monthLabel(i.issue_month)} issue`}
        breadcrumb={[{ label: 'The Greatness Brief', to: '/newsletter' }, { label: `${monthLabel(i.issue_month)} issue` }]}
      >
        <span className="app-issue-meta">
          <Chip tone={STATUS_TONE[i.status]}>
            {STATUS_LABEL[i.status]}
            {i.status === 'sent' && i.sent_as_test ? ' (test list)' : ''}
          </Chip>
          <span>
            {i.status === 'sent' && i.sent_at
              ? `Sent ${shortDate(i.sent_at.slice(0, 10))}`
              : `${audience} · send date ${i.send_on ? shortDate(i.send_on) : 'not set'}`}
          </span>
        </span>
      </PageHeader>
      <ResourcesHere place="newsletter" />

      <div className="tec-row" style={{ padding: 0 }}>
        <Button variant="secondary" aria-expanded={preview} onClick={() => setPreview(!preview)}>
          {preview ? 'Close preview' : 'Preview email'}
        </Button>
        {can.test && (
          <Button variant="secondary" disabled={test.isPending} onClick={() => test.mutate()}>
            Send a test
          </Button>
        )}
        {can.submit && (
          <Button variant="primary" disabled={move.isPending} onClick={() => move.mutate({ status: 'awaiting_coordinator' })}>
            Send to G-Squad Coordinator
          </Button>
        )}
        {/* SECURITY REVIEW 18 (Y01): an approval names the version of the content on this page;
            the database refuses it if the content has changed since (the page then reloads it). */}
        {can.coordinatorApprove && (
          <Button
            variant="primary"
            disabled={move.isPending || !content.data?.version}
            onClick={() => move.mutate({ status: 'awaiting_pastor', approved_version: content.data!.version })}
          >
            Approve and send to the Resident Pastor
          </Button>
        )}
        {can.pastorApprove && (
          <Button
            variant="primary"
            disabled={move.isPending || !content.data?.version}
            onClick={() => move.mutate({ status: 'approved', approved_version: content.data!.version })}
          >
            Give final approval
          </Button>
        )}
        {(can.sendNow || can.retry) && (
          <Button
            variant="primary"
            disabled={move.isPending}
            onClick={async () => {
              if (
                await confirm({
                  title: mode ? 'Send to G-Squad members now?' : 'Send to test list now?',
                  message: mode
                    ? 'Send this issue to G-Squad members now?'
                    : 'Send this issue to the test list now?',
                  confirmLabel: can.retry ? 'Try sending again' : 'Send now',
                })
              ) {
                move.mutate({ send_now_at: new Date().toISOString() });
              }
            }}
          >
            {can.retry ? 'Try sending again' : 'Send now'}
          </Button>
        )}
      </div>
      {move.isError && <Notice tone="danger">{friendlyError(move.error)}</Notice>}
      {test.isError && <Notice tone="danger">{friendlyError(test.error)}</Notice>}
      {note && <Notice tone="ok">{note}</Notice>}
      {sendingNow && <Notice tone="info">This issue is being sent. It cannot be changed now.</Notice>}
      {/* Migration 41: approved after its send time, so it waits for the Coordinator. */}
      {!sendingNow && heldForSendNow(i, settings.data?.newsletter_send_hour ?? 9) && (
        <Notice tone="warn" title="Waiting for Send now">
          The Resident Pastor approved this issue after its send date, so it won't go out by itself. The G-Squad
          Coordinator sends it with Send now.
        </Notice>
      )}
      {i.status === 'approved' && i.send_error && !sendingNow && (
        <Notice tone="warn" title="Not finished sending">
          {i.send_error}.{' '}
          {i.send_attempts >= 5
            ? 'After 5 tries it has stopped. The G-Squad Coordinator can try sending again.'
            : i.send_live && !live
              ? 'Sending to members was switched off part-way; it carries on only if the G-Squad Coordinator switches it on again.'
              : 'It will try again within 15 minutes.'}
        </Notice>
      )}

      {preview && content.data && <PreviewCard content={content.data} />}

      <div className="app-project-grid">
        <div className="app-project-main">
          <GlanceCard key={i.updated_at} issue={i} canEdit={can.edit} onSaved={() => refresh(id)} />
          {content.error && <Notice tone="danger">{friendlyError(content.error)}</Notice>}
          {content.data && <CardsEditor key={`${i.updated_at}-${content.data.version}`} issue={i} content={content.data} canEdit={can.edit} onSaved={() => refresh(id)} />}
        </div>
        <aside className="app-project-side" aria-label="Approval and team updates">
          <Card title="Approval">
            <Stepper label="Approval" steps={approvalSteps(i.status)} />
            {i.coordinator_approved_at && <p className="type-caption" style={{ margin: 0 }}>Coordinator approved {shortDate(i.coordinator_approved_at.slice(0, 10))}.</p>}
            {i.pastor_approved_at && <p className="type-caption" style={{ margin: 0 }}>Resident Pastor approved {shortDate(i.pastor_approved_at.slice(0, 10))}.</p>}
            {can.sendBack && (
              <div>
                <Button variant="quiet" size="sm" disabled={move.isPending} onClick={() => move.mutate({ status: 'draft' })}>
                  Return to the editors
                </Button>
              </div>
            )}
          </Card>
          <TeamUpdatesCard projectId={i.project_id} />
          <LastPollCard issueMonth={i.issue_month} />
          {i.status === 'sent' && <StatsCard issueId={i.id} />}
        </aside>
      </div>
    </>
  );
}

// ---------- Preview: the exact email in a sandboxed frame ----------
function PreviewCard({ content }: { content: IssueContent }) {
  const html = renderHtml(content, { appUrl: window.location.origin, links: null, firstName: 'Ada' });
  return (
    <Card title="Email preview">
      <p className="type-caption" style={{ margin: 0 }}>
        As members will see it, with sample personal links. Celebrations and recognitions withdrawn before sending are left out.
      </p>
      {/* sandbox with no permissions: no scripts, no forms, links cannot open from the frame. */}
      <iframe className="app-email-frame" title="Email preview" sandbox="" srcDoc={html} />
    </Card>
  );
}

// Saves some of the issue's own fields; the database decides (editors only, sends an approved
// issue back to the Coordinator).
function useSaveIssue(issueId: string, onSaved: () => void) {
  return useMutation({
    mutationFn: async (patch: Partial<IssueRow>) => {
      const { error } = await supabase.from('newsletter_issues').update(patch).eq('id', issueId).select('id').single();
      if (error) throw error;
    },
    onSuccess: onSaved,
  });
}

// The words an approver would see change: shown beside Save once an issue has been approved.
const backNote = (issue: IssueRow, dirty: boolean) =>
  (issue.status === 'awaiting_pastor' || issue.status === 'approved') && dirty ? (
    <span className="type-caption">Saving sends the issue back to the G-Squad Coordinator.</span>
  ) : null;

// ---------- This month at a glance (always first in the email) ----------
function GlanceCard({ issue, canEdit, onSaved }: { issue: IssueRow; canEdit: boolean; onSaved: () => void }) {
  const start = {
    headline: issue.headline ?? '',
    standfirst: issue.standfirst ?? '',
    preheader: issue.preheader ?? '',
    send_on: issue.send_on ?? '',
  };
  const [v, setV] = useState(start);
  const [today] = useState(() => isoToLondon(new Date().toISOString()).date);
  const dirty = (Object.keys(start) as (keyof typeof start)[]).some((k) => v[k] !== start[k]);
  const save = useSaveIssue(issue.id, onSaved);
  return (
    <Card title="This month at a glance">
      <p className="type-caption" style={{ margin: 0 }}>
        Always at the top of the email, under the masthead.
      </p>
      <div className="app-form">
        <TextField id="is-head" label="Headline" maxLength={200} disabled={!canEdit} value={v.headline} onChange={(e) => setV({ ...v, headline: e.target.value })} />
        <TextField id="is-stand" label="Standfirst" hint="One or two sentences under the headline" maxLength={500} disabled={!canEdit} value={v.standfirst} onChange={(e) => setV({ ...v, standfirst: e.target.value })} />
        <TextField
          id="is-pre"
          label="Inbox preview text"
          hint="Shown after the subject in the inbox. Finish the subject's thought, up to 120 characters"
          maxLength={120}
          disabled={!canEdit}
          value={v.preheader}
          onChange={(e) => setV({ ...v, preheader: e.target.value })}
        />
        <TextField id="is-send" label="Send date" type="date" min={today} disabled={!canEdit} value={v.send_on} onChange={(e) => setV({ ...v, send_on: e.target.value })} />
        {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
        {canEdit && (
          <div className="tec-row" style={{ padding: 0 }}>
            <Button
              variant="primary"
              disabled={!dirty || save.isPending}
              onClick={() =>
                save.mutate({
                  headline: v.headline.trim() || null,
                  standfirst: v.standfirst.trim() || null,
                  preheader: v.preheader.trim() || null,
                  send_on: v.send_on || null,
                })
              }
            >
              Save
            </Button>
            {backNote(issue, dirty)}
          </div>
        )}
      </div>
    </Card>
  );
}

// ---------- The cards, in the email's order ----------
function CardsEditor({ issue, content, canEdit, onSaved }: { issue: IssueRow; content: IssueContent; canEdit: boolean; onSaved: () => void }) {
  // The order shown is the one saved; a move shows at once and is saved straight away.
  const [layout, setLayout] = useState(() => effectiveLayout(content));
  const [dragFrom, setDragFrom] = useState<number | null>(null);
  const [adding, setAdding] = useState('');
  const save = useMutation({
    mutationFn: async (next: string[]) => {
      const { error } = await supabase.from('newsletter_issues').update({ layout: next }).eq('id', issue.id).select('id').single();
      if (error) throw error;
    },
    onSuccess: onSaved,
    // Refused (or failed): show the saved order again.
    onError: () => setLayout(effectiveLayout(content)),
  });
  const apply = (next: string[]) => {
    setLayout(next);
    save.mutate(next);
  };
  // A card of the editors' own is a notice item, placed at the end of the issue.
  const newCard = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase
        .from('newsletter_items')
        .insert({ issue_id: issue.id, kind: 'notice', title: 'New card', body: 'Write this card.', position: Math.min(100, content.items.length + 1) })
        .select('id')
        .single();
      if (error) throw error;
      const next = addCard(layout, itemKey(data.id));
      const { error: e2 } = await supabase.from('newsletter_issues').update({ layout: next }).eq('id', issue.id).select('id').single();
      if (e2) throw e2;
    },
    onSuccess: () => {
      setAdding('');
      onSaved();
    },
  });

  const items = new Map(content.items.map((it) => [itemKey(it.id), it]));
  const titleOf = (k: string) => (isBuiltIn(k) ? CARD_TITLES[k] : items.get(k)?.title || 'Your card');
  const addable = addableSections(layout);
  const busy = save.isPending || newCard.isPending;

  return (
    <section className="app-nl-cards" aria-labelledby="nl-cards-h">
      <div className="app-nl-cards-head">
        <h2 id="nl-cards-h" className="app-issue-h" style={{ margin: 0 }}>
          The issue, card by card
        </h2>
        {canEdit && (
          <p className="type-caption" style={{ margin: 0 }}>
            In the order the email shows them. Drag a card by its handle, or use Move up and Move down. Changes save straight away
            {issue.status === 'awaiting_pastor' || issue.status === 'approved' ? ' and send the issue back to the G-Squad Coordinator' : ''}.
          </p>
        )}
      </div>
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      {layout.length === 0 && <p className="app-issue-empty">No cards. Add one below.</p>}
      <ol className="app-nl-list">
        {layout.map((k, n) => (
          <li
            key={k}
            className={`app-nl-card${dragFrom === n ? ' is-dragging' : ''}`}
            onDragOver={canEdit ? (e) => e.preventDefault() : undefined}
            onDrop={
              canEdit
                ? (e) => {
                    e.preventDefault();
                    if (dragFrom !== null && dragFrom !== n) apply(moveCard(layout, dragFrom, n));
                    setDragFrom(null);
                  }
                : undefined
            }
          >
            <div className="app-nl-card-head">
              {canEdit && (
                <span
                  className="app-nl-handle"
                  draggable
                  aria-hidden="true"
                  title="Drag to move"
                  onDragStart={(e) => {
                    e.dataTransfer.effectAllowed = 'move';
                    e.dataTransfer.setData('text/plain', k);
                    setDragFrom(n);
                  }}
                  onDragEnd={() => setDragFrom(null)}
                >
                  ⋮⋮
                </span>
              )}
              <span className="app-nl-card-pos" aria-hidden="true">
                {n + 1}
              </span>
              <h3 className="app-nl-card-title">{titleOf(k)}</h3>
              <Chip tone={isBuiltIn(k) ? (FROM_APP.has(k) ? 'app' : 'info') : 'neutral'}>{isBuiltIn(k) ? (FROM_APP.has(k) ? 'From the app' : 'Written here') : 'Your card'}</Chip>
              {canEdit && (
                <span className="app-nl-card-tools">
                  <button type="button" className="app-link-button" disabled={busy || n === 0} onClick={() => apply(moveCard(layout, n, n - 1))} aria-label={`Move up: ${titleOf(k)}`}>
                    Move up
                  </button>
                  <button
                    type="button"
                    className="app-link-button"
                    disabled={busy || n === layout.length - 1}
                    onClick={() => apply(moveCard(layout, n, n + 1))}
                    aria-label={`Move down: ${titleOf(k)}`}
                  >
                    Move down
                  </button>
                  {isBuiltIn(k) && (
                    <button type="button" className="app-link-button" disabled={busy} onClick={() => apply(removeCard(layout, k))} aria-label={`Take out of this issue: ${titleOf(k)}`}>
                      Take out
                    </button>
                  )}
                </span>
              )}
            </div>
            <div className="app-nl-card-body">
              <CardBody cardKey={k} issue={issue} content={content} item={items.get(k)} canEdit={canEdit} onSaved={onSaved} />
            </div>
          </li>
        ))}
      </ol>
      {canEdit && (
        <div className="app-nl-add">
          <SelectField
            id="nl-add"
            label="Add a card"
            value={adding}
            onChange={(e) => setAdding(e.target.value)}
            options={[
              { value: '', label: 'Choose a card' },
              { value: 'new', label: 'A new card of your own' },
              ...addable.map((k) => ({ value: k, label: `${CARD_TITLES[k]} (taken out)` })),
            ]}
          />
          <Button
            variant="secondary"
            icon="plus"
            disabled={!adding || busy}
            onClick={() => {
              if (adding === 'new') newCard.mutate();
              else {
                apply(addCard(layout, adding));
                setAdding('');
              }
            }}
          >
            Add card
          </Button>
          {newCard.isError && <Notice tone="danger">{friendlyError(newCard.error)}</Notice>}
        </div>
      )}
    </section>
  );
}

// Cards the app fills in by itself (the editors can leave single items out).
const FROM_APP = new Set(['gatherings', 'teams', 'celebrations', 'baptisms', 'wins']);

// "1 birthday", "2 birthdays".
const n = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`;

// ---------- One card's inside ----------
function CardBody({ cardKey, issue, content, item, canEdit, onSaved }: { cardKey: string; issue: IssueRow; content: IssueContent; item?: Item; canEdit: boolean; onSaved: () => void }) {
  switch (cardKey) {
    case 'one_ask':
      return <AskCard issue={issue} canEdit={canEdit} onSaved={onSaved} />;
    case 'pastor':
      return <PastorCard issue={issue} canEdit={canEdit} onSaved={onSaved} />;
    case 'gatherings':
    case 'teams':
    case 'celebrations':
    case 'baptisms':
      return <FromTheApp part={cardKey} issue={issue} content={content} canEdit={canEdit} onSaved={onSaved} />;
    case 'wins':
      return <WinsCard issue={issue} content={content} canEdit={canEdit} onSaved={onSaved} />;
    case 'poll':
      return <PollCard issue={issue} canEdit={canEdit} onSaved={onSaved} />;
    default:
      return item ? <OwnCard key={item.id} item={item} canEdit={canEdit} onSaved={onSaved} /> : null;
  }
}

// ---------- This month's one ask ----------
function AskCard({ issue, canEdit, onSaved }: { issue: IssueRow; canEdit: boolean; onSaved: () => void }) {
  const start = { title: issue.ask_title ?? '', body: issue.ask_body ?? '', label: issue.ask_label ?? '', url: issue.ask_url ?? '' };
  const [v, setV] = useState(start);
  const save = useSaveIssue(issue.id, onSaved);
  const dirty = (Object.keys(start) as (keyof typeof start)[]).some((k) => v[k] !== start[k]);
  const problem = buttonProblem(v.label, v.url) ?? (!v.title.trim() && (v.body.trim() || v.label.trim()) ? 'Give the ask a title.' : null);
  return (
    <div className="app-form">
      <p className="type-caption" style={{ margin: 0 }}>
        One action for everyone this month, shown on navy near the top. Leave the title empty to leave it out.
      </p>
      <TextField id="ask-title" label="The ask" hint="Six words or fewer" maxLength={80} disabled={!canEdit} value={v.title} onChange={(e) => setV({ ...v, title: e.target.value })} />
      <label className="tec-field" htmlFor="ask-body">
        <span>Why it matters, and when and where</span>
        <AutoText id="ask-body" minRows={2} maxLength={400} disabled={!canEdit} value={v.body} onChange={(e) => setV({ ...v, body: e.target.value })} />
      </label>
      <ButtonFields id="ask" label={v.label} url={v.url} disabled={!canEdit} onChange={(label, url) => setV({ ...v, label, url })} />
      {problem && dirty && <Notice tone="warn">{problem}</Notice>}
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      {canEdit && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Button
            variant="primary"
            disabled={!dirty || !!problem || save.isPending}
            onClick={() => {
              const title = v.title.trim() || null;
              save.mutate({
                ask_title: title,
                ask_body: title ? v.body.trim() || null : null,
                ask_label: title ? v.label.trim() || null : null,
                ask_url: title ? v.url.trim() || null : null,
              });
            }}
          >
            Save
          </Button>
          {backNote(issue, dirty)}
        </div>
      )}
    </div>
  );
}

// ---------- You choose next month (migration 62) ----------
// A question and two or three options. Members choose with one tap from their own email;
// editors see counts per option only, after sending and on next month's issue.
function PollCard({ issue, canEdit, onSaved }: { issue: IssueRow; canEdit: boolean; onSaved: () => void }) {
  const opts = issue.poll_options ?? [];
  const start = { question: issue.poll_question ?? '', o1: opts[0] ?? '', o2: opts[1] ?? '', o3: opts[2] ?? '' };
  const [v, setV] = useState(start);
  const save = useSaveIssue(issue.id, onSaved);
  const dirty = (Object.keys(start) as (keyof typeof start)[]).some((k) => v[k] !== start[k]);
  const options = [v.o1, v.o2, v.o3].map((x) => x.trim()).filter(Boolean);
  const problem = pollProblem(v.question, options);
  return (
    <div className="app-form">
      <p className="type-caption" style={{ margin: 0 }}>
        Members choose with one tap; choosing again changes their choice. You see totals only, never who chose what. Leave the
        question empty to leave the poll out.
      </p>
      <TextField id="poll-q" label="Question" hint="For example: What should January's issue cover?" maxLength={120} disabled={!canEdit} value={v.question} onChange={(e) => setV({ ...v, question: e.target.value })} />
      <div className="tec-fields" style={{ padding: 0 }}>
        <TextField id="poll-o1" label="Option 1" maxLength={40} disabled={!canEdit} value={v.o1} onChange={(e) => setV({ ...v, o1: e.target.value })} />
        <TextField id="poll-o2" label="Option 2" maxLength={40} disabled={!canEdit} value={v.o2} onChange={(e) => setV({ ...v, o2: e.target.value })} />
        <TextField id="poll-o3" label="Option 3 (optional)" maxLength={40} disabled={!canEdit} value={v.o3} onChange={(e) => setV({ ...v, o3: e.target.value })} />
      </div>
      {problem && dirty && <Notice tone="warn">{problem}</Notice>}
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      {canEdit && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Button
            variant="primary"
            disabled={!dirty || !!problem || save.isPending}
            onClick={() => {
              const q = v.question.trim();
              save.mutate({ poll_question: q || null, poll_options: q ? options : null });
            }}
          >
            Save
          </Button>
          {backNote(issue, dirty)}
        </div>
      )}
    </div>
  );
}

// ---------- A word from Pastor ----------
function PastorCard({ issue, canEdit, onSaved }: { issue: IssueRow; canEdit: boolean; onSaved: () => void }) {
  const start = { pastor_word: issue.pastor_word ?? '', pastor_name: issue.pastor_name ?? '' };
  const [v, setV] = useState(start);
  const save = useSaveIssue(issue.id, onSaved);
  const dirty = v.pastor_word !== start.pastor_word || v.pastor_name !== start.pastor_name;
  return (
    <div className="app-form">
      <label className="tec-field" htmlFor="is-word">
        <span>The Pastor's word</span>
        <AutoText id="is-word" minRows={3} maxLength={2000} disabled={!canEdit} value={v.pastor_word} onChange={(e) => setV({ ...v, pastor_word: e.target.value })} />
      </label>
      <TextField id="is-pname" label="Pastor's name" hint="Credited once, under the word" maxLength={100} disabled={!canEdit} value={v.pastor_name} onChange={(e) => setV({ ...v, pastor_name: e.target.value })} />
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      {canEdit && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Button
            variant="primary"
            disabled={!dirty || save.isPending}
            onClick={() => save.mutate({ pastor_word: v.pastor_word.trim() || null, pastor_name: v.pastor_name.trim() || null })}
          >
            Save
          </Button>
          {backNote(issue, dirty)}
        </div>
      )}
    </div>
  );
}

// The poll: empty (left out), or a question with two or three different options.
function pollProblem(question: string, options: string[]): string | null {
  if (!question.trim()) return options.length ? 'Add the question, or clear the options.' : null;
  if (options.length < 2) return 'Give at least two options.';
  // Review 70 (AA04): the database refuses invisible characters; say so before saving.
  if ([question, ...options].some((x) => /[\u00a0\u200b-\u200f\u2028\u2029\u202a-\u202e\u2060\ufeff]/.test(x))) return 'Remove the invisible characters (copied text can carry them).';
  if (new Set(options.map((o) => o.toLowerCase())).size !== options.length) return 'Each option must be different.';
  return null;
}

// A button's words and link: both or neither, and the link must be https.
function buttonProblem(label: string, url: string): string | null {
  const l = label.trim();
  const u = url.trim();
  if (!l && !u) return null;
  if (!l) return 'Give the button its words.';
  if (!u) return 'Give the button its link.';
  if (!safeLink(u)) return 'The link must start with https:// and have no spaces.';
  return null;
}

function ButtonFields({ id, label, url, disabled, onChange }: { id: string; label: string; url: string; disabled: boolean; onChange: (label: string, url: string) => void }) {
  return (
    <div className="tec-fields" style={{ padding: 0 }}>
      <TextField id={`${id}-label`} label="Button words (optional)" hint="Start with a verb: Save my place" maxLength={40} disabled={disabled} value={label} onChange={(e) => onChange(e.target.value, url)} />
      <TextField id={`${id}-url`} label="Button link" hint="https:// only" type="url" maxLength={500} disabled={disabled} value={url} onChange={(e) => onChange(label, e.target.value)} />
    </div>
  );
}

// ---------- Sections from the app ----------
function FromTheApp({ part, issue, content, canEdit, onSaved }: { part: 'gatherings' | 'teams' | 'celebrations' | 'baptisms'; issue: IssueRow; content: IssueContent; canEdit: boolean; onSaved: () => void }) {
  const save = useMutation({
    mutationFn: async (excluded: string[]) => {
      const { error } = await supabase.from('newsletter_issues').update({ excluded }).eq('id', issue.id).select('id').single();
      if (error) throw error;
    },
    onSuccess: onSaved,
  });
  const shown = visible(content);
  const toggle = (rowId: string, label: string, isOut: boolean | undefined) =>
    canEdit ? (
      <button type="button" className="app-link-button" disabled={save.isPending} onClick={() => save.mutate(toggleExcluded(issue.excluded, rowId))} aria-label={`${isOut ? 'Include' : 'Leave out'}: ${label}`}>
        {isOut ? 'Include' : 'Leave out'}
      </button>
    ) : null;
  const count = (kind: string) => content.celebrations.filter((c) => c.kind === kind).length;
  const error = save.isError ? <Notice tone="danger">{friendlyError(save.error)}</Notice> : null;

  if (part === 'gatherings')
    return (
      <>
        {error}
        {content.gatherings.length === 0 && <p className="app-issue-empty">No approved church events in {monthLabel(issue.issue_month)}. The card is left out of the email.</p>}
        <ul className="app-issue-list">
          {content.gatherings.map((g) => (
            <li key={g.id} className={g.excluded ? 'is-out' : undefined}>
              <span>
                <strong>{g.name}</strong>
                <br />
                <span className="type-caption">{[whenLabel(g.starts_at), g.site].filter(Boolean).join(' · ')}</span>
              </span>
              {g.excluded && <Chip tone="neutral">Left out</Chip>}
              {toggle(g.id, g.name, g.excluded)}
            </li>
          ))}
        </ul>
        <p className="type-caption" style={{ margin: 0 }}>
          Soonest first, each with an "I'll be there" button. In the email: {n(shown.gatherings.length, 'gathering', 'gatherings')}.
        </p>
      </>
    );
  if (part === 'teams')
    return (
      <>
        {error}
        {content.team_updates.length === 0 && <p className="app-issue-empty">No team updates received yet. The card is left out of the email until one arrives.</p>}
        <ul className="app-issue-list">
          {content.team_updates.map((t) => (
            <li key={t.id} className={t.excluded ? 'is-out' : undefined}>
              <span>
                <strong>{t.unit ?? 'Team'}</strong>
                <br />
                <span className="app-issue-body">{t.body}</span>
              </span>
              {t.excluded && <Chip tone="neutral">Left out</Chip>}
              {toggle(t.id, t.unit ?? 'Team update', t.excluded)}
            </li>
          ))}
        </ul>
      </>
    );
  if (part === 'celebrations')
    return (
      <p className="app-issue-empty">
        {n(count('birthday'), 'birthday', 'birthdays')}, {n(count('anniversary'), 'anniversary', 'anniversaries')},{' '}
        {n(count('new_member'), 'new member', 'new members')}. Only members who chose to share, by first name and initial, day and month.
      </p>
    );
  return (
    <p className="app-issue-empty">
      Last month: {content.baptisms.water} in water, {content.baptisms.holy_spirit} of the Holy Spirit. Counts only, never names; left out when both are none.
    </p>
  );
}

// ---------- Wins and testimonies: typed wins (R18) and Values in Action ----------
function WinsCard({ issue, content, canEdit, onSaved }: { issue: IssueRow; content: IssueContent; canEdit: boolean; onSaved: () => void }) {
  const blank = { title: '', body: '', names_a_person: false, agreement_ticked: false };
  const [v, setV] = useState(blank);
  const save = useMutation({
    mutationFn: async (excluded: string[]) => {
      const { error } = await supabase.from('newsletter_issues').update({ excluded }).eq('id', issue.id).select('id').single();
      if (error) throw error;
    },
    onSuccess: onSaved,
  });
  const add = useMutation({
    mutationFn: async () => {
      const { error } = await supabase.from('newsletter_items').insert({
        issue_id: issue.id,
        kind: 'win',
        title: v.title.trim() || null,
        body: v.body.trim(),
        names_a_person: v.names_a_person,
        agreement_ticked: v.names_a_person && v.agreement_ticked,
        position: Math.min(100, content.items.length + 1),
      });
      if (error) throw error;
    },
    onSuccess: () => {
      setV(blank);
      onSaved();
    },
  });
  const wins = content.items.filter((i) => i.kind === 'win');
  return (
    <>
      {wins.length === 0 && content.recognitions.length === 0 && <p className="app-issue-empty">Nothing yet. The card is left out of the email until there is a win.</p>}
      {wins.map((it) => (
        <ItemBox key={it.id} item={it} canEdit={canEdit} onSaved={onSaved} kindLabel="Win or testimony" />
      ))}
      {content.recognitions.length > 0 && (
        <ul className="app-issue-list">
          {content.recognitions.map((r) => (
            <li key={r.id} className={r.excluded ? 'is-out' : undefined}>
              <span>
                <span className="app-value-letter" aria-hidden="true">
                  {r.letter}
                </span>{' '}
                <strong>{r.name}</strong>: {r.description}
              </span>
              {r.excluded ? <Chip tone="neutral">Left out</Chip> : <Chip tone="ok">Agreed to share</Chip>}
              {canEdit && (
                <button
                  type="button"
                  className="app-link-button"
                  disabled={save.isPending}
                  onClick={() => save.mutate(toggleExcluded(issue.excluded, r.id))}
                  aria-label={`${r.excluded ? 'Include' : 'Leave out'}: ${r.name}'s recognition`}
                >
                  {r.excluded ? 'Include' : 'Leave out'}
                </button>
              )}
            </li>
          ))}
        </ul>
      )}
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      {canEdit && (
        <details className="app-details">
          <summary>Add a win or testimony</summary>
          <div className="app-form">
            <TextField id="win-title" label="Title (optional)" maxLength={200} value={v.title} onChange={(e) => setV({ ...v, title: e.target.value })} />
            <label className="tec-field" htmlFor="win-body">
              <span>Text</span>
              <AutoText id="win-body" minRows={2} maxLength={2000} value={v.body} onChange={(e) => setV({ ...v, body: e.target.value })} />
            </label>
            <NamedFields id="win" named={v.names_a_person} agreed={v.agreement_ticked} onChange={(named, agreed) => setV({ ...v, names_a_person: named, agreement_ticked: agreed })} />
            {add.isError && <Notice tone="danger">{friendlyError(add.error)}</Notice>}
            <div>
              <Button variant="secondary" disabled={!v.body.trim() || add.isPending} onClick={() => add.mutate()}>
                Add
              </Button>
            </div>
          </div>
        </details>
      )}
    </>
  );
}

function NamedFields({ id, named, agreed, onChange }: { id: string; named: boolean; agreed: boolean; onChange: (named: boolean, agreed: boolean) => void }) {
  return (
    <>
      <Checkbox id={`${id}-named`} label="It names or identifies a person" checked={named} onChange={(e) => onChange(e.target.checked, agreed)} />
      {named && <Checkbox id={`${id}-agreed`} label="They agreed to share it" checked={agreed} onChange={(e) => onChange(named, e.target.checked)} />}
    </>
  );
}

// A typed item as saved: its words, the R18 agreement, and Remove.
function ItemBox({ item, canEdit, onSaved, kindLabel, children }: { item: Item; canEdit: boolean; onSaved: () => void; kindLabel: string; children?: ReactNode }) {
  const change = useItemChange(onSaved);
  const confirm = useConfirm();
  return (
    <div className="app-issue-item">
      <span className="app-issue-item-kind">{kindLabel}</span>
      {item.title && <strong>{item.title}</strong>}
      <span className="app-issue-body">{item.body}</span>
      {children}
      {item.names_a_person && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Checkbox
            id={`ag-${item.id}`}
            label="The person named agreed to share this"
            checked={!!item.agreement_ticked}
            disabled={!canEdit || change.isPending}
            onChange={(e) => change.mutate({ itemId: item.id, patch: { agreement_ticked: e.target.checked } })}
          />
          {!item.agreement_ticked && <Chip tone="danger">Needed before approval</Chip>}
        </div>
      )}
      {canEdit && (
        <div>
          <button
            type="button"
            className="app-link-button"
            disabled={change.isPending}
            onClick={async () => {
              if (
                await confirm({
                  title: 'Remove this item?',
                  message: 'This removes the item from this newsletter issue.',
                  confirmLabel: 'Remove',
                  tone: 'danger',
                })
              ) {
                change.mutate({ itemId: item.id, remove: true });
              }
            }}
          >
            Remove
          </button>
        </div>
      )}
      {change.isError && <Notice tone="danger">{friendlyError(change.error)}</Notice>}
    </div>
  );
}

type ItemPatch = { agreement_ticked?: boolean; title?: string | null; body?: string; link_label?: string | null; link_url?: string | null; names_a_person?: boolean };
function useItemChange(onSaved: () => void) {
  return useMutation({
    mutationFn: async ({ itemId, patch, remove }: { itemId: string; patch?: ItemPatch; remove?: boolean }) => {
      const q = remove ? supabase.from('newsletter_items').delete().eq('id', itemId) : supabase.from('newsletter_items').update(patch!).eq('id', itemId);
      const { error } = await q.select('id').single();
      if (error) throw error;
    },
    onSuccess: onSaved,
  });
}

// ---------- A card of the editors' own (a notice item, migration 61) ----------
function OwnCard({ item, canEdit, onSaved }: { item: Item; canEdit: boolean; onSaved: () => void }) {
  const start = {
    title: item.title ?? '',
    body: item.body,
    label: item.link_label ?? '',
    url: item.link_url ?? '',
    named: !!item.names_a_person,
    agreed: !!item.agreement_ticked,
  };
  const [v, setV] = useState(start);
  const change = useItemChange(onSaved);
  const confirm = useConfirm();
  const dirty = (Object.keys(start) as (keyof typeof start)[]).some((k) => v[k] !== start[k]);
  const problem = !v.title.trim() ? 'Give the card a title.' : !v.body.trim() ? 'Write the card.' : buttonProblem(v.label, v.url);
  if (!canEdit) {
    return (
      <ItemBox item={item} canEdit={false} onSaved={onSaved} kindLabel="Your card">
        {item.link_label && item.link_url && <span className="type-caption">Button: {item.link_label} ({item.link_url})</span>}
      </ItemBox>
    );
  }
  return (
    <div className="app-form">
      <TextField id={`own-t-${item.id}`} label="Card title" maxLength={200} value={v.title} onChange={(e) => setV({ ...v, title: e.target.value })} />
      <label className="tec-field" htmlFor={`own-b-${item.id}`}>
        <span>Words</span>
        <AutoText id={`own-b-${item.id}`} minRows={3} maxLength={2000} value={v.body} onChange={(e) => setV({ ...v, body: e.target.value })} />
      </label>
      <ButtonFields id={`own-${item.id}`} label={v.label} url={v.url} disabled={false} onChange={(label, url) => setV({ ...v, label, url })} />
      {/* Review 69 (Z05): once saved as naming a person, it stays so (the database refuses unticking). */}
      <NamedFields id={`own-${item.id}`} named={v.named} agreed={v.agreed} onChange={(named, agreed) => setV({ ...v, named: start.named || named, agreed })} />
      {v.named && !v.agreed && <Chip tone="danger">Agreement needed before approval</Chip>}
      {problem && dirty && <Notice tone="warn">{problem}</Notice>}
      {change.isError && <Notice tone="danger">{friendlyError(change.error)}</Notice>}
      <div className="tec-row" style={{ padding: 0 }}>
        <Button
          variant="primary"
          disabled={!dirty || !!problem || change.isPending}
          onClick={() =>
            change.mutate({
              itemId: item.id,
              patch: {
                title: v.title.trim(),
                body: v.body.trim(),
                link_label: v.label.trim() || null,
                link_url: v.url.trim() || null,
                names_a_person: v.named,
                agreement_ticked: v.named && v.agreed,
              },
            })
          }
        >
          Save card
        </Button>
        <Button
          variant="quiet"
          disabled={change.isPending}
          onClick={async () => {
            if (
              await confirm({
                title: 'Delete this card?',
                message: 'This permanently deletes this card from the issue.',
                confirmLabel: 'Delete card',
                tone: 'danger',
              })
            ) {
              change.mutate({ itemId: item.id, remove: true });
            }
          }}
        >
          Delete card
        </Button>
      </div>
    </div>
  );
}

// ---------- Team updates (asked of every Team Lead, due by the 25th) ----------
function TeamUpdatesCard({ projectId }: { projectId: string }) {
  const inputs = useInputs(projectId);
  const units = useUnits();
  const unitMap = byId(units.data);
  const list = inputs.data ?? [];
  const received = list.filter((x) => x.display_status === 'received').length;
  return (
    <Card title="Team updates">
      {inputs.isPending && <LoadingState />}
      {inputs.data && list.length === 0 && <p style={{ margin: 0 }}>No team updates requested.</p>}
      {list.length > 0 && (
        <>
          <p className="type-caption" style={{ margin: 0 }}>
            {received} of {list.length} in · due {list[0].due_on ? shortDate(list[0].due_on) : ''}
          </p>
          <ul className="app-issue-list">
            {list.map((x) => (
              <li key={x.id!}>
                <span>{unitMap.get(x.unit_id ?? '')?.name ?? x.title}</span>
                <Chip tone={x.display_status === 'received' ? 'ok' : x.display_status === 'overdue' ? 'warn' : 'info'}>
                  {x.display_status === 'received' ? 'Received' : x.display_status === 'overdue' ? 'Overdue' : 'Requested'}
                </Chip>
              </li>
            ))}
          </ul>
        </>
      )}
      <Link to={`/projects/${projectId}#inputs`}>Request or remove updates</Link>
    </Card>
  );
}

// ---------- After sending: counts only ----------
function StatsCard({ issueId }: { issueId: string }) {
  const stats = useIssueStats(issueId, true);
  const total = (item: string) => (stats.data ?? []).filter((s) => s.item === item).reduce((n, s) => n + s.total, 0);
  const poll = (stats.data ?? []).filter((s) => s.item === 'poll');
  return (
    <Card title="Response">
      {stats.error && <Notice tone="danger">{friendlyError(stats.error)}</Notice>}
      <div className="app-issue-stats">
        <span>
          <strong>{total('delivered')}</strong> received
        </span>
        <span>
          <strong>{total('rsvp')}</strong> RSVPs
        </span>
        <span>
          <strong>{total('reaction')}</strong> reactions
        </span>
      </div>
      {poll.length > 0 && (
        <>
          <h3 className="app-issue-h">You choose next month</h3>
          <PollTotals rows={poll} />
        </>
      )}
      <p className="type-caption" style={{ margin: 0 }}>
        Counts only. Editors never see who responded.
      </p>
    </Card>
  );
}

// ---------- The poll's totals, most chosen first (counts only) ----------
function PollTotals({ rows }: { rows: { label: string; total: number }[] }) {
  const sorted = [...rows].sort((a, b) => b.total - a.total);
  return (
    <ul className="app-issue-list">
      {sorted.map((r, k) => (
        <li key={r.label}>
          <span>{r.label}</span>
          {k === 0 && sorted.length > 1 && r.total > sorted[1].total && <Chip tone="ok">Most chosen</Chip>}
          <strong>{r.total}</strong>
        </li>
      ))}
    </ul>
  );
}

// ---------- Last month's poll, to plan this issue (migration 62) ----------
function LastPollCard({ issueMonth }: { issueMonth: string }) {
  const issues = useIssues();
  // The issue for the month before this one, if it was sent.
  const [y, m] = issueMonth.split('-').map(Number);
  const prev = `${m === 1 ? y - 1 : y}-${String(m === 1 ? 12 : m - 1).padStart(2, '0')}-01`;
  const last = (issues.data ?? []).find((x) => x.issue_month === prev && x.status === 'sent' && x.poll_question);
  const stats = useIssueStats(last?.id, !!last);
  const rows = (stats.data ?? []).filter((s) => s.item === 'poll');
  if (!last) return null;
  return (
    <Card title="Last month's poll">
      <p style={{ margin: 0 }}>{last.poll_question}</p>
      {stats.error && <Notice tone="danger">{friendlyError(stats.error)}</Notice>}
      {stats.data && rows.length === 0 && <p className="app-issue-empty">Nobody chose yet.</p>}
      {rows.length > 0 && <PollTotals rows={rows} />}
      <p className="type-caption" style={{ margin: 0 }}>
        Counts only, from {monthLabel(prev)}'s issue.
      </p>
    </Card>
  );
}
