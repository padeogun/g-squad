// -------------------------------------------------------------------------------------
// All routes. Everything except /sign-in, /auth/confirm, /e/<token> (newsletter links) and
// /c/<token> (members' Congress pages) sits behind RequireAuth and inside the AppShell. Signed-in screens are lazy-loaded by
// route so heavy optional libraries (PDF export, spreadsheet import) only download when
// that screen is opened.
// -------------------------------------------------------------------------------------
import { lazy, Suspense, type ComponentType } from 'react';
import { createBrowserRouter, Navigate } from 'react-router-dom';
import { RequireAuth } from '../auth/RequireAuth';
import { AppShell } from './AppShell';
import { PLACEHOLDER_ITEMS } from './navigation';
import { LoadingState } from '../components/LoadingState';
import { SignIn } from '../pages/SignIn';
import { AuthConfirm } from '../pages/AuthConfirm';
import { EmailLink } from '../pages/EmailLink';
import { ComingSoon } from '../pages/ComingSoon';
import { NotFound } from '../pages/NotFound';

// Creates each lazy route component once at module load and wraps it in a skeleton fallback.
function lazyRoute(loader: () => Promise<{ default: ComponentType }>) {
  const Page = lazy(loader);
  return (
    <Suspense fallback={<LoadingState variant="page" />}>
      <Page />
    </Suspense>
  );
}

