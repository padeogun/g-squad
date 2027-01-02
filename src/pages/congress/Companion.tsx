// -------------------------------------------------------------------------------------
// The leaders' page for a Congress companion: /projects/<id>/companion (migration 95), reached
// from the event's own page.
//   Host          the event's owner, the Operations Lead or the G-Squad Coordinator: opens the
//                 links and moves every member's phone on, one card at a time
//   Cards         the same people: the words, questions and times on each card
//   Guests        invitations, tables, links to send and codes to print; a Team Lead sees and
//                 helps their own members
//   Next steps    steps members chose to share, for their Team Lead and the Coordinator
//   Teams' answers and Results   for the leadership
//   Pastor requests   for those who may read pastoral notes; every opening is logged
// The database decides who may do each; this page only offers it.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { formatWhen, isoToLondon, useProject, type Project } from '../../data/projects';
import { minutesFrom, nextStage, useChange, useCompanion, type CompanionPage } from '../../data/congress';
import { STAGES, cardTime, type CardWords, type StageKey } from '../../data/congressVisit';
import { AutoText } from '../../components/AutoText';
import { LoadingState } from '../../components/LoadingState';
import { PageHeader } from '../../components/PageHeader';
import { Tabs, type TabItem } from '../../components/Tabs';
import { NotFound } from '../NotFound';
import { GuestsTab } from './CompanionGuests';
import { CareTab, HuddlesTab, ResultsTab, StepsTab } from './CompanionAnswers';

const { Card, Notice, Button, Chip, Checkbox, TextField } = TEC;

export function Companion() {
  const { id = '' } = useParams();
  const project = useProject(id);
  const page = useCompanion(id, true);
  if (project.isPending || page.isPending) return <LoadingState variant="page" />;
  if (project.error) return <Notice tone="danger">{friendlyError(project.error)}</Notice>;
  const p = project.data;
  if (!p || !p.is_event || p.is_sunday_service) return <NotFound />;
  if (page.error && !page.data) return <Notice tone="danger">{friendlyError(page.error)}</Notice>;
  return <CompanionFor key={p.id} p={p} c={page.data!} />;
}

type TabId = 'host' | 'cards' | 'guests' | 'steps' | 'huddles' | 'results' | 'care';

function CompanionFor({ p, c }: { p: Project; c: CompanionPage }) {
  const [tab, setTab] = useState<TabId>(c.can_run ? 'host' : c.can_read ? 'results' : 'guests');
  const tabs: TabItem<TabId>[] = [
    ...(c.can_run ? ([{ id: 'host', label: 'Host' }, { id: 'cards', label: 'Cards' }] as const) : []),
    // Left out where they could only be empty: a leader with no members here, or nobody's Team Lead.
    ...(c.can_run || c.guests || !c.can_read ? ([{ id: 'guests', label: 'Guests', count: c.guests }] as const) : []),
    ...(c.steps || (!c.can_run && c.guests) ? ([{ id: 'steps', label: 'Next steps', count: c.steps }] as const) : []),
    { id: 'huddles', label: "Teams' answers" },
    ...(c.can_read ? ([{ id: 'results', label: 'Results' }] as const) : []),
    ...(c.can_care ? ([{ id: 'care', label: 'Pastor requests', count: c.care }] as const) : []),
  ];
  return (
    <>
      <PageHeader
        eyebrow="Members' companion"
        title={p.name}
        breadcrumb={[{ label: 'Projects and events', to: '/projects' }, { label: p.name, to: `/projects/${p.id}` }, { label: "Members' companion" }]}
      >
        {formatWhen(p.starts_at, p.ends_at)}
      </PageHeader>
      {!c.on ? (
        <StartCard p={p} c={c} />
      ) : (
        <>
          <Tabs label="Companion sections" items={tabs} value={tab} onChange={setTab} idPrefix="companion" />
          <div role="tabpanel" id={`companion-panel-${tab}`} aria-labelledby={`companion-tab-${tab}`} className="app-project-panel">
            {tab === 'host' && <HostTab p={p} c={c} />}
            {tab === 'cards' && <CardsTab p={p} cards={c.cards ?? []} />}
            {tab === 'guests' && <GuestsTab p={p} c={c} />}
            {tab === 'steps' && <StepsTab project={p.id} canRemove={!!c.can_remove_guest} />}
            {tab === 'huddles' && <HuddlesTab project={p.id} canReply={!!c.can_read} canRemove={!!c.can_remove} />}
            {tab === 'results' && <ResultsTab project={p.id} canRemove={!!c.can_remove} />}
            {tab === 'care' && <CareTab project={p.id} />}
          </div>
        </>
      )}
    </>
  );
}

