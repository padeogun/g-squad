// -------------------------------------------------------------------------------------
// Sample data and go-live (migration 59, Paul 5 Dec 2026): the G-Squad Coordinator's
// buttons to load and remove the made-up sample data, and to reset all data ready for
// go-live.
//
// Each action asks for a typed phrase before it runs. The page hides itself from anyone
// else and once the church has gone live, but that is a courtesy only: the database
// (public.run_data_action, through the data-controls Edge Function) checks the role, the
// phrase and "never once live" itself.
//
// Migration 72 (Paul, 18 Dec 2026): after the reset, the page becomes the go-live set-up: the
// Coordinator adds every leader (their invitations are held, not emailed), checks the list of
// gaps, then presses "Hand over", which emails all the held invitations together. The
// database (public.run_handover) checks the role, the phrase and the order of steps.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';
import {
  DATA_ACTION_PHRASES,
  handOverSummary,
  phraseMatches,
  setupGaps,
  useDataAction,
  useDataControlsStatus,
  useSendHeld,
  useSetupStatus,
  type DataAction,
  type HandOverResult,
} from '../../data/dataControls';

import { HandoverOpsLead } from './HandoverOpsLead';

const { SectionHeading, Card, Notice, Button, StatTile, TextField } = TEC;

// One confirm box per action: the person types the phrase, then the button wakes up.
function Confirm({
  action,
  label,
  variant,
  onDone,
  describe,
}: {
  action: DataAction;
  label: string;
  variant: 'primary' | 'secondary';
  onDone: (msg: string) => void;
  // Optional: turn the function's result into the message (the hand-over reports counts).
  describe?: (result: Record<string, unknown>) => string;
}) {
  const [typed, setTyped] = useState('');
  const run = useDataAction();
  const phrase = DATA_ACTION_PHRASES[action];
  const ready = phraseMatches(action, typed) && !run.isPending;
  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        if (!ready) return;
        run.mutate(
          { action, phrase: typed },
          {
            onSuccess: (result) => {
              setTyped('');
              onDone(describe ? describe(result) : `${label}: done.`);
            },
          },
        );
      }}
    >
      <TextField
        id={`confirm-${action}`}
        label={`Type ${phrase} to confirm`}
        value={typed}
        autoComplete="off"
        spellCheck={false}
        onChange={(e) => setTyped(e.target.value)}
        disabled={run.isPending}
      />
      {run.isError && (
        <Notice tone="danger" title="Not done">
          {friendlyError(run.error)}
        </Notice>
      )}
      <div style={{ marginTop: 'var(--space-3)' }}>
        <Button type="submit" variant={variant} disabled={!ready}>
          {run.isPending ? 'Working…' : label}
        </Button>
      </div>
    </form>
  );
}

export function DataControls() {
  const me = useMe();
  const isCoordinator = hasRole(me.data, 'gsquad_coordinator');
  const status = useDataControlsStatus(isCoordinator);
  const [done, setDone] = useState<string | null>(null);

  if (me.isPending) return <LoadingState />;

  if (!isCoordinator) {
    return (
      <>
        <SectionHeading eyebrow="Admin" title="Sample data and go-live" rule />
        <Notice tone="info">Only the G-Squad Coordinator can load sample data or reset the app for go-live.</Notice>
      </>
    );
  }
  if (status.isPending) return <LoadingState />;
  if (status.isError) return <Notice tone="danger">{friendlyError(status.error)}</Notice>;

  const s = status.data;
  // Once live, nothing here runs again: real data is never wiped by a button. What is left is
  // the go-live set-up and its hand-over (migration 72).
  if (s?.went_live_at) return <GoLiveSetup wentLiveAt={s.went_live_at} />;

  const loaded = (s?.sample_people ?? 0) > 0;
  return (
    <>
      <SectionHeading eyebrow="Admin" title="Sample data and go-live" rule>
        Made-up members and events for trying the app, and the reset that clears everything before real members go in.
      </SectionHeading>

      {done && (
        <Notice tone="ok" title="Done">
          {done}
        </Notice>
      )}

      <div className="tec-stats" style={{ padding: 0 }}>
        <StatTile label="Sample members" value={s?.sample_people ?? 0} tone={loaded ? 'brand' : 'default'} />
        <StatTile label="Sample projects" value={s?.sample_projects ?? 0} />
        <StatTile label="Other member records" value={s?.other_people ?? 0} note="Leaders' own records and anyone typed in" />
      </div>

      <Card title={loaded ? 'Remove the sample data' : 'Load the sample data'}>
        {loaded ? (
          <p style={{ margin: 0 }}>
            Removes the 30 sample members and everything that belongs to them: their projects, Sundays, serving, notes and
            figures. Anything a leader typed in stays. Leaders&rsquo; roles are not changed.
          </p>
        ) : (
          <p style={{ margin: 0 }}>
            Adds 30 made-up members (emails end in @g-squad.example, which cannot receive mail), past and coming Sundays,
            events at every stage, one-to-ones, notes and figures, so every screen has something to show. It is refused
            once real members are in the app.
          </p>
        )}
        <Confirm
          key={loaded ? 'remove' : 'load'}
          action={loaded ? 'remove_sample' : 'load_sample'}
          label={loaded ? 'Remove sample data' : 'Load sample data'}
          variant="secondary"
          onDone={setDone}
        />
      </Card>

      <Card title="Reset all data for go-live">
        <Notice tone="warn" title="This cannot be undone">
          Every member who is not a leader, and everything recorded (projects and events, Sundays, serving, one-to-ones,
          notes, faith details, attendance, newsletters, goals, feedback and requests) is deleted. The church is then
          marked live: sample data can never be loaded again and this reset is switched off for good.
        </Notice>
        <p style={{ margin: 0 }}>
          Kept: the church&rsquo;s settings, purposes, teams, rota roles, stages and lists, communities, templates, every
          leader&rsquo;s sign-in, roles and own member record with their team places, and the audit log.
        </p>
        <Confirm action="go_live_reset" label="Reset all data for go-live" variant="primary" onDone={setDone} />
      </Card>
    </>
  );
}

