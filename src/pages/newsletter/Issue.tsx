// -------------------------------------------------------------------------------------
// One issue of The Greatness Brief — Split-Pane Live Studio:
//   * Sticky Composer Bar: status, unsaved-draft indicator, test send & primary workflow CTA.
//   * Pre-Flight Readiness Strip: Headline & Send date, Team updates, R18 consent, Audience.
//   * Left Pane: Header & Inbox card (with live Gmail-style inbox snippet preview), then a
//     collapsible single-focus Card Deck (drag-to-reorder + Move up/down, 1-line summary
//     strips with content counts & "Hidden · empty" indicators).
//   * Right Pane (sticky on desktop, tabbed on narrow viewports): Live sandboxed email
//     preview (Desktop 600px | Mobile 375px | Inbox view) that updates instantaneously as
//     editors type or reorder, alongside the Approval & Team Updates + Poll/Response tab.
// The database decides every change (issue_guard, migrations 27, 41, 61, 62).
// -------------------------------------------------------------------------------------
import { useMemo, useState, type ReactNode } from 'react';
import { Link, useParams } from 'react-router-dom';
import { useMutation } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { PageHeader } from '../../components/PageHeader';
import { useConfirm } from '../../components/ConfirmDialog';
import { Tabs, type TabItem } from '../../components/Tabs';
import { supabase } from '../../lib/supabase';
import { fileLeftCheck, partlySaved } from '../../lib/saveBanner';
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
  photoUrl,
  renderHtml,
  safeLink,
  subjectFor,
  visible,
  whenLabel,
  type IssueContent,
  type Item,
  type Photo,
} from '../../../supabase/functions/_shared/newsletter.ts';
import {
  addableSections,
  addCard,
  approvalSteps,
  callSender,
  heldForSendNow,
  isSending,
  issueActions,
  MAX_ISSUE_PHOTOS,
  moveCard,
  NEWSLETTER_MEDIA_BUCKET,
  NEWSLETTER_PHOTO_EXT,
  NEWSLETTER_PHOTO_MAX_BYTES,
  newsletterMediaBaseUrl,
  newsletterPhotoPath,
  removeCard,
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

type SideTab = 'preview' | 'workflow';
type PreviewMode = 'desktop' | 'mobile' | 'inbox';

// Live unsaved draft overrides reflected in the right-hand preview immediately as the editor types.
interface LiveDraft {
  headline?: string | null;
  standfirst?: string | null;
  preheader?: string | null;
  pastor_word?: string | null;
  pastor_name?: string | null;
  ask?: IssueContent['ask'];
  poll?: IssueContent['poll'];
}

const { Card, Notice, Button, TextField, Chip, Stepper, Checkbox, SelectField } = TEC;

export function Issue() {
  const { id } = useParams();
  const me = useMe();
  const confirm = useConfirm();
  const issue = useIssue(id);
  const content = useIssueContent(id);
  const settings = useSettings();
  const recipients = useRecipientCount();
  const inputs = useInputs(issue.data?.project_id);
  const refresh = useRefreshIssue();

  const [sideTab, setSideTab] = useState<SideTab>('preview');
  const [previewMode, setPreviewMode] = useState<PreviewMode>('desktop');
  const [note, setNote] = useState<string | null>(null);
  const [draft, setDraft] = useState<LiveDraft>({});
  const [dirtyMap, setDirtyMap] = useState<Record<string, boolean>>({});

  const roles = (me.data?.roles ?? []).map((r) => r.role as AppRole);
  const i = issue.data;
  const sendingNow = i ? isSending(i.send_started_at) : false;
  const can = i ? issueActions(i, roles, sendingNow) : null;

  const setDirty = (key: string, isDirty: boolean) =>
    setDirtyMap((cur) => (cur[key] === isDirty ? cur : { ...cur, [key]: isDirty }));
  const unsavedCount = Object.values(dirtyMap).filter(Boolean).length;

  const handleSaved = () => {
    setDraft({});
    setDirtyMap({});
    refresh(id);
  };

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
    onSuccess: handleSaved,
    // The content may have changed under the approver (Y01): show them the current version.
    onError: () => refresh(id),
  });
  const test = useMutation({
    meta: { banner: false }, // a test email, not a save: the note below says how many it reached
    mutationFn: () => callSender({ action: 'test', issue_id: id! }),
    onSuccess: (r) => setNote(`Test sent to ${r.sent ?? 0} address${r.sent === 1 ? '' : 'es'} on the test list.`),
  });

  // Merge saved issue content with live unsaved edits (and current church profile fallback) for instant preview.
  const previewContent = useMemo<IssueContent | null>(() => {
    if (!content.data) return null;
    const s = settings.data;
    const church_profile = content.data.church_profile ?? (s
      ? {
          name: s.church_display_name,
          service_times: s.service_times,
          address: s.church_address,
          website: s.church_website,
          phone: s.church_phone,
          email: s.church_email,
          instagram: s.social_instagram,
          youtube: s.social_youtube,
          facebook: s.social_facebook,
          x: s.social_x,
        }
      : null);
    return {
      ...content.data,
      church_profile,
      ...(draft.headline !== undefined ? { headline: draft.headline } : {}),
      ...(draft.standfirst !== undefined ? { standfirst: draft.standfirst } : {}),
      ...(draft.preheader !== undefined ? { preheader: draft.preheader } : {}),
      ...(draft.pastor_word !== undefined ? { pastor_word: draft.pastor_word } : {}),
      ...(draft.pastor_name !== undefined ? { pastor_name: draft.pastor_name } : {}),
      ...(draft.ask !== undefined ? { ask: draft.ask } : {}),
      ...(draft.poll !== undefined ? { poll: draft.poll } : {}),
    };
  }, [content.data, draft, settings.data]);

  if (issue.isPending || me.isPending) return <LoadingState variant="page" />;
  if (issue.error) return <Notice tone="danger">{friendlyError(issue.error)}</Notice>;
  if (!i || !can) return <NotFound />;

  const live = settings.data?.newsletter_live ?? false;
  // SECURITY REVIEW 18 (Y02): once sending has started the issue keeps its own mode.
  const mode = i.send_live ?? live;
  const testCount = settings.data?.newsletter_test_recipients.length ?? 0;
  const audienceShort = mode ? `Live · ${recipients.data ?? '…'} members` : `Test list · ${testCount}`;

  // Pre-flight readiness checks (items + gallery photos both enforce R18 consent).
  const inputList = inputs.data ?? [];
  const receivedUpdates = inputList.filter((x) => x.display_status === 'received').length;
  const missingItemConsent = (content.data?.items ?? []).filter((it) => it.names_a_person && !it.agreement_ticked).length;
  const missingPhotoConsent = (content.data?.photos ?? []).filter((ph) => ph.identifies_people && !ph.agreement_ticked).length;
  const missingConsent = missingItemConsent + missingPhotoConsent;
  const headerReady = Boolean(i.headline?.trim() && i.send_on);

  const sideTabs: TabItem<SideTab>[] = [
    { id: 'preview', label: 'Live preview' },
    {
      id: 'workflow',
      label: i.status === 'sent' ? 'Approval & response' : 'Approval & updates',
      count: inputList.length > 0 && i.status !== 'sent' ? `${receivedUpdates}/${inputList.length}` : undefined,
    },
  ];

  return (
    <>
      <PageHeader
        eyebrow="The Greatness Brief · Studio"
        title={`${monthLabel(i.issue_month)} issue`}
        breadcrumb={[{ label: 'The Greatness Brief', to: '/newsletter' }, { label: `${monthLabel(i.issue_month)} issue` }]}
        actions={
          <div className="tec-row" style={{ padding: 0 }}>
            {unsavedCount > 0 && <Chip tone="warn">{`${unsavedCount} unsaved`}</Chip>}
            {can.test && (
              <Button size="sm" variant="secondary" disabled={test.isPending} onClick={() => test.mutate()}>
                {test.isPending ? 'Sending test…' : 'Send a test'}
              </Button>
            )}
            {can.submit && (
              <Button
                size="sm"
                variant="primary"
                disabled={move.isPending || unsavedCount > 0 || missingConsent > 0}
                onClick={() => move.mutate({ status: 'awaiting_coordinator' })}
              >
                Send to Coordinator
              </Button>
            )}
            {/* SECURITY REVIEW 18 (Y01): approval sends the content version currently on screen. */}
            {can.coordinatorApprove && (
              <Button
                size="sm"
                variant="primary"
                disabled={move.isPending || !content.data?.version || unsavedCount > 0 || missingConsent > 0}
                onClick={() => move.mutate({ status: 'awaiting_pastor', approved_version: content.data!.version })}
              >
                Approve &amp; send to Pastor
              </Button>
            )}
            {can.pastorApprove && (
              <Button
                size="sm"
                variant="lime"
                icon="check"
                disabled={move.isPending || !content.data?.version || missingConsent > 0}
                onClick={() => move.mutate({ status: 'approved', approved_version: content.data!.version })}
              >
                Give final approval
              </Button>
            )}
            {(can.sendNow || can.retry) && (
              <Button
                size="sm"
                variant="primary"
                disabled={move.isPending}
                onClick={async () => {
                  if (
                    await confirm({
                      title: mode ? 'Send to G-Squad members now?' : 'Send to test list now?',
                      message: mode ? 'Send this issue to G-Squad members now?' : 'Send this issue to the test list now?',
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
        }
      >
        <span className="app-issue-meta">
          <Chip tone={STATUS_TONE[i.status]}>
            {STATUS_LABEL[i.status]}
            {i.status === 'sent' && i.sent_as_test ? ' (test list)' : ''}
          </Chip>
          <span>
            {i.status === 'sent' && i.sent_at
              ? `Sent ${shortDate(i.sent_at.slice(0, 10))}`
              : `${audienceShort} · send date ${i.send_on ? shortDate(i.send_on) : 'not set'}`}
          </span>
        </span>
      </PageHeader>

      <ResourcesHere place="newsletter" />

      {/* Pre-flight readiness strip */}
      <div className="nl-preflight" role="region" aria-label="Pre-flight readiness">
        <span className="nl-preflight-item">
          <Chip tone={headerReady ? 'ok' : 'warn'}>{headerReady ? 'Header ready' : 'Needs headline / date'}</Chip>
        </span>
        {inputList.length > 0 && (
          <button type="button" className="nl-preflight-btn" onClick={() => setSideTab('workflow')}>
            <Chip tone={receivedUpdates === inputList.length ? 'ok' : 'info'}>
              {`Team updates ${receivedUpdates}/${inputList.length}`}
            </Chip>
          </button>
        )}
        <span className="nl-preflight-item">
          <Chip tone={missingConsent === 0 ? 'ok' : 'danger'}>
            {missingConsent === 0 ? 'R18 consent clear' : `${missingConsent} missing R18 consent`}
          </Chip>
        </span>
        <span className="nl-preflight-item">
          <Chip tone={mode ? 'ok' : 'neutral'}>{audienceShort}</Chip>
        </span>
        {unsavedCount > 0 && (
          <span className="type-caption">Save your edited section{unsavedCount === 1 ? '' : 's'} before submitting or approving.</span>
        )}
      </div>

      {move.isError && <Notice tone="danger">{friendlyError(move.error)}</Notice>}
      {test.isError && <Notice tone="danger">{friendlyError(test.error)}</Notice>}
      {note && <Notice tone="ok">{note}</Notice>}
      {sendingNow && <Notice tone="info">This issue is being sent. It cannot be changed now.</Notice>}
      {/* Migration 41: approved after its send time, so it waits for the Coordinator. */}
      {!sendingNow && heldForSendNow(i, settings.data?.newsletter_send_hour ?? 9) && (
        <Notice tone="warn" title="Waiting for Send now">
          The Resident Pastor approved this issue after its send date, so it won&apos;t go out by itself. The G-Squad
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

      {/* Split-Pane Live Studio */}
      <div className="nl-studio">
        <div className="nl-studio-compose">
          <GlanceCard
            key={i.updated_at}
            issue={i}
            canEdit={can.edit}
            onSaved={handleSaved}
            onDraft={(patch, dirty) => {
              setDraft((cur) => ({ ...cur, ...patch }));
              setDirty('glance', dirty);
            }}
          />
          {content.error && <Notice tone="danger">{friendlyError(content.error)}</Notice>}
          {content.data && (
            <CardsEditor
              key={`${i.updated_at}-${content.data.version}`}
              issue={i}
              content={content.data}
              canEdit={can.edit}
              onSaved={handleSaved}
              onDraft={(cardKey, patch, dirty) => {
                setDraft((cur) => ({ ...cur, ...patch }));
                setDirty(cardKey, dirty);
              }}
            />
          )}
        </div>

        <aside className="nl-studio-side" aria-label="Live preview and workflow">
          <div className="nl-side-bar">
            <Tabs label="Studio side panel" items={sideTabs} value={sideTab} onChange={setSideTab} idPrefix="nl-side" />
            {sideTab === 'preview' && (
              <div className="nl-preview-modes" role="group" aria-label="Preview format">
                <button type="button" className="app-chip-filter" aria-pressed={previewMode === 'desktop'} onClick={() => setPreviewMode('desktop')}>
                  Desktop
                </button>
                <button type="button" className="app-chip-filter" aria-pressed={previewMode === 'mobile'} onClick={() => setPreviewMode('mobile')}>
                  Mobile
                </button>
                <button type="button" className="app-chip-filter" aria-pressed={previewMode === 'inbox'} onClick={() => setPreviewMode('inbox')}>
                  Inbox
                </button>
              </div>
            )}
          </div>

          {sideTab === 'preview' && previewContent && (
            <LivePreviewPane content={previewContent} mode={previewMode} unsaved={unsavedCount > 0} isTest={!mode} />
          )}

          {sideTab === 'workflow' && (
            <div className="nl-workflow-stack">
              <Card title="Approval">
                <Stepper label="Approval" steps={approvalSteps(i.status)} />
                {i.coordinator_approved_at && (
                  <p className="type-caption" style={{ margin: 0 }}>
                    Coordinator approved {shortDate(i.coordinator_approved_at.slice(0, 10))}.
                  </p>
                )}
                {i.pastor_approved_at && (
                  <p className="type-caption" style={{ margin: 0 }}>
                    Resident Pastor approved {shortDate(i.pastor_approved_at.slice(0, 10))}.
                  </p>
                )}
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
            </div>
          )}
        </aside>
      </div>
    </>
  );
}

// ---------- Live Preview Pane: Desktop 600px, Mobile 375px, or Inbox snippet ----------
function LivePreviewPane({
  content,
  mode,
  unsaved,
  isTest,
}: {
  content: IssueContent;
  mode: PreviewMode;
  unsaved: boolean;
  isTest: boolean;
}) {
  const html = useMemo(
    () =>
      renderHtml(content, {
        appUrl: window.location.origin,
        mediaBaseUrl: newsletterMediaBaseUrl(),
        links: null,
        firstName: 'Ada',
        test: isTest,
      }),
    [content, isTest],
  );
  const subject = subjectFor(content, isTest);

  return (
    <Card
      title={mode === 'inbox' ? 'Inbox preview' : mode === 'mobile' ? 'Phone preview (375px)' : 'Email preview (600px)'}
      action={unsaved ? <Chip tone="warn">Unsaved draft shown</Chip> : <Chip tone="ok">Live</Chip>}
    >
      {mode === 'inbox' ? (
        <div className="nl-inbox-mock">
          <div className="nl-inbox-row">
            <span className="nl-inbox-avatar" aria-hidden="true">TEC</span>
            <div className="nl-inbox-main">
              <div className="nl-inbox-top">
                <strong>The Greatness Brief</strong>
                <span className="type-caption">09:00</span>
              </div>
              <div className="nl-inbox-subject">{subject}</div>
              <div className="nl-inbox-pre">
                {content.preheader?.trim() || content.standfirst?.trim() || 'Add inbox preview text to control this line.'}
              </div>
            </div>
          </div>
          <p className="type-caption" style={{ margin: 0 }}>
            How the email appears in Gmail or Apple Mail before a member taps to open it.
          </p>
        </div>
      ) : (
        <>
          <div className={`nl-frame-shell${mode === 'mobile' ? ' is-mobile' : ''}`}>
            {/* sandbox with no permissions: no scripts, no forms, links cannot open from the frame. */}
            <iframe className="nl-live-frame" title="Live email preview" sandbox="" srcDoc={html} />
          </div>
          <p className="type-caption" style={{ margin: 0 }}>
            Exact HTML from the newsletter sender, with sample links. Withdrawn celebrations/recognitions are omitted on send.
          </p>
        </>
      )}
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
function GlanceCard({
  issue,
  canEdit,
  onSaved,
  onDraft,
}: {
  issue: IssueRow;
  canEdit: boolean;
  onSaved: () => void;
  onDraft: (patch: LiveDraft, dirty: boolean) => void;
}) {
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

  const update = (next: typeof v) => {
    setV(next);
    const nextDirty = (Object.keys(start) as (keyof typeof start)[]).some((k) => next[k] !== start[k]);
    onDraft(
      {
        headline: next.headline.trim() || null,
        standfirst: next.standfirst.trim() || null,
        preheader: next.preheader.trim() || null,
      },
      nextDirty,
    );
  };

  return (
    <Card
      title="Header & inbox"
      action={dirty ? <Chip tone="warn">Unsaved</Chip> : undefined}
    >
      <div className="app-form">
        <div className="tec-fields app-grid-2">
          <div className="app-field-wide">
            <TextField
              id="is-head"
              label="Headline"
              maxLength={200}
              disabled={!canEdit}
              value={v.headline}
              onChange={(e) => update({ ...v, headline: e.target.value })}
            />
          </div>
          <div className="app-field-wide">
            <TextField
              id="is-stand"
              label="Standfirst"
              hint="One or two sentences under the headline"
              maxLength={500}
              disabled={!canEdit}
              value={v.standfirst}
              onChange={(e) => update({ ...v, standfirst: e.target.value })}
            />
          </div>
          <TextField
            id="is-pre"
            label="Inbox preview text"
            hint={`${v.preheader.length}/120 characters shown after the subject`}
            maxLength={120}
            disabled={!canEdit}
            value={v.preheader}
            onChange={(e) => update({ ...v, preheader: e.target.value })}
          />
          <TextField
            id="is-send"
            label="Send date"
            type="date"
            min={today}
            disabled={!canEdit}
            value={v.send_on}
            onChange={(e) => update({ ...v, send_on: e.target.value })}
          />
        </div>
        {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
        {canEdit && (
          <div className="tec-row" style={{ padding: 0 }}>
            <Button
              size="sm"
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
              {save.isPending ? 'Saving…' : 'Save header'}
            </Button>
            {backNote(issue, dirty)}
          </div>
        )}
      </div>
    </Card>
  );
}

// Summarises each card in 1 scannable phrase for its collapsed header bar.
function cardSummary(key: string, issue: IssueRow, content: IssueContent, item?: Item): { text: string; empty: boolean; warn?: boolean } {
  const shown = visible(content);
  switch (key) {
    case 'one_ask':
      return issue.ask_title ? { text: issue.ask_title, empty: false } : { text: 'Hidden · empty', empty: true };
    case 'pastor':
      return issue.pastor_word
        ? { text: issue.pastor_name ? `From ${issue.pastor_name}` : 'Written', empty: false }
        : { text: 'Hidden · empty', empty: true };
    case 'gatherings':
      return shown.gatherings.length > 0
        ? { text: `${shown.gatherings.length} of ${content.gatherings.length} included`, empty: false }
        : { text: 'Hidden · none included', empty: true };
    case 'teams':
      return shown.team_updates.length > 0
        ? { text: `${shown.team_updates.length} of ${content.team_updates.length} included`, empty: false }
        : { text: 'Hidden · none yet', empty: true };
    case 'celebrations':
      return content.celebrations.length > 0
        ? { text: `${content.celebrations.length} ${content.celebrations.length === 1 ? 'person' : 'people'}`, empty: false }
        : { text: 'Hidden · none this month', empty: true };
    case 'baptisms': {
      const tot = content.baptisms.water + content.baptisms.holy_spirit;
      return tot > 0
        ? { text: `${content.baptisms.water} water · ${content.baptisms.holy_spirit} Spirit`, empty: false }
        : { text: 'Hidden · none last month', empty: true };
    }
    case 'wins': {
      const wins = content.items.filter((i) => i.kind === 'win');
      const missing = wins.some((w) => w.names_a_person && !w.agreement_ticked);
      const count = wins.length + shown.recognitions.length;
      if (missing) return { text: 'R18 consent needed', empty: false, warn: true };
      return count > 0 ? { text: `${count} ${count === 1 ? 'story' : 'stories'}`, empty: false } : { text: 'Hidden · empty', empty: true };
    }
    case 'gallery': {
      const photos = content.photos ?? [];
      if (photos.some((p) => p.identifies_people && !p.agreement_ticked)) return { text: 'R18 consent needed', empty: false, warn: true };
      return photos.length > 0
        ? { text: `${photos.length} of ${MAX_ISSUE_PHOTOS} ${photos.length === 1 ? 'photo' : 'photos'}`, empty: false }
        : { text: 'Hidden · no photos', empty: true };
    }
    case 'poll':
      return issue.poll_question ? { text: issue.poll_question, empty: false } : { text: 'Hidden · empty', empty: true };
    default:
      if (!item) return { text: 'Hidden · empty', empty: true };
      if (item.names_a_person && !item.agreement_ticked) return { text: 'R18 consent needed', empty: false, warn: true };
      return { text: item.link_label ? `With button "${item.link_label}"` : 'Custom card', empty: false };
  }
}

// ---------- Collapsible Card Deck, in the email's order ----------
function CardsEditor({
  issue,
  content,
  canEdit,
  onSaved,
  onDraft,
}: {
  issue: IssueRow;
  content: IssueContent;
  canEdit: boolean;
  onSaved: () => void;
  onDraft: (cardKey: string, patch: LiveDraft, dirty: boolean) => void;
}) {
  const [layout, setLayout] = useState(() => effectiveLayout(content));
  const [expanded, setExpanded] = useState<string | null>(() => (canEdit ? effectiveLayout(content)[0] ?? null : null));
  const [dragFrom, setDragFrom] = useState<number | null>(null);
  const [adding, setAdding] = useState('');

  const save = useMutation({
    mutationFn: async (next: string[]) => {
      const { error } = await supabase.from('newsletter_issues').update({ layout: next }).eq('id', issue.id).select('id').single();
      if (error) throw error;
    },
    onSuccess: onSaved,
    onError: () => setLayout(effectiveLayout(content)),
  });
  const apply = (next: string[]) => {
    setLayout(next);
    save.mutate(next);
  };
  const newCard = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase
        .from('newsletter_items')
        .insert({ issue_id: issue.id, kind: 'notice', title: 'New card', body: 'Write this card.', position: Math.min(100, content.items.length + 1) })
        .select('id')
        .single();
      if (error) throw error;
      const key = itemKey(data.id);
      const next = addCard(layout, key);
      const { error: e2 } = await supabase.from('newsletter_issues').update({ layout: next }).eq('id', issue.id).select('id').single();
      if (e2) throw partlySaved(e2); // the card exists, but is not in the layout
      return key;
    },
    onSuccess: (key) => {
      setAdding('');
      setExpanded(key);
      onSaved();
    },
  });

  const items = new Map(content.items.map((it) => [itemKey(it.id), it]));
  const titleOf = (k: string) => (isBuiltIn(k) ? CARD_TITLES[k] : items.get(k)?.title || 'Your card');
  const addable = addableSections(layout);
  const busy = save.isPending || newCard.isPending;

  return (
    <section className="app-nl-cards" aria-labelledby="nl-cards-h">
      <div className="nl-deck-head">
        <div>
          <h2 id="nl-cards-h" className="app-issue-h" style={{ margin: 0 }}>
            Issue sections ({layout.length})
          </h2>
          {canEdit && (
            <p className="type-caption" style={{ margin: 0 }}>
              Click any section to edit. Drag by ⋮⋮ or use Up / Down to reorder — empty sections hide automatically in the email.
            </p>
          )}
        </div>
      </div>
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      {layout.length === 0 && <p className="app-issue-empty">No sections yet. Add one below.</p>}
      <ol className="app-nl-list nl-compact-list">
        {layout.map((k, idx) => {
          const item = items.get(k);
          const sum = cardSummary(k, issue, content, item);
          const isOpen = expanded === k;
          return (
            <li
              key={k}
              className={`app-nl-card${dragFrom === idx ? ' is-dragging' : ''}${sum.empty && !isOpen ? ' is-empty-card' : ''}`}
              onDragOver={canEdit ? (e) => e.preventDefault() : undefined}
              onDrop={
                canEdit
                  ? (e) => {
                      e.preventDefault();
                      if (dragFrom !== null && dragFrom !== idx) apply(moveCard(layout, dragFrom, idx));
                      setDragFrom(null);
                    }
                  : undefined
              }
            >
              <div className="app-nl-card-head nl-compact-head">
                {canEdit && (
                  <span
                    className="app-nl-handle"
                    draggable
                    aria-hidden="true"
                    title="Drag to move"
                    onDragStart={(e) => {
                      e.dataTransfer.effectAllowed = 'move';
                      e.dataTransfer.setData('text/plain', k);
                      setDragFrom(idx);
                    }}
                    onDragEnd={() => setDragFrom(null)}
                  >
                    ⋮⋮
                  </span>
                )}
                <span className="app-nl-card-pos" aria-hidden="true">
                  {idx + 1}
                </span>
                <button
                  type="button"
                  className="nl-card-toggle"
                  aria-expanded={isOpen}
                  onClick={() => setExpanded(isOpen ? null : k)}
                >
                  <span className="nl-card-toggle-title">{titleOf(k)}</span>
                  <span className={`nl-card-toggle-sub${sum.warn ? ' is-warn' : ''}`}>{sum.text}</span>
                </button>
                <Chip tone={isBuiltIn(k) ? (FROM_APP.has(k) ? 'app' : 'info') : 'neutral'}>
                  {isBuiltIn(k) ? (FROM_APP.has(k) ? 'Auto' : 'Written') : 'Custom'}
                </Chip>
                <span className="app-nl-card-tools">
                  {canEdit && (
                    <>
                      <button type="button" className="app-link-button" disabled={busy || idx === 0} onClick={() => apply(moveCard(layout, idx, idx - 1))} aria-label={`Move up: ${titleOf(k)}`}>
                        Up
                      </button>
                      <button
                        type="button"
                        className="app-link-button"
                        disabled={busy || idx === layout.length - 1}
                        onClick={() => apply(moveCard(layout, idx, idx + 1))}
                        aria-label={`Move down: ${titleOf(k)}`}
                      >
                        Down
                      </button>
                      {isBuiltIn(k) && (
                        <button type="button" className="app-link-button" disabled={busy} onClick={() => apply(removeCard(layout, k))} aria-label={`Take out of this issue: ${titleOf(k)}`}>
                          Remove
                        </button>
                      )}
                    </>
                  )}
                  <button
                    type="button"
                    className="app-link-button"
                    aria-expanded={isOpen}
                    onClick={() => setExpanded(isOpen ? null : k)}
                  >
                    {isOpen ? 'Collapse' : canEdit ? 'Edit' : 'View'}
                  </button>
                </span>
              </div>
              {isOpen && (
                <div className="app-nl-card-body">
                  <CardBody cardKey={k} issue={issue} content={content} item={item} canEdit={canEdit} onSaved={onSaved} onDraft={onDraft} />
                </div>
              )}
            </li>
          );
        })}
      </ol>
      {canEdit && (
        <div className="app-nl-add">
          <SelectField
            id="nl-add"
            label="Add a section"
            value={adding}
            onChange={(e) => setAdding(e.target.value)}
            options={[
              { value: '', label: 'Choose a section' },
              { value: 'new', label: 'A new custom card' },
              ...addable.map((k) => ({ value: k, label: `${CARD_TITLES[k]} (removed)` })),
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
                setExpanded(adding);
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
const plural = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`;

// ---------- One card's inside ----------
function CardBody({
  cardKey,
  issue,
  content,
  item,
  canEdit,
  onSaved,
  onDraft,
}: {
  cardKey: string;
  issue: IssueRow;
  content: IssueContent;
  item?: Item;
  canEdit: boolean;
  onSaved: () => void;
  onDraft: (cardKey: string, patch: LiveDraft, dirty: boolean) => void;
}) {
  switch (cardKey) {
    case 'one_ask':
      return <AskCard issue={issue} canEdit={canEdit} onSaved={onSaved} onDraft={onDraft} />;
    case 'pastor':
      return <PastorCard issue={issue} canEdit={canEdit} onSaved={onSaved} onDraft={onDraft} />;
    case 'gatherings':
    case 'teams':
    case 'celebrations':
    case 'baptisms':
      return <FromTheApp part={cardKey} issue={issue} content={content} canEdit={canEdit} onSaved={onSaved} />;
    case 'wins':
      return <WinsCard issue={issue} content={content} canEdit={canEdit} onSaved={onSaved} />;
    case 'gallery':
      return <GalleryCard issue={issue} photos={content.photos ?? []} canEdit={canEdit} onSaved={onSaved} />;
    case 'poll':
      return <PollCard issue={issue} canEdit={canEdit} onSaved={onSaved} onDraft={onDraft} />;
    default:
      return item ? <OwnCard key={item.id} item={item} canEdit={canEdit} onSaved={onSaved} /> : null;
  }
}

// ---------- This month's one ask ----------
function AskCard({
  issue,
  canEdit,
  onSaved,
  onDraft,
}: {
  issue: IssueRow;
  canEdit: boolean;
  onSaved: () => void;
  onDraft: (cardKey: string, patch: LiveDraft, dirty: boolean) => void;
}) {
  const start = { title: issue.ask_title ?? '', body: issue.ask_body ?? '', label: issue.ask_label ?? '', url: issue.ask_url ?? '' };
  const [v, setV] = useState(start);
  const save = useSaveIssue(issue.id, onSaved);
  const dirty = (Object.keys(start) as (keyof typeof start)[]).some((k) => v[k] !== start[k]);
  const problem = buttonProblem(v.label, v.url) ?? (!v.title.trim() && (v.body.trim() || v.label.trim()) ? 'Give the ask a title.' : null);

  const update = (next: typeof v) => {
    setV(next);
    const nextDirty = (Object.keys(start) as (keyof typeof start)[]).some((k) => next[k] !== start[k]);
    const t = next.title.trim();
    onDraft(
      'one_ask',
      {
        ask: t
          ? { title: t, body: next.body.trim() || null, label: next.label.trim() || null, url: next.url.trim() || null }
          : null,
      },
      nextDirty,
    );
  };

  return (
    <div className="app-form">
      <p className="type-caption" style={{ margin: 0 }}>
        One action for everyone this month, shown on navy near the top. Leave the title empty to leave it out.
      </p>
      <TextField id="ask-title" label="The ask" hint="Six words or fewer" maxLength={80} disabled={!canEdit} value={v.title} onChange={(e) => update({ ...v, title: e.target.value })} />
      <label className="tec-field" htmlFor="ask-body">
        <span>Why it matters, and when and where</span>
        <AutoText id="ask-body" minRows={2} maxLength={400} disabled={!canEdit} value={v.body} onChange={(e) => update({ ...v, body: e.target.value })} />
      </label>
      <ButtonFields id="ask" label={v.label} url={v.url} disabled={!canEdit} onChange={(label, url) => update({ ...v, label, url })} />
      {problem && dirty && <Notice tone="warn">{problem}</Notice>}
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      {canEdit && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Button
            size="sm"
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
function PollCard({
  issue,
  canEdit,
  onSaved,
  onDraft,
}: {
  issue: IssueRow;
  canEdit: boolean;
  onSaved: () => void;
  onDraft: (cardKey: string, patch: LiveDraft, dirty: boolean) => void;
}) {
  const opts = issue.poll_options ?? [];
  const start = { question: issue.poll_question ?? '', o1: opts[0] ?? '', o2: opts[1] ?? '', o3: opts[2] ?? '' };
  const [v, setV] = useState(start);
  const save = useSaveIssue(issue.id, onSaved);
  const dirty = (Object.keys(start) as (keyof typeof start)[]).some((k) => v[k] !== start[k]);
  const options = [v.o1, v.o2, v.o3].map((x) => x.trim()).filter(Boolean);
  const problem = pollProblem(v.question, options);

  const update = (next: typeof v) => {
    setV(next);
    const nextDirty = (Object.keys(start) as (keyof typeof start)[]).some((k) => next[k] !== start[k]);
    const q = next.question.trim();
    const o = [next.o1, next.o2, next.o3].map((x) => x.trim()).filter(Boolean);
    onDraft('poll', { poll: q && o.length >= 2 ? { question: q, options: o } : null }, nextDirty);
  };

  return (
    <div className="app-form">
      <p className="type-caption" style={{ margin: 0 }}>
        Members choose with one tap; choosing again changes their choice. You see totals only, never who chose what. Leave the
        question empty to leave the poll out.
      </p>
      <TextField id="poll-q" label="Question" hint="For example: What should January's issue cover?" maxLength={120} disabled={!canEdit} value={v.question} onChange={(e) => update({ ...v, question: e.target.value })} />
      <div className="tec-fields" style={{ padding: 0 }}>
        <TextField id="poll-o1" label="Option 1" maxLength={40} disabled={!canEdit} value={v.o1} onChange={(e) => update({ ...v, o1: e.target.value })} />
        <TextField id="poll-o2" label="Option 2" maxLength={40} disabled={!canEdit} value={v.o2} onChange={(e) => update({ ...v, o2: e.target.value })} />
        <TextField id="poll-o3" label="Option 3 (optional)" maxLength={40} disabled={!canEdit} value={v.o3} onChange={(e) => update({ ...v, o3: e.target.value })} />
      </div>
      {problem && dirty && <Notice tone="warn">{problem}</Notice>}
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      {canEdit && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Button
            size="sm"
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
function PastorCard({
  issue,
  canEdit,
  onSaved,
  onDraft,
}: {
  issue: IssueRow;
  canEdit: boolean;
  onSaved: () => void;
  onDraft: (cardKey: string, patch: LiveDraft, dirty: boolean) => void;
}) {
  const start = { pastor_word: issue.pastor_word ?? '', pastor_name: issue.pastor_name ?? '' };
  const [v, setV] = useState(start);
  const save = useSaveIssue(issue.id, onSaved);
  const dirty = v.pastor_word !== start.pastor_word || v.pastor_name !== start.pastor_name;

  const update = (next: typeof v) => {
    setV(next);
    const nextDirty = next.pastor_word !== start.pastor_word || next.pastor_name !== start.pastor_name;
    onDraft(
      'pastor',
      { pastor_word: next.pastor_word.trim() || null, pastor_name: next.pastor_name.trim() || null },
      nextDirty,
    );
  };

  return (
    <div className="app-form">
      <label className="tec-field" htmlFor="is-word">
        <span>The Pastor&apos;s word</span>
        <AutoText id="is-word" minRows={3} maxLength={2000} disabled={!canEdit} value={v.pastor_word} onChange={(e) => update({ ...v, pastor_word: e.target.value })} />
      </label>
      <TextField id="is-pname" label="Pastor's name" hint="Credited once, under the word" maxLength={100} disabled={!canEdit} value={v.pastor_name} onChange={(e) => update({ ...v, pastor_name: e.target.value })} />
      {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
      {canEdit && (
        <div className="tec-row" style={{ padding: 0 }}>
          <Button
            size="sm"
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
          Soonest first, each with an &ldquo;I&apos;ll be there&rdquo; button. In the email: {plural(shown.gatherings.length, 'gathering', 'gatherings')}.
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
        {plural(count('birthday'), 'birthday', 'birthdays')}, {plural(count('anniversary'), 'anniversary', 'anniversaries')},{' '}
        {plural(count('new_member'), 'new member', 'new members')}. Only members who chose to share, by first name and initial, day and month.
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
              <Button size="sm" variant="secondary" disabled={!v.body.trim() || add.isPending} onClick={() => add.mutate()}>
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

// ---------- Picture Gallery (migration 74): up to 6 photos with captions & R18 consent ----------
function GalleryCard({
  issue,
  photos,
  canEdit,
  onSaved,
}: {
  issue: IssueRow;
  photos: Photo[];
  canEdit: boolean;
  onSaved: () => void;
}) {
  const confirm = useConfirm();
  const mediaBase = newsletterMediaBaseUrl();
  const [file, setFile] = useState<File | null>(null);
  const [alt, setAlt] = useState('');
  const [caption, setCaption] = useState('');
  const [identifies, setIdentifies] = useState(false);
  const [agreed, setAgreed] = useState(false);
  const [fileErr, setFileErr] = useState('');

  const upload = useMutation({
    mutationFn: async () => {
      if (!file) throw new Error('Choose a photo first.');
      if (!NEWSLETTER_PHOTO_EXT[file.type]) throw new Error('Use a JPEG, PNG or WebP image.');
      if (file.size > NEWSLETTER_PHOTO_MAX_BYTES) throw new Error('Photos must be 5 MB or smaller.');
      if (!alt.trim()) throw new Error('Add a short description (alt text) for screen readers.');
      const path = newsletterPhotoPath(issue.church_id, issue.id, file.type, crypto.randomUUID());
      const up = await supabase.storage
        .from(NEWSLETTER_MEDIA_BUCKET)
        .upload(path, file, { contentType: file.type, upsert: false });
      if (up.error) throw up.error;
      const nextPos = Math.min(12, photos.reduce((m, p) => Math.max(m, p.position), 0) + 1);
      const { error } = await supabase.from('newsletter_photos').insert({
        church_id: issue.church_id,
        issue_id: issue.id,
        storage_path: path,
        alt_text: alt.trim(),
        caption: caption.trim() || null,
        position: nextPos,
        identifies_people: identifies,
        agreement_ticked: identifies && agreed,
      });
      if (error) {
        await supabase.storage.from(NEWSLETTER_MEDIA_BUCKET).remove([path]);
        throw error;
      }
    },
    onSuccess: () => {
      setFile(null);
      setAlt('');
      setCaption('');
      setIdentifies(false);
      setAgreed(false);
      setFileErr('');
      onSaved();
    },
  });

  const patchPhoto = useMutation({
    mutationFn: async ({ photoId, patch, isSecond }: { isSecond?: boolean; photoId: string; patch: { caption?: string | null; alt_text?: string; position?: number; agreement_ticked?: boolean } }) => {
      const { error } = await supabase.from('newsletter_photos').update(patch).eq('id', photoId).select('id').single();
      // The second half of a swap: the first photo has already moved.
      if (error) throw isSecond ? partlySaved(error) : error;
    },
    onSuccess: onSaved,
  });

  const removePhoto = useMutation({
    meta: { banner: { check: fileLeftCheck } },
    mutationFn: async (photo: Photo) => {
      const { error } = await supabase.from('newsletter_photos').delete().eq('id', photo.id).select('id').single();
      if (error) throw error;
      const file = await supabase.storage.from(NEWSLETTER_MEDIA_BUCKET).remove([photo.storage_path]);
      return { fileLeft: !!file.error || !file.data?.length };
    },
    onSuccess: onSaved,
  });

  const swap = async (idx: number, dir: -1 | 1) => {
    const a = photos[idx];
    const b = photos[idx + dir];
    if (!a || !b) return;
    await patchPhoto.mutateAsync({ photoId: a.id, patch: { position: b.position === a.position ? idx + dir + 1 : b.position } });
    await patchPhoto.mutateAsync({ isSecond: true, photoId: b.id, patch: { position: a.position === b.position ? idx + 1 : a.position } });
  };

  const busy = upload.isPending || patchPhoto.isPending || removePhoto.isPending;

  return (
    <div className="app-form">
      <p className="type-caption" style={{ margin: 0 }}>
        Up to {MAX_ISSUE_PHOTOS} photos (JPEG, PNG or WebP, max 5 MB each), displayed as a 2-column gallery in the email.
        Leave empty to hide this section automatically.
      </p>

      {photos.length === 0 ? (
        <p className="app-issue-empty">No photos added yet.</p>
      ) : (
        <div className="nl-gallery-grid">
          {photos.map((p, idx) => {
            const src = photoUrl(mediaBase, p.storage_path);
            return (
              <div key={p.id} className="nl-gallery-tile">
                {src && <img src={src} alt={p.alt_text} className="nl-gallery-thumb" loading="lazy" />}
                <div className="nl-gallery-meta">
                  <strong>{p.caption || p.alt_text}</strong>
                  {p.caption && <span className="type-caption">Alt: {p.alt_text}</span>}
                  {p.identifies_people && (
                    <div className="tec-row" style={{ padding: 0 }}>
                      <Checkbox
                        id={`ph-ag-${p.id}`}
                        label="People pictured agreed to share"
                        checked={!!p.agreement_ticked}
                        disabled={!canEdit || busy}
                        onChange={(e) => patchPhoto.mutate({ photoId: p.id, patch: { agreement_ticked: e.target.checked } })}
                      />
                      {!p.agreement_ticked && <Chip tone="danger">R18 consent needed</Chip>}
                    </div>
                  )}
                  {canEdit && (
                    <div className="tec-row" style={{ padding: 0 }}>
                      <button type="button" className="app-link-button" disabled={busy || idx === 0} onClick={() => void swap(idx, -1)}>
                        Earlier
                      </button>
                      <button type="button" className="app-link-button" disabled={busy || idx === photos.length - 1} onClick={() => void swap(idx, 1)}>
                        Later
                      </button>
                      <button
                        type="button"
                        className="app-link-button"
                        disabled={busy}
                        onClick={async () => {
                          if (
                            await confirm({
                              title: 'Remove this photo?',
                              message: 'This deletes the photo from this issue and its storage.',
                              confirmLabel: 'Remove photo',
                              tone: 'danger',
                            })
                          ) {
                            removePhoto.mutate(p);
                          }
                        }}
                      >
                        Remove
                      </button>
                    </div>
                  )}
                </div>
              </div>
            );
          })}
        </div>
      )}

      {(patchPhoto.isError || removePhoto.isError) && (
        <Notice tone="danger">{friendlyError(patchPhoto.error ?? removePhoto.error)}</Notice>
      )}

      {canEdit && photos.length < MAX_ISSUE_PHOTOS && (
        <details className="app-details">
          <summary>Add a photo ({photos.length}/{MAX_ISSUE_PHOTOS})</summary>
          <div className="app-form">
            <label className="tec-field" htmlFor="ph-file">
              <span>Photo file <span className="tec-hint">JPEG, PNG or WebP · up to 5 MB</span></span>
              <input
                id="ph-file"
                type="file"
                accept="image/jpeg,image/png,image/webp"
                className="tec-input app-file-input"
                onChange={(e) => {
                  const f = e.target.files?.[0] ?? null;
                  setFileErr('');
                  if (f && !NEWSLETTER_PHOTO_EXT[f.type]) {
                    setFileErr('Choose a JPEG, PNG or WebP image.');
                    setFile(null);
                    return;
                  }
                  if (f && f.size > NEWSLETTER_PHOTO_MAX_BYTES) {
                    setFileErr('That image is over 5 MB. Resize it before uploading.');
                    setFile(null);
                    return;
                  }
                  setFile(f);
                }}
              />
            </label>
            <div className="tec-fields app-grid-2">
              <TextField
                id="ph-alt"
                label="Description (alt text)"
                hint="Required for screen readers and email clients"
                maxLength={200}
                value={alt}
                onChange={(e) => setAlt(e.target.value)}
              />
              <TextField
                id="ph-cap"
                label="Caption (optional)"
                hint="Shown under the photo in the email"
                maxLength={160}
                value={caption}
                onChange={(e) => setCaption(e.target.value)}
              />
            </div>
            <Checkbox
              id="ph-ident"
              label="Recognisable people appear in this photo"
              checked={identifies}
              onChange={(e) => setIdentifies(e.target.checked)}
            />
            {identifies && (
              <Checkbox
                id="ph-agree"
                label="They agreed to be shared in The Greatness Brief (R18)"
                checked={agreed}
                onChange={(e) => setAgreed(e.target.checked)}
              />
            )}
            {(fileErr || upload.isError) && <Notice tone="danger">{fileErr || friendlyError(upload.error)}</Notice>}
            <div>
              <Button
                size="sm"
                variant="primary"
                disabled={!file || !alt.trim() || upload.isPending}
                onClick={() => upload.mutate()}
              >
                {upload.isPending ? 'Uploading…' : 'Upload photo'}
              </Button>
            </div>
          </div>
        </details>
      )}
    </div>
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
          size="sm"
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
          size="sm"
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
  const pct = list.length > 0 ? Math.round((received / list.length) * 100) : 0;
  return (
    <Card title="Team updates">
      {inputs.isPending && <LoadingState />}
      {inputs.data && list.length === 0 && <p style={{ margin: 0 }}>No team updates requested.</p>}
      {list.length > 0 && (
        <>
          <div className="tec-progress">
            <div className="tec-progress-head">
              <span>{received} of {list.length} received</span>
              <b>due {list[0].due_on ? shortDate(list[0].due_on) : '25th'}</b>
            </div>
            <div className="tec-progress-track">
              <span className="tec-progress-fill" style={{ width: `${pct}%` }} />
            </div>
          </div>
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

// ---------- The poll's totals, most chosen first, with proportional bar (counts only) ----------
function PollTotals({ rows }: { rows: { label: string; total: number }[] }) {
  const sorted = [...rows].sort((a, b) => b.total - a.total);
  const sum = sorted.reduce((acc, r) => acc + r.total, 0);
  return (
    <ul className="nl-poll-bars">
      {sorted.map((r, k) => {
        const pct = sum > 0 ? Math.round((r.total / sum) * 100) : 0;
        return (
          <li key={r.label}>
            <div className="nl-poll-bar-head">
              <span>
                {r.label}
                {k === 0 && sorted.length > 1 && r.total > sorted[1].total && (
                  <> <Chip tone="ok">Most chosen</Chip></>
                )}
              </span>
              <strong>{r.total} ({pct}%)</strong>
            </div>
            <div className="app-bar" aria-hidden="true">
              <span style={{ width: `${pct}%` }} />
            </div>
          </li>
        );
      })}
    </ul>
  );
}

// ---------- Last month's poll, to plan this issue (migration 62) ----------
function LastPollCard({ issueMonth }: { issueMonth: string }) {
  const issues = useIssues();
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
        Counts only, from {monthLabel(prev)}&apos;s issue.
      </p>
    </Card>
  );
}
