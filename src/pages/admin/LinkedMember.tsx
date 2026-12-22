// -------------------------------------------------------------------------------------
// Leaders page: the "Member record" cell. Shows which G-Squad member a login belongs to and,
// for the Resident Pastor or G-Squad Coordinator, lets them link, change or remove it
// (migration 52). The link is how the app knows a leader is in the Maturity Purpose (needed
// for the TECi Coordinator and Newsletter Editor roles), whose holiday time off creates,
// and that leaders do not recognise their own values. The database enforces every rule.
// -------------------------------------------------------------------------------------
import { useDeferredValue, useState, type ChangeEvent } from 'react';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { searchPattern, useLinkSearch, useSetLink } from '../../data/linkedMember';
import { LoadingState } from '../../components/LoadingState';
import { useConfirm } from '../../components/ConfirmDialog';

const { Button, Notice, TextField, Chip } = TEC;

export function LinkedMember({
  userId,
  displayName,
  personId,
  personName,
  canLink,
  needsLink = false,
  canUnlink = true,
}: {
  userId: string;
  displayName: string;
  personId: string | null;
  personName: string | undefined;
  canLink: boolean;
  // Migration 53: a leader holding roles but not linked (flagged), and whether Unlink is offered.
  needsLink?: boolean;
  canUnlink?: boolean;
}) {
  const [editing, setEditing] = useState(false);
  const [term, setTerm] = useState('');
  // Deferred so typing stays smooth; the search waits for two letters.
  const search = useLinkSearch(useDeferredValue(term));
  const setLink = useSetLink();
  const confirm = useConfirm();
  const done = () => { setEditing(false); setTerm(''); };

  const label = personId
    ? (personName ?? 'Linked')
    : needsLink
      ? <Chip tone="warn">Not linked</Chip>
      : <span className="type-caption">Not linked</span>;

  if (!editing)
    return (
      <div className="tec-row" style={{ padding: 0 }}>
        <span>{label}</span>
        {canLink && (
          <button type="button" className="app-link-button" onClick={() => setEditing(true)}
            aria-label={`${personId ? 'Change' : 'Link'} the member record for ${displayName}`}>
            {personId ? 'Change' : 'Link'}
          </button>
        )}
        {canLink && canUnlink && personId && (
          <button type="button" className="app-link-button" disabled={setLink.isPending}
            aria-label={`Remove the member record link for ${displayName}`}
            onClick={async () => {
              if (
                await confirm({
                  title: 'Remove member record link?',
                  message: `Remove the member record link for ${displayName}?`,
                  confirmLabel: 'Unlink',
                  tone: 'danger',
                })
              ) {
                setLink.mutate({ userId, personId: null });
              }
            }}>
            Unlink
          </button>
        )}
        {setLink.isError && <Notice tone="danger">{friendlyError(setLink.error)}</Notice>}
      </div>
    );

  return (
    <div>
      <TextField
        id={`link-${userId}`}
        label={`Member record for ${displayName}`}
        hint="Type at least 2 letters of a first name or surname"
        maxLength={60}
        value={term}
        onChange={(e: ChangeEvent<HTMLInputElement>) => setTerm(e.target.value)}
      />
      {searchPattern(term) && search.isPending && <LoadingState />}
      {search.data && search.data.length === 0 && <p className="type-caption">No active member found.</p>}
      {search.data?.map((p) => (
        <button
          key={p.id}
          type="button"
          className="app-search-row"
          disabled={setLink.isPending || p.id === personId}
          onClick={() => setLink.mutate({ userId, personId: p.id }, { onSuccess: done })}
        >
          <span>{p.first_name} {p.surname}</span>
        </button>
      ))}
      {setLink.isError && <Notice tone="danger">{friendlyError(setLink.error)}</Notice>}
      <Button size="sm" variant="quiet" onClick={done}>Cancel</Button>
    </div>
  );
}