// -------------------------------------------------------------------------------------
// Migration 72: the go-live set-up and hand-over, shown once the church has gone live.
// -------------------------------------------------------------------------------------
const longDate = (iso: string) => new Date(iso).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric' });

function GoLiveSetup({ wentLiveAt }: { wentLiveAt: string }) {
  const setup = useSetupStatus(true);
  const sendHeld = useSendHeld();
  const [done, setDone] = useState<string | null>(null);

  if (setup.isPending) return <LoadingState />;
  if (setup.isError) return <Notice tone="danger">{friendlyError(setup.error)}</Notice>;
  const st = setup.data;
  const handedOver = st?.handed_over_at ?? null;
  const gaps = st ? setupGaps(st) : [];

  return (
    <>
      <SectionHeading eyebrow="Admin" title="Go-live set-up" rule>
        Reset for go-live on {longDate(wentLiveAt)}. Sample data and the reset are switched off for good.
      </SectionHeading>

      {done && (
        <Notice tone="ok" title="Done">
          {done}
        </Notice>
      )}

      {handedOver ? (
        <Card title="Handed over">
          <Notice tone="ok" title={`Handed over on ${longDate(handedOver)}`}>
            Leaders run their own areas now. Invitations go out as soon as a leader is added, as usual.
          </Notice>
          {(st?.held_invitations ?? 0) > 0 && (
            <>
              <p style={{ margin: 0 }}>
                {st!.held_invitations} invitation{st!.held_invitations === 1 ? ' is' : 's are'} still to send (an email limit
                stopped them, or the account needs checking on the Leaders page).
              </p>
              {sendHeld.isError && (
                <Notice tone="danger" title="Not sent">
                  {friendlyError(sendHeld.error)}
                </Notice>
              )}
              <div>
                <Button
                  variant="primary"
                  icon="mail"
                  disabled={sendHeld.isPending}
                  onClick={() =>
                    sendHeld.mutate(undefined, { onSuccess: (r) => setDone(handOverSummary(r as unknown as HandOverResult)) })
                  }
                >
                  {sendHeld.isPending ? 'Sending…' : 'Send the remaining invitations'}
                </Button>
              </div>
            </>
          )}
        </Card>
      ) : (
        <>
          <div className="tec-stats" style={{ padding: 0 }}>
            <StatTile label="Invitations held" value={st?.held_invitations ?? 0} tone="brand" note="Emailed at hand-over" />
            <StatTile label="Teams without a Team Lead" value={st?.teams_without_lead ?? 0} />
            <StatTile label="Members not in a team" value={st?.members_without_team ?? 0} />
          </div>

          <Card title="1. Set up members and leaders">
            <p style={{ margin: 0 }}>
              Add or upload the members, put them in their teams, and add every leader with their role on the Leaders page.
              Nobody is emailed yet: each leader shows as &ldquo;Invite held until hand-over&rdquo;, so they meet a finished
              app when they first sign in.
            </p>
            {gaps.length > 0 ? (
              <Notice tone="warn" title="Still to do">
                <ul style={{ margin: 0, paddingLeft: '1.2em' }}>
                  {gaps.map((g) => (
                    <li key={g}>{g}</li>
                  ))}
                </ul>
              </Notice>
            ) : (
              <Notice tone="ok" title="Nothing missing">
                Every team has a Team Lead, every active member is in a team, and the Resident Pastor and Operations Lead
                are in place.
              </Notice>
            )}
          </Card>

          <Card title="2. Hand over">
            <Notice tone="warn" title="This cannot be undone">
              Every held invitation is emailed now. Each link works for one hour, so tell the leaders to expect it. After
              this, invitations go out as soon as a leader is added, as usual.
            </Notice>
            {/* Migration 85: what happens to the Operations Lead (named by the Resident Pastor on Leaders). */}
            <HandoverOpsLead compact />
            <Confirm
              action="hand_over"
              label="Hand over"
              variant="primary"
              onDone={setDone}
              describe={(r) => `Handed over. ${handOverSummary(r as unknown as HandOverResult)}`}
            />
          </Card>
        </>
      )}
    </>
  );
}
