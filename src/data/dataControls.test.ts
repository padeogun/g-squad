// Migration 59: the typed phrase must match the database's rule (case and outer spaces ignored).
import { describe, expect, it } from 'vitest';
import { DATA_ACTION_PHRASES, handOverSummary, phraseMatches, setupGaps, type SetupStatus } from './dataControls';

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

// Migration 71: the go-live set-up checklist and the hand-over's report.

describe('go-live set-up', () => {
  const ready: SetupStatus = {
    went_live_at: '2027-01-01T00:00:00Z', handed_over_at: null, held_invitations: 12,
    teams_without_lead: 0, members_without_team: 0, has_operations_lead: true, has_resident_pastor: true,
  };
  it('has the hand-over phrase the database expects', () => {
    expect(phraseMatches('hand_over', ' hand over ')).toBe(true);
    expect(phraseMatches('hand_over', 'HANDOVER')).toBe(false);
  });
  it('lists nothing when the set-up is complete', () => {
    expect(setupGaps(ready)).toEqual([]);
  });
  it('lists each gap in plain words, singular and plural', () => {
    const g = setupGaps({ ...ready, teams_without_lead: 1, members_without_team: 3, has_operations_lead: false, has_resident_pastor: false });
    expect(g).toEqual(['No Resident Pastor in post.', 'No Operations Lead yet.', '1 team has no Team Lead.', '3 active members are not in a team.']);
  });
  it('reports what was sent and what is left', () => {
    expect(handOverSummary({ sent: 12, failed: 0, remaining: 0, limited: false })).toBe('12 invitations sent.');
    expect(handOverSummary({ sent: 1, failed: 0, remaining: 4, limited: true })).toMatch(/^1 invitation sent\. 4 still to send: the hourly email limit/);
  });
});
