// -------------------------------------------------------------------------------------
// Checks for guards that live outside the React app (security review 5).
//   J06  scripts/db-test.sh refuses anything that is not a local test database. A fake psql
//        is used throughout, so no connection is ever attempted.
//   J01  no file in src/ passes import.meta.env as a whole object, because Vite would then
//        inline every VITE_* variable from the build environment into the public bundle.
//   K01  (review 21) scripts/sample-data-prepare.sh lets only a plain email, a GitHub user name
//        and a run number into the sample-data SQL, and the workflow never pastes an input
//        into a script with ${{ }}.
//   L01  (contributors) no tracked file is an env, key or dump file, or holds a secret.
// -------------------------------------------------------------------------------------
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

// Vitest runs from the repository root (where vite.config.ts is).
const root = process.cwd();

// A fake psql first on PATH: it connects to nothing and just reports that it was reached.
// So these tests never touch a database, local or remote, whatever the guard does.
const fakeBin = mkdtempSync(join(tmpdir(), 'gsquad-fake-psql-'));
writeFileSync(join(fakeBin, 'psql'), '#!/bin/sh\necho FAKE_PSQL_REACHED >&2\nexit 3\n');
chmodSync(join(fakeBin, 'psql'), 0o755);

// Runs db-test.sh with the given admin URL (and extra environment).
function runDbTest(url: string, extraEnv: Record<string, string> = {}) {
  return spawnSync('bash', [join(root, 'scripts/db-test.sh')], {
    env: { PATH: `${fakeBin}:/usr/bin:/bin`, DB_ADMIN_URL: url, ...extraEnv },
    encoding: 'utf8',
  });
}

describe('db-test.sh guard (J06)', () => {
  const refused = [
    'postgresql://postgres:pw@db.abcdefghijklmnopqrst.supabase.co:5432/postgres',
    'postgresql://postgres:pw@DB.ABCDEFGHIJKLMNOPQRST.SUPABASE.CO:5432/postgres',
    'postgresql://postgres.ref:pw@aws-0-eu-west-2.pooler.supabase.com:6543/postgres',
    'postgresql://postgres:pw@203.0.113.10:5432/postgres',
    'postgresql://postgres:pw@localhost:5432/postgres?host=db.example.org',
    'postgresql://postgres:pw@localhost:5432/postgres?hostaddr=203.0.113.10',
    'postgresql://postgres:pw@localhost:5432/postgres?service=prod',
    'postgresql:///postgres',
    'host=localhost dbname=postgres',
  ];

  it.each(refused)('refuses %s', (url) => {
    const r = runDbTest(url);
    expect(r.status).toBe(1);
    expect(r.stderr).toMatch(/Refusing to run/);
    expect(r.stderr).not.toMatch(/FAKE_PSQL_REACHED/);
  });

  it.each(['localhost:5432', '127.0.0.1', '[::1]:5432', 'LOCALHOST'])('lets %s through to psql', (host) => {
    const r = runDbTest(`postgresql://postgres:postgres@${host}/postgres`);
    expect(r.stderr).toMatch(/FAKE_PSQL_REACHED/);
  });

  it('only allows another host when it is listed explicitly', () => {
    expect(runDbTest('postgresql://p:p@db:5432/postgres').stderr).toMatch(/not a local test server/);
    expect(runDbTest('postgresql://p:p@db:5432/postgres', { DB_TEST_ALLOWED_HOSTS: 'db' }).stderr).toMatch(
      /FAKE_PSQL_REACHED/,
    );
  });
});

// Lists every .ts/.tsx file under a folder.
function sourceFiles(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) return sourceFiles(path);
    return /\.tsx?$/.test(name) ? [path] : [];
  });
}

describe('browser bundle (J01)', () => {
  it('never uses import.meta.env as a whole object', () => {
    const offenders = sourceFiles(join(root, 'src')).filter((file) =>
      // Allowed: import.meta.env.NAME. Anything else (passing or spreading the object) is not.
      /import\.meta\.env(?!\.[A-Z_])/.test(readFileSync(file, 'utf8').replace(/\/\/.*$/gm, '')),
    );
    expect(offenders).toEqual([]);
  });
});

