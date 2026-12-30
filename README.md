# G-Squad Planner

Volunteer and event planning for G-Squad at The Elevation Church (TEC) Manchester: people and teams, Sunday service grids and rotas, projects and events, one-to-ones guided by the ASHLIE core values, and The Greatness Brief newsletter.

- **Build plan:** [G-Squad Planner Build Plan](https://claude.ai/artifact/KLDMGpymwH1ripp7qpL8SQ)
- **Database design:** [docs/database.md](docs/database.md)
- **Security reviews and fixes:** [SECURITY_LOG.md](SECURITY_LOG.md)

## How it fits together

| Part | Technology | Where |
| --- | --- | --- |
| Screens | React + TypeScript, built with Vite | `src/` |
| Look and feel | TEC Design System (tokens, components, self-hosted Lexend and Inter) | `src/design-system/` |
| Data, sign-in, access rules | Supabase: Postgres with row-level security, Auth (invite-only email link) | `supabase/` |
| Hosting | Netlify, with a preview link for every pull request | `netlify.toml` |
| Checks | GitHub Actions: lint, unit tests, build, dependency audit, 219 database checks | `.github/workflows/` |

Access is enforced **in the database** (row-level security), not by hiding screens. The browser only ever holds the publishable key.

## Working on it

You need Node 22 and, for the database checks, a local Postgres (16 or 17).

```bash
npm ci
cp .env.example .env.local          # add the publishable key
npm run dev                         # http://localhost:5173
```

| Command | What it does |
| --- | --- |
| `npm run check` | Lint, unit tests and production build (what CI's app job runs) |
| `npm run db:test` | Rebuilds a throwaway local database from the migrations and runs the access and rules checks |
| `npm run db:types` | Regenerates `src/lib/database.types.ts` after a migration change |
| `npm run tokens` | Regenerates `src/design-system/tokens.css` from `tokens.json` |

`db:test` and `db:types` read `DB_ADMIN_URL` (default `postgresql://postgres:postgres@localhost:5432/postgres`). They run only against a local server (`localhost`, `127.0.0.1` or `[::1]`; list any other throwaway host in `DB_TEST_ALLOWED_HOSTS`) and refuse any server that looks like Supabase.

## Making a change

1. Branch from `main`, make the change, open a pull request.
2. CI runs; Netlify posts a preview link on the pull request.
3. A TEC developer reviews the code; the Operations Lead checks the preview.
4. Merge. Netlify publishes the app; Supabase's GitHub integration applies new migrations and deploys the Edge Functions. If a sign-in email template changed, run **Auth email templates** (Actions) afterwards.
5. Copies of the app already open move to the new release by themselves at a safe moment, or show "A new version is ready" (`src/lib/appUpdate.ts`).

Database changes are **always new migration files** in `supabase/migrations/`, never edits in the Supabase dashboard, so every environment matches the history.

## First-time set-up (once)

1. **Supabase:** Authentication > Sign In / Providers > Email: turn **off** "Allow new users to sign up" (the app is invite-only). Set the Site URL to the Netlify address and add it under Redirect URLs.
2. **GitHub:** Settings > Environments > create `supabase-test` with secrets `SUPABASE_ACCESS_TOKEN`, `SUPABASE_DB_PASSWORD` and variable `SUPABASE_PROJECT_REF` (used by the Sample data and Auth email templates workflows). Connect the repository to the project with Supabase's GitHub integration, which applies migrations and Edge Functions from `main`; run `supabase/seed.sql` once in the SQL editor.
3. **Netlify:** import this repository; set `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY`.
4. **Branch protection (two rulesets on `main`):** `Guardian` requires a pull request with a code owner's approval (`.github/CODEOWNERS`), dismissed when new commits arrive; repository admins may bypass it **for pull requests only**, so Paul can merge his own work without a second approver but never push straight to `main`. `Checks` requires the `app` and `database` GitHub Actions checks and blocks force-pushes and deletion, with **no** bypass. Before using the bypass, check every commit on the pull request is Paul's. The `supabase-test` environment is limited to `main` with Paul as required reviewer. Contributors: see [CONTRIBUTING.md](CONTRIBUTING.md).
5. **First Operations Lead:** invite them in Supabase Auth, then add their `app_users` and `role_assignments` rows (see [docs/database.md](docs/database.md)). They invite everyone else.
6. **Super-Admin (troubleshooting, optional; migration 73):** the API's pre-request is set by the migration (`alter role authenticator set pgrst.db_pre_request = 'public.gsquad_pre_request'`); check it under Database > Roles if a support view shows nothing. Keep Authentication > Multi-Factor > TOTP enabled. Invite the Super-Admin's own address in Supabase Auth (never a leader's sign-in), then in the SQL editor: `insert into public.support_admins (user_id, church_id, display_name) values ('<auth user id>', '<church id>', '<name>');`. They should sign in and set up two-step sign-in straight away (whoever first signs in to that address can enrol it). To remove: `update public.support_admins set is_active = false where user_id = '<id>';`. They see the app as one leader at a time, read-only, with restricted content hidden; each view is in the audit log. **Network scope (migration 75):** `update public.support_admins set scope = 'network' where user_id = '<id>';` lets them view as any leader of any church in their church's network, or as a network leader (network screens, read-only; logged in the network log). Since migration 76 the same sign-in may also hold a network role (for example Network Admin): its own rights are off during any view, and it must end a view before using the network-admin actions.

## Data

Until go-live, the database holds **fictional sample data only**. Real member, faith and pastoral information goes in once the go-live checklist is done: the privacy notice has gone to members, the suppliers' data processing terms (Supabase, Netlify, Resend) are filed, and the open data decisions are recorded. The data protection impact assessment (DPIA) is good practice, completed alongside; it does not hold up go-live (leadership decision, 27 November 2026). Remove the sample data before real members go in.

### Test version: made-up data for every function

The "Sample data" workflow fills the test site so every screen has something to work on, and takes it all out again before go-live.

1. **Switch it on:** Settings > Secrets and variables > Actions > Variables: set `SAMPLE_DATA_ALLOWED` to `true` (a repository admin only).
2. **Load:** Actions > Sample data > Run workflow, action `load`. It adds 30 invented members (`@g-squad.example`, phones in the 07700 900 drama range), eight past and four coming Sundays, events at every stage (draft, waiting, approved, finished, cancelled, from the network, a routine team activity), event plans with inputs and safeguarding notes, faith fields, TECi stages, Greatness Communities, pastoral notes and check-in flags, one-to-ones with leadership questions, two serving approvals waiting for the G-Squad Coordinator, and next month's draft issue of The Greatness Brief.
3. **A sign-in for each role:** invite each test address from Leaders in the app with the role it should have. The workflow can also give a role to a sign-in that already exists: put the address in `tester_email` and pick the role in `role_set` (the Resident Pastor role needs its box ticked, and the Resident Pastor's agreement).
4. **Remove:** run the workflow with action `remove`. It deletes only what the load made (and takes back the roles the workflow gave); anything testers typed in stays, except answers typed to the two sample leadership questions, which go with the questions. A sample person whose email was changed (or who was anonymised) and a sample project whose description was edited are no longer recognised and stay too: the run's last line counts everything left (`other_people_to_check`, `other_projects_to_check`, and `other_team_notes_to_check` for team conversation notes, which sit on the church's real teams: a sample note is recognised by its "(sample)" ending, so one a tester rewrote, or typed, stays), and before go-live each must be zero or checked row by row. To start again with fresh data, run `remove` then `load`.

Dates are worked out from the day of loading, so reload if the "coming" Sundays have passed. Remove the sample data before the G-Squad Coordinator switches on sending to members, then delete the variable, the workflow and the two SQL files.

**In the app (migration 59):** the G-Squad Coordinator can do the same from Admin > Sample data and go-live, with no GitHub step. Each button asks for a typed phrase (`LOAD SAMPLE DATA`, `REMOVE SAMPLE DATA`), and the database checks the role and the phrase itself (through the `data-controls` Edge Function). The in-app removal leaves every leader's roles alone; only the workflow takes back roles it gave.

**Reset all data for go-live:** on the same page, typing `RESET ALL DATA FOR GO-LIVE` deletes every member who is not a leader and everything recorded (projects and events, Sundays, serving, one-to-ones, notes, faith fields, attendance, newsletters, goals, feedback, requests and notices). It keeps the church's settings, purposes, teams, rota roles, stages and lists, communities, templates, every leader's sign-in, roles and own member record with their team places, and the audit log. The church is then marked live (`church_settings.went_live_at`): that can never be undone, sample data is refused from then on by the button, the workflow and the SQL, and the reset cannot run again. It also takes back every role the Sample data workflow gave (except the Coordinator's own), and it is refused while sending to members is on or once more than 10 records are neither sample people nor leaders, so a button never wipes real members. Before pressing it, switch off any test sign-ins that should not carry over (Leaders).
