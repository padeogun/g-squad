// -------------------------------------------------------------------------------------
// My profile (request of 1 Dec 2026): who is signed in, with which email, and every active
// role with its team or purpose. Roles are changed on Leaders by the Operations Lead, the
// G-Squad Coordinator or the Resident Pastor, so this page says who to ask.
// Migration 54 (4 Dec 2026): a leader edits their own display name, contact details and
// sign-in email here.
// 17 Dec 2026: a Look card switches the app between TEC and the alternative looks.
// 17 Dec 2026 (Paul: "more compact and efficiently used"): who you are and your roles share
// one card, beside the Look picker on wide screens; the details form below is one row per part.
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

const { SectionHeading, Card, Chip, Notice } = TEC;

export function Profile() {
  const { session } = useAuth();
  const me = useMe();
  const units = useUnits();
  const purposes = usePurposes();
  const lines = roleLines(me.data?.roles, byId(units.data), byId(purposes.data));

  return (
    <>
      <SectionHeading eyebrow="Your account" title="My profile" />
      <div className="app-profile-top">
        <Card title="Signed in as">
          <dl className="app-profile">
            <dt>Name</dt>
            <dd>{me.data?.displayName ?? '…'}</dd>
            <dt>Email</dt>
            {/* The sign-in email lives in Supabase Auth, not in app_users, so it comes from the session. */}
            <dd>{session?.user.email ?? '…'}</dd>
            <dt>Roles</dt>
            <dd>
              {me.isLoading ? (
                <LoadingState />
              ) : me.isError ? (
                // SECURITY REVIEW 36 Q01: a failed load is not "no role"; say so rather than mislead.
                <Notice tone="danger" title="Roles not loaded">
                  {friendlyError(me.error)}
                </Notice>
              ) : lines.length === 0 ? (
                <Notice tone="info" title="No role yet">
                  Your account has no active role, so most pages are empty. Ask the Operations Lead or the G-Squad Coordinator.
                </Notice>
              ) : (
                <ul className="app-profile-roles">
                  {lines.map((l) => (
                    <li key={l.key}>
                      <Chip tone="app">{l.label}</Chip>
                      {l.scope && <span className="type-caption">{l.scope}</span>}
                    </li>
                  ))}
                </ul>
              )}
            </dd>
          </dl>
          <p className="type-caption" style={{ margin: 0 }}>
            To change a role, ask the Operations Lead, the G-Squad Coordinator or the Resident Pastor.
          </p>
        </Card>
        <SkinPicker />
      </div>
      {me.data?.id && (
        <LeaderDetailsForm userId={me.data.id} isSelf name={me.data.displayName ?? ''} signinEmail={session?.user.email} />
      )}
    </>
  );
}
