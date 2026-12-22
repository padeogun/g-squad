// -------------------------------------------------------------------------------------
// Monthly figures pack (migration 74). The Resident Pastor (or the interim) previews the
// counts the database works out for a finished month and sends them to the network. A pack
// can't be changed after sending; sending again makes a new version and the network reads
// the latest. Counts only: no names, faith fields or notes ever leave the church this way.
// The Operations Lead and G-Squad Coordinator see what was sent.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { TEC } from '../../design-system';
import { PageHeader } from '../../components/PageHeader';
import { DataTable } from '../../components/DataTable';
import { LoadingState } from '../../components/LoadingState';
import { useConfirm } from '../../components/ConfirmDialog';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import {
  FIGURE_ITEMS,
  finishedMonths,
  latestPerMonth,
  monthLabel,
  useFiguresPacks,
  useFiguresPreview,
  useSubmitFiguresPack,
} from '../../data/network';

const { Card, Notice, Button, SelectField } = TEC;

export function FiguresPack() {
  const me = useMe();
  // The database decides who may send (RP or interim); this only hides the button for others.
  const mightSend = hasRole(me.data, 'resident_pastor', 'operations_lead');
  // Worked out once per visit (a stable list for the month picker).
  const [months] = useState(() => finishedMonths(new Date(), 24));
  const [month, setMonth] = useState(months[0]);
  const preview = useFiguresPreview(month, mightSend);
  const packs = useFiguresPacks();
  const submit = useSubmitFiguresPack();
  const confirm = useConfirm();
  const [msg, setMsg] = useState<{ tone: 'ok' | 'danger'; text: string } | null>(null);

  const sentForMonth = (packs.data ?? []).filter((p) => p.period === month);

  async function onSend() {
    setMsg(null);
    const again = sentForMonth.length > 0;
    const ok = await confirm({
      title: again ? 'Send a new version' : 'Send to the network',
      message: again
        ? `${monthLabel(month)} was sent before. Send these figures as version ${sentForMonth.length + 1}? The network will read the new one.`
        : `Send the ${monthLabel(month)} figures to the network? A sent pack can't be changed.`,
      confirmLabel: 'Send',
    });
    if (!ok) return;
    try {
      await submit.mutateAsync(month);
      setMsg({ tone: 'ok', text: `${monthLabel(month)} sent to the network.` });
    } catch (e) {
      setMsg({ tone: 'danger', text: friendlyError(e) });
    }
  }

  return (
    <>
      <PageHeader eyebrow="Network" title="Monthly figures">
        Counts the network reads each month, worked out from this church&apos;s records. No names leave the church this way.
      </PageHeader>

      {mightSend && (
        <Card title="Preview and send">
          <SelectField
            id="pack-month"
            label="Month"
            value={month}
            onChange={(e) => {
              setMonth(e.target.value);
              setMsg(null);
            }}
            options={months.map((m) => ({ value: m, label: monthLabel(m) }))}
          />
          {preview.isPending && <LoadingState />}
          {/* An Operations Lead who is not the interim gets the database's refusal here. */}
          {preview.isError && <Notice tone="info">{friendlyError(preview.error)}</Notice>}
          {preview.data && (
            <>
              <DataTable
                caption={`Figures for ${monthLabel(month)}`}
                stack={false}
                paginate={false}
                groupBy="group"
                columns={[
                  { key: 'figure', label: 'Figure' },
                  { key: 'value', label: 'Count', align: 'right' },
                ]}
                rows={FIGURE_ITEMS.map((f) => ({
                  id: f.key,
                  group: f.group,
                  figure: f.label,
                  value: String(preview.data.figures[f.key] ?? 0),
                }))}
              />
              <p className="type-caption">
                Active members served at least once in the {preview.data.active_window_months} month(s) to the end of{' '}
                {monthLabel(month)}. The network hides small counts before showing them.
              </p>
              {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
              <div>
                <Button variant="primary" onClick={() => void onSend()} disabled={submit.isPending}>
                  {submit.isPending ? 'Sending…' : sentForMonth.length ? 'Send a new version' : 'Send to the network'}
                </Button>
              </div>
            </>
          )}
        </Card>
      )}

      {packs.isPending && <LoadingState />}
      {packs.isError && <Notice tone="danger">{friendlyError(packs.error)}</Notice>}
      {packs.data && (
        <DataTable
          caption="Sent packs (latest version of each month)"
          label="Packs"
          columns={[
            { key: 'month', label: 'Month' },
            { key: 'version', label: 'Version' },
            { key: 'sent', label: 'Sent' },
          ]}
          rows={latestPerMonth(packs.data).map((p) => ({
            id: p.id,
            month: monthLabel(p.period),
            version: String(p.version),
            sent: new Date(p.submitted_at).toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Europe/London' }),
          }))}
        />
      )}
    </>
  );
}
