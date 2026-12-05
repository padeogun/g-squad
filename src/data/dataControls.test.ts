// Migration 59: the typed phrase must match the database's rule (case and outer spaces ignored).
import { describe, expect, it } from 'vitest';
import { DATA_ACTION_PHRASES, phraseMatches } from './dataControls';

describe('data controls phrases', () => {
  it('accepts the exact phrase, any case, with spaces around it', () => {
    expect(phraseMatches('go_live_reset', ' reset all data for go-live ')).toBe(true);
    expect(phraseMatches('load_sample', 'LOAD SAMPLE DATA')).toBe(true);
  });
  it('refuses anything else, including another action\'s phrase', () => {
    expect(phraseMatches('go_live_reset', 'RESET')).toBe(false);
    expect(phraseMatches('go_live_reset', DATA_ACTION_PHRASES.remove_sample)).toBe(false);
    expect(phraseMatches('remove_sample', '')).toBe(false);
  });
});
