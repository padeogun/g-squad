// -------------------------------------------------------------------------------------
// The event page's way in to the members' companion (migration 95). Shown to those who can turn
// it on and, once it is on, to every leader (each sees only their own part).
// -------------------------------------------------------------------------------------
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { useCompanion } from '../../data/congress';

const { Card, Chip } = TEC;

export function CompanionCard({ projectId }: { projectId: string }) {
  const { data } = useCompanion(projectId);
  // Still loading, refused, or nothing here for this leader: no card.
  if (!data || (!data.on && !data.can_run)) return null;
  return (
    <Card title="Members' companion" action={data.on && <Chip tone={data.is_open ? 'ok' : 'neutral'}>{data.is_open ? 'Links open' : 'Links closed'}</Chip>}>
      <p style={{ margin: 0 }}>
        Phone pages for the day, opened from each member's own link.{' '}
        <Link to={`/projects/${projectId}/companion`}>{data.on ? 'Open the companion' : 'See how it works and turn it on'}</Link>
      </p>
    </Card>
  );
}
