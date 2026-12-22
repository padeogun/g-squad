// -------------------------------------------------------------------------------------
// Network figures (migration 74): each church's monthly G-Squad figures pack, side by side
// (Paul: comparing churches is acceptable), grouped by the four TEC focus areas. Counts
// only; the database hides small numbers before they reach this page. The Network Admin and
// Network Pastor set the shared definitions here.
// -------------------------------------------------------------------------------------
import { useState, type FormEvent } from 'react';
import { TEC } from '../../design-system';
import { PageHeader } from '../../components/PageHeader';
import { DataTable } from '../../components/DataTable';
import { LoadingState } from '../../components/LoadingState';
import { friendlyError } from '../../data/errors';
import {
  FIGURE_ITEMS,
  finishedMonths,
  hasNetworkRole,
  monthLabel,
  showFigure,
  useNetworkFigures,
  useNetworkSettings,
  useSaveNetworkSettings,
  type NetworkSettings,
} from '../../data/network';
import { useChurchCover } from '../../data/network';
import { useNetworkContext } from './NetworkShell';

const { Card, Notice, Button, TextField, SelectField } = TEC;

function Definitions({ settings, canEdit }: { settings: NetworkSettings; canEdit: boolean }) {
  const save = useSaveNetworkSettings();
  const [months, setMonths] = useState(String(settings.active_window_months));
  const [threshold, setThreshold] = useState(String(settings.small_number_threshold));
  const [msg, setMsg] = useState<{ tone: 'ok' | 'danger'; text: string } | null>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setMsg(null);
    try {
      await save.mutateAsync({ active_window_months: Number(months), small_number_threshold: Number(threshold) });
      setMsg({ tone: 'ok', text: 'Saved. Packs sent from now on use these definitions.' });
    } catch (err) {
      setMsg({ tone: 'danger', text: friendlyError(err) });
    }
  }

  return (
    <Card title="Shared definitions">
      <p style={{ margin: 0 }}>
        An <strong>active member</strong> has served at least once in the last {settings.active_window_months} month(s). Counts
        from 1 to {settings.small_number_threshold - 1} show as &ldquo;fewer than {settings.small_number_threshold}&rdquo;, so no
        one can be picked out.
      </p>
      {canEdit && (
        <form className="app-form" onSubmit={onSubmit}>
          <TextField id="def-months" label="Active window (months, 1 to 12)" type="number" min={1} max={12} value={months} onChange={(e) => setMonths(e.target.value)} />
          <TextField id="def-threshold" label="Hide counts below (3 to 10)" type="number" min={3} max={10} value={threshold} onChange={(e) => setThreshold(e.target.value)} />
          {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
          <div>
            <Button type="submit" variant="secondary" disabled={save.isPending}>
              {save.isPending ? 'Saving…' : 'Save definitions'}
            </Button>
          </div>
        </form>
      )}
    </Card>
  );
}

export function NetworkFigures() {
  const st = useNetworkContext();
  // Only the Network Pastor changes the definitions (the database refuses anyone else).
  const canEdit = hasNetworkRole(st, 'network_pastor');
  // Worked out once per visit (a stable list for the month picker).
  const [months] = useState(() => finishedMonths(new Date(), 24));
  const [month, setMonth] = useState(months[0]);
  const figures = useNetworkFigures(month, month);
  const settings = useNetworkSettings();
  const cover = useChurchCover();

  const rows = figures.data ?? [];
  const threshold = rows[0]?.small_number_threshold ?? settings.data?.small_number_threshold ?? 5;
  const sent = new Set(rows.map((r) => r.church_id));
  const notSent = (cover.data ?? []).filter((c) => !sent.has(c.church_id)).map((c) => c.church_name);

  return (
    <>
      <PageHeader eyebrow={st.network_name ?? 'Network'} title="Figures">
        Each church&apos;s Resident Pastor sends a monthly pack. The database works the counts out from the church&apos;s
        records, so they cannot be typed in. Churches are shown side by side.
      </PageHeader>

      <SelectField
        id="fig-month"
        label="Month"
        value={month}
        onChange={(e) => setMonth(e.target.value)}
        options={months.map((m) => ({ value: m, label: monthLabel(m) }))}
      />

      {figures.isPending && <LoadingState />}
      {figures.isError && <Notice tone="danger">{friendlyError(figures.error)}</Notice>}
      {figures.data && rows.length === 0 && <Notice tone="info">No church has sent a pack for {monthLabel(month)} yet.</Notice>}
      {rows.length > 0 && (
        <DataTable
          caption={`G-Squad figures, ${monthLabel(month)}`}
          stack={false}
          paginate={false}
          groupBy="group"
          columns={[{ key: 'figure', label: 'Figure' }, ...rows.map((r) => ({ key: r.church_id, label: r.church_is_live ? r.church_name : `${r.church_name} (sample data)`, align: 'right' as const }))]}
          rows={FIGURE_ITEMS.map((f) => ({
            id: f.key,
            group: f.group,
            figure: f.label,
            ...Object.fromEntries(rows.map((r) => [r.church_id, showFigure(r.figures[f.key], threshold)])),
          }))}
        />
      )}
      {rows.length > 0 && (
        <p className="type-caption">
          {rows.map((r) => `${r.church_name}: version ${r.version}, sent ${r.submitted_at.slice(0, 10)}${r.submitted_by_name ? ` by ${r.submitted_by_name}` : ''}, active over ${r.active_window_months} month(s)`).join('. ')}.
        </p>
      )}
      {rows.some((r) => !r.church_is_live) && (
        <Notice tone="warn">Churches marked &ldquo;sample data&rdquo; have not gone live yet: their figures are made up for testing.</Notice>
      )}
      {figures.data && notSent.length > 0 && <Notice tone="warn" title="Not sent yet">{notSent.join(', ')}</Notice>}

      {settings.data && <Definitions key={`${settings.data.active_window_months}-${settings.data.small_number_threshold}`} settings={settings.data} canEdit={canEdit} />}
    </>
  );
}
