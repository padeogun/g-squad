// -------------------------------------------------------------------------------------
// Leader resources shown where they are needed (migration 63, decision 7: "the app should
// show the right SOP or template where it's needed"). A page names its place, and an event
// page its type; the card lists the published resources a leader may read for that place.
// Shows nothing when there are none, so pages stay uncluttered.
// The database decides who reads what (RLS on resources and the storage bucket).
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { Link } from 'react-router-dom';
import { TEC } from '../design-system';
import { friendlyError } from '../data/errors';
import { KIND_LABELS, linkHost, openResourceFile, useResourcesHere, type ResourceKind, type ResourcePlace } from '../data/resources';

const { Card, Chip, Button } = TEC;

export function ResourcesHere({ place, projectTypeId, title = 'Resources for this' }: { place: ResourcePlace; projectTypeId?: string | null; title?: string }) {
  const here = useResourcesHere(place, projectTypeId);
  const rows = here.data ?? [];
  if (here.isPending || here.isError || rows.length === 0) return null;
  return (
    <Card title={title} action={<Link to="/resources">All resources</Link>}>
      <ul className="app-issue-list" style={{ margin: 0, paddingLeft: 0, listStyle: 'none' }}>
        {rows.map((r) => (
          <li key={r.id} className="tec-row" style={{ padding: 0, alignItems: 'center', gap: 'var(--space-2)' }}>
            <Chip tone="info">{KIND_LABELS[r.kind as ResourceKind]}</Chip>
            <Link to={`/resources/${r.id}`}>{r.title}</Link>
            <OpenResource link={r.link_url} filePath={r.file_path} fileName={r.file_name} />
          </li>
        ))}
      </ul>
    </Card>
  );
}

// Opens a resource's current version: a link in a new tab (with the site it goes to shown),
// or an uploaded file through a one-minute signed download link.
export function OpenResource({ link, filePath, fileName }: { link: string | null; filePath: string | null; fileName: string | null }) {
  const [error, setError] = useState<string | null>(null);
  if (link) {
    return (
      <a href={link} target="_blank" rel="noopener noreferrer" className="type-caption">
        Open on {linkHost(link) || 'the web'}
      </a>
    );
  }
  if (!filePath) return null;
  return (
    <>
      <Button
        type="button"
        size="sm"
        variant="quiet"
        icon="download"
        onClick={() => {
          setError(null);
          openResourceFile(filePath, fileName).catch((e) => setError(friendlyError(e)));
        }}
      >
        {fileName ?? 'Download'}
      </Button>
      {error && <span className="type-caption" role="alert">{error}</span>}
    </>
  );
}
