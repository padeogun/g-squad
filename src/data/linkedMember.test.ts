// The search term never changes the PostgREST filter or acts as a wildcard.
import { describe, expect, it } from 'vitest';
import { searchPattern } from './linkedMember';

describe('searchPattern', () => {
  it('keeps names, hyphens and apostrophes', () => {
    expect(searchPattern("  O'Neil-Smith ")).toBe("O'Neil-Smith");
    expect(searchPattern('Adé')).toBe('Adé');
    expect(searchPattern('Ọ̀ṣun Adéṣẹ́gun')).toBe('Ọ̀ṣun Adéṣẹ́gun'.normalize('NFC'));
  });
  it('drops filter syntax and wildcards', () => {
    expect(searchPattern('ab,id.eq.1')).toBe('abideq');
    expect(searchPattern('%%')).toBe('');
    expect(searchPattern('a_(b)')).toBe('ab');
  });
  it('needs two letters', () => {
    expect(searchPattern('a')).toBe('');
    expect(searchPattern('a b')).toBe('a b');
  });
});