// Builds the sample-data SQL as the workflow would, into a temporary file.
function prepareSample(env: Record<string, string>) {
  const out = join(mkdtempSync(join(tmpdir(), 'gsquad-sample-')), 'run.sql');
  const r = spawnSync('bash', [join(root, 'scripts/sample-data-prepare.sh')], {
    env: { PATH: '/usr/bin:/bin', OUT: out, ...env },
    encoding: 'utf8',
  });
  return { ...r, sql: r.status === 0 ? readFileSync(out, 'utf8') : '' };
}

describe('sample data workflow input (K01)', () => {
  const hostile = [
    "x'); select 1; --@example.org",
    'a@b.org/e; s/.*/drop table people/',
    'a&b@example.org',
    'a\\@example.org',
    'a@example.org\nselect 1',
    '$(id)@example.org',
    '`id`@example.org',
    'a"b@example.org',
    'no-at-sign.example.org',
  ];

  it.each(hostile)('refuses %j', (email) => {
    const r = prepareSample({ ACTION: 'load', TESTER_EMAIL: email });
    expect(r.status).toBe(1);
    expect(r.stderr).toMatch(/plain email/);
  });

  it('puts a plain address in, and the Resident Pastor role only when asked', () => {
    const plain = prepareSample({ ACTION: 'load', TESTER_EMAIL: ' Ops.Lead+test@example.org\n' });
    expect(plain.status).toBe(0);
    expect(plain.sql).toContain("lower('Ops.Lead+test@example.org')");
    expect(plain.sql).not.toContain('__TEST_EMAIL__');
    expect(plain.sql).toContain("'no' = 'yes'");
    const rp = prepareSample({ ACTION: 'load', TESTER_EMAIL: 'a@example.org', GIVE_RESIDENT_PASTOR: 'true' });
    expect(rp.sql).toContain("'yes' = 'yes'");
  });

  // A sign-in per role (Paul, 25 Oct 2026): a fixed choice of role set reaches the SQL.
  it('gives one role or every role, and Resident Pastor alone only with the box ticked', () => {
    expect(prepareSample({ ACTION: 'load', TESTER_EMAIL: 'a@example.org' }).sql).toContain("when 'all' in");
    expect(prepareSample({ ACTION: 'load', TESTER_EMAIL: 'a@example.org', ROLE_SET: 'team_lead' }).sql).toContain("when 'team_lead' in");
    const noTick = prepareSample({ ACTION: 'load', TESTER_EMAIL: 'a@example.org', ROLE_SET: 'resident_pastor' });
    expect(noTick.status).toBe(1);
    expect(noTick.stderr).toMatch(/Tick the Resident Pastor box/);
    const ticked = prepareSample({ ACTION: 'load', TESTER_EMAIL: 'a@example.org', ROLE_SET: 'resident_pastor', GIVE_RESIDENT_PASTOR: 'true' });
    expect(ticked.sql).toContain("when 'resident_pastor' in");
    expect(prepareSample({ ACTION: 'load', ROLE_SET: "all'; drop table people; --" }).status).toBe(1);
  });

  // A test sign-in for every role (Paul, 13 Nov 2026): each role name is accepted as it is;
  // anything else, including a near miss or a second value on a new line, is refused.
  it('accepts each role by name and nothing else', () => {
    const roles = ['purpose_head', 'gsquad_coordinator', 'operations_lead', 'teci_coordinator', 'team_lead',
      'deputy_team_lead', 'pastoral_lead', 'safeguarding_lead', 'newsletter_editor', 'finance'];
    for (const role of roles) {
      const r = prepareSample({ ACTION: 'load', TESTER_EMAIL: 'a@example.org', ROLE_SET: role });
      expect(r.status).toBe(0);
      expect(r.sql).toContain(`when '${role}' in`);
      expect(r.sql).not.toContain('__ROLE_SET__');
    }
    for (const bad of ['unit_lead', 'Finance', 'finance ', 'finance\nall', 'service_role', '*']) {
      expect(prepareSample({ ACTION: 'load', TESTER_EMAIL: 'a@example.org', ROLE_SET: bad }).status).toBe(1);
    }
  });

  it('leaves the placeholder (no roles) when the email is blank', () => {
    const r = prepareSample({ ACTION: 'load', TESTER_EMAIL: '' });
    expect(r.status).toBe(0);
    expect(r.sql).toContain("lower('__TEST_EMAIL__')");
  });

  it('logs an unexpected user name or run number as a harmless label', () => {
    const r = prepareSample({ ACTION: 'remove', RUN_BY: "x'; drop table people; --", RUN_ID: '1;2' });
    expect(r.status).toBe(0);
    expect(r.sql).toContain("'github_user', 'unknown'");
    expect(r.sql).toContain("'github_run', '0'");
  });

  it('refuses an unknown action', () => {
    expect(prepareSample({ ACTION: 'drop' }).status).toBe(1);
  });

  // Allowed: an environment variable (NAME: ${{ ... }}) or a step condition (if: ${{ ... }}).
  // Anything else, such as a ${{ }} on any line of a run: script, is refused.
  it('never pastes a ${{ }} value into a script in the database workflows', () => {
    for (const name of ['sample-data.yml', 'auth-email-templates.yml']) {
      const lines = readFileSync(join(root, '.github/workflows', name), 'utf8').split('\n');
      const offenders = lines.filter(
        (line) => line.includes('${{') && !/^\s*([A-Z][A-Z0-9_]*|if): \$\{\{[^}]*\}\}\s*$/.test(line),
      );
      expect(offenders, name).toEqual([]);
    }
  });
});

