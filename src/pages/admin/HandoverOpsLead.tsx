// -------------------------------------------------------------------------------------
// Migration 85: "Operations Lead from hand-over". Shown on the Leaders page while the go-live
// set-up waits to be handed over, and on the hand-over card. The Resident Pastor picks the
// leader (starting on the Deputy Resident Pastor label holder); everyone else allowed to see
// it reads the plan. The database checks every rule; the screen only offers the choice.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { TEC } from '../../design-system';
import { friendlyError } from '../../data/errors';
import { useLeaders } from '../../data/reference';
import { initialPick, opsLeadPlan, sharesName, useHandoverOpsLead, useSetHandoverOpsLead } from '../../data/handoverOpsLead';

const { Card, Button, SelectField, Notice } = TEC;

export function HandoverOpsLead({ compact = false }: { compact?: boolean }) {
  const state = useHandoverOpsLead();
  const save = useSetHandoverOpsLead();
  const leaders = useLeaders();
  const s = state.data;
  // null until the Resident Pastor changes the picker: it then starts on the saved choice, or
  // the suggestion (derived each render, so a refreshed state shows through).
  const [picked, setPicked] = useState<string | null>(null);

  // Nothing to show: not allowed to see it, or no hand-over waiting (once handed over, the
  // role is simply on the Leaders list).
  if (!s || !s.in_setup) return null;

  // Review 105 H03: a saved choice that no longer fits stops the hand-over, so say why here.
  const plan = (
    <>
      <p style={{ margin: 0 }}>{opsLeadPlan(s)}</p>
      {s.problem && (
        <Notice tone="warn" title="The hand-over will stop">
          {s.problem}. The Resident Pastor can choose again, or clear the choice, on the Leaders page.
        </Notice>
      )}
    </>
  );
  if (!s.can_name || compact) {
    return compact ? plan : <Card title="Operations Lead from hand-over">{plan}</Card>;
  }

  // Active leaders only; the database refuses the Resident Pastor and the Coordinator itself.
  // Review 105 H01: two leaders with the same name are told apart by a marker, and the sign-in
  // address of whoever is chosen is shown below, so the Resident Pastor knows who it is.
  const options = (leaders.data ?? [])
    .filter((l) => l.is_active)
    .map((l) => ({ value: l.id, label: sharesName(s, l.display_name) ? `${l.display_name} (same name as another leader)` : l.display_name }));
  const pick = picked ?? initialPick(s);
  const unsaved = pick !== (s.named_user_id ?? '');
  // The address shown: the saved choice's or the suggestion's, when that is what's picked.
  const email = pick && pick === s.named_user_id ? s.named_email : pick && pick === s.suggested_user_id ? s.suggested_email : null;

  return (
    <Card title="Operations Lead from hand-over">
      <p style={{ margin: 0 }}>
        As Resident Pastor you choose who becomes Operations Lead (Deputy Resident Pastor) when the G-Squad Coordinator
        hands over. Until then the role stays where it is.
      </p>
      {plan}
      {!s.named_user_id && s.suggested_user_id && (
        <Notice tone="info" title="Suggested">
          {s.suggested_name} holds the Deputy Resident Pastor place, so they are chosen below. Save to confirm.
        </Notice>
      )}
      <SelectField
        id="handover-ops-lead"
        label="Operations Lead from hand-over"
        value={pick}
        onChange={(e) => setPicked(e.target.value)}
        options={[{ value: '', label: 'Nobody: keep it as it is' }, ...options]}
      />
      {email ? (
        <p className="type-caption" style={{ margin: 0 }}>
          Signs in as {email}. Check this is the right person before saving.
        </p>
      ) : (
        pick && (
          <p className="type-caption" style={{ margin: 0 }}>
            Their sign-in address shows here once saved. Check it is the right person.
          </p>
        )
      )}
      {save.isError && (
        <Notice tone="danger" title="Not saved">
          {friendlyError(save.error)}
        </Notice>
      )}
      <div>
        <Button variant="primary" disabled={!unsaved || save.isPending} onClick={() => save.mutate(pick || null, { onSuccess: () => setPicked(null) })}>
          {save.isPending ? 'Saving…' : 'Save'}
        </Button>
      </div>
    </Card>
  );
}
