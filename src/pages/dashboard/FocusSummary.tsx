// -------------------------------------------------------------------------------------
// The four focus areas, this quarter or last, on the home page (migration 33). Counts
// only, from public.focus_areas_summary: for each area, the events that aimed at it and how far
// they achieved it, members growing in it (one-to-ones), teams that talked it through, and what
// the app already knows about the G-Squad in that area. No names. Read by every leader (migration
// 80), on the Church Dashboard or the welcome page; the database checks.
//
// Design (1 Dec 2026, TEC Design System): one card per area, each with an icon tile, the
// headline "events aiming at it" with a worded rating chip, two shared counts, the area's own
// measures ("x of y" as lime progress bars) and a line saying where the numbers come from.
// Cards share seven rows through CSS subgrid (app.css .app-focus-card) so every section lines
// up across cards; the row content and short labels come from data/focusCard.ts.
// -------------------------------------------------------------------------------------
import { useState, type ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { todayIso } from '../../data/sundays';
import { hasRole, useMe } from '../../auth/useMe';
import {
  previousQuarter,
  quarterName,
  quarterOf,
  readsFocusSummary,
  useFocusSummary,
  type FocusArea,
} from '../../data/focus';
import { MATURITY_READERS } from '../../data/maturity';
import { buildFocusCards, type FocusCardModel } from '../../data/focusCard';
import { LoadingState } from '../../components/LoadingState';

const { Card, Chip, Notice, Progress, Segmented } = TEC;

export function FocusSummaryCard() {
  const me = useMe();
  const reader = readsFocusSummary(me.data);
  const [thisQ] = useState(() => quarterOf(todayIso()));
  const lastQ = previousQuarter(thisQ);
  const [q, setQ] = useState(thisQ);
  const summary = useFocusSummary(q, reader);
  if (!reader) return null;
  const labels = [`This quarter (${quarterName(thisQ)})`, `Last quarter (${quarterName(lastQ)})`];

  return (
    <Card title="Four focus areas">
      <p className="type-caption" style={{ margin: 0 }}>
        Events are assessed on the four areas; people never are. Counts only.
        {/* The Maturity report has fewer readers than this card, so only they get the link. */}
        {hasRole(me.data, ...MATURITY_READERS) && (
          <>
            {' '}
            Growth in discipleship and leadership is in the <Link to="/maturity">quarterly Maturity report</Link>.
          </>
        )}
      </p>
      <Segmented label="Quarter" options={labels} value={q === thisQ ? labels[0] : labels[1]} onChange={(x) => setQ(x === labels[0] ? thisQ : lastQ)} />
      {summary.error && <Notice tone="danger">{friendlyError(summary.error)}</Notice>}
      {summary.isPending && <LoadingState />}
      {summary.data && (
        <div className="app-focus-cards">
          {buildFocusCards(summary.data).map((c) => (
            <AreaCard key={c.key} c={c} />
          ))}
        </div>
      )}
      <p className="type-caption" style={{ margin: 0 }}>
        Ratings come from each event&rsquo;s closing review on a 0&ndash;4 scale (Not achieved, A little, Partly, Mostly, Fully). Soul winning is
        counted, never named.
      </p>
    </Card>
  );
}

// Each area's icon: 2px stroke on a 24px grid like the TEC Icon set, which has no
// subject icons for these areas. Decorative: the card title names the area.
const AREA_ICON: Record<FocusArea, ReactNode> = {
  discipleship: (
    <>
      <path d="M12 21v-8" />
      <path d="M12 13c0-4 3-6 7-6 0 4-3 6-7 6z" />
      <path d="M12 11c0-3-2-5-7-5 0 3 2 5 7 5z" />
    </>
  ),
  assimilation: (
    <>
      <path d="M3 11l9-7 9 7" />
      <path d="M5 10v10h14V10" />
      <path d="M10 20v-5h4v5" />
    </>
  ),
  pastoral_care: <path d="M12 20s-7-4.5-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.5-7 10-7 10z" />,
  soul_winning: <path d="M12 3c1 3 5 5 5 10a5 5 0 0 1-10 0c0-3 2-4 2-6 1 1 2 2 3 2 0-2-1-4 0-6z" />,
};

// One focus area. The seven direct children are the seven shared rows; keep them in this
// order and keep the count of them at seven, or the cards stop lining up.
function AreaCard({ c }: { c: FocusCardModel }) {
  const headingId = `focus-${c.key}`;
  return (
    <section className={`app-focus-card app-focus-${c.key}`} aria-labelledby={headingId}>
      {/* 1. Icon tile, eyebrow and title */}
      <div className="app-focus-card-head">
        <span className="app-focus-icon" aria-hidden="true">
          <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
            {AREA_ICON[c.key]}
          </svg>
        </span>
        <div>
          <span className="app-focus-eyebrow">Focus area {c.number}</span>
          <h4 id={headingId}>{c.name}</h4>
        </div>
      </div>
      {/* 2. TEC's one-line description */}
      <p className="app-focus-short">{c.short}</p>
      {/* 3. Headline: events aiming at it, and how far they achieved it (in words). Stacked, with
          the chip at the foot of the row, so a long label never squeezes and numbers line up. */}
      <div className="app-focus-hero">
        <div>
          <span className="app-focus-big">{c.eventsAimed}</span>
          <span className="app-focus-big-label">
            Events aiming at it{c.eventsPrimary > 0 && ` (${c.eventsPrimary} primary)`}
          </span>
        </div>
        <Chip tone={c.rated.tone}>{c.rated.text}</Chip>
      </div>
      {/* 4. Two counts every area shares. Label (dt) before number (dd), as a dl expects; the
          number is pinned to the tile's foot in app.css so numbers line up across cards. */}
      <dl className="app-focus-pair">
        <div>
          <dt>Members growing in it</dt>
          <dd>{c.growing}</dd>
        </div>
        <div>
          <dt>Teams that talked it through</dt>
          <dd>{c.teams}</dd>
        </div>
      </dl>
      {/* 5. Group title and "x of y" progress bars, each in a fixed-height slot */}
      <div className="app-focus-measures">
        <span className="app-focus-group">{c.groupTitle}</span>
        {c.measures.map((m) => (
          <div key={m.label} className="app-focus-measure">
            <Progress label={m.label} value={m.value} max={m.max} />
          </div>
        ))}
      </div>
      {/* 6. Counted rows on a 40px rhythm (one line at normal size) */}
      <dl className="app-focus-rows">
        {c.rows.map((r) => (
          <div key={r.label}>
            <dt>{r.label}</dt>
            <dd className={r.muted ? 'is-muted' : undefined}>{r.value}</dd>
          </div>
        ))}
      </dl>
      {/* 7. Where the numbers come from */}
      <p className="app-focus-source">{c.source}</p>
    </section>
  );
}
