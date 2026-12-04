// leader-account helpers (supabase/functions/_shared/account.ts).
import { describe, expect, it } from 'vitest';
import { esc, validEmail } from '../../supabase/functions/_shared/account';

describe('account helpers', () => {
  it('escapes HTML', () => {
    expect(esc('<a href="x">&\'')).toBe('&lt;a href=&quot;x&quot;&gt;&amp;&#39;');
  });
  it('checks email shape like the database', () => {
    expect(validEmail('ada@example.org')).toBe(true);
    expect(validEmail('ada@example')).toBe(false);
    expect(validEmail('a b@example.org')).toBe(false);
    expect(validEmail('x'.repeat(250) + '@e.org')).toBe(false);
  });
});
