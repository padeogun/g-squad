// -------------------------------------------------------------------------------------
// Feedback review: the Operations Lead and G-Squad Coordinator see all app feedback
// submitted via the floating FeedbackButton. Others are redirected with a notice.
// Migration 57 (Paul, 4 Dec 2026): each item is marked done, with a note of the fix, once
// it is fixed or answered; Open shows what is left.
//
// RLS (migration 46) enforces this at the database; the page check is a courtesy.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { useFeedbackList, useMarkFeedback, type AppFeedback } from '../../data/feedback';
import { shortDate } from '../../data/sundays';
import { AutoText } from '../../components/AutoText';
import { LoadingState } from '../../components/LoadingState';

const { SectionHeading, Card, Notice, Chip, Button, Segmented } = TEC;

const CATEGORY_LABELS: Record<string, string> = {
  bug:        'Bug',
  suggestion: 'Suggestion',
  question:   'Question',
  other:      'Other',
};

function formatDate(iso: string) {
  return new Date(iso).toLocaleString('en-GB', {
    day: 'numeric', month: 'short', year: 'numeric',
    hour: '2-digit', minute: '2-digit',
  });
}

function categoryTone(cat: string): 'danger' | 'warn' | 'info' | undefined {
  if (cat === 'bug')        return 'danger';
  if (cat === 'suggestion') return 'info';
  return undefined;
}

export function Feedback() {
  const me = useMe();
  const list = useFeedbackList();

  const canReview = hasRole(me.data, 'operations_lead', 'gsquad_coordinator');
  const [view, setView] = useState<'open' | 'done' | 'all'>('open');

  if (me.isPending) return <LoadingState />;

  if (!canReview) {
    return (
      <>
        <SectionHeading eyebrow="Admin" title="App feedback" rule />
        <Notice tone="info">
          Feedback is reviewed by the Operations Lead and G-Squad Coordinator.
        </Notice>
      </>
    );
  }

  const items = list.data ?? [];
  const open = items.filter((f) => f.status !== 'done');
  const shown = view === 'open' ? open : view === 'done' ? items.filter((f) => f.status === 'done') : items;
  const openBugs = open.filter((f) => f.category === 'bug');
  const label = (k: 'open' | 'done' | 'all') =>
    k === 'open' ? `Open ${open.length}` : k === 'done' ? `Done ${items.length - open.length}` : `All ${items.length}`;

  return (
    <>
      <SectionHeading eyebrow="Admin" title="App feedback" rule>
        Feedback submitted by leaders via the Feedback button, newest first. Mark each one done when it is fixed or answered.
      </SectionHeading>

      {openBugs.length > 0 && (
        <Notice tone="warn" title={`${openBugs.length} bug report${openBugs.length === 1 ? '' : 's'} open`}>
          Mark a bug done once the fix is live, with a short note of what was fixed.
        </Notice>
      )}

      <Segmented
        label="Show"
        options={(['open', 'done', 'all'] as const).map(label)}
        value={label(view)}
        onChange={(v) => setView(v.startsWith('Open') ? 'open' : v.startsWith('Done') ? 'done' : 'all')}
      />

      {list.isPending && <LoadingState />}
      {list.isError  && <Notice tone="danger">{friendlyError(list.error)}</Notice>}

      {shown.length === 0 && !list.isPending && (
        <Card>
          <p style={{ margin: 0 }}>{view === 'open' ? 'Nothing open.' : 'No feedback here yet.'}</p>
        </Card>
      )}

      {shown.map((f: AppFeedback) => (
        <FeedbackItem key={f.id} f={f} />
      ))}
    </>
  );
}

// One piece of feedback, with "Mark done" (and a note of the fix) or "Open again".
function FeedbackItem({ f }: { f: AppFeedback }) {
  const mark = useMarkFeedback();
  const [closing, setClosing] = useState(false);
  const [note, setNote] = useState('');
  const done = f.status === 'done';
  return (
    <Card title={CATEGORY_LABELS[f.category] ?? f.category}>
      <div style={{ display: 'flex', flexWrap: 'wrap', gap: 'var(--space-2)', alignItems: 'center' }}>
        <Chip tone={categoryTone(f.category)}>{CATEGORY_LABELS[f.category] ?? f.category}</Chip>
        <Chip tone={done ? 'ok' : 'neutral'}>{done ? `Done ${f.done_at ? shortDate(f.done_at.slice(0, 10)) : ''}`.trim() : 'Open'}</Chip>
        {f.page_path && <span className="type-caption">{f.page_path}</span>}
      </div>
      <p style={{ margin: 0, whiteSpace: 'pre-wrap' }}>{f.body}</p>
      <p className="type-caption" style={{ margin: 0 }}>
        {formatDate(f.created_at)}
      </p>
      {done && f.fix_note && (
        <p style={{ margin: 0, whiteSpace: 'pre-wrap' }}>
          <strong>Fix: </strong>
          {f.fix_note}
        </p>
      )}
      {closing ? (
        <form
          className="app-form"
          onSubmit={(e) => {
            e.preventDefault();
            mark.mutate({ id: f.id, done: true, note }, { onSuccess: () => setClosing(false) });
          }}
        >
          <label className="tec-field" htmlFor={`fix-${f.id}`}>
            <span>
              What was fixed <span className="tec-hint">(optional, e.g. "Fixed in PR #64: the date now saves")</span>
            </span>
            <AutoText id={`fix-${f.id}`} maxLength={1000} value={note} onChange={(e) => setNote(e.target.value)} />
          </label>
          <div className="tec-row" style={{ padding: 0 }}>
            <Button type="submit" size="sm" variant="lime" icon="check" disabled={mark.isPending}>
              Mark done
            </Button>
            <Button type="button" size="sm" variant="quiet" onClick={() => setClosing(false)}>
              Cancel
            </Button>
          </div>
        </form>
      ) : (
        <div className="tec-row" style={{ padding: 0 }}>
          {done ? (
            <Button size="sm" variant="quiet" disabled={mark.isPending} onClick={() => mark.mutate({ id: f.id, done: false, note: '' })}>
              Open again
            </Button>
          ) : (
            <Button size="sm" variant="secondary" icon="check" onClick={() => setClosing(true)}>
              Mark done
            </Button>
          )}
        </div>
      )}
      {mark.isError && <Notice tone="danger">{friendlyError(mark.error)}</Notice>}
    </Card>
  );
}
