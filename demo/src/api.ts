// -------------------------------------------------------------------------------------
// The demo copy's stand-in for Supabase. The app is unchanged: it still asks its "server" for
// data over HTTP, but every request to DEMO_ORIGIN is answered here, inside the browser, by a
// real Postgres (PGlite) holding made-up data. Nothing is sent anywhere.
//
// It covers the part of PostgREST the app uses: select (with embedded rows through a foreign
// key), filters, order, limit, count, insert, upsert, update, delete and function calls. Each
// request runs as the "authenticated" database role with the chosen leader's id in the token
// claims, so the app's own row-level security and approval rules decide, as on the live app.
// -------------------------------------------------------------------------------------
import type { PGlite, Transaction } from '@electric-sql/pglite';
import { CAST } from '../cast.mjs';

export const DEMO_ORIGIN = 'https://demo.invalid'; // ".invalid" never resolves on the internet

type Json = Record<string, unknown>;
class ApiError extends Error {
  constructor(
    public status: number,
    public body: Json,
  ) {
    super(String(body.message));
  }
}

const ident = (s: string) => `"${s.replace(/"/g, '""')}"`;
const lit = (s: string) => (s.includes('\\') ? ' E' : '') + `'${s.replace(/\\/g, '\\\\').replace(/'/g, "''")}'`;
const reply = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(status === 204 || body === undefined ? null : JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json', ...headers },
  });

// Splits on top-level commas: "a,b(c,d),e" gives a / b(c,d) / e. Quoted values are kept whole.
function split(s: string): string[] {
  const out: string[] = [];
  let depth = 0;
  let quoted = false;
  let cur = '';
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (quoted && c === '\\') {
      cur += c + s[++i];
      continue;
    }
    if (c === '"') quoted = !quoted;
    if (!quoted && c === '(') depth++;
    if (!quoted && c === ')') depth--;
    if (!quoted && depth === 0 && c === ',') {
      out.push(cur.trim());
      cur = '';
    } else cur += c;
  }
  if (cur.trim()) out.push(cur.trim());
  return out;
}
const unquote = (s: string) => (/^".*"$/s.test(s) ? s.slice(1, -1).replace(/\\(.)/g, '$1') : s);

const OPS: Record<string, string> = { eq: '=', neq: '<>', gt: '>', gte: '>=', lt: '<', lte: '<=', cs: '@>', cd: '<@', ov: '&&' };

// One filter, such as ("status", "in.(a,b)"), as SQL.
function filter(col: string, expr: string): string {
  const c = `t.${ident(col)}`;
  const m = /^(not\.)?([a-z]+)\.(.*)$/s.exec(expr);
  if (!m) throw new ApiError(400, { code: 'PGRST100', message: `Unsupported filter ${expr}` });
  const [, not, op, v] = m;
  let sql: string;
  if (op === 'is') {
    if (!['null', 'true', 'false', 'unknown'].includes(v)) throw new ApiError(400, { code: 'PGRST100', message: 'Bad is filter' });
    sql = `${c} is ${v}`;
  } else if (op === 'in') {
    const items = split(v.slice(1, -1)).map((x) => lit(unquote(x)));
    sql = items.length ? `${c} in (${items.join(',')})` : 'false';
  } else if (op === 'like' || op === 'ilike') sql = `${c} ${op} ${lit(v.replace(/\*/g, '%'))}`;
  else if (OPS[op]) sql = `${c} ${OPS[op]} ${lit(v)}`;
  else throw new ApiError(400, { code: 'PGRST100', message: `Unsupported operator ${op}` });
  return not ? `not (${sql})` : sql;
}
// or=(a.eq.1,and(b.is.null,c.gt.2))
function logic(kind: string, body: string): string {
  const parts = split(body.replace(/^\(|\)$/g, '')).map((p) => {
    const nested = /^(and|or)(\(.*\))$/s.exec(p);
    if (nested) return logic(nested[1], nested[2]);
    const dot = p.indexOf('.');
    return filter(p.slice(0, dot), p.slice(dot + 1));
  });
  return `(${parts.join(` ${kind} `)})`;
}
const RESERVED = new Set(['select', 'order', 'limit', 'offset', 'on_conflict', 'columns', 'or', 'and']);
function where(q: URLSearchParams): string {
  const parts: string[] = [];
  for (const [k, v] of q) {
    if (k === 'or' || k === 'and') parts.push(logic(k, v));
    else if (!RESERVED.has(k)) parts.push(filter(k, v));
  }
  return parts.length ? ` where ${parts.join(' and ')}` : '';
}
function tail(q: URLSearchParams): string {
  const order = split(q.get('order') ?? '').map((o) => {
    const [col, ...mods] = o.split('.');
    return `t.${ident(col)}${mods.includes('desc') ? ' desc' : ' asc'}${mods.includes('nullsfirst') ? ' nulls first' : mods.includes('nullslast') ? ' nulls last' : ''}`;
  });
  const n = (k: string) => (q.has(k) ? ` ${k} ${Math.max(0, Math.trunc(Number(q.get(k))))}` : '');
  return (order.length ? ` order by ${order.join(', ')}` : '') + n('limit') + n('offset');
}

