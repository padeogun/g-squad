# Contributing to the G-Squad Planner

Welcome. This page is the short version of how we work. Read it with [README.md](README.md) (set-up and commands) and [CLAUDE.md](CLAUDE.md) (the rules every change follows, whether a person or an AI assistant writes it).

## Before you start

- **Turn on two-factor authentication on your GitHub account** (GitHub > Settings > Password and authentication) before you accept the invitation. Paul checks this before inviting you.
- **This repository is public.** Anything you commit, push or write in a pull request can be read by anyone, and stays in the history even if it is deleted later.
- You have **Write** access: you can push branches and open pull requests. You cannot push to `main` or change settings, and the workflows that reach the test database (Sample data, Auth email templates) wait for Paul's approval.

## Data: sample only, never real members

The app holds church members' personal details, including faith and pastoral information (special category data under UK GDPR).

- Work only against **your own local database** or **the test site** with the made-up sample data (`@g-squad.example` addresses, 07700 900 phone numbers).
- **Never** copy, export, screenshot or paste real member data into code, tests, issues, pull requests, commit messages or AI tools.
- Never add a real person's name, email or phone number to a test or the sample data.
- If you ever see real member data somewhere it should not be, stop and tell Paul straight away.

## Secrets: never commit them

- Only the **publishable** key (`sb_publishable_...`) is used in the browser. Put it in `.env.local`, which git ignores. Never put a secret or service-role key in any `VITE_*` variable or anywhere in `src/`.
- Never commit `.env` files, keys, certificates, database dumps or member exports. `.gitignore` blocks the common ones, and CI fails if a tracked file looks like a secret (`scripts/security-guards.test.ts`, check L01).
- GitHub push protection may stop a push that contains a token. **Do not bypass it.** Remove the secret from the commit and tell Paul, because a key that reached GitHub must be replaced.
- Server-side work that needs a privileged key goes in a Supabase Edge Function; the key lives in Supabase, never in the repository.

## Running it locally

Follow [README.md > Working on it](README.md#working-on-it): Node 22, `npm ci`, copy `.env.example` to `.env.local`, `npm run dev`. For database checks you need a local Postgres 16 or 17; `npm run db:test` refuses anything that is not a local server.

## Making a change

1. **Start from the latest `main`** and create a branch named `<your-github-name>/<short-description>`, for example `sam/rota-print-fix`. Use lower case and hyphens.
2. **Keep each pull request to one change.** Small pull requests are reviewed faster.
3. **Follow the rules in [CLAUDE.md](CLAUDE.md).** In particular:
   - Database changes are **new migration files only** in `supabase/migrations/`; never edit an applied migration. Every new table ships with its row-level security policies and a check in `supabase/tests/10_access_and_rules.sql`. Regenerate types with `npm run db:types` and commit them.
   - Faith fields and pastoral notes are read and written only through the logged functions.
   - UI comes from the TEC Design System; new colours or spacing go in `tokens.json`.
   - Add inline comments that explain *why*.
4. **Run the checks before you open the pull request:** `npm run check` and `npm run db:test`.
5. **Open a pull request into `main`.** Describe what changed and why, and how you tested it. CI runs and Netlify posts a preview link.
6. **Review.** Paul is the code owner and must approve before anything merges. A new push after approval needs a fresh approval. Changes to migrations, Edge Functions, workflows or security files get an independent security review, logged in `SECURITY_LOG.md`.
7. **Merge** happens once CI passes and the review is approved. Merging to `main` publishes the app and applies migrations, so nothing goes straight to `main`.

## What you should not change without asking Paul first

- Anything in `.github/` (workflows, CODEOWNERS), `supabase/functions/`, `netlify.toml`, or the security guards in `scripts/`.
- Access rules (row-level security) or who can see what.
- Adding a new dependency. Say why it is needed in the pull request.

## Getting help

Ask Paul in the team's usual channel, or open a draft pull request and ask your question in it (without any member data).
