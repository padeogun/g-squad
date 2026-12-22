# G-Squad Planner: database schema

The Postgres schema for the G-Squad and Event Planning app, written as Supabase migrations. It follows the App Specification (22 Oct 2026): the three sections (People and Teams, Planning Framework, Projects), the 11 forms, the newsletter, and business rules R1 to R18.

Access is enforced in the database with row-level security (RLS), not only by hiding parts of the screen.

## What's in the folder

| Path | What it is |
| --- | --- |
| `supabase/migrations/` | Nine migrations (plus any security-review fixes), applied in filename order |
| `supabase/seed/seed.sql` | TEC Manchester's starting reference lists (see below) |
| `supabase/tests/00_supabase_shim.sql` | **Local testing only.** A stand-in for Supabase's auth schema and API roles |
| `supabase/tests/10_access_and_rules.sql` | Automated checks of access rules and business rules |
| `run_local.sh`, `run_tests.sh` | Rebuild a throwaway local database and run the checks |
| `SECURITY_LOG.md` | The independent security review and the changes it made |

The seed sets up:
- the church, its site and its settings
- 5 TECi stages, as placeholders for the TECi Coordinator to name
- 4 leadership stages
- 7 Greatness Community types
- 9 project and event types
- the two reusable grid blocks

Units, purposes and people come from importing the G-Squad 2027 Volunteer Model spreadsheet.

## The migrations