// The select list. Embedded rows ("community_types(name)") follow the foreign key either way.
async function selectList(tx: Transaction, table: string | null, select: string | null, a = 't'): Promise<string> {
  const cols = split(select || '*');
  const out: string[] = [];
  for (const raw of cols) {
    if (raw === '*') {
      out.push(`${a}.*`);
      continue;
    }
    const m = /^(?:([\w]+):)?([\w]+)(?:!([\w]+))?(\(.*\))?$/s.exec(raw);
    if (!m) throw new ApiError(400, { code: 'PGRST100', message: `Unsupported select ${raw}` });
    const [, alias, name, hint, inner] = m;
    if (!inner) {
      out.push(`${a}.${ident(name)}${alias ? ` as ${ident(alias)}` : ''}`);
      continue;
    }
    if (!table) throw new ApiError(400, { code: 'PGRST200', message: 'Embedding is not available here' });
    // Not used by the app; refused rather than answered wrongly (demo security review, D07).
    if (hint === 'inner') throw new ApiError(400, { code: 'PGRST100', message: 'Inner joins are not in the demo' });
    const fk = (
      await tx.query<{ toone: boolean; here: string[]; there: string[] }>(
        // Some keys also carry church_id, so every column of the key is matched, not only the first.
        `select c.conrelid = to_regclass(${lit(`public.${ident(table)}`)}) as toone,
                array(select a.attname::text from unnest(c.conkey) with ordinality k(n, o) join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.n order by o) as here,
                array(select a.attname::text from unnest(c.confkey) with ordinality k(n, o) join pg_attribute a on a.attrelid = c.confrelid and a.attnum = k.n order by o) as there
           from pg_constraint c
          where c.contype = 'f'
            and ((c.conrelid = to_regclass(${lit(`public.${ident(table)}`)}) and c.confrelid = to_regclass(${lit(`public.${ident(name)}`)}))
              or (c.confrelid = to_regclass(${lit(`public.${ident(table)}`)}) and c.conrelid = to_regclass(${lit(`public.${ident(name)}`)})))
            ${hint ? `and c.conname = ${lit(hint)}` : ''}
          order by toone desc limit 1`,
      )
    ).rows[0];
    if (!fk) throw new ApiError(400, { code: 'PGRST200', message: `No relationship between ${table} and ${name}` });
    const b = `${a}_${name}`;
    const list = await selectList(tx, name, inner.slice(1, -1), b);
    const [mine, theirs] = fk.toone ? [fk.here, fk.there] : [fk.there, fk.here];
    const link = mine.map((c, i) => `${b}.${ident(theirs[i])} = ${a}.${ident(c)}`).join(' and ');
    const sub = `select ${list} from public.${ident(name)} ${b} where ${link}`;
    out.push(
      (fk.toone ? `(select row_to_json(j) from (${sub} limit 1) j)` : `(select coalesce(json_agg(j), '[]'::json) from (${sub}) j)`) +
        ` as ${ident(alias ?? name)}`,
    );
  }
  return out.join(', ');
}

// Rows as JSON text built by Postgres itself, so dates and numbers look exactly as PostgREST's.
async function rows(tx: Transaction, sql: string): Promise<Json[]> {
  const wrapped = /^\s*(insert|update|delete)/i.test(sql)
    ? `with r as (${sql}) select coalesce(json_agg(r), '[]'::json)::text as j from r`
    : `select coalesce(json_agg(r), '[]'::json)::text as j from (${sql}) r`;
  return JSON.parse((await tx.query<{ j: string }>(wrapped)).rows[0].j);
}