// SECURITY REVIEW 22: the auth email templates. Each must link only to the app's own
// /auth/confirm page with a token hash (which signs in only when a button is pressed), at the
// admin-set Site URL, never Supabase's /verify link (used up by email scanners) or the
// requester-chosen RedirectTo (L01). Every template file must also be deployed (L02, L05).
describe('sign-in email templates (L01, L02, L05)', () => {
  const dir = join(root, 'supabase/templates');
  const files = readdirSync(dir).filter((f) => f.endsWith('.html'));
  const workflow = readFileSync(join(root, '.github/workflows/auth-email-templates.yml'), 'utf8');
  const config = readFileSync(join(root, 'supabase/config.toml'), 'utf8');

  it('covers the invite, magic link and confirm signup emails', () => {
    expect(files.sort()).toEqual(['confirmation.html', 'invite.html', 'magic_link.html']);
  });

  it.each(files)('%s links only to /auth/confirm at the Site URL', (file) => {
    const html = readFileSync(join(dir, file), 'utf8');
    expect(html).not.toMatch(/ConfirmationURL|RedirectTo\s*\}\}|\/auth\/v1\/verify/);
    const hrefs = [...html.matchAll(/href="([^"]*)"/g)].map((m) => m[1]);
    expect(hrefs.length).toBeGreaterThan(0);
    for (const href of hrefs) {
      expect(href).toMatch(/^\{\{ \.SiteURL \}\}\/auth\/confirm\?token_hash=\{\{ \.TokenHash \}\}&type=(invite|email)$/);
    }
    // Template actions in the leading comment would be filled in too; keep them out of it.
    const comment = html.slice(0, html.indexOf('-->'));
    expect(comment).not.toContain('{{');
  });

  // SECURITY REVIEW 35 (W04): the protections the old deploy workflow had stay in this one.
  it('runs only on main, in the protected environment, with read-only rights', () => {
    expect(workflow).toContain("if: github.ref == 'refs/heads/main'");
    expect(workflow).toContain('environment: supabase-test');
    expect(workflow).toMatch(/permissions:\n\s+contents: read/);
    expect(workflow).toContain('persist-credentials: false');
    // The token reaches only the one step that sends the templates.
    expect(workflow.match(/SUPABASE_ACCESS_TOKEN: \$\{\{ secrets\.SUPABASE_ACCESS_TOKEN \}\}/g)).toHaveLength(1);
  });

  it.each(files)('%s is deployed by the workflow and set for the local stack', (file) => {
    expect(workflow).toContain(`--rawfile`);
    expect(workflow).toContain(`supabase/templates/${file}`);
    expect(config).toContain(`content_path = "./supabase/templates/${file}"`);
  });
});