| # | Migration | Main tables |
| --- | --- | --- |
| 1 | Foundation | `churches`, `sites`, `church_settings` (every rule threshold), `app_users`, `purposes`, `units`, `role_assignments`, `audit_log`; RLS helper functions in the private `app` schema |
| 2 | Reference forms | `church_roles` (Roles form), `teci_stages`, `leadership_stages`, `community_types`, `greatness_communities`, `project_types`, `reusable_blocks` |
| 3 | People and Teams | `people` (member entry form), `person_faith` (restricted), `unit_memberships` (team role, team leader, leadership stage), `holidays`, `community_support_roles`, `checkin_flags`, `pastoral_notes` (restricted), `one_to_ones` |
| 4 | Projects | `projects`, `team_demand`, `assignments`, `project_inputs` (input tracker), `event_plans` (High-level Event Planning form, sections 1 to 12), `event_plan_actions`, `service_grids`, `service_segments`, `service_grid_blocks` |
| 5 | Reports and newsletter | `monthly_reports`, `newsletter_issues`, `newsletter_items`, `newsletter_rsvps`, `newsletter_reactions`, `email_link_tokens` |
| 6 | Views and read functions | `v_engagement`, `v_project_inputs` (shows Overdue), `v_service_segments` (works out end times), plus the logged reads and count functions listed below |
| 7 | Row-level security | Policies for every table, by church and role |
| 8 | Business rules | Triggers for R2, R3, R6, R9, R10, R11, R14 to R18, plus the column guards |
| 9 | Jobs and people's rights | Nightly check-in flags (R5), anonymisation after the retention period (R8), audit retention, export of everything held on a person, and anonymisation on request |
| 61 | The Greatness Brief as cards | `newsletter_issues.layout` (card order), `preheader`, `ask_*` (this month's one ask); `newsletter_items.link_label` / `link_url` (editors' own cards, https only) |
| 62 | The Brief's poll | `newsletter_issues.poll_question` / `poll_options`; `newsletter_poll_votes` (one choice per member per issue, service role only; leaders see totals); `email_link_tokens.poll_option` ('vote' links) |
| 10 | Security review fixes | Role-grant and settings guards, default privileges, RLS indexes |
| 11 | Core values (ASHLIE) | `core_values` (seeded), one-to-one value fields, `recognitions` (Values in Action) with RLS; `newsletter_recognitions()`, `values_in_action_counts()`, `withdraw_recognition_sharing()`; values are never scored (R20) |
| 12 | Recognition retention | Recognitions deleted nightly after `recognition_retention_months` (12 by default, 6 to 36); every church gets a settings row automatically and it cannot be deleted while the church exists |
| 13–20 | Leaders, member rights, Coordinator access, Sunday operations, dashboards | See each file's header and `SECURITY_LOG.md` |
| 21 | Deputy role | Adds the `deputy_unit_lead` access role (on its own, because Postgres can't use a new enum value in the migration that adds it) |
| 22 | Team roles and TECi | Four default team roles per church (Team Lead, Deputy Team Lead, Welfare and Pastoral Coordinator, Member) that can't be renamed, switched off or deleted; `church_roles.permanence` (operational or project); one Team Lead per team; Deputy Team Lead view-only access without one-to-ones; G-Squad Coordinator and Operations Lead only for a Purpose Head or the Resident Pastor; TECi verification (`people.teci_verified_at/by`) and adding TECi graduates with no team |
| 23 | Bulk member upload | `import_members(rows, skip_existing)`: many members in one all-or-nothing call, each through `create_member`; the G-Squad Coordinator may now add members |
| 26 | One-to-ones (slice 5) | Focus areas on `one_to_ones` (sense of family, competence); personal walk with God in `one_to_one_walk`, read only through `get_one_to_one_walk` (logged) and written through `set_one_to_one_walk`; leadership questions (`one_to_one_prompts`, set by the G-Squad Coordinator or Resident Pastor) and their answers (`one_to_one_answers`); `export_person` includes both |
| 27 | The Greatness Brief: sending (slice 6) | `start_newsletter_issue` (issue, its church project and a team-update request per Team Lead); `newsletter_issue_content` (one JSON document for the app's preview and the email; editors may leave items out via `excluded`); a snapshot at the Resident Pastor's approval (`newsletter_snapshots`, service role only), re-checked for withdrawn permission at sending; `newsletter_deliveries`; test list and the live switch on `church_settings` (live switched on by the Resident Pastor only; the G-Squad Coordinator from migration 41); sending functions for the `send-newsletter` Edge Function; a pg_cron job every 15 minutes; `export_person` lists newsletters sent |
| 25 | Approvals, safeguarding, shortfalls, contacts | Church projects approved by the Operations Lead (self-approval allowed, recorded in `projects.self_approved` at approval); level and unit cannot change in the approving request; the Resident Pastor owns no projects; event safeguarding notes in `event_safeguarding`, read only through `get_event_safeguarding` (logged) and written through `set_event_safeguarding`; `volunteer_shortfalls(unit)` for the dashboards; `people.phones` (up to 3) and `people.other_emails` (up to 2 more; no repeats, never the main email) |
| 24 | Projects and events | The approver may send a submitted project back with a `decision_note`; the event review is time-stamped by the database; volunteers needed must fall within the project's dates; `project_readiness(project)` reports the approval checks; after security review 15, plan changes after approval send an event back for approval, action points and inputs have column guards, and the shortfall action and decision note are fixed once decided |
| 31 | Pending bookings | Adds `pending_approval` to `assignment_status` (on its own, as with migration 21) |
| 32 | Run of show and Coordinator approvals | Every event (`projects.is_event`; church projects always are, a unit project can be a routine team activity, the Greatness Brief never is) has a run of show: a `service_grids` row with `is_sunday = false`, dated within the event. Sunday projects are marked `is_sunday_service` by the Operations Lead only, and it never changes. An event cannot be approved until its run of show is started. Sunday grids are built by the Operations Lead and approved by the Resident Pastor; an event's run of show is built by its managers and approved by the event's approver (Purpose Head for a team event, Operations Lead for a church event). Serving approvals move from the Resident Pastor to the G-Squad Coordinator: joining more teams than allowed (R3), and a booking on a third event whose dates overlap two others (Sundays excluded; `church_settings.projects_before_approval`, 2 by default) waits as `pending_approval` and holds no hours until the Coordinator decides. Requests and decisions are audited |
| 33 | Four focus areas | The global church's four areas (Discipleship & Maturity, Assimilation, Pastoral Care, Soul Winning; enum `focus_area`). Events: `project_focus` (aims named before approval, one primary, intended outcome, optional target; approval needs a primary aim), `project_focus_review` (each area rated 0 not achieved to 4 fully once the event has started; closing needs every aimed area rated) and `project_outcomes` (counts only: first-time guests, decisions for Christ, guests contacted within 48 hours, connected to a community, next-step sign-ups, care follow-ups). Teams: `unit_focus_reflections` (the Team Lead's quarterly note per area, this quarter or last). Members: `one_to_ones.growth_area`, `growth_step`, `last_step` (a commitment, never a score). `project_readiness` gains `focus` |
| 34 | Settling in, courses and mentors | For G-Squad members. `assimilation_steps`: six settling-in steps ticked by the member's Team Lead or the Coordinator (welcomed, TEC culture and ASHLIE values session, first serve alongside a buddy, time with another team, 30- and 90-day conversations; two more, a buddy and a Greatness Community, are read from the record). `course_types` (reference form: new converts class, discipleship class, Greatness Track Program, water baptism class, leadership training) and `course_completions` (completion and date; also the TECi Coordinator). `member_mentors`: a buddy, a leader with an apprentice, or "each one disciples one"; one live pairing of each kind, ended rather than rewritten. All three removed by `app.anonymise` and included in `export_person`; `focus_areas_summary` gains their counts |
| 41 | The Greatness Brief is sent by the Coordinator | `issue_guard`: only the G-Squad Coordinator presses Send now / Try again; `church_settings_guard`: only the Coordinator switches on sending to members. The Resident Pastor gives final approval only; stopping sending stays open to the Resident Pastor, Coordinator and Operations Lead (decision of 2 Dec 2026) |
| 43 | Tasks for committee members | `event_plan_actions.person_id` and `project_milestones.person_id`: an action point or milestone can go to a member of that project's planning committee (never also to a leader). The project's managers or the member's Team Lead (`app.can_edit_person`) tick it; members never sign in. Leaving the committee clears the member's tasks on that project. Who does a milestone may change after approval. The project page copies a member's tasks for WhatsApp or prints them. Later, once Resend is live on the church domain: a weekly read-only email of each member's own tasks (decision of 2 Dec 2026, Option D) |
| 44 | Weekly service attendance report | `service_attendance` (one row per service date and section; counts only) and the fixed six `service_report_sections` (which team fills each). The linked team's Team Lead or Deputy fills its section within 7 days; the Operations Lead or Coordinator any time; corrections and deletes are audited; every leader reads every figure. Replaces the Microsoft Form "Combined Service Attendance v1.0" (decision of 2 Dec 2026); past Forms reports are imported later |
| 58 | Leadership team | Every church has one Leadership team (`units.is_leadership`), led by the Resident Pastor by role (`app.is_unit_lead_of`). Every active leader with a linked member record is a member, kept automatically from their roles (`app.sync_leadership_team`; nobody edits its places). It is not a serving team: no rota, bookings, projects, Team Lead/Deputy roles, programmes or goals, and it is left out of the R3 limit, capacity, dashboards and fair share. Leaders' one-to-ones there are read by the writer and the Resident Pastor only; leading it gives no edit rights over leaders' records (security review 62) |
| 64 | Costed action points and bottom-up budgets | `event_plan_actions` and `project_milestones` gain `money_kind` (cost or income), `estimated_gbp`, `actual_gbp`, `money_note`; managers set estimates, the action point's own leader or a manager records the actual (milestone estimates fixed once approved). `event_plans.funding_source_note` is required to mark no budget needed; Finance approves a budget only with at least one costed action point, and only Finance or the Resident Pastor waive a budget when action points carry costs (`app.event_plan_money_rules`). `budget_settings`: the alert tolerance (% and £; both must be passed), set by Finance only. Action points and milestones are audited. Paul's follow-up: an approved project may add a new cost (with its amount); a finished project records actuals and costs that came up afterwards; a cancelled event's action points never change (`app.action_status_guard`); every new or raised cost on an approved, under-way or finished project writes an `unplanned_cost` notice for the Resident Pastor, the Operations Lead and Finance (`app.flag_unplanned_cost`, once per new high per line) |
| 65 | Network foundation | `networks` and `churches.network_id` (every church belongs to one network; all TEC churches are one charity). Network sign-ins live in `network_users`, apart from `app_users`, so church access rules refuse them; roles in `network_role_assignments` (Network Admin, Network Pastor, network portfolio). Network rights need two-step sign-in (JWT `aal2`). `network_audit_log` records sign-ins added, role changes, renames and church moves. Roles change only through `grant_network_role`, `end_network_role`, `deactivate_network_user` (Network Admin, never their own); adding a network sign-in is server-only (`app.add_network_user`). |
| 67 | Adding a church to the network | `server_create_church` (Network Admin, through the `network-admin` Edge Function: the church's starting rows are system rows) adds a church to the admin's own network with the starting lists from `seed.sql` (`app.add_starter_lists`) on top of the existing after-insert triggers. `first_pastor_requests`: a Network Admin asks for a church's first Resident Pastor, a different network leader approves, and the Edge Function sends the invitation and `server_complete_first_pastor` makes the account, member record and role. Network Admin and Network Pastor roles are appointed by the host only; Network Admins give portfolio roles. Each church's own name is used in the Greatness Brief and KYC email and WhatsApp texts. |
| 68 | Interim Resident Pastor | While a church has no Resident Pastor in post (no active role on an active account), its Operations Lead makes the Resident Pastor's decisions at once, through `app.acting_assignments()` like a proxy on time off: decisions only, proxy limits kept (never their own work, so church goals wait), logged as interim. `church_resident_pastor_cover()` for the church's leaders and `network_resident_pastor_cover()` for network leaders (two-step sign-in; names only). Ends when a Resident Pastor is in post again. |
| 69 | Network Pastor decides while a church has no Resident Pastor | `network_waiting_decisions()` lists, for the Network Pastor (two-step sign-in), church goals, goal-based projects, finalised Sunday runs of show and Resident-Pastor-route time off in churches of their network with no Resident Pastor. `network_decide()` opens a transaction-local network acting context for that one church (`app.network_acting_church()`, used first by `app.current_church_id()` and in `app.acting_assignments()`), so the normal triggers and `decide_absence` run every check with the Network Pastor acting as Resident Pastor; logged in the church log and the network audit log. |
| 72 | Go-live set-up and hand-over | Between the go-live reset (`went_live_at`) and "Hand over" (`church_settings.handed_over_at`, set once by the system), every new leader account is marked `app_users.invite_held` by the database (`app.app_user_invite_hold`; at most 300 waiting): the account, roles and member link exist but no email goes (`leader_invite_mode()` tells invite-leader to make the sign-in without an invitation). `run_handover` (service key, Coordinator, phrase HAND OVER, through data-controls) marks the hand-over, tells the Resident Pastor and Operations Lead (`setup_handed_over` notice) and picks held invitations within the church's hourly invitation budget, 25 a press; `mark_held_invite_sent` releases each one emailed. `setup_status()` gives the Coordinator the checklist (held invitations, teams without a Team Lead, members without a team, Operations Lead and Resident Pastor in post). Held invitations are not resent by hand (`claim_invitation_email` answers `held`). |
| 73 | Super-Admin support view | `support_admins` (host adds in SQL; never also an `app_users` account) and one-hour `support_sessions`. With two-step sign-in a Super-Admin starts a view as one active leader of their church (`support_view_start`, audited; `support_view_end`, audited). The app then sends `x-support-session`; the PostgREST pre-request `gsquad_pre_request()` checks the session and makes that request read-only (`transaction_read_only`), allows only table reads and a fixed list of read-only functions (`app.support_view_allowed_paths()`), answers as the viewed leader (JWT `sub`, with `aal` lowered to aal1 so network roles stay off) and sets `gsquad.support_view`, which restrictive `support_view_hidden` policies use to hide 33 restricted tables (faith, pastoral, one-to-ones, pathway, time off, safeguarding, KYC, newsletter recipients and content, audit log, network tables and more). `support_people()` returns the leader's member rows with contact, personal and area fields blank. |
| 74 | Network figures packs and network screens | `network_settings` (per network: "active" = served in the last N months, default 3; small-number threshold, default 5; changed by the Network Pastor only, logged). `figures_packs`: the Resident Pastor (or the interim) previews (`figures_pack_preview`) and sends (`submit_figures_pack`) a finished month's counts, worked out by the database from the church's records across the four focus areas; never changed, a new version instead, with a checksum. The church's RP, Operations Lead and Coordinator read their packs. `network_figures` gives the Network Pastor and portfolio holders the latest version per church and month, counts below the threshold hidden (joined and left hidden together), sample-data churches marked. `network_church_leaders` (names and roles only), `my_network_status` (the caller only, before two-step). `go_live_reset` also empties the church's packs. |
| 75 | Network-wide Super-Admin | `support_admins.scope` (`church` default, or `network`, host sets in SQL; a Super-Admin is never also a network sign-in). A network Super-Admin views as any active leader of any church in their church's network (logged in that church's `audit_log`) or as an active network leader (`support_view_start(p_target, 'network')`, logged in `network_audit_log`). `support_sessions` holds either a church leader or a network leader. In a network view the pre-request keeps aal2 (network rights), allows only `app.support_view_network_paths()` (network read-only functions and network tables: deny by default, no church data) and sets `gsquad.support_view_kind`, so names and roles in `network_users` and `network_role_assignments` show; the network log and first Resident Pastor requests stay hidden. Church views are unchanged. |
| 76 | Super-Admin and Network Admin on one sign-in | Drops migration 75's rule that a Super-Admin can't be a network sign-in. Signed in normally, the account has its network role; in a support view the pre-request answers as the person viewed, so its own rights are off. A Super-Admin is left out of their own targets and can't view as themself (`support_view_start` wraps `app.support_view_start_checked`). `my_support_view_open()` (caller only): the `network-admin` Edge Function refuses while a view is open, and the app calls no Edge Function during a view. |

## Design choices worth knowing

- **Church separation is built into every link.** Every row carries `church_id`, and every child row points at its parent through `(church_id, id)`. A record therefore can't be linked to another church's record, even by an app bug. `church_id` fills in automatically from the signed-in user.
- **Faith fields and pastoral notes have no direct read access.** The app reads them through `get_person_faith()` and `get_pastoral_notes()`. Both check who is asking and write every view to the audit log.
- **Faith fields have no direct write access either.** The app writes them through `set_person_faith()`, and every write is also audited.
- **Some values are worked out rather than stored.** Engagement level, Overdue inputs, grid end times and spare capacity are calculated each time they're read, so they're never out of date.
- **People are anonymised, not deleted.** Serving history stays as anonymous counts. Faith fields, pastoral notes, one-to-ones and holidays are deleted.
- **Approvals are recorded automatically.** The app can't write `approved_by` or `approved_at` itself. Approving is a status change, and the database checks who is making it.
- **Who grants roles (from the security review).**
  - No one can change their own roles.
  - The Resident Pastor and the G-Squad Coordinator grant the senior roles: G-Squad Coordinator, TECi Coordinator, Pastoral Lead, and Purpose Head while Purpose Heads may read pastoral notes (migration 18). The Resident Pastor role itself is granted, removed and switched off by the Resident Pastor only.
  - The Resident Pastor or G-Squad Coordinator switches Purpose Heads reading pastoral notes on or off.
  - The G-Squad Coordinator has full access (migration 18): member records, faith fields, pastoral notes, check-in flags, reference forms, settings, senior roles and senior accounts. Member records are otherwise edited only by the person's Team Lead (migration 16).
  - What stays outside the Coordinator's access (security review 10): the Resident Pastor role and any account holding it; their own roles and account; the audit log (Resident Pastor, and the Operations Lead without sensitive entries); the ASHLIE core values (Resident Pastor); `export_person` and `anonymise_person`; sites and service grid blocks (Operations Lead).
  - The Operations Lead can't see audit entries about faith fields, pastoral notes or one-to-ones.
- **Team leadership (migration 22).** Each team has one Team Lead (`unit_lead`), and may have a Deputy Team Lead (`deputy_unit_lead`) who sees what the Team Lead sees, view-only, without one-to-ones. The team-role label "Team Lead" can be held by one member of a team at a time, and `unit_memberships.is_team_leader` follows it. The G-Squad Coordinator and Operations Lead functions are given only to someone holding Purpose Head or Resident Pastor, and that role can't be removed while they hold the function. Assignments made before migration 22 are not re-checked.
- **Adding members to a unit (from the security review).** A Unit Lead can add only people they entered themselves. Adding an existing member of another unit goes through the Operations Lead, so a lead can't reach someone's details just by adding them.
- **The system convention.** A change with no signed-in user (the service role, or a scheduled job) skips the role checks. Signed-out visitors (`anon`) have no access to anything, so they can't use this route.

## Functions the app calls (RPC)

| Function | Who | What |
| --- | --- | --- |
| `get_person_faith(person)` | Resident Pastor, G-Squad Coordinator, TECi Coordinator, the person's Team Lead and Deputy Team Lead | Faith fields; logged |
| `set_person_faith(...)` | G-Squad Coordinator, the person's Team Lead | Records faith fields; audited |
| `create_member(person, unit, ...)` | Team Lead (to their team), Operations Lead; with no unit, the TECi Coordinator or Operations Lead for a TECi graduate (stage required) | Adds a member in one step |
| `get_event_safeguarding(project)` / `set_event_safeguarding(project, notes)` | Read: the project's owner, the Operations Lead, its approver, the Resident Pastor, the Pastoral Lead. Write: owner or Operations Lead | Safeguarding notes; every view logged, every write audited |
| `get_one_to_one_walk(one_to_one)` / `set_one_to_one_walk(one_to_one, notes)` | Read: the Team Lead who held it, the G-Squad Coordinator, the Resident Pastor. Write: that Team Lead | Personal walk with God; every view logged, every write audited |
| `volunteer_shortfalls(unit)` | All units: the Church Dashboard audience. One unit: that unit's dashboard viewers | Coming project-unit-months short of volunteers; no personal data |
| `project_readiness(project)` | The project's managers and approver, and planning roles (Resident Pastor, Purpose Heads, Coordinator, Team Leads and Deputies, Operations Lead) | Lead time, committee, budget, first volunteer shortfall, inputs outstanding, and whether the caller manages or approves |
| `import_members(rows, skip_existing)` | G-Squad Coordinator, Operations Lead (any team); Team Lead (own team) | Up to 500 members; all or nothing, with failing rows listed; each added person audited (`import_member`) |
| `church_dashboard()` / `unit_dashboard(unit)` | Leadership group and Deputy Team Leads (not the TECi Coordinator) / the unit's Team Lead, Deputy, Purpose Head, Resident Pastor, Operations Lead, Coordinator | Counts; one-to-one figures only for those who may read them |
| `get_pastoral_notes(person)` | Pastoral Lead, Resident Pastor, G-Squad Coordinator (migration 18); a unit's Purpose Head while Purpose Heads may read pastoral notes | Notes; logged |
| `baptism_counts(month)` | Coordinator, Resident Pastor, TECi Coordinator, editors, Purpose Heads | Counts only |
| `monthly_report_figures(month)` | Coordinator and readers of the monthly report | Automatic report figures |
| `capacity_calendar(year)` | Leadership group, Deputy Team Leads, Operations Lead | Spare capacity per unit per month |
| `newsletter_celebrations(month)` | Editors, Coordinator, Resident Pastor, Operations Lead | Opted-in birthdays, anniversaries and new members; first name and surname initial only |
| `newsletter_recipient_count()` | Same | A count, never addresses |
| `newsletter_issue_stats(issue)` | Same | How many received it, RSVP and reaction counts |
| `start_newsletter_issue(month)` | Editors, G-Squad Coordinator, Operations Lead | Starts an issue, its project and the team-update requests |
| `newsletter_issue_content(issue)` | Editors, Coordinator, Resident Pastor, Operations Lead | The issue's content as the email shows it, with left-out items marked, and its `version`, which each approval must send back (review 18, Y01) |
| `newsletter_test_send(issue)` | Same | Checks, logs and limits (10 a day) a test send; returns the test list |
| `newsletter_claim_due()`, `newsletter_send_content(issue)`, `newsletter_next_recipients(issue, n)`, `newsletter_record_deliveries(issue, rows)`, `newsletter_release_deliveries(issue, rows)`, `newsletter_finish(issue, error)`, `peek_email_link(token)` | **Service role only** (the send-newsletter and email-link Edge Functions) | Sending an approved, due issue once; recipients with fresh personal links; what a link is for |
| `start_run_of_show(project)` | The event's managers (its owner, Team Lead or Operations Lead) | Starts the event's run of show on its first day; returns the grid |
| `run_of_show_rights(grid)` | Anyone who can see the grid | Whether the caller may edit or approve it, and whether it is a Sunday grid |
| `serving_approvals(days)` | G-Squad Coordinator (decides); Operations Lead and Resident Pastor (read-only) | Waiting requests, and decisions from the last `days` days; names, team, event and overlap count only |
| `decide_serving_approval(kind, id, approve)` | G-Squad Coordinator | Approves or declines a team join or an overlapping-event booking; the usual serving rules are checked again; audited |
| `focus_areas_summary(quarter)` | G-Squad Coordinator, Resident Pastor, Purpose Head, Operations Lead, Pastoral Lead (as the monthly report) | Counts only for a quarter: per area, events aiming at it and how far they achieved it, members growing in it, teams that talked it through; event counts; G-Squad markers (one-to-ones, communities, check-ins, celebrations, TECi, baptisms) |
| `project_money(project)` | Every leader of the church (security invoker: row-level security decides) | Top-down estimate, bottom-up costs, actuals, forecast, income, net, variance against the approved budget, the tolerance, and a suggested estimate from past events of the same type and size (3 or more with actual costs: median plus 10%) |
| `budget_alerts()` | The project's managers; Finance and the Resident Pastor for every project | Open projects whose forecast cost is over the budget (or, for goal projects, their estimates) by more than the tolerance |
| `log_export(scope, rows)` | Anyone exporting | Logs an export |
| `export_person(person)` | Operations Lead, Resident Pastor | Everything held on a person (subject access request) |
| `anonymise_person(person)` | Operations Lead | Erasure on request |
| `redeem_email_link(token)` | **Service role only** (the email-link Edge Function) | RSVP, reaction or unsubscribe |

## Applying it to Supabase

1. Create a Supabase project in a UK or EU region. Use a separate project as the test copy.
2. Enable `pg_cron` under Database > Extensions. Migration 9 then schedules the nightly jobs.
3. Apply the migrations in order with the Supabase CLI (`supabase db push`) or the SQL editor. **Don't run `tests/00_supabase_shim.sql` on Supabase**, because Supabase already provides those parts.
4. Run `seed/seed.sql` once.
5. Create the first Operations Lead:
   - Add the user in Supabase Auth.
   - Insert their `app_users` and `role_assignments` rows from the SQL editor.
   - From then on, they add the other leaders in the app.
6. Run Supabase's Security Advisor and check it reports no warnings.

## Running the checks locally

You need Postgres 16 or later, running locally. Then run:

```
./run_tests.sh
```

It rebuilds a database called `gsquad_test`, applies the shim, the migrations and the seed, and runs every check. The last line reports how many checks passed.

## Still open in the spec

These affect the schema:

- **Who maintains the Greatness Community forms.** The Operations Lead and the G-Squad Coordinator can for now; narrow `community_*` policies once this is decided.
- **Whether Purpose Heads may read pastoral notes.** This is the `church_settings.purpose_heads_read_pastoral` setting, which is off by default.
- **The service lead for Sunday planning.** There is no role for this yet; the Operations Lead edits the grid.
- **Event size thresholds.** The workbook's "Small (>100)" is taken to mean under 100 people.