async function table(tx: Transaction, name: string, method: string, q: URLSearchParams, h: Headers, body: string) {
  const t = `public.${ident(name)}`;
  const prefer = h.get('prefer') ?? '';
  const wantRows = prefer.includes('return=representation');
  const single = (h.get('accept') ?? '').includes('vnd.pgrst.object');
  const list = await selectList(tx, name, q.get('select'));
  let out: Json[] = [];
  let count: number | null = null;

  if (method === 'GET' || method === 'HEAD') {
    if (prefer.includes('count=')) {
      count = (await tx.query<{ n: number }>(`select count(*)::int as n from ${t} t${where(q)}`)).rows[0].n;
    }
    if (method === 'GET') out = await rows(tx, `select ${list} from ${t} t${where(q)}${tail(q)}`);
  } else if (method === 'DELETE') {
    const sql = `delete from ${t} t${where(q)}`;
    if (wantRows) out = await rows(tx, `${sql} returning ${list}`);
    else await tx.query(sql);
  } else {
    const given = JSON.parse(body || '{}') as Json | Json[];
    const items = Array.isArray(given) ? given : [given];
    const cols = [...new Set(items.flatMap((i) => Object.keys(i)))];
    const names = cols.map(ident).join(', ');
    let sql: string;
    if (method === 'PATCH') {
      if (!cols.length) return reply(200, []);
      sql = `update ${t} t set ${cols.map((c) => `${ident(c)} = b.${ident(c)}`).join(', ')}
             from (select ${names} from json_populate_record(null::${t}, ${lit(JSON.stringify(items[0]))}::json)) b${where(q)}`;
    } else {
      if (!items.length) return reply(201, wantRows ? [] : undefined);
      sql = cols.length
        ? `insert into ${t} as t (${names}) select ${names} from json_populate_recordset(null::${t}, ${lit(JSON.stringify(items))}::json)`
        : `insert into ${t} as t default values`;
      const target = q.get('on_conflict');
      if (prefer.includes('resolution=')) {
        const keys = target
          ? split(target)
          : (await tx.query<{ a: string }>(`select attname as a from pg_index i join pg_attribute x on x.attrelid = i.indrelid and x.attnum = any(i.indkey) where i.indrelid = to_regclass(${lit(t)}) and i.indisprimary`)).rows.map((r) => r.a);
        sql += ` on conflict (${keys.map(ident).join(', ')}) do `;
        sql += prefer.includes('ignore-duplicates') ? 'nothing' : `update set ${cols.map((c) => `${ident(c)} = excluded.${ident(c)}`).join(', ')}`;
      }
    }
    if (wantRows) out = await rows(tx, `${sql} returning ${list}`);
    else await tx.query(sql);
  }

  if (method !== 'GET' && method !== 'HEAD' && !wantRows) return reply(method === 'POST' ? 201 : 204, undefined);
  if (single && out.length !== 1) {
    throw new ApiError(406, { code: 'PGRST116', message: 'Cannot coerce the result to a single JSON object', details: `The result contains ${out.length} rows`, hint: null });
  }
  const range = `${out.length ? `0-${out.length - 1}` : '*'}/${count ?? '*'}`;
  return reply(method === 'POST' ? 201 : 200, method === 'HEAD' ? undefined : single ? out[0] : out, { 'content-range': range });
}

// A database function call. Arguments are matched by name, as PostgREST does.
async function rpc(tx: Transaction, name: string, q: URLSearchParams, h: Headers, body: string) {
  const args = JSON.parse(body || '{}') as Json;
  const keys = Object.keys(args);
  const found = await tx.query<{ names: string[] | null; types: string[]; optional: number; set: boolean; kind: string; rel: boolean }>(
    `select (select array_agg(p.proargnames[i] order by i) from generate_subscripts(p.proargnames, 1) i
              where p.proargmodes is null or p.proargmodes[i] in ('i', 'b', 'v')) as names,
            array(select format_type(x, null) from unnest(p.proargtypes::oid[]) with ordinality u(x, o) order by o) as types,
            p.pronargdefaults as optional, p.proretset as set, format_type(p.prorettype, null) as kind,
            (ty.typtype = 'c' or p.prorettype = 'record'::regtype) as rel
       from pg_proc p join pg_type ty on ty.oid = p.prorettype
      where p.pronamespace = 'public'::regnamespace and p.proname = ${lit(name)}`,
  );
  const fn = found.rows.find((f) => {
    const names = f.names ?? [];
    return keys.every((k) => names.includes(k)) && names.slice(0, names.length - f.optional).every((n) => keys.includes(n));
  });
  if (!fn) throw new ApiError(404, { code: 'PGRST202', message: `Could not find the function public.${name}` });
  const typeOf = (k: string) => fn.types[(fn.names ?? []).indexOf(k)];
  const from = keys.length ? `json_to_record(${lit(JSON.stringify(args))}::json) as a(${keys.map((k) => `${ident(k)} ${typeOf(k)}`).join(', ')}), lateral ` : '';
  const call = `public.${ident(name)}(${keys.map((k) => `${ident(k)} => a.${ident(k)}`).join(', ')})`;
  const single = (h.get('accept') ?? '').includes('vnd.pgrst.object');

  if (fn.kind === 'void') {
    await tx.query(`select ${keys.length ? `f.* from ${from}${call} f` : call}`);
    return reply(204, undefined);
  }
  if (fn.rel || fn.set) {
    // A set of plain values comes back as [v, v]; rows come back as objects.
    const src = `select ${fn.rel ? await selectList(tx, null, q.get('select')) : 't.v'} from ${from}${call} ${fn.rel ? 't' : 't(v)'}${where(q)}${tail(q)}`;
    const out = await rows(tx, src);
    const data = fn.rel ? out : out.map((r) => r.v);
    if (single && data.length !== 1) throw new ApiError(406, { code: 'PGRST116', message: 'Cannot coerce the result to a single JSON object', details: `The result contains ${data.length} rows` });
    return reply(200, fn.set && !single ? data : (data[0] ?? null));
  }
  const out = await rows(tx, `select t.v from ${from}${call} t(v)`);
  return reply(200, out[0]?.v ?? null);
}

