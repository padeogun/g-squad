// -------------------------------------------------------------------------------------
// Builds the demo copy's database: a real Postgres (PGlite) filled from this repository's own
// migrations, the seed and the MADE-UP sample data, then saved as one file the demo page opens.
// Why: the demo must follow the app's real rules (row-level security, approvals), yet hold no
// real person and have no way to reach the live database. Nothing here connects to a network.
//   node demo/build-db.mjs        writes demo/public/demo-db.tar.gz
// Dates are worked out from today, so rebuild it if the demo moves by more than about a week.
// -------------------------------------------------------------------------------------
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { PGlite } from '@electric-sql/pglite';
import { btree_gist } from '@electric-sql/pglite/contrib/btree_gist';
import { CAST } from './cast.mjs';

// SECURITY REVIEW 112 (D01): if this branch were ever merged, stop the live site's build, so
// Netlify keeps the real app online instead of replacing it with the demo.
if (process.env.CONTEXT === 'production') {
  console.error('The demo copy must never be built as the live site.');
  process.exit(1);
}

const root = path.resolve(import.meta.dirname, '..');
const read = (f) => readFileSync(path.join(root, f), 'utf8');
const tmp = mkdtempSync(path.join(tmpdir(), 'gsquad-demo-'));
const db = new PGlite({ extensions: { btree_gist } });

// Runs one file and names it if it fails.
async function run(name, sql) {
  try {
    await db.exec(sql);
  } catch (e) {
    console.error(`FAILED in ${name}: ${e.message}`, e.detail ?? '', e.where ?? '');
    process.exit(1);
  }
}

await run('extensions schema', 'create schema if not exists extensions; create role authenticator noinherit;');
await run('shim', read('supabase/tests/00_supabase_shim.sql'));
for (const f of readdirSync(path.join(root, 'supabase/migrations')).sort()) {
  await run(f, read(`supabase/migrations/${f}`));
}
await run('seed', read('supabase/seed.sql'));

// One made-up leader per role, given the role by the same reviewed script the Sample data
// workflow uses. The first one also loads the sample members, Sundays and projects.
for (const p of CAST) {
  await run(
    p.key,
    `insert into auth.users (id, email, email_confirmed_at, last_sign_in_at)
       values ('${p.id}', '${p.key}@g-squad.test', now() - interval '100 days', now() - interval '1 day');
     insert into public.app_users (id, church_id, display_name)
       select '${p.id}', id, '${p.name}' from public.churches where slug = 'tec-manchester';`,
  );
  if (!p.sampleRole) continue; // given in prep.sql instead
  const out = path.join(tmp, `${p.key}.sql`);
  execFileSync('bash', [path.join(root, 'scripts/sample-data-prepare.sh')], {
    cwd: root,
    env: {
      PATH: process.env.PATH,
      ACTION: 'load',
      TESTER_EMAIL: `${p.key}@g-squad.test`,
      ROLE_SET: p.sampleRole,
      GIVE_RESIDENT_PASTOR: p.sampleRole === 'resident_pastor' ? 'true' : '',
      OUT: out,
      RUN_BY: 'demo',
      RUN_ID: '1',
    },
  });
  await run(`sample data for ${p.key}`, readFileSync(out, 'utf8'));
}
await run('prep.sql', read('demo/prep.sql'));
rmSync(tmp, { recursive: true });

const file = await db.dumpDataDir('gzip');
mkdirSync(path.join(root, 'demo/public'), { recursive: true });
const bytes = Buffer.from(await file.arrayBuffer());
writeFileSync(path.join(root, 'demo/public/demo-db.tar.gz'), bytes);
console.log(`demo database written: ${(bytes.length / 1e6).toFixed(1)} MB`);
