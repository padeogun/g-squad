// -------------------------------------------------------------------------------------
// My profile (Bento Command layout): Obsidian-Emerald account identity bento (avatar,
// display name, sign-in email, active roles) paired beside the Look picker, with the
// leader details form below. Roles are changed on Leaders by the Operations Lead, the
// G-Squad Coordinator or the Resident Pastor.
// -------------------------------------------------------------------------------------
import { TEC } from '../design-system';
import { useAuth } from '../auth/AuthProvider';
import { useMe } from '../auth/useMe';
import { byId, usePurposes, useUnits } from '../data/reference';
import { roleLines } from '../data/profile';
import { friendlyError } from '../data/errors';
import { LoadingState } from '../components/LoadingState';
import { LeaderDetailsForm } from './admin/LeaderDetailsForm';
import { SkinPicker } from './SkinPicker';
import { NotificationsCard } from './NotificationsCard';

const { Notice } = TEC;

function initialsOf(name: string | undefined): string {
  if (!name) return '?';
  const parts = name.trim().split(/[\s-]+/).filter(Boolean);
  if (parts.length === 0) return '?';
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
}

export function Profile() {
  const { session } = useAuth();
  const me = useMe();
  const units = useUnits();
  const purposes = usePurposes();
  const lines = roleLines(me.data?.roles, byId(units.data), byId(purposes.data));
  const displayName = me.data?.displayName ?? session?.user.email ?? '…';

  return (
    <>
      <section className="bento-hero-grid" aria-label="Account and appearance">
        <div className="bento-hero-card">
          <div className="bento-profile-head">
            <span className="bento-profile-avatar" aria-hidden="true">
              {initialsOf(me.data?.displayName ?? session?.user.email)}
            </span>
            <div className="bento-hero-copy">
              <span className="bento-hero-eyebrow">Your account</span>
              <h1 className="bento-hero-title">{displayName}</h1>
              {/* The sign-in email lives in Supabase Auth, not in app_users, so it comes from the session. */}
              <p className="bento-hero-sub">{session?.user.email ?? '…'}</p>
            </div>
          </div>

          <div className="bento-hero-sunday">
            <span className="bento-hero-sunday-label">Active roles</span>
            {me.isLoading ? (
              <LoadingState />
            ) : me.isError ? (
              // SECURITY REVIEW 36 Q01: a failed load is not "no role"; say so rather than mislead.
              <Notice tone="danger" title="Roles not loaded">
                {friendlyError(me.error)}
              </Notice>
            ) : lines.length === 0 ? (
              <p className="bento-hero-sunday-note">
                Your account has no active role yet. Ask the Operations Lead or G-Squad Coordinator.
              </p>
            ) : (
              <ul className="bento-hero-roles">
                {lines.map((l) => (
                  <li key={l.key} className="bento-hero-role-pill">
                    <strong>{l.label}</strong>
                    {l.scope && <span> · {l.scope}</span>}
                  </li>
                ))}
              </ul>
            )}
          </div>

          <p className="bento-hero-sub" style={{ margin: 0 }}>
            To change a role, ask the Operations Lead, the G-Squad Coordinator or the Resident Pastor.
          </p>
        </div>

        <div className="bento-hero-side">
          {me.data && <NotificationsCard />}
          <SkinPicker />
        </div>
      </section>

      {me.data?.id && (
        <LeaderDetailsForm userId={me.data.id} isSelf name={me.data.displayName ?? ''} signinEmail={session?.user.email} />
      )}
    </>
  );
}
