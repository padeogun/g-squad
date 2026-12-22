// -------------------------------------------------------------------------------------
// Admin > Reference forms: the index of lists the church keeps (units, roles, stages...).
// Each card links to the generic list-and-edit screen for that form (ReferenceForm.tsx).
// Everyone signed in can read these lists; the card says who looks after each one.
// -------------------------------------------------------------------------------------
import { Link } from 'react-router-dom';
import { TEC } from '../../design-system';
import { FORMS } from '../../data/forms';
import { hasRole, useMe } from '../../auth/useMe';

const { Card, Chip } = TEC;

export function ReferenceForms() {
  const me = useMe();
  const totalLists = FORMS.length + 1;
  const canEditNeeds = hasRole(me.data, 'operations_lead', 'gsquad_coordinator');
  const editableCount = FORMS.filter((f) => hasRole(me.data, ...f.editRoles)).length + (canEditNeeds ? 1 : 0);

  return (
    <>
      <section className="bento-hero-grid" aria-label="Reference forms overview">
        <div className="bento-hero-card">
          <div className="bento-hero-top">
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">Administration</span>
              <h1 className="bento-hero-title">Reference forms</h1>
              <p className="bento-hero-sub">
                The shared lists the rest of the app depends on — teams, roles, stages, and reporting sections. Each is
                kept by one role; everyone else can view it.
              </p>
            </div>
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>Total lists</dt>
              <dd>{totalLists}</dd>
              <span>church-wide</span>
            </div>
            <div>
              <dt>You can edit</dt>
              <dd>{editableCount}</dd>
              <span>by your role</span>
            </div>
            <div>
              <dt>View only</dt>
              <dd>{totalLists - editableCount}</dd>
              <span>transparent</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            <Link to="/admin/leaders" className="tec-btn tec-btn-lime tec-btn-sm">
              Leaders
            </Link>
            <Link to="/admin/team-needs" className="bento-hero-ghost">
              Team needs
            </Link>
            <Link to="/admin/backup" className="bento-hero-ghost">
              Backup &amp; restore
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <Card title="How lists stay clean">
            <p className="type-caption" style={{ margin: 0 }}>
              Every list is read-only for transparency and editable only by its designated steward role. Changes flow
              straight into forms, rotas, and reports across the app.
            </p>
          </Card>
        </div>
      </section>

      <div className="app-card-grid">
        {FORMS.map((f) => (
          <Card key={f.id} title={f.title}>
            <p style={{ margin: 0 }}>{f.description}</p>
            <div className="tec-row" style={{ padding: 0 }}>
              <Chip tone={hasRole(me.data, ...f.editRoles) ? 'ok' : 'neutral'}>
                {hasRole(me.data, ...f.editRoles) ? 'You can edit' : `Kept by ${f.owner}`}
              </Chip>
              <Link to={`/admin/forms/${f.id}`}>Open {f.title.toLowerCase()}</Link>
            </div>
          </Card>
        ))}
        {/* Migration 60: a team's own slots and size for each month. */}
        <Card title="Team needs through the year">
          <p style={{ margin: 0 }}>
            A team's slots and target size for each month of the year, where they differ from the usual, for example over Christmas.
          </p>
          <div className="tec-row" style={{ padding: 0 }}>
            <Chip tone={canEditNeeds ? 'ok' : 'neutral'}>
              {canEditNeeds ? 'You can edit' : 'Kept by Operations Lead or G-Squad Coordinator'}
            </Chip>
            <Link to="/admin/team-needs">Open team needs</Link>
          </div>
        </Card>
      </div>
    </>
  );
}
