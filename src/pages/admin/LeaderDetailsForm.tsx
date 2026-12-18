// -------------------------------------------------------------------------------------
// Edit a leader's details (migration 54): display name, contact details on their member
// record, and sign-in email. Used on Profile (your own) and on Leaders (the G-Squad
// Coordinator, for another leader). Each part saves on its own, so one refusal does not
// lose the others. The database and the leader-account function decide what is allowed.
// 17 Dec 2026 (Paul: "more compact and efficiently used"; fields were out of line): each part
// is one row, with its name on the left and its fields and button on one grid on the right.
// Hints sit under their box (app.css), so every label, box and button in a row lines up.
// -------------------------------------------------------------------------------------
import { useState, type ChangeEvent } from 'react';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { useCanChangeSigninEmail, useLeaderContact, useLeaderDetailsChange } from '../../data/leaderAccount';

const { Card, Button, Notice, TextField } = TEC;

export function LeaderDetailsForm({ userId, isSelf, name, signinEmail, onClose }: {
  userId: string;
  isSelf: boolean;
  name: string;
  signinEmail?: string | null;
  onClose?: () => void;
}) {
  const contact = useLeaderContact(userId);
  const canSignin = useCanChangeSigninEmail(userId, isSelf);
  const { rename, contact: saveContact, signin } = useLeaderDetailsChange(userId, isSelf);
  const [displayName, setDisplayName] = useState(name);
  const [newSignin, setNewSignin] = useState('');

  const field = (set: (v: string) => void) => (e: ChangeEvent<HTMLInputElement>) => set(e.target.value);

  return (
    <Card title={isSelf ? 'Edit my details' : `Edit ${name}'s details`}>
      <div className="app-detail-row">
        <h3 className="app-detail-name">Name</h3>
        <div className="tec-fields app-detail-fields">
          <TextField id={`dn-${userId}`} label="Display name" maxLength={200} value={displayName} onChange={field(setDisplayName)} />
          <div className="app-field-action">
            <Button size="sm" disabled={rename.isPending || !displayName.trim() || displayName.trim() === name}
              onClick={() => rename.mutate(displayName)}>
              Save name
            </Button>
          </div>
          {rename.isError && <Notice tone="danger">{friendlyError(rename.error)}</Notice>}
          {rename.isSuccess && <Notice tone="ok">Name saved.</Notice>}
        </div>
      </div>

      <div className="app-detail-row">
        <h3 className="app-detail-name">
          Contact
          <span className="type-caption">On {isSelf ? 'your' : 'their'} member record</span>
        </h3>
        <div className="tec-fields app-detail-fields">
        {contact.isError && <Notice tone="danger">{friendlyError(contact.error)}</Notice>}
        {contact.isSuccess && !contact.data && (
          <Notice tone="info">This login is not linked to a member record yet, so there are no contact details to edit.</Notice>
        )}
        {contact.data && (
          // Mounted once the details have loaded, so its fields start from them.
          <ContactFields userId={userId} initial={contact.data} pending={saveContact.isPending}
            onSave={(v) => saveContact.mutate(v)} />
        )}
        {saveContact.isError && <Notice tone="danger">{friendlyError(saveContact.error)}</Notice>}
        {saveContact.isSuccess && <Notice tone="ok">Contact details saved.</Notice>}
        </div>
      </div>

      {(isSelf || canSignin.data) && (
        <div className="app-detail-row">
        <h3 className="app-detail-name">Sign-in email</h3>
        <div className="tec-fields app-detail-fields">
          {/* The explanation sits under the box as its hint, so the row stays one line high. */}
          <TextField id={`si-${userId}`} label="New sign-in email" type="email" maxLength={254} value={newSignin} onChange={field(setNewSignin)}
            hint={isSelf
              ? `Now ${signinEmail ?? 'not known'}. It changes only when you confirm the link we email.`
              : 'The Deputy Resident Pastor approves (the Resident Pastor is told); the leader is then emailed at their current address and makes the change themselves on My profile.'} />
          <div className="app-field-action">
            <Button size="sm" disabled={signin.isPending || !newSignin.includes('@')}
              onClick={() => signin.mutate(newSignin, { onSuccess: () => setNewSignin('') })}>
              {isSelf ? 'Send confirmation' : 'Ask the Deputy Resident Pastor'}
            </Button>
          </div>
          {signin.isError && <Notice tone="danger">{friendlyError(signin.error)}</Notice>}
          {signin.isSuccess && (
            <Notice tone="ok">
              {signin.data === 'requested'
                ? 'Asked. Once the Deputy Resident Pastor approves, the leader is emailed to make the change themselves.'
                : 'Confirmation sent. Nothing changes until it is confirmed.'}
            </Notice>
          )}
        </div>
        </div>
      )}
      {!isSelf && canSignin.data === false && (
        <p className="type-caption">A senior leader's sign-in email is changed only by them.</p>
      )}
      {onClose && <Button variant="quiet" onClick={onClose}>Close</Button>}
    </Card>
  );
}

// The contact fields, starting from the loaded details.
function ContactFields({ userId, initial, pending, onSave }: {
  userId: string;
  initial: { email: string | null; phones: string[] | null };
  pending: boolean;
  onSave: (v: { email: string; phones: string[] }) => void;
}) {
  const [email, setEmail] = useState(initial.email ?? '');
  const p = initial.phones ?? [];
  const [phones, setPhones] = useState([p[0] ?? '', p[1] ?? '', p[2] ?? '']);
  return (
    <>
      <TextField id={`em-${userId}`} label="Contact email" type="email" maxLength={254} value={email}
        onChange={(e: ChangeEvent<HTMLInputElement>) => setEmail(e.target.value)} />
      {phones.map((ph, i) => (
        <TextField key={i} id={`ph-${userId}-${i}`} label={`Phone ${i + 1}`} hint={i === 0 ? 'With country code for WhatsApp, e.g. +44 7…' : undefined}
          type="tel"
          maxLength={30} value={ph}
          onChange={(e: ChangeEvent<HTMLInputElement>) => setPhones(phones.map((x, j) => (j === i ? e.target.value : x)))} />
      ))}
      <div className="app-field-action">
        <Button size="sm" disabled={pending} onClick={() => onSave({ email, phones: phones.filter((x) => x.trim()) })}>
          Save contact details
        </Button>
      </div>
    </>
  );
}
