// Unit tests for the KYC helpers: the search term that reaches a PostgREST filter, the
// one-resend rule as the screen shows it, and the name split offered for a new person.
import { describe, expect, it } from 'vitest';
import { cleanSearchTerm, resendState, splitName } from './kyc';
import { safePagePath } from './feedback';

describe('cleanSearchTerm', () => {
  it('keeps letters, spaces, apostrophes and hyphens (any language)', () => {
    expect(cleanSearchTerm("  O'Neil-Adé ")).toBe("O'Neil-Adé");
  });
  it('removes characters that mean something in a PostgREST filter', () => {
    expect(cleanSearchTerm('ada),email.ilike.(%')).toBe('ada email ilike');
  });
});

describe('resendState', () => {
  it('offers one resend after a failure', () => {
    expect(resendState({ status: 'failed', attempts: 1 })).toBe('can_resend');
    expect(resendState({ status: 'partial', attempts: 1 })).toBe('can_resend');
  });
  it('offers no second resend', () => {
    expect(resendState({ status: 'failed', attempts: 2 })).toBe('used');
  });
  it('offers nothing for sent or waiting invitations', () => {
    expect(resendState({ status: 'sent', attempts: 1 })).toBe('none');
    expect(resendState({ status: 'pending', attempts: 0 })).toBe('none');
  });
});

describe('splitName', () => {
  it('takes the first word as the first name and the rest as the surname', () => {
    expect(splitName(' Ada Grace  Test ')).toEqual({ firstName: 'Ada', surname: 'Grace Test' });
  });
});

describe('safePagePath', () => {
  it('takes record ids out of the page address', () => {
    expect(safePagePath('/people/0d4b00b1-1234-4abc-9def-0123456789ab/edit')).toBe('/people/:id/edit');
  });
});