function StartCard({ p, c }: { p: Project; c: CompanionPage }) {
  const change = useChange(p.id);
  return (
    <Card title="A companion for members' phones">
      <p style={{ margin: 0 }}>
        Each member gets a personal link: no app to install and no sign-in. On the day the host moves every phone on together, card by card.
      </p>
      {c.can_run ? (
        <div>
          <Button variant="primary" disabled={change.isPending} onClick={() => change.mutate({ fn: 'congress_start', args: { p_project: p.id } })}>Use it for this event</Button>
        </div>
      ) : (
        <p className="type-caption" style={{ margin: 0 }}>It isn't on for this event. Its owner, the Operations Lead or the G-Squad Coordinator can turn it on.</p>
      )}
      {change.error && <Notice tone="danger">{friendlyError(change.error)}</Notice>}
    </Card>
  );
}

// ---------- Host ----------
function HostTab({ p, c }: { p: Project; c: CompanionPage }) {
  const change = useChange(p.id);
  const [sure, setSure] = useState(false);
  const [v, setV] = useState({ place: c.place ?? '', theme: c.theme ?? '' });
  const stage = c.stage!;
  const title = (k: StageKey) => c.cards?.find((x) => x.key === k)?.title ?? '';
  const next = nextStage(stage);
  const live = ['approved', 'in_progress'].includes(p.status);
  const go = (to: StageKey) => change.mutate({ fn: 'congress_go', args: { p_project: p.id, p_stage: to } });
  return (
    <>
      {c.is_open && !live && p.status !== 'done' && (
        <Notice tone="warn" title="Members' links are paused">They work again once the event is approved. Changing its date or times sends it back for approval.</Notice>
      )}
      <Card title="On every phone now" action={<Chip tone={c.is_open ? 'ok' : 'neutral'}>{c.is_open ? 'Links open' : 'Links closed'}</Chip>}>
        <p className="type-heading" style={{ margin: 0 }} role="status">{title(stage)}</p>
        <div className="tec-row app-actions">
          {next && <Button variant="primary" disabled={change.isPending} onClick={() => go(next)}>Move everyone on to: {title(next)}</Button>}
          {stage !== 'pause' && <Button variant="secondary" disabled={change.isPending} onClick={() => go('pause')}>Phones away</Button>}
        </div>
        <p className="type-caption" style={{ margin: 0 }}>Phones follow within about 15 seconds. Anyone part-way through an answer gets a button instead, and can always look back at earlier cards.</p>
        <ol className="app-congress-run">
          {STAGES.map((k) => (
            <li key={k}>
              <span className="type-caption">{cardTime(p.starts_at, c.cards?.find((x) => x.key === k)?.minutes ?? null)}</span>
              <span>{title(k)}</span>
              {k === stage ? <Chip tone="app">Showing</Chip> : <Button size="sm" variant="quiet" disabled={change.isPending} aria-label={`Show ${title(k)}`} onClick={() => go(k)}>Show</Button>}
            </li>
          ))}
        </ol>
        {change.error && <Notice tone="danger">{friendlyError(change.error)}</Notice>}
      </Card>

      <Card title="Date, times and place">
        <p style={{ margin: 0 }}>
          <strong>{formatWhen(p.starts_at, p.ends_at)}.</strong> Members' pages, card times and clean-up all follow the event. <Link to={`/projects/${p.id}`}>Change its date or times on the event's page</Link>.
        </p>
        <div className="tec-fields">
          <TextField id="congress-place" label="Place" maxLength={200} value={v.place} onChange={(e) => setV({ ...v, place: e.target.value })} />
          <TextField id="congress-theme" label="Theme" maxLength={80} value={v.theme} onChange={(e) => setV({ ...v, theme: e.target.value })} />
        </div>
        <div>
          <Button variant="secondary" disabled={change.isPending || (v.place === (c.place ?? '') && v.theme === (c.theme ?? ''))} onClick={() => change.mutate({ fn: 'congress_save', args: { p_project: p.id, p_place: v.place, p_theme: v.theme } })}>
            Save place and theme
          </Button>
        </div>
      </Card>

      <Card title="Members' links">
        {c.is_open ? (
          <>
            <p style={{ margin: 0 }}>Links work until 45 days after the event. Closing them stops every link at once; opening again brings the same links back.</p>
            <div><Button variant="secondary" disabled={change.isPending} onClick={() => change.mutate({ fn: 'congress_open', args: { p_project: p.id, p_open: false } })}>Close all links</Button></div>
          </>
        ) : (
          <>
            <p style={{ margin: 0 }}>Links do nothing until you open them here.</p>
            <Checkbox
              label="Everyone invited is a sample member, or the go-live checklist is done and the privacy notice they have been given covers this Congress."
              checked={sure}
              onChange={(e) => setSure(e.target.checked)}
            />
            <div>
              <Button variant="primary" disabled={!sure || !live || change.isPending} onClick={() => change.mutate({ fn: 'congress_open', args: { p_project: p.id, p_open: true, p_confirmed: true } })}>Open the links</Button>
            </div>
            {!live && <p className="type-caption" style={{ margin: 0 }}>The event has to be approved first.</p>}
          </>
        )}
      </Card>
    </>
  );
}

