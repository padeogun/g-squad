// -------------------------------------------------------------------------------------
// A member's Congress companion: /c/<token>, opened from their own link or printed code
// (migration 95). Public, because members do not sign in; the congress-link Edge Function asks
// the database what the link may show and do.
//
// The page follows the host: on the day it checks every 15 seconds, only while it is on screen,
// and moves to the card the host has chosen. It never moves on someone who is typing or part-way
// through their next step; they get a button instead. Earlier cards stay open to look back at.
//
// Each card ends with a line that says where the answer goes. Those lines are promises, so they
// are written here with the code that keeps them, not in the words the host can edit.
// -------------------------------------------------------------------------------------
import { useEffect, useId, useRef, useState, type ReactNode } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useParams } from 'react-router-dom';
import { TEC, tecMark } from '../../design-system';
import { AutoText } from '../../components/AutoText';
import { applySkin, storedSkin } from '../../lib/skins';
import { formatWhen } from '../../data/projects';
import {
  AREAS, PARTS, STAGES, STEPS, askCongress, cardTime, checkEvery, clearNotes, isArea, isStep, readNotes, stepsFor, writeNotes,
  type Answer, type AreaKey, type CardWords, type Notes, type Part, type ProgressKey, type StageKey, type Visit,
} from '../../data/congressVisit';

const { Card, Notice, Button, Checkbox, SelectField, ASHLIE } = TEC;

export function CongressVisit() {
  const { token = '' } = useParams();
  // The Congress has its own look (Mist TEC), whatever this device's leader chose for the app.
  useEffect(() => {
    applySkin('mist-tec');
    return () => applySkin(storedSkin());
  }, []);
  const visit = useQuery({
    queryKey: ['congress-visit', token],
    queryFn: () => askCongress(token),
    staleTime: 0,
    refetchOnWindowFocus: true, // back from a locked screen: catch up at once
    // TanStack Query pauses this while the page is hidden, which saves battery and signal.
    refetchInterval: (q) => (q.state.data?.state === 'ok' ? checkEvery(q.state.data) : false),
  });
  const v = visit.data;
  return (
    <main className="app-link-page app-congress">
      <div>
        <header className="app-congress-head">
          <img src={tecMark} alt="The Elevation Church" width={40} height={40} />
          <div>
            <h1 className="app-link-title">{v?.state === 'ok' ? v.event : 'G-Squad Congress'}</h1>
            {v?.state === 'ok' && v.theme && <p className="type-caption">{v.theme}</p>}
          </div>
        </header>
        {visit.isPending && <p role="status">One moment…</p>}
        {!v && visit.error && (
          <>
            <Notice tone="danger">We couldn't open your page. Check your internet and try again.</Notice>
            <Button variant="secondary" onClick={() => void visit.refetch()}>Try again</Button>
          </>
        )}
        {v?.state === 'invalid' && (
          <Notice tone="warn" title="This link isn't open">
            It may not be open yet, or it may have ended or been replaced. Your Team Lead can give you a new one.
          </Notice>
        )}
        {v?.state === 'ok' && <Day key={v.ref} token={token} v={v} offline={!!visit.error} />}
      </div>
    </main>
  );
}