// -------------------------------------------------------------------------------------
// L01 (contributors, 8 Dec 2026): no secrets or local env files are committed.
// Why: the repository is public and now has contributors, so one careless `git add .` could
// publish a Supabase secret key, an access token or a database password. GitHub's push
// protection catches many provider tokens, but not every format (for example a Postgres URL
// with a password), so CI checks every tracked file as well. It reads `git ls-files`, so
// ignored local files such as .env.local are never read.
// -------------------------------------------------------------------------------------
describe('committed files hold no secrets (L01)', () => {
  // Every tracked file, relative to the repository root.
  const tracked = spawnSync('git', ['ls-files', '-z'], { cwd: root, encoding: 'utf8' })
    .stdout.split('\0')
    .filter(Boolean);

  it('can list the tracked files', () => {
    // Guards the guard: an empty list would make every check below pass silently.
    expect(tracked.length).toBeGreaterThan(50);
  });

  it('commits no env, key, certificate or database-dump files', () => {
    // .env.example is the one allowed env file: it is a template with no key in it.
    const forbidden = /(^|\/)\.env($|\.(?!example$))|\.(pem|key|p12|pfx|dump|backup|sqlite)$|\.sql\.gz$|(^|\/)(service-account|credentials|signing_keys)[^/]*\.json$|(^|\/)\.(npmrc|envrc)$/i;
    expect(tracked.filter((file) => forbidden.test(file))).toEqual([]);
  });

  it('.env.example holds no key value', () => {
    const example = readFileSync(join(root, '.env.example'), 'utf8');
    // The publishable key line must stay blank; each person fills it in their own .env.local.
    expect(example).toMatch(/^VITE_SUPABASE_PUBLISHABLE_KEY=\s*$/m);
    expect(example).not.toMatch(/sb_(secret|publishable)_[A-Za-z0-9_-]{8,}/);
  });

  // Shapes of real secrets. Test placeholders (sb_publishable_x, postgres:postgres@, pw) are
  // too short or too plain to match, so they stay allowed.
  const secretPatterns: [string, RegExp][] = [
    ['Supabase secret key', /sb_secret_[A-Za-z0-9_-]{20,}/],
    ['Supabase access token', /sbp_[a-f0-9]{32,}/],
    ['JSON web token (for example a service-role key)', /eyJ[A-Za-z0-9_-]{15,}\.eyJ[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{15,}/],
    ['private key', /-----BEGIN [A-Z ]*PRIVATE KEY-----/],
    ['GitHub token', /\b(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})/],
    ['Resend API key', /\bre_[A-Za-z0-9]{8,}_[A-Za-z0-9]{16,}/],
    ['AWS access key', /\bAKIA[0-9A-Z]{16}\b/],
    ['Netlify token', /\bnfp_[A-Za-z0-9]{30,}/],
    ['Google API key', /\bAIza[0-9A-Za-z_-]{35}\b/],
    ['Meta / WhatsApp access token', /\bEAA[A-Za-z0-9]{60,}/],
    ['Stripe live key', /\b[sr]k_live_[A-Za-z0-9]{20,}/],
    ['OpenAI or Anthropic key', /\bsk-(proj-|ant-)?[A-Za-z0-9_-]{32,}/],
    ['npm token', /\bnpm_[A-Za-z0-9]{36}\b/],
    // A password assigned in a file, for example PGPASSWORD=... or SUPABASE_DB_PASSWORD: ...
    // (${{ secrets.X }} and $VAR references are allowed: they hold no value).
    ['database password assignment', /\b(PGPASSWORD|SUPABASE_DB_PASSWORD|DB_PASSWORD)\s*[=:]\s*['"]?(?![$'"\s]|postgres\b)[^\s'"]{6,}/],
    ['database URL with a real-looking password', /postgres(?:ql)?:\/\/[^:\s/@]+:(?!postgres@)[^@\s'"`]{8,}@/],
  ];

  // Text files only: binary files (images, fonts, documents) are skipped.
  const textFiles = tracked.filter((file) => !/\.(png|jpe?g|gif|webp|ico|woff2?|ttf|otf|pdf|docx?|zip)$/i.test(file));

  it.each(secretPatterns)('no tracked file contains a %s', (_label, pattern) => {
    const hits = textFiles.filter((file) => {
      try {
        return pattern.test(readFileSync(join(root, file), 'utf8'));
      } catch {
        return false; // a tracked file removed in the working tree: nothing to read
      }
    });
    expect(hits).toEqual([]);
  });
});
