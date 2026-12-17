// -------------------------------------------------------------------------------------
// "Needs your attention" (Paul, 4 Dec 2026: Option B of the bounded-cards design, four rows).
// One card instead of six. On the dashboard it shows at most four rows, so it never grows
// with the list; the footer says how many there are and links to the full list at /attention.
// Every row uses the same four fixed columns (kind, what, detail, buttons) so the columns line
// up from row to row and with the 12-column page grid (Paul's geometric-alignment rule).
// With nothing waiting it shrinks to a single "Nothing waiting" line.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { useAttention } from '../../data/useAttention';
import { ATTENTION_TABS, actionLabel, attentionCounts, type AttentionAction, type AttentionItem, type AttentionTab } from '../../data/attention';
import { LoadingState } from '../../components/LoadingState';

const { Card, Button, Chip, Icon, Segmented } = TEC;

// The card's row budget on the dashboard (Paul: four rows per card).
export const ATTENTION_ROWS = 4;

export function AttentionInbox({ full = false }: { full?: boolean }) {
  const a = useAttention();
  const [tab, setTab] = useState<AttentionTab>('all');
  const [status, setStatus] = useState<{ text: string; tone: 'ok' | 'danger' } | null>(null);
  const navigate = useNavigate();

  const counts = attentionCounts(a.items);
  const inTab = tab === 'all' ? a.items : a.items.filter((i) => i.tab === tab);
  const shown = full ? inTab : inTab.slice(0, ATTENTION_ROWS);
  const decisions = a.items.filter((i) => i.priority === 0).length;

  // Nothing at all on the dashboard: one line, not an empty box.
  if (!full && !a.isPending && !a.error && a.items.length === 0)
    return (
      <div className="app-allclear" role="status">
        <span className="app-allclear-icon"><Icon name="check" /></span>
        <strong>Nothing waiting</strong>
        <span className="type-caption">Approvals, time off and notices for you will show here.</span>
      </div>
    );

  // The Segmented control works in labels; each label carries its count.
  const labelOf = (k: AttentionTab) => `${ATTENTION_TABS.find((t) => t.key === k)!.label} ${counts[k]}`;
  const press = async (act: AttentionAction) => {
    setStatus(null);
    // Migration 71: a to-do done on another page (the Deputy invitation) just opens it.
    if (act.source === 'link') {
      navigate(act.to);
      return;
    }
    try {
      const done = await a.run(act);
      if (done) setStatus({ text: done, tone: 'ok' });
    } catch (e) {
      setStatus({ text: friendlyError(e), tone: 'danger' });
    }
  };

  return (
    <Card
      title="Needs your attention"
      className="app-bounded"
      action={
        <Segmented
          label="Show"
          options={ATTENTION_TABS.map((t) => labelOf(t.key))}
          value={labelOf(tab)}
          onChange={(v) => setTab(ATTENTION_TABS.find((t) => v.startsWith(`${t.label} `))?.key ?? 'all')}
        />
      }
    >
      <p className="type-caption app-bounded-summary">
        {decisions ? `${decisions} waiting for your decision, oldest first` : 'Nothing to decide; notices and updates newest first'}
      </p>
      {a.isPending && <LoadingState />}
      <ul className={`app-inbox-rows${full ? '' : ' is-bounded'}`} aria-label="Needs your attention">
        {shown.map((i) => (
          <Row key={i.key} item={i} busy={a.busy} onPress={press} />
        ))}
        {!a.isPending && shown.length === 0 && <li className="app-inbox-empty">Nothing here.</li>}
      </ul>
      <div className="app-bounded-foot">
        {/* Review 60 W04: the count is plain text; results are announced once, errors as alerts. */}
        <span className="type-caption">
          {status ? (
            <span className={`is-${status.tone}`} role={status.tone === 'danger' ? 'alert' : 'status'}>{status.text}</span>
          ) : a.error ? (
            <span className="is-danger" role="alert">{friendlyError(a.error)}</span>
          ) : (
            `Showing ${shown.length} of ${inTab.length}`
          )}
        </span>
        {full ? (
          counts.notices > 1 && (
            <Button size="sm" variant="secondary" disabled={a.busy}
              onClick={() => a.markAllSeen(a.items.filter((i) => i.tab === 'notices')).catch((e) => setStatus({ text: friendlyError(e), tone: 'danger' }))}>
              Mark all notices seen
            </Button>
          )
        ) : tab === 'away' ? (
          <Link to="/absences">See who is away{a.awayToday ? ` · ${a.awayToday} away today` : ''} →</Link>
        ) : (
          inTab.length > shown.length && <Link to="/attention">See all {inTab.length} →</Link>
        )}
      </div>
    </Card>
  );
}

function Row({ item, busy, onPress }: { item: AttentionItem; busy: boolean; onPress: (a: AttentionAction) => void }) {
  return (
    <li className="app-inbox-row">
      <span className="app-inbox-tag"><Chip tone={item.tone}>{item.tag}</Chip></span>
      <span className="app-inbox-text" title={item.text}>
        {item.link ? <Link to={item.link}>{item.text}</Link> : item.text}
      </span>
      <span className="app-inbox-meta type-caption">{item.meta}</span>
      <span className="app-inbox-acts">
        {item.actions.map((act) => {
          const l = actionLabel(act);
          return (
            <Button key={act.do} size="sm" variant={l.variant} icon={l.icon} disabled={busy}
              aria-label={`${l.label}: ${item.tag}, ${item.subject}`} onClick={() => onPress(act)}>
              {l.label}
            </Button>
          );
        })}
      </span>
    </li>
  );
}