function Day({ token, v, offline }: { token: string; v: Visit; offline: boolean }) {
  const qc = useQueryClient();
  const [notes, setNotes] = useState<Notes>(() => readNotes(v.ref));
  // The card a member opened for themselves; null follows the host.
  const [own, setOwn] = useState<StageKey | null>(null);
  const [lastStage, setLastStage] = useState(v.stage);
  const [forgotten, setForgotten] = useState(false);
  // A choice made on "My next step" but not sent yet (review 115 R14).
  const [unsent, setUnsent] = useState(false);
  const top = useRef<HTMLDivElement>(null);

  if (v.stage !== lastStage) {
    // The host moved on. Someone writing keeps their card and gets a button to follow.
    const writing = document.activeElement instanceof HTMLTextAreaElement;
    const midStep = (own ?? lastStage) === 'step' && (unsent || (v.feedback_open && !notes.gave && (notes.page === 1 || notes.page === 2)));
    setOwn(writing || midStep ? (own ?? lastStage) : null);
    setLastStage(v.stage);
  }
  const shown = own ?? v.stage;
  const card = v.cards.find((c) => c.key === shown);

  // The newest notes, so an answer that arrives while someone types doesn't undo their words.
  const latest = useRef(notes);
  const change = (part: Partial<Notes>) => {
    const next = { ...latest.current, ...part };
    latest.current = next;
    setNotes(next);
    setForgotten(false);
    writeNotes(v.ref, next, v.ends_at);
  };
  const send = useMutation({
    // This page says for itself what was saved; the leaders' banner isn't on it.
    meta: { banner: false },
    mutationFn: (a: { action: string; data?: Record<string, string | number | boolean> }) => askCongress(token, a.action, a.data),
    onSuccess: (answer) => qc.setQueryData<Answer>(['congress-visit', token], answer),
  });
  const open = (key: StageKey) => {
    setOwn(key === v.stage ? null : key);
    setUnsent(false);
    send.reset();
    top.current?.focus();
  };

  const reached = STAGES.slice(0, v.reached);
  const p: CardProps = { v, notes, change, send: (action, data, after) => send.mutate({ action, data }, { onSuccess: (r) => r.state === 'ok' && after?.(r) }), busy: send.isPending, open, setUnsent };
  return (
    <>
      {offline && <Notice tone="warn">No connection just now. What you write is kept on this phone; it will catch up when you're back online.</Notice>}
      {own !== null && own !== v.stage && (
        <Button variant="lime" onClick={() => open(v.stage)}>Go to where we are now</Button>
      )}
      <div ref={top} tabIndex={-1} className="app-link-body" aria-live="polite">
        {card && <CardFor card={card} {...p} />}
        {send.error && <Notice tone="danger">That wasn't sent. Check your internet and try again.</Notice>}
      </div>
      {reached.length > 1 && (
        <nav aria-label="The day so far">
          <Card title="The day so far">
            <ol className="app-congress-day">
              {reached.map((key) => {
                const c = v.cards.find((x) => x.key === key);
                return (
                  <li key={key}>
                    <button type="button" aria-current={key === shown ? 'step' : undefined} onClick={() => open(key)}>
                      <span className="type-caption">{c && cardTime(v.starts_at, c.minutes)}</span>
                      <span>{c?.title}</span>
                    </button>
                  </li>
                );
              })}
            </ol>
          </Card>
        </nav>
      )}
      <details className="app-congress-about">
        <summary>About this page and your answers</summary>
        <p>
          This page is yours, so please don't pass the link on. It works until 45 days after the Congress. The leader who made your link could open it
          and answer for you, so it never shows your next step, your feedback or a request for a pastor. Those, and your notes, show only on this phone: if you
          share the phone, clear them below when you finish. What you send
          is kept by The Elevation Church Manchester. Ask the G-Squad Coordinator to see it or to remove it.
        </p>
        <Button size="sm" variant="secondary" onClick={() => { clearNotes(v.ref); latest.current = readNotes(v.ref); setNotes(latest.current); setForgotten(true); }}>
          Clear my notes from this phone
        </Button>
        {forgotten && <p role="status">Cleared from this phone.</p>}
      </details>
    </>
  );
}

// ---- One card -------------------------------------------------------------------------------
interface CardProps {
  v: Visit;
  notes: Notes;
  change: (part: Partial<Notes>) => void;
  send: (action: string, data?: Record<string, string | number | boolean>, after?: (v: Visit) => void) => void;
  busy: boolean;
  open: (key: StageKey) => void;
  setUnsent: (on: boolean) => void;
}

function CardFor({ card, ...p }: CardProps & { card: CardWords }) {
  const { v } = p;
  // "My next step" has pages of its own after the first, with their own headings.
  if (card.key === 'step' && p.notes.page > 0) return <StepPages card={card} {...p} />;
  const bodies: Record<StageKey, () => { body: ReactNode; where?: string }> = {
    before: () => ({ body: <Before {...p} />, where: "We keep: whether you're coming, and this answer. It isn't added to your member record." }),
    door: () => ({ body: <Door {...p} />, where: "We keep: that you came. The door team can check you in without a phone." }),
    table: () => ({ body: <><ForMe card={card} part={v.part} />{card.body && <Words text={card.body} />}</>, where: 'Nothing to fill in here.' }),
    ashlie: () => ({ body: <Situation card={card} {...p} />, where: 'Stays on your phone. There are no scores and no right answers.' }),
    word: () => ({ body: <Word card={card} {...p} />, where: 'Stays on your phone. It is never sent to anyone.' }),
    huddle: () => ({ body: <Huddle card={card} {...p} />, where: "Goes to the church leadership, those running the day and your team, with your team's name and not yours." }),
    step: () => ({ body: <Step {...p} /> }),
    declare: () => ({ body: null, where: 'Nothing to fill in here.' }),
    after: () => ({
      body: <After {...p} />,
      where: p.notes.shared ? 'Your Team Lead and the G-Squad Coordinator can see your step and this answer.' : 'Stays on your phone.',
    }),
    pause: () => ({ body: null }),
  };
  const { body, where } = bodies[card.key]();
  return (
    <Card title={card.title}>
      {card.subtitle && <p className="app-congress-sub">{card.subtitle}</p>}
      {card.key !== 'ashlie' && card.key !== 'table' && card.body && <Words text={card.body} />}
      {body}
      {where && <Where>{where}</Where>}
    </Card>
  );
}

const Where = ({ children }: { children: ReactNode }) => <p className="app-congress-where">{children}</p>;

// The host's words: plain text only. A line that starts with "# " is a heading.
function Words({ text }: { text: string }) {
  const parts = text.split(/^(# .*)$/m).map((x) => x.trim()).filter(Boolean);
  return (
    <div className="app-congress-words">
      {parts.map((x, i) => (x.startsWith('# ') ? <h3 key={i}>{x.slice(2)}</h3> : <p key={i}>{x}</p>))}
    </div>
  );
}

// Buttons where one or several can be on.
function Choices<K extends string | number>({ label, items, on, pick, disabled, wide }: {
  label: string; items: { id: K; title: string; note?: string }[]; on: (id: K) => boolean; pick: (id: K) => void; disabled?: boolean; wide?: boolean;
}) {
  const id = useId();
  return (
    <div className="app-link-body">
      <h3 id={id} className="app-congress-ask">{label}</h3>
      <div role="group" aria-labelledby={id} className={wide ? 'app-congress-options' : 'app-congress-chips'}>
        {items.map((i) => (
          <button key={i.id} type="button" aria-pressed={on(i.id)} disabled={disabled} onClick={() => pick(i.id)}>
            {i.title}
            {i.note && <small>{i.note}</small>}
          </button>
        ))}
      </div>
    </div>
  );
}

function Write({ label, value, onChange, max = 600 }: { label: string; value: string; onChange: (text: string) => void; max?: number }) {
  const id = useId();
  return (
    <label className="tec-field" htmlFor={id}>
      <span>{label}</span>
      <AutoText id={id} maxLength={max} value={value} onChange={(e) => onChange(e.target.value)} />
    </label>
  );
}

function Before({ v, send, busy }: CardProps) {
  const [part, setPart] = useState<Part | null>(v.part);
  const [now] = useState(Date.now); // when the card opened
  const over = Date.parse(v.ends_at) < now;
  return (
    <>
      <p>
        <strong>{v.first_name}, we'd love you there.</strong>
        <br />
        {formatWhen(v.starts_at, v.ends_at)}
        {v.place && <><br />{v.place}</>}
      </p>
      {!over && (
        <>
          <Choices wide label="Which sounds most like you?" items={PARTS} on={(id) => id === part} pick={setPart} disabled={busy} />
          <p className="type-caption">Your answer changes the questions you get on the day.</p>
          <div className="tec-row app-actions">
            <Button variant="primary" disabled={!part || busy} onClick={() => send('coming', { coming: true, part: part! })}>I'll be there</Button>
            <Button variant="secondary" disabled={!part || busy} onClick={() => send('coming', { coming: false, part: part! })}>I can't come</Button>
          </div>
          {v.coming !== null && (
            <Notice tone={v.coming ? 'ok' : 'info'}>{v.coming ? "You're coming. See you there." : "You've told us you can't come. You can change this until the day."}</Notice>
          )}
        </>
      )}
      {v.event_day && !v.here && <Here send={send} busy={busy} />}
    </>
  );
}

const Here = ({ send, busy }: Pick<CardProps, 'send' | 'busy'>) => (
  <Button variant="lime" disabled={busy} onClick={() => send('here')}>I've arrived</Button>
);

function Door({ v, send, busy }: CardProps) {
  return (
    <>
      {v.table_no !== null && (
        <p className="app-congress-table">
          <span>Your table</span>
          <strong>{v.table_no}</strong>
        </p>
      )}
      {v.here ? <Notice tone="ok">You're checked in, {v.first_name}.</Notice> : v.event_day && <Here send={send} busy={busy} />}
    </>
  );
}

// The question for new, serving or leading members.
function ForMe({ card, part }: { card: CardWords; part: Part | null }) {
  const q = card.questions[part ?? 'serving'];
  return q ? <p className="app-congress-situation">{q}</p> : null;
}

function Situation({ card, v, notes, change }: CardProps & { card: CardWords }) {
  const toggle = (name: string) => change({ values: notes.values.includes(name) ? notes.values.filter((x) => x !== name) : [...notes.values, name] });
  return (
    <>
      {card.body && <div className="app-congress-situation"><Words text={card.body} /></div>}
      <h3 className="app-congress-ask">{card.questions[v.part ?? 'serving']}</h3>
      <Choices label="Which values are at work here?" items={ASHLIE.map((x) => ({ id: x.name, title: x.name }))} on={(id) => notes.values.includes(id)} pick={toggle} />
      <Write label="A note for myself (optional)" value={notes.note} onChange={(note) => change({ note })} />
    </>
  );
}

function Word({ card, notes, change }: CardProps & { card: CardWords }) {
  return (
    <>
      <Choices
        label={card.questions.first}
        items={(Object.keys(AREAS) as AreaKey[]).map((id) => ({ id, title: AREAS[id].title }))}
        on={(id) => id === notes.area}
        pick={(id) => change({ area: notes.area === id ? '' : id })}
      />
      <Write label={`${card.questions.second} (optional)`} value={notes.word} onChange={(word) => change({ word })} />
      <p className="type-caption">If this brings up something painful, you can ask for a pastor on the "My next step" card, or speak to one before you leave.</p>
    </>
  );
}

function Huddle({ card, v, notes, change, send, busy }: CardProps & { card: CardWords }) {
  const [teamId, setTeamId] = useState(v.teams[0]?.id ?? '');
  const [again, setAgain] = useState(false);
  const team = v.teams.find((t) => t.id === teamId);
  const q = card.questions;
  if (!team) return <p>You aren't in a team yet, so join the group nearest to you and listen in.</p>;
  const picker = v.teams.length > 1 && (
    <SelectField id="congress-team" label="Your team" value={teamId} onChange={(e) => { setTeamId(e.target.value); setAgain(false); }} options={v.teams.map((t) => ({ value: t.id, label: t.name }))} />
  );
  if (team.attempt && !again)
    return (
      <>
        {picker}
        <Notice tone="ok">Sent for {team.name}.</Notice>
        <div className="app-congress-words">
          <h3>{q.first}</h3>
          <p>{team.attempt}</p>
          <h3>{q.second}</h3>
          <p>{team.strengthen}</p>
          {team.reply && <><h3>The leadership's reply</h3><p>{team.reply}</p></>}
        </div>
        {!team.reply && (
          <Button variant="secondary" onClick={() => { change({ attempt: team.attempt!, strengthen: team.strengthen! }); setAgain(true); }}>Change our answer</Button>
        )}
      </>
    );
  return (
    <>
      <p className="type-caption">One person writes for everyone.</p>
      {picker}
      <Write label={q.first} value={notes.attempt} onChange={(attempt) => change({ attempt })} />
      <Write label={q.second} value={notes.strengthen} onChange={(strengthen) => change({ strengthen })} />
      <Button
        variant="primary"
        disabled={!notes.attempt.trim() || !notes.strengthen.trim() || busy}
        onClick={() => send('huddle', { team: team.id, attempt: notes.attempt.trim(), strengthen: notes.strengthen.trim() }, () => { change({ attempt: '', strengthen: '' }); setAgain(false); })}
      >
        Send our answer for {team.name}
      </Button>
    </>
  );
}

function Step({ v, notes, change, send, busy, setUnsent }: CardProps) {
  // Whether they already asked is not shown, as anyone holding the phone would see it.
  const [care, setCare] = useState(false);
  const [share, setShare] = useState(!!notes.shared);
  const step = notes.step;
  const next = () => {
    const on = (shared: Notes['shared']) => {
      setUnsent(false);
      // A new step starts afresh: how the last one went says nothing about it.
      change({ page: v.feedback_open && !notes.gave ? 1 : 3, shared, ...(shared !== notes.shared ? { back: '' as const } : {}) });
    };
    const shareIt = () => {
      if (share && isStep(step)) send('step', { step }, () => on(step));
      // Always, not only when this phone remembers sharing: they may have shared from another one, and
      // the card says the step stays here (review 115 S01).
      else send('unshare', undefined, () => on(''));
    };
    // One after the other, so nothing is said to be sent that wasn't.
    if (care) send('care', { care: true }, shareIt);
    else shareIt();
  };
  return (
    <>
      {isArea(notes.area) && <p>You're trusting God for: <strong>{AREAS[notes.area].title}</strong></p>}
      <Choices wide label="Choose one" items={stepsFor(v.part, notes.area).map((id) => ({ id, ...STEPS[id] }))} on={(id) => id === step} pick={(id) => { change({ step: id }); setUnsent(true); }} disabled={busy} />
      <Checkbox label="Tell my Team Lead, so they can help me do it" checked={share} disabled={busy} onChange={(e) => { setShare(e.target.checked); setUnsent(true); }} />
      <Checkbox label="I'd like a pastor to contact me" checked={care} disabled={busy} onChange={(e) => { setCare(e.target.checked); setUnsent(true); }} />
      <Button variant="primary" disabled={!step || busy} onClick={next}>Continue</Button>
      <Where>
        {share ? 'Your step goes to your Team Lead and the G-Squad Coordinator.' : 'Your step stays on your phone unless you tick the box.'}
        {care && ' Your request goes only to the pastoral leaders: the pastors, the G-Squad Coordinator and, if our church allows it, your Purpose Head.'}
      </Where>
    </>
  );
}

function StepPages({ card, v, notes, change, send, busy }: CardProps & { card: CardWords }) {
  const [team, setTeam] = useState(v.teams[0]?.id ?? '');
  const [late, setLate] = useState(false);
  if (notes.page === 1 && v.feedback_open && !notes.gave)
    return (
      <Card title="ASHLIE in my words">
        <p className="app-congress-sub">No name on this card</p>
        <Write label={`${card.questions.first} (optional)`} value={notes.ashlie} onChange={(ashlie) => change({ ashlie })} />
        {v.teams.length > 1 && (
          <SelectField id="congress-card-team" label="The team you're writing about" value={team} onChange={(e) => setTeam(e.target.value)} options={v.teams.map((t) => ({ value: t.id, label: t.name }))} />
        )}
        <div className="tec-row app-actions">
          <Button variant="primary" onClick={() => change({ page: 2 })}>Continue</Button>
          <Button variant="quiet" onClick={() => change({ page: 0 })}>Back</Button>
        </div>
        <Where>Kept with your team's name only. Teams with fewer than five answers aren't shown by name.</Where>
      </Card>
    );
  if (notes.page === 2 && v.feedback_open && !notes.gave)
    return (
      <Card title="How was today?">
        <p className="app-congress-sub">Three quick questions</p>
        <Choices label="Was today worth your time? 1 is not really, 5 is very much" items={[1, 2, 3, 4, 5].map((n) => ({ id: n, title: String(n) }))} on={(n) => n === notes.rate} pick={(rate) => change({ rate })} disabled={busy} />
        <Write label="What should we keep? (optional)" value={notes.keep} onChange={(keep) => change({ keep })} />
        <Write label="What should we change? (optional)" value={notes.change} onChange={(text) => change({ change: text })} />
        <div className="tec-row app-actions">
          <Button
            variant="primary"
            disabled={!notes.rate || busy}
            onClick={() =>
              send('feedback', { rate: notes.rate, team, ashlie: notes.ashlie.trim(), keep: notes.keep.trim(), change: notes.change.trim() }, (r) =>
                // Closed while they were writing: their words stay, and the card says so (S03).
                !r.feedback_open ? setLate(true) : change({ page: 3, gave: true, ashlie: '', keep: '', change: '', rate: 0 }),
              )
            }
          >
            Finish
          </Button>
          <Button variant="quiet" disabled={busy} onClick={() => change({ page: 1 })}>Back</Button>
        </div>
        <Where>Kept without your name or the time. Please don't name anyone. It can't be changed once sent, because we can't tell which one is yours.</Where>
      </Card>
    );
  const step = notes.step;
  return (
    <Card title={`All done, ${v.first_name}`}>
      {late && <Notice tone="warn">Feedback has closed, so yours wasn't sent. Your words are still on this phone.</Notice>}
      {step && <Notice tone="ok">Your next step: {STEPS[step].title}</Notice>}
      <p>{notes.shared ? 'Your Team Lead and the G-Squad Coordinator can see it, and will help you do it.' : 'It stays on this phone, and this page will ask you about it later.'}</p>
      <div><Button variant="secondary" onClick={() => change({ page: 0 })}>Change my next step</Button></div>
    </Card>
  );
}

const BACK: { id: ProgressKey; title: string }[] = [
  { id: 'done', title: "I've done it" },
  { id: 'yet', title: 'Not yet, I still want to' },
  { id: 'help', title: 'I need some help' },
];

function After({ v, notes, change, send, busy, open }: CardProps) {
  const [copied, setCopied] = useState('');
  const step = notes.shared || notes.step;
  const how = notes.back;
  const declaration = v.cards.find((c) => c.key === 'declare')?.body;
  const copy = async () => {
    const mine = [step && `My next step: ${STEPS[step].title}`, notes.area && `Trusting God for: ${AREAS[notes.area].title}`, notes.note, notes.word, declaration?.replace(/^# /gm, '')];
    try {
      await navigator.clipboard.writeText(mine.filter(Boolean).join('\n\n'));
      setCopied('Copied. You can paste it into your own notes.');
    } catch {
      setCopied("Your browser didn't allow copying here.");
    }
  };
  return (
    <>
      {v.feedback_open && !notes.gave && (
        <Button variant="lime" onClick={() => { change({ page: notes.step ? 1 : 0 }); open('step'); }}>
          {notes.step ? 'Tell us how the day was' : 'Choose a next step and tell us how the day was'}
        </Button>
      )}
      {step && (
        <>
          <p className="app-congress-situation">You chose: <strong>{STEPS[step].title}</strong></p>
          <Choices wide label="Where are you with it?" items={BACK} on={(id) => id === how} disabled={busy} pick={(id) => (notes.shared ? send('progress', { progress: id }, () => change({ back: id })) : change({ back: id }))} />
          {how === 'done' && <Notice tone="ok">Well done. Thank you for telling us.</Notice>}
          {how === 'yet' && <Notice tone="info">No problem. It's here when you're ready.</Notice>}
          {how === 'help' && notes.shared && <Notice tone="ok">Your Team Lead can see that you'd like some help.</Notice>}
          {how === 'help' && !notes.shared && (
            <>
              <p>Shall we tell your Team Lead? They only hear if you agree.</p>
              <div><Button variant="primary" disabled={busy} onClick={() => send('step', { step }, () => { change({ shared: step }); send('progress', { progress: 'help' }); })}>Yes, tell my Team Lead</Button></div>
            </>
          )}
        </>
      )}
      <div><Button variant="secondary" onClick={() => void copy()}>Copy my notes and the declarations</Button></div>
      <p role="status" className="type-caption">{copied}</p>
    </>
  );
}
