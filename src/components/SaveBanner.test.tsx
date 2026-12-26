// Checks the banner tells the truth: green only when a save worked, red when it did not, and
// that every mutation reports to it through the shared query client.
import { act, fireEvent, render, screen } from '@testing-library/react';
import { onlineManager, type MutationOptions } from '@tanstack/react-query';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { unsentProblem } from '../data/kyc';
import { createQueryClient } from '../lib/queryClient';
import { endBannerSession, lapsedCheck, partlySaved, showSaved } from '../lib/saveBanner';
import { SaveBanner } from './SaveBanner';

// Runs one mutation through the app's own client, as useMutation does.
async function save(options: MutationOptions<unknown, unknown, void>) {
  const client = createQueryClient();
  await act(async () => {
    await client.getMutationCache().build(client, client.defaultMutationOptions(options as never)).execute(undefined as never).catch(() => undefined);
  });
}

describe('SaveBanner', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    render(<SaveBanner />);
  });
  afterEach(() => {
    onlineManager.setOnline(true);
    vi.restoreAllMocks();
    vi.useRealTimers();
  });

  it('shows green when a save works, then goes by itself', async () => {
    await save({ mutationFn: async () => 1 });
    expect(screen.getByRole('status')).toHaveTextContent('Changes saved');
    expect(document.querySelector('.tec-notice-ok')).not.toBeNull();
    act(() => void vi.advanceTimersByTime(5000));
    expect(screen.queryByText('Changes saved')).toBeNull();
  });

  it('shows red with the reason, and stays until closed', async () => {
    await save({ mutationFn: async () => Promise.reject({ code: '42501', message: 'new row violates row-level security policy' }) });
    expect(screen.getByRole('alert')).toHaveTextContent("Changes not savedYou don't have permission to do that.");
    expect(document.querySelector('.tec-notice-danger')).not.toBeNull();
    act(() => void vi.advanceTimersByTime(60_000));
    expect(screen.getByText('Changes not saved')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Close message' }));
    expect(screen.queryByText('Changes not saved')).toBeNull();
  });

  it('says so when a change reached no record', async () => {
    await save({ mutationFn: async () => Promise.reject({ code: 'PGRST116', message: 'Cannot coerce the result to a single JSON object' }) });
    expect(screen.getByRole('alert')).toHaveTextContent("This record wasn't found, or you don't have permission");
  });

  it('does not claim a change was lost when the connection dropped part-way', async () => {
    await save({ mutationFn: async () => Promise.reject(new Error('Failed to fetch')) });
    expect(screen.getByRole('alert')).toHaveTextContent("We couldn't confirm that was saved");
  });

  it('never shows a save to the next person to sign in', async () => {
    await save({ mutationFn: async () => { endBannerSession(); throw new Error('Private'); } });
    expect(document.querySelector('.app-save-banner')).toBeNull();
  });

  it('is not green for a decision on a request that had lapsed, or red if a check breaks', async () => {
    await save({ mutationFn: async () => 'expired', meta: { banner: { check: lapsedCheck } } });
    expect(screen.getByRole('alert')).toHaveTextContent('Nothing was changed');
    vi.advanceTimersByTime(10);
    vi.spyOn(console, 'error').mockImplementation(() => undefined);
    await save({ mutationFn: async () => null, meta: { banner: { check: (d) => (d as { a: { b: null } }).a.b } } });
    expect(screen.getByRole('status')).toHaveTextContent('Changes saved');
  });

  it('fails at once when offline instead of waiting silently', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false);
    onlineManager.setOnline(false);
    await save({ mutationFn: async () => Promise.reject(new Error('Failed to fetch')) });
    expect(screen.getByRole('alert')).toHaveTextContent('No connection');
  });

  it('keeps a failure on screen when a save sent before it succeeds, but not after a retry', async () => {
    const before = Date.now();
    vi.advanceTimersByTime(10);
    await save({ mutationFn: async () => Promise.reject(new Error('Nope')) });
    act(() => showSaved('Changes saved', before));
    expect(screen.getByText('Changes not saved')).toBeInTheDocument();
    vi.advanceTimersByTime(10);
    await save({ mutationFn: async () => 1 });
    expect(screen.queryByText('Changes not saved')).toBeNull();
    expect(screen.getByText('Changes saved')).toBeInTheDocument();
  });

  it('says only some changes were saved when a later step fails', async () => {
    await save({ mutationFn: async () => Promise.reject(partlySaved(new Error('Second step failed'))) });
    expect(screen.getByRole('alert')).toHaveTextContent('Only some changes were savedSecond step failed');
  });

  it('follows a mutation that is not a save, or that checks its own result', async () => {
    await save({ mutationFn: async () => 'text', meta: { banner: false } });
    await save({ mutationFn: async () => 1, meta: { banner: { check: () => 'none' } } });
    expect(document.querySelector('.app-save-banner')).toBeNull();
    await save({ mutationFn: async () => 1, meta: { banner: { check: () => ({ title: 'Saved, but not sent' }) } } });
    expect(screen.getByRole('alert')).toHaveTextContent('Saved, but not sent');
  });
});

describe('unsentProblem', () => {
  it('reports invitations that did not go, but not ones held in test mode', () => {
    expect(unsentProblem([{ id: 'a', status: 'sent' }, { id: 'b', status: 'held' }])).toBeNull();
    expect(unsentProblem([{ id: 'a', status: 'sent' }, { id: 'b', status: 'failed' }])).toMatchObject({ title: 'Invitations saved, but 1 of 2 not fully sent' });
  });
});
