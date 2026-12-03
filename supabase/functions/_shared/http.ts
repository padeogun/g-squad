// -------------------------------------------------------------------------------------
// Small request helpers shared by the Edge Functions (moved from newsletter.ts on
// 3 Dec 2026 so a function that needs only these can be deployed without the newsletter
// renderer). Pure TypeScript: no Deno or network code, so Vitest can test them too.
// -------------------------------------------------------------------------------------

// SECURITY REVIEW 18 (Y10): reads a request body up to `max` bytes and gives up beyond that,
// instead of reading the whole body into memory first (both functions are open to anyone).
// Returns null when the body is too large.
export async function readLimited(req: Request, max: number): Promise<string | null> {
  const declared = Number(req.headers.get('Content-Length') ?? '0');
  if (Number.isFinite(declared) && declared > max) return null;
  if (!req.body) return '';
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > max) {
      await reader.cancel().catch(() => undefined);
      return null;
    }
    chunks.push(value);
  }
  const all = new Uint8Array(size);
  let at = 0;
  for (const c of chunks) {
    all.set(c, at);
    at += c.byteLength;
  }
  return new TextDecoder().decode(all);
}

// The "From" address must look like `Name <address@domain>` or a bare address.
export function validFrom(v: string | undefined): string | null {
  if (!v) return null;
  const s = v.trim();
  return /^([^<>\r\n]{1,80} )?<?[^@\s<>]+@[^@\s<>]+\.[^@\s<>]+>?$/.test(s) ? s : null;
}