export const router = createBrowserRouter([
  { path: '/sign-in', element: <SignIn /> },
  // Where invitation and sign-in emails land; signs in only when the button is pressed.
  { path: '/auth/confirm', element: <AuthConfirm /> },
  // Slice 6: members' personal newsletter links. Public: members do not sign in.
  { path: '/e/:token', element: <EmailLink /> },
  // Migration 95: a member's Congress companion, from their own link. Public, as above.
  { path: '/c/:token', element: lazyRoute(() => import('../pages/congress/CongressVisit').then((m) => ({ default: m.CongressVisit }))) },
  {
    element: <RequireAuth />,
    children: [
      // Migration 74: network leaders' screens, in their own shell (network sign-ins have no
      // church account, so the church AppShell would turn them away).
      {
        path: '/network',
        element: lazyRoute(() => import('../pages/network/NetworkShell').then((m) => ({ default: m.NetworkShell }))),
        children: [
          { index: true, element: lazyRoute(() => import('../pages/network/NetworkOverview').then((m) => ({ default: m.NetworkOverview }))) },
          { path: 'decisions', element: lazyRoute(() => import('../pages/network/NetworkDecisions').then((m) => ({ default: m.NetworkDecisions }))) },
          { path: 'churches', element: lazyRoute(() => import('../pages/network/NetworkChurches').then((m) => ({ default: m.NetworkChurches }))) },
          { path: 'figures', element: lazyRoute(() => import('../pages/network/NetworkFigures').then((m) => ({ default: m.NetworkFigures }))) },
          { path: 'leaders', element: lazyRoute(() => import('../pages/network/NetworkLeaders').then((m) => ({ default: m.NetworkLeaders }))) },
          { path: 'team', element: lazyRoute(() => import('../pages/network/NetworkTeam').then((m) => ({ default: m.NetworkTeam }))) },
          { path: 'log', element: lazyRoute(() => import('../pages/network/NetworkLog').then((m) => ({ default: m.NetworkLog }))) },
          { path: '*', element: <NotFound /> },
        ],
      },
      {
        element: <AppShell />,
        children: [
          { index: true, element: lazyRoute(() => import('../pages/Home').then((m) => ({ default: m.Home }))) },
          { path: '/profile', element: lazyRoute(() => import('../pages/Profile').then((m) => ({ default: m.Profile }))) },
          { path: '/admin/leaders', element: lazyRoute(() => import('../pages/admin/Leaders').then((m) => ({ default: m.Leaders }))) },
          { path: '/admin/church', element: lazyRoute(() => import('../pages/admin/ChurchDetails').then((m) => ({ default: m.ChurchDetails }))) },
          { path: '/admin', element: lazyRoute(() => import('../pages/admin/ReferenceForms').then((m) => ({ default: m.ReferenceForms }))) },
          { path: '/members', element: lazyRoute(() => import('../pages/people/Members').then((m) => ({ default: m.Members }))) },
          { path: '/members/new', element: lazyRoute(() => import('../pages/people/MemberForm').then((m) => ({ default: m.MemberForm }))) },
          { path: '/members/import', element: lazyRoute(() => import('../pages/people/ImportMembers').then((m) => ({ default: m.ImportMembers }))) },
          { path: '/members/:id', element: lazyRoute(() => import('../pages/people/MemberForm').then((m) => ({ default: m.MemberForm }))) },
          { path: '/my-unit', element: lazyRoute(() => import('../pages/people/MyUnit').then((m) => ({ default: m.MyUnit }))) },
          { path: '/sundays', element: lazyRoute(() => import('../pages/sunday/Sundays').then((m) => ({ default: m.Sundays }))) },
          { path: '/attendance', element: lazyRoute(() => import('../pages/sunday/AttendanceReport').then((m) => ({ default: m.AttendanceReport }))) },
          { path: '/attendance/import', element: lazyRoute(() => import('../pages/sunday/ImportAttendance').then((m) => ({ default: m.ImportAttendance }))) },
          { path: '/sundays/:gridId', element: lazyRoute(() => import('../pages/sunday/ServiceGrid').then((m) => ({ default: m.ServiceGrid }))) },
          // Migration 32: an event's run of show uses the same screen as a Sunday grid.
          { path: '/run-of-show/:gridId', element: lazyRoute(() => import('../pages/sunday/ServiceGrid').then((m) => ({ default: m.ServiceGrid }))) },
          { path: '/rota', element: lazyRoute(() => import('../pages/sunday/Rota').then((m) => ({ default: m.Rota }))) },
          { path: '/check-in', element: lazyRoute(() => import('../pages/sunday/CheckIn').then((m) => ({ default: m.CheckIn }))) },
          { path: '/checkin', element: <Navigate to="/check-in" replace /> },
          { path: '/capacity', element: lazyRoute(() => import('../pages/dashboard/Capacity').then((m) => ({ default: m.Capacity }))) },
          { path: '/maturity', element: lazyRoute(() => import('../pages/dashboard/MaturityReport').then((m) => ({ default: m.MaturityReport }))) },
          { path: '/programme-reports', element: lazyRoute(() => import('../pages/dashboard/ProgrammeReports').then((m) => ({ default: m.ProgrammeReports }))) },
          { path: '/year-plan', element: lazyRoute(() => import('../pages/projects/YearPlan').then((m) => ({ default: m.YearPlan }))) },
          { path: '/calendar', element: lazyRoute(() => import('../pages/projects/Calendar').then((m) => ({ default: m.Calendar }))) },
          { path: '/goals', element: lazyRoute(() => import('../pages/dashboard/Goals').then((m) => ({ default: m.Goals }))) },
          { path: '/teci', element: lazyRoute(() => import('../pages/people/Teci').then((m) => ({ default: m.Teci }))) },
          { path: '/projects', element: lazyRoute(() => import('../pages/projects/Projects').then((m) => ({ default: m.Projects }))) },
          { path: '/projects/new', element: lazyRoute(() => import('../pages/projects/NewProject').then((m) => ({ default: m.NewProject }))) },
          // Migration 95: the members' companion for an event such as the Congress.
          { path: '/projects/:id/companion', element: lazyRoute(() => import('../pages/congress/Companion').then((m) => ({ default: m.Companion }))) },
          { path: '/projects/:id', element: lazyRoute(() => import('../pages/projects/Project').then((m) => ({ default: m.Project }))) },
          { path: '/one-to-ones', element: lazyRoute(() => import('../pages/care/OneToOnes').then((m) => ({ default: m.OneToOnes }))) },
          { path: '/pastoral-care', element: lazyRoute(() => import('../pages/care/PastoralCare').then((m) => ({ default: m.PastoralCare }))) },
          { path: '/one-to-ones/new', element: lazyRoute(() => import('../pages/care/OneToOneForm').then((m) => ({ default: m.OneToOneForm }))) },
          { path: '/one-to-ones/questions', element: lazyRoute(() => import('../pages/care/LeadershipQuestions').then((m) => ({ default: m.LeadershipQuestions }))) },
          { path: '/one-to-ones/:id', element: lazyRoute(() => import('../pages/care/OneToOneForm').then((m) => ({ default: m.OneToOneForm }))) },
          { path: '/newsletter', element: lazyRoute(() => import('../pages/newsletter/Issues').then((m) => ({ default: m.Issues }))) },
          { path: '/newsletter/:id', element: lazyRoute(() => import('../pages/newsletter/Issue').then((m) => ({ default: m.Issue }))) },
          { path: '/admin/forms/:formId', element: lazyRoute(() => import('../pages/admin/ReferenceForm').then((m) => ({ default: m.ReferenceForm }))) },
          // Migration 60: a team's own slots and size for each month.
          { path: '/admin/team-needs', element: lazyRoute(() => import('../pages/admin/TeamMonths').then((m) => ({ default: m.TeamMonths }))) },
          { path: '/admin/backup', element: lazyRoute(() => import('../pages/admin/BackupRestore').then((m) => ({ default: m.BackupRestore }))) },
          // Migration 46: KYC session invites (TECi Coordinator / Operations Lead).
          { path: '/teci/invite', element: lazyRoute(() => import('../pages/teci/KycInvite').then((m) => ({ default: m.KycInvite }))) },
          // Migration 50: time off for leaders, with proxies.
          { path: '/absences', element: lazyRoute(() => import('../pages/people/Absences').then((m) => ({ default: m.Absences }))) },
          // Bounded cards (4 Dec 2026): the full "Needs your attention" list.
          { path: '/attention', element: lazyRoute(() => import('../pages/Attention').then((m) => ({ default: m.Attention }))) },
          // Migration 46: in-app feedback review (Ops Lead / Coordinator).
          { path: '/admin/feedback', element: lazyRoute(() => import('../pages/admin/Feedback').then((m) => ({ default: m.Feedback }))) },
          { path: '/resources', element: lazyRoute(() => import('../pages/resources/Resources').then((m) => ({ default: m.Resources }))) },
          { path: '/resources/:id', element: lazyRoute(() => import('../pages/resources/ResourcePage').then((m) => ({ default: m.ResourcePage }))) },
          // Migration 59: sample data and go-live reset (G-Squad Coordinator).
          { path: '/admin/data', element: lazyRoute(() => import('../pages/admin/DataControls').then((m) => ({ default: m.DataControls }))) },
          // Migration 74: the church's monthly figures pack for the network.
          { path: '/network-figures', element: lazyRoute(() => import('../pages/admin/FiguresPack').then((m) => ({ default: m.FiguresPack }))) },
          ...PLACEHOLDER_ITEMS.map((i) => ({
            path: i.path,
            element: <ComingSoon title={i.label} slice={i.slice} />,
          })),
          { path: '*', element: <NotFound /> },
        ],
      },
    ],
  },
]);
