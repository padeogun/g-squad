// -------------------------------------------------------------------------------------
// Backup and restore for service attendance data.
//
// Backup: exports all service_attendance rows for this church as a JSON file. The user
//   downloads and stores it. The file is a plain JSON object with a schema_version field
//   so the import can detect format mismatches.
//
// Restore (migration 53, Paul 4 Dec 2026): the user uploads a backup file and, after
//   confirming, asks for a restore (request_attendance_restore). The Resident Pastor and the
//   Operations Lead are both told, and both must approve; the database then deletes all
//   current records and re-inserts from the backup. The guard still runs: future dates are
//   refused, deletions and corrections are audited.
//
// Export and asking are for the Operations Lead and G-Squad Coordinator; the Resident Pastor
// sees the page to approve or decline.
// Server-side: the RPC and RLS enforce this; the browser check is a convenience only.
//
// No service-role key is used; the user's authenticated session is sufficient.
// -------------------------------------------------------------------------------------

import { useState, useRef, type ChangeEvent } from 'react';
import { useQuery } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';
import { useRestoreActions } from '../../data/restore';
import { RestoreRequests } from './RestoreRequests';
import { summariseRows, type AttendanceImportRow } from '../../data/importAttendance';
import type { AttendanceRow } from '../../data/serviceAttendance';

const { SectionHeading, Card, Notice, Button, StatTile } = TEC;

const BACKUP_SCHEMA_VERSION = 1;

interface BackupFile {
  schema_version: number;
  app: string;
  exported_at: string;
  scope: string;
  rows: AttendanceRow[];
}

// Columns we write to the backup (and read back for restore); excludes server-managed columns.
const BACKUP_COLUMNS: (keyof AttendanceRow)[] = [
  'service_date', 'section',
  'males', 'females', 'infants', 'cars',
  'male_teachers', 'female_teachers',
  'youtube_viewers', 'instagram_viewers', 'other_channel', 'other_viewers',
];

function rowToImport(r: AttendanceRow): AttendanceImportRow {
  return {
    service_date:      r.service_date,
    section:           r.section,
    males:             r.males,
    females:           r.females,
    infants:           r.infants,
    cars:              r.cars,
    male_teachers:     r.male_teachers,
    female_teachers:   r.female_teachers,
    youtube_viewers:   r.youtube_viewers,
    instagram_viewers: r.instagram_viewers,
    other_channel:     r.other_channel,
    other_viewers:     r.other_viewers,
  };
}

function formatDate(iso: string) {
  return new Date(iso + 'T12:00:00Z').toLocaleDateString('en-GB', {
    day: 'numeric', month: 'short', year: 'numeric',
  });
}

