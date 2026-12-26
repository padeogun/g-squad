// -------------------------------------------------------------------------------------
// Migration 86 (Paul, 26 Dec 2026): how many senior roles one leader can hold at once. Shown
// on the Leaders page to those who give roles; only the G-Squad Coordinator changes it (the
// database refuses anyone else, app.church_settings_guard). Raising it gives nobody a role,
// and lowering it ends none: leaders above the limit are marked on the list instead.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { useSettings } from '../../data/newsletter';
import { NOT_COMBINED } from '../../auth/useMe';

const { Card, Button, SelectField, Notice } = TEC;

export function SeniorRolesLimit({ canEdit }: { canEdit: boolean }) {
  const qc = useQueryClient();
  const settings = useSettings();
  // null until the Coordinator picks another number, so a refreshed setting shows through.
  const [picked, setPicked] = useState<number | null>(null);
  const save = useMutation({
    mutationFn: async (max: number) => {
      const { error } = await supabase
        .from('church_settings')
        .update({ senior_roles_max: max })
        .eq('church_id', settings.data!.church_id)
        .select('church_id')
        .single();
      if (error) throw error;
    },
    onSuccess: async () => {
      // Wait for the saved number before dropping the pick, so the old one doesn't flash back.
      await qc.invalidateQueries({ queryKey: ['church_settings'] });
      void qc.invalidateQueries({ queryKey: ['combined_senior_roles'] });
      setPicked(null);
    },
  });

  if (settings.error) return <Notice tone="danger">{friendlyError(settings.error)}</Notice>;
  if (!settings.data) return null;
  const current = settings.data.senior_roles_max;
  const value = picked ?? current;

  return (
    <Card title="Senior roles at once">
      <p style={{ margin: 0 }}>
        One leader can hold up to {current} of these at the same time: Resident Pastor, G-Squad Coordinator and
        Operations Lead (Deputy Resident Pastor).
        {!canEdit && ' The G-Squad Coordinator sets this.'}
      </p>
      {/* Security review 106 J05: shown to everyone who gives roles, not only the Coordinator. */}
      {value > 1 && (
        <Notice tone="warn" title="These roles check one another">
          One leader could then give both approvals: on the Greatness Brief as Resident Pastor and G-Squad Coordinator, or
          on Sunday plans and event budgets as Resident Pastor and Operations Lead. As G-Squad Coordinator and Operations
          Lead, nobody could approve their requests to delete a leader or member, or change a sign-in email. The Coordinator still needs to hold just that one before
          sending the Greatness Brief to members is switched on.
        </Notice>
      )}
      {canEdit && (
        <>
          <SelectField
            id="senior-roles-max"
            label="Most senior roles one leader can hold"
            value={String(value)}
            onChange={(e) => setPicked(Number(e.target.value))}
            options={NOT_COMBINED.map((_, i) => ({ value: String(i + 1), label: String(i + 1) }))}
          />
          {value < current && (
            <p className="type-caption" style={{ margin: 0 }}>
              Nobody loses a role. Leaders above the new limit are marked below until one of their roles is ended.
            </p>
          )}
          {save.isError && (
            <Notice tone="danger" title="Not saved">
              {friendlyError(save.error)}
            </Notice>
          )}
          <div>
            <Button variant="primary" disabled={value === current || save.isPending} onClick={() => save.mutate(value)}>
              {save.isPending ? 'Saving…' : 'Save limit'}
            </Button>
          </div>
        </>
      )}
    </Card>
  );
}