// ---------- Cards ----------
const QUESTION: Record<string, string> = {
  new: 'Question for new members', serving: 'Question for serving members', leading: 'Question for those who lead', first: 'First question', second: 'Second question',
};

function CardsTab({ p, cards }: { p: Project; cards: CardWords[] }) {
  const [open, setOpen] = useState<StageKey | null>(null);
  return (
    <Card title="What members see">
      <p className="type-caption" style={{ margin: 0 }}>
        Change any words or times. Members see them within seconds on the day. The line on each card that says where answers go is fixed, because it is a promise.
      </p>
      <ol className="app-congress-run">
        {cards.map((k) => (
          <li key={k.key} className={open === k.key ? 'is-open' : undefined}>
            <span className="type-caption">{cardTime(p.starts_at, k.minutes)}</span>
            <span>{k.title}</span>
            <Button size="sm" variant="quiet" aria-expanded={open === k.key} aria-label={`Edit ${k.title}`} onClick={() => setOpen(open === k.key ? null : k.key)}>{open === k.key ? 'Close' : 'Edit'}</Button>
            {open === k.key && <CardForm p={p} card={k} onDone={() => setOpen(null)} />}
          </li>
        ))}
      </ol>
    </Card>
  );
}

function CardForm({ p, card, onDone }: { p: Project; card: CardWords; onDone: () => void }) {
  const change = useChange(p.id);
  const [v, setV] = useState({ ...card, subtitle: card.subtitle ?? '', body: card.body ?? '', time: cardTime(p.starts_at, card.minutes) });
  const start = isoToLondon(p.starts_at).time;
  const id = (x: string) => `congress-${card.key}-${x}`;
  const save = () =>
    change.mutate(
      {
        fn: 'congress_save_card',
        args: {
          p_project: p.id, p_key: card.key, p_title: v.title, p_subtitle: v.subtitle, p_body: v.body, p_questions: v.questions,
          // An untouched time keeps its minutes, so an event of more than one day isn't disturbed.
          // The function takes null for "no time"; the generated type doesn't say so.
          p_minutes: (v.time === cardTime(p.starts_at, card.minutes) ? card.minutes : minutesFrom(start, v.time)) as number,
        },
      },
      { onSuccess: onDone },
    );
  return (
    <div className="app-form">
      <div className="tec-fields">
        <TextField id={id('title')} label="Title" maxLength={80} value={v.title} onChange={(e) => setV({ ...v, title: e.target.value })} />
        <TextField id={id('time')} label="Time (optional)" type="time" value={v.time} onChange={(e) => setV({ ...v, time: e.target.value })} />
        <TextField id={id('sub')} label="Line under the title (optional)" maxLength={160} value={v.subtitle} onChange={(e) => setV({ ...v, subtitle: e.target.value })} />
      </div>
      <label className="tec-field" htmlFor={id('body')}>
        <span>Words on the card (optional) <span className="tec-hint">A line that starts with # is a heading</span></span>
        <AutoText id={id('body')} maxLength={4000} value={v.body} onChange={(e) => setV({ ...v, body: e.target.value })} />
      </label>
      {Object.keys(QUESTION).filter((q) => q in v.questions).map((q) => (
        <label key={q} className="tec-field" htmlFor={id(q)}>
          <span>{QUESTION[q]}</span>
          <AutoText id={id(q)} minRows={2} maxLength={400} value={v.questions[q]} onChange={(e) => setV({ ...v, questions: { ...v.questions, [q]: e.target.value } })} />
        </label>
      ))}
      {change.error && <Notice tone="danger">{friendlyError(change.error)}</Notice>}
      <div className="tec-row app-actions">
        <Button variant="primary" disabled={change.isPending || !v.title.trim() || Object.values(v.questions).some((q) => !q.trim())} onClick={save}>Save card</Button>
        <Button variant="quiet" onClick={onDone}>Cancel</Button>
      </div>
    </div>
  );
}
