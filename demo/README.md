# The demo copy

A copy of the G-Squad Planner for showing the app to leaders. It holds **made-up people only** and cannot reach the live app.

- **How it works:** the real app, unchanged, runs in the browser. Its requests are answered by a real Postgres inside the same page (PGlite), built from this repository's migrations and the sample data. The app's own access rules and approvals decide what each role sees.
- **Changes** stay in that one browser until **Start again with fresh data**. Each person who opens the link has their own copy.
- **Not included:** emails, WhatsApp, file uploads, the network side and the Super-Admin.
- **Dates** are worked out on the day it is built. Rebuild (redeploy) if the session is more than about a week later.
- **Keep it on its own branch.** `netlify.toml` here builds the demo instead of the app, so the pull request must never be merged.

- **Treat the link as public.** Never type a real name or a pastoral detail. Close the pull request after the session.

| File | What it does |
| --- | --- |
| `build-db.mjs`, `prep.sql`, `cast.mjs` | Build the made-up church and its leaders |
| `story.mjs` | The running order, used by the demo bar (keep the presenter's script in step) |
| `src/api.ts` | Answers the app's requests from the database in the page |
| `src/main.ts`, `src/bar.ts` | Start-up, role switching and the demo bar |

Build: `npm run demo:build` (writes `dist-demo/`).

Do not push to this branch during a rehearsal or the session: a new deploy starts everyone's demo with fresh data, and since 30 Dec 2026 open copies move onto a new deploy by themselves.
