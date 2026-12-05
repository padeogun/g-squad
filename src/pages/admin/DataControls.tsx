// -------------------------------------------------------------------------------------
// Sample data and go-live (migration 59, Paul 5 Dec 2026): the G-Squad Coordinator's
// buttons to load and remove the made-up sample data, and to reset all data ready for
// go-live.
//
// Each action asks for a typed phrase before it runs. The page hides itself from anyone
// else and once the church has gone live, but that is a courtesy only: the database
// (public.run_data_action, through the data-controls Edge Function) checks the role, the
// phrase and "never once live" itself.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';
import {
  DATA_ACTION_PHRASES,
  phraseMatches,
  useDataAction,
  useDataControlsStatus,
  type DataAction,
} from '../../data/dataControls';

const { SectionHeading, Card, Notice, Button, StatTile, TextField } = TEC;

// One confirm box per action: the person types the phrase, then the button wakes up.
function Confirm({
  action,
  label,
  variant,
  onDone,
}: {
  action: DataAction;
  label: string;
  variant: 'primary' | 'secondary';
  onDone: (msg: string) => void;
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
            onSuccess: () => {
              setTyped('');
              onDone(`${label}: done.`);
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
  // Once live, nothing here runs again: real data is never wiped by a button.
  if (s?.went_live_at) {
    return (
      <>
        <SectionHeading eyebrow="Admin" title="Sample data and go-live" rule />
        <Notice tone="ok" title="This church is live">
          Reset for go-live on{' '}
          {new Date(s.went_live_at).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric' })}. Sample
          data can no longer be loaded, and the reset is switched off for good.
        </Notice>
      </>
    );
  }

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
