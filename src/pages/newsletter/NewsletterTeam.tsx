// -------------------------------------------------------------------------------------
// The Newsletter Editor's team (migration 51, Paul 3 Dec 2026): G-Squad members named as
// contributors. They have no account and see nothing in the app; this list only records
// who helps and with what. Editors and the G-Squad Coordinator keep it; the Resident
// Pastor and Operations Lead can read it. The database enforces all of that.
// -------------------------------------------------------------------------------------
import { useDeferredValue, useState, type ChangeEvent } from 'react';
import { TEC } from '../../design-system';
import { DataTable } from '../../components/DataTable';
import { friendlyError } from '../../data/errors';
import { useNewsletterMemberSearch, useNewsletterTeam, useNewsletterTeamChange } from '../../data/newsletter';
import { LoadingState } from '../../components/LoadingState';
import { useBoundedRows } from '../../components/useBoundedRows';

const { Card, Notice, Button, Chip, TextField } = TEC;

export function NewsletterTeam({ canKeep }: { canKeep: boolean }) {
  const team = useNewsletterTeam();
  const { add, remove } = useNewsletterTeamChange();
  const [term, setTerm] = useState('');
  const [contribution, setContribution] = useState('');
  // Deferred so typing stays smooth; the search itself waits for two letters.
  const search = useNewsletterMemberSearch(useDeferredValue(term));

  // Four rows, then 'Show all' (cards across the app, 4 Dec 2026).
  const b = useBoundedRows(team.data ?? [], { noun: 'names' });
  return (
    <Card title="Newsletter team">
      <p className="type-caption" style={{ margin: 0 }}>
        G-Squad members who help with the newsletter. They are named here only: they do not sign in or see the app.
      </p>
      {team.isPending && <LoadingState />}
      {team.isError && <Notice tone="danger">{friendlyError(team.error)}</Notice>}
      {team.data && team.data.length === 0 && <p className="type-caption">Nobody named yet.</p>}
      {team.data && team.data.length > 0 && (
        <DataTable
          columns={[
            { key: 'name', label: 'Name' },
            { key: 'helps', label: 'Helps with' },
            { key: 'act', label: '' },
          ]}
          rows={b.shown.map((t) => ({
            id: t.id,
            name: (
              <span>
                {t.display_name} {!t.still_serving && <Chip tone="warn">Not serving now</Chip>}
              </span>
            ),
            helps: t.contribution ?? '–',
            act: canKeep ? (
              <Button size="sm" variant="quiet" disabled={remove.isPending} onClick={() => remove.mutate(t.id)}>
                Remove
              </Button>
            ) : null,
          }))}
        />
      )}
      {b.foot}
      {remove.isError && <Notice tone="danger">{friendlyError(remove.error)}</Notice>}

      {canKeep && (
        <div className="app-form">
          <div className="tec-fields">
            <TextField
              id="nt-helps"
              label="Helps with (optional)"
              hint="What they help with only, e.g. photos or proof-reading"
              maxLength={60}
              value={contribution}
              onChange={(e: ChangeEvent<HTMLInputElement>) => setContribution(e.target.value)}
            />
            <TextField
              id="nt-search"
              label="Add a member"
              hint="Type at least 2 letters of a first name or surname"
              maxLength={60}
              value={term}
              onChange={(e: ChangeEvent<HTMLInputElement>) => setTerm(e.target.value)}
            />
          </div>
          {term.trim().length >= 2 && (
            <div>
              {search.isPending && <LoadingState />}
              {search.data && search.data.length === 0 && <p className="type-caption">No serving member found.</p>}
              {search.data?.map((p) => (
                <button
                  key={p.person_id}
                  type="button"
                  className="app-search-row"
                  disabled={add.isPending}
                  onClick={() =>
                    add.mutate(
                      { personId: p.person_id, contribution },
                      { onSuccess: () => { setTerm(''); setContribution(''); } },
                    )
                  }
                >
                  <span>{p.display_name}</span>
                </button>
              ))}
            </div>
          )}
          {add.isError && <Notice tone="danger">{friendlyError(add.error)}</Notice>}
        </div>
      )}
    </Card>
  );
}
