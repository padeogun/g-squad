// -------------------------------------------------------------------------------------
// Feedback review: the Operations Lead and G-Squad Coordinator see all app feedback
// submitted via the floating FeedbackButton. Others are redirected with a notice.
//
// RLS (migration 46) enforces this at the database; the page check is a courtesy.
// -------------------------------------------------------------------------------------
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { useFeedbackList, type AppFeedback } from '../../data/feedback';
import { LoadingState } from '../../components/LoadingState';

const { SectionHeading, Card, Notice, Chip } = TEC;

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
  const bugs = items.filter((f) => f.category === 'bug');

  return (
    <>
      <SectionHeading eyebrow="Admin" title="App feedback" rule>
        Feedback submitted by leaders via the Feedback button, newest first.
      </SectionHeading>

      {bugs.length > 0 && (
        <Notice tone="warn" title={`${bugs.length} bug report${bugs.length === 1 ? '' : 's'} open`}>
          Bug reports are listed below. Raise a GitHub issue for any that need fixing.
        </Notice>
      )}

      {list.isPending && <LoadingState />}
      {list.isError  && <Notice tone="danger">{friendlyError(list.error)}</Notice>}

      {items.length === 0 && !list.isPending && (
        <Card>
          <p style={{ margin: 0 }}>No feedback yet.</p>
        </Card>
      )}

      {items.map((f: AppFeedback) => (
        <Card key={f.id} title={CATEGORY_LABELS[f.category] ?? f.category}>
          <div style={{ display: 'flex', gap: 'var(--space-2)', alignItems: 'center', marginBottom: 'var(--space-2)' }}>
            <Chip tone={categoryTone(f.category)}>
              {CATEGORY_LABELS[f.category] ?? f.category}
            </Chip>
            {f.page_path && (
              <span className="type-caption">{f.page_path}</span>
            )}
          </div>
          <p style={{ margin: 0, whiteSpace: 'pre-wrap' }}>{f.body}</p>
          <p className="type-caption" style={{ margin: 0 }}>
            {formatDate(f.created_at)}
          </p>
        </Card>
      ))}
    </>
  );
}