export function BackupRestore() {
  const me = useMe();

  // Restore state
  const [restoreFile, setRestoreFile] = useState<BackupFile | null>(null);
  const [restoreError, setRestoreError] = useState<string | null>(null);
  const [exportError, setExportError] = useState<string | null>(null);
  const [confirmed, setConfirmed] = useState(false);
  const fileInputRef = useRef<HTMLInputElement>(null);

  const isSenior = hasRole(me.data, 'operations_lead', 'gsquad_coordinator');

  // Count of current records (for the backup card info).
  const currentCount = useQuery({
    queryKey: ['attendance-count'],
    queryFn: async () => {
      const { count, error } = await supabase
        .from('service_attendance')
        .select('*', { count: 'exact', head: true });
      if (error) throw error;
      return count ?? 0;
    },
    enabled: isSenior,
  });

  // Migration 53: asking for a restore (approved later by the Resident Pastor and Operations Lead).
  const { request: restore } = useRestoreActions();

  async function exportBackup() {
    setExportError(null);
    const { data, error } = await supabase
      .from('service_attendance')
      .select(BACKUP_COLUMNS.join(','))
      .order('service_date', { ascending: false });
    if (error) {
      setExportError(error.message);
      return;
    }
    const backup: BackupFile = {
      schema_version: BACKUP_SCHEMA_VERSION,
      app: 'g-squad',
      exported_at: new Date().toISOString(),
      scope: 'service_attendance',
      rows: (data ?? []) as unknown as AttendanceRow[],
    };
    const json = JSON.stringify(backup, null, 2);
    const blob = new Blob([json], { type: 'application/json' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    // Filename encodes the export date so it's easy to identify on disk.
    a.download = `g-squad-attendance-backup-${new Date().toISOString().slice(0, 10)}.json`;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  }

  async function onRestoreFile(e: ChangeEvent<HTMLInputElement>) {
    const file = e.target.files?.[0];
    e.target.value = '';
    setRestoreFile(null);
    setRestoreError(null);
    setConfirmed(false);
    restore.reset();
    if (!file) return;

    if (file.size > 10 * 1024 * 1024) {
      setRestoreError('The file is larger than 10 MB.');
      return;
    }
    if (!file.name.endsWith('.json')) {
      setRestoreError('Choose a .json backup file exported from this app.');
      return;
    }
    try {
      const text = await file.text();
      const parsed: unknown = JSON.parse(text);
      if (
        typeof parsed !== 'object' || parsed === null ||
        !('schema_version' in parsed) || (parsed as BackupFile).schema_version !== BACKUP_SCHEMA_VERSION ||
        (parsed as BackupFile).app !== 'g-squad' ||
        (parsed as BackupFile).scope !== 'service_attendance' ||
        !Array.isArray((parsed as BackupFile).rows)
      ) {
        setRestoreError('This does not look like a G-Squad attendance backup file (wrong format or version).');
        return;
      }
      setRestoreFile(parsed as BackupFile);
    } catch {
      setRestoreError('The file could not be read. Make sure it is a valid JSON backup file.');
    }
  }

  if (me.isPending) return <LoadingState />;

  if (!isSenior) {
    return (
      <>
        <SectionHeading eyebrow="Admin" title="Backup and restore" rule />
        {/* Migration 53: the Resident Pastor approves or declines restores here. */}
        {hasRole(me.data, 'resident_pastor') ? (
          <RestoreRequests />
        ) : (
          <Notice tone="info">
            Backup and restore are available to the Operations Lead and G-Squad Coordinator.
          </Notice>
        )}
      </>
    );
  }

  const restoreRows = restoreFile ? restoreFile.rows.map(rowToImport) : [];
  const restoreSummary = restoreRows.length ? summariseRows(restoreRows) : null;

  return (
    <>
      <SectionHeading eyebrow="Admin" title="Backup and restore" rule>
        Export a snapshot of service attendance data, or restore from a previous export.
        Members can be backed up and restored via the{' '}
        <a href="/members/import">Upload members</a> page.
      </SectionHeading>

      {/* Export */}
      <Card title="Export (backup)">
        <p style={{ margin: 0 }}>
          Download all service attendance records as a JSON file. Store it somewhere safe — a
          shared drive, your email, or a USB stick. Use it to restore data if records are lost
          or to roll back to a previous period.
        </p>
        {currentCount.data !== undefined && (
          <div className="tec-stats" style={{ padding: 0 }}>
            <StatTile
              label="Records to export"
              value={currentCount.data}
              tone={currentCount.data > 0 ? 'brand' : 'default'}
            />
          </div>
        )}
        {exportError && (
          <Notice tone="danger" title="Export failed">
            {exportError}
          </Notice>
        )}
        <div>
          <Button variant="secondary" icon="download" onClick={exportBackup}>
            Export attendance backup (JSON)
          </Button>
        </div>
      </Card>

      {/* Restore */}
      <Card title="Restore from backup">
        <Notice tone="warn" title="This replaces all current data">
          Restoring from a backup deletes every service attendance record for this church and
          replaces it with what's in the backup file. This cannot be undone — export a fresh
          backup first if you want to keep the current data. It runs only once both the
          Resident Pastor and the Operations Lead have approved.
        </Notice>

        {!restore.isSuccess && (
          <>
            <label className="tec-field" htmlFor="backup-file">
              <span>
                Backup file <span className="tec-hint">.json file exported from this app</span>
              </span>
              <input
                id="backup-file"
                className="tec-input app-file-input"
                type="file"
                accept=".json,application/json"
                ref={fileInputRef}
                disabled={restore.isPending}
                onChange={onRestoreFile}
              />
            </label>

            {restoreError && (
              <Notice tone="danger" title="Can't use this file">
                {restoreError}
              </Notice>
            )}

            {restoreFile && restoreSummary && (
              <>
                <div className="tec-stats" style={{ padding: 0 }}>
                  <StatTile label="Records in backup" value={restoreRows.length} tone="brand" />
                  <StatTile label="Service dates" value={restoreSummary.dates} tone="default" />
                </div>
                <p className="type-caption" style={{ margin: 0 }}>
                  Backup exported: <strong>{formatDate(restoreFile.exported_at)}</strong>
                  {restoreSummary.earliest && restoreSummary.latest
                    ? ` · Records from ${restoreSummary.earliest} to ${restoreSummary.latest}`
                    : ''}
                </p>

                {/* Explicit confirmation before the destructive action */}
                <label className="tec-field" style={{ flexDirection: 'row', alignItems: 'center', gap: 'var(--space-2)', cursor: 'pointer' }}>
                  <input
                    type="checkbox"
                    checked={confirmed}
                    disabled={restore.isPending}
                    onChange={(e) => setConfirmed(e.target.checked)}
                  />
                  <span>
                    I understand that restoring will permanently delete all current records and
                    replace them with this backup.
                  </span>
                </label>
              </>
            )}
          </>
        )}

        {restore.isError && (
          <Notice tone="danger" title="The restore was not asked for — no data was changed">
            {friendlyError(restore.error)}
          </Notice>
        )}

        {restore.isSuccess && (
          <Notice tone="ok" title="Restore asked for">
            The Resident Pastor and the Operations Lead have been told. It runs once both approve
            (see Restore requests below). No data has changed yet.
          </Notice>
        )}

        {!restore.isSuccess && (
          <div>
            <Button
              variant="primary"
              disabled={!restoreFile || !confirmed || restore.isPending}
              onClick={() => restoreFile && restore.mutate({ rows: restoreRows, exportedAt: restoreFile.exported_at })}
            >
              {restore.isPending ? 'Asking…' : 'Ask to restore from backup'}
            </Button>
          </div>
        )}
      </Card>

      <RestoreRequests />
    </>
  );
}
