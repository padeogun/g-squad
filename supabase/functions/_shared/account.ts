// Small helpers for leader-account (kept apart so they are unit-tested from src/lib).

// HTML-escapes text for emails.
export function esc(s: unknown): string {
  return String(s ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// The same shape the people table accepts (migration 8): one @, a dot after it, no spaces,
// at most 254 characters.
export function validEmail(s: string): boolean {
  return s.length <= 254 && /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(s);
}
