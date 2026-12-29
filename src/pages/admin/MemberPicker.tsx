// -------------------------------------------------------------------------------------
// Choose a G-Squad member by name (search as you type, from two letters; names only).
// Used by "Invite a leader" and (migration 57) the order of service's "Led by".
// Used by "Invite a leader" (migration 53: every leader is a member, so the invite links the
// new login to their member record; 13 Dec 2026: it is also the invite's only Name field,
// so the leader's name comes from their member record). The database checks the choice again.
// -------------------------------------------------------------------------------------
import { useDeferredValue, useState, type ChangeEvent } from 'react';
import { TEC } from '../../design-system';
import { searchPattern, useLinkSearch } from '../../data/linkedMember';
import { LoadingState } from '../../components/LoadingState';

const { TextField } = TEC;

export interface PickedMember { id: string; name: string }

export function MemberPicker({
  id,
  value,
  onChange,
  label = 'Member record',
  anyStatus = false,
  hint = 'Every leader is a G-Squad member: type 2 letters of their name',
}: {
  id: string;
  value: PickedMember | null;
  onChange: (m: PickedMember | null) => void;
  label?: string;
  hint?: string;
  anyStatus?: boolean;
}) {
  const [term, setTerm] = useState('');
  const search = useLinkSearch(useDeferredValue(term), anyStatus);

  if (value)
    return (
      <div className="tec-field">
        <span>{label}</span>
        <div className="tec-row" style={{ padding: 0 }}>
          <strong>{value.name}</strong>
          <button type="button" className="app-link-button" onClick={() => onChange(null)} aria-label={`Choose another member instead of ${value.name}`}>
            Change
          </button>
        </div>
      </div>
    );

  return (
    <div>
      <TextField
        id={id}
        label={label}
        hint={hint}
        maxLength={60}
        autoComplete="off"
        value={term}
        onChange={(e: ChangeEvent<HTMLInputElement>) => setTerm(e.target.value)}
      />
      {searchPattern(term) && search.isPending && <LoadingState />}
      {search.data && search.data.length === 0 && (
        <p className="type-caption">{anyStatus ? 'No member found.' : 'No active member found. Add them under Members first.'}</p>
      )}
      {search.data?.map((p) => (
        <button
          key={p.id}
          type="button"
          className="app-search-row"
          onClick={() => {
            onChange({ id: p.id, name: `${p.first_name} ${p.surname}` });
            setTerm('');
          }}
        >
          <span>{p.first_name} {p.surname}</span>
        </button>
      ))}
    </div>
  );
}