// Same shape of session as Supabase Auth gives. The token is unsigned: it never leaves this page.
export function sessionFor(key: string) {
  const who = CAST.find((c) => c.key === key);
  if (!who) return null;
  const b64 = (o: Json) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  const exp = Math.floor(Date.now() / 1000) + 30 * 86400;
  const email = `${key}@g-squad.test`;
  const user = { id: who.id, aud: 'authenticated', role: 'authenticated', email, app_metadata: {}, user_metadata: {}, created_at: '2026-01-01T00:00:00Z' };
  return {
    access_token: `${b64({ alg: 'none', typ: 'JWT' })}.${b64({ sub: who.id, role: 'authenticated', aud: 'authenticated', email, aal: 'aal1', exp })}.demo`,
    token_type: 'bearer',
    expires_in: 30 * 86400,
    expires_at: exp,
    refresh_token: `demo-${key}`,
    user,
  };
}
const claimsOf = (h: Headers): Json => {
  try {
    const part = (h.get('authorization') ?? '').split('.')[1];
    return JSON.parse(atob(part.replace(/-/g, '+').replace(/_/g, '/')));
  } catch {
    return {};
  }
};

function auth(path: string, h: Headers, body: string): Response {
  const given = body ? (JSON.parse(body) as Json) : {};
  if (path === '/user') {
    const key = CAST.find((c) => c.id === claimsOf(h).sub)?.key;
    return key ? reply(200, sessionFor(key)?.user) : reply(401, { code: 'no_session', message: 'Signed out' });
  }
  // The sign-in page works too: no email is sent, and any 8-digit code is accepted.
  if (path === '/verify' || path === '/token') {
    const key = String(given.email ?? given.refresh_token ?? '').toLowerCase().replace(/@.*$|^demo-/g, '');
    const s = sessionFor(key);
    return s ? reply(200, s) : reply(400, { code: 'otp_expired', message: 'Use one of the demo sign-ins in the bar below.' });
  }
  return reply(path === '/logout' ? 204 : 200, {});
}

export function createApi(db: PGlite) {
  return async function handle(req: Request): Promise<Response> {
    const url = new URL(req.url);
    const body = ['GET', 'HEAD'].includes(req.method) ? '' : await req.text();
    if (url.pathname.startsWith('/auth/v1')) return auth(url.pathname.slice(8), req.headers, body);
    // Emails, WhatsApp and file storage are outside services: the demo has none of them.
    if (!url.pathname.startsWith('/rest/v1/')) {
      const message = 'This is the demo copy: it sends no emails or messages and stores no files.';
      return reply(url.pathname.includes('send-absence-emails') ? 200 : 400, { error: message, message });
    }
    const claims = claimsOf(req.headers);
    const path = url.pathname.slice('/rest/v1/'.length);
    try {
      return await db.transaction(async (tx) => {
        const role = claims.sub ? 'authenticated' : 'anon';
        await tx.query(
          `select set_config('request.jwt.claims', ${lit(JSON.stringify(claims.sub ? claims : { role: 'anon' }))}, true),
                  set_config('request.headers', '{}', true), set_config('request.method', ${lit(req.method)}, true),
                  set_config('request.path', ${lit(`/${path}`)}, true)`,
        );
        await tx.exec(`set local role ${role}; select public.gsquad_pre_request();`);
        return path.startsWith('rpc/')
          ? await rpc(tx, path.slice(4), url.searchParams, req.headers, body)
          : await table(tx, path, req.method, url.searchParams, req.headers, body);
      });
    } catch (e) {
      if (e instanceof ApiError) return reply(e.status, e.body);
      const x = e as { code?: string; message: string; detail?: string; hint?: string };
      const status = x.code === '42501' ? 403 : x.code === '23505' || x.code === '23503' ? 409 : 400;
      return reply(status, { code: x.code ?? 'XX000', message: x.message, details: x.detail ?? null, hint: x.hint ?? null });
    }
  };
}
