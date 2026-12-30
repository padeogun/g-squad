// Checks an open copy of the app moves to a new release only when nothing can be lost.
import { act, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { UpdateNote } from '../components/UpdateNote';
import { holdUpdates, newRelease, page, startAppUpdates } from './appUpdate';
import { clearBanner, showNotSaved, showSaved } from './saveBanner';

const front = (n: string) =>
  `<!doctype html><script type="module" crossorigin src="/assets/index-${n}.js"></script><link rel="stylesheet" crossorigin href="/assets/index-${n}.css">`;
const parse = (html: string) => new DOMParser().parseFromString(html, 'text/html');

describe('newRelease', () => {
  it('sees a changed script or style, and nothing else', () => {
    expect(newRelease(front('a'), parse(front('a')))).toBeNull();
    expect(newRelease(front('b'), parse(front('a')))).toBe('/assets/index-b.js /assets/index-b.css');
    // Pages opened since the start add their own files.
    expect(newRelease(front('a'), parse(`${front('a')}<link rel="stylesheet" href="/assets/Rota-x.css">`))).toBeNull();
  });
  it('ignores an answer that is not the app', () => {
    expect(newRelease('<h1>Sign in to Wi-Fi</h1><script type="module" src="https://other.example/assets/x.js"></script>', parse(front('a')))).toBeNull();
  });
});

describe('startAppUpdates', () => {
  let live = 'a';
  let saving = false;
  let stop = () => {};
  let release = () => {};
  let move: (pathname: string) => void;
  const reload = vi.spyOn(page, 'reload');

  // Leaves the app for two minutes and comes back.
  async function comeBack() {
    vi.advanceTimersByTime(120_000);
    await act(async () => void document.dispatchEvent(new Event('visibilitychange')));
    await act(async () => void (await vi.advanceTimersByTimeAsync(0)));
  }

  function start(at = '/') {
    stop();
    stop = startAppUpdates(
      { state: { location: { pathname: at } }, subscribe: (l) => ((move = (pathname) => act(() => l({ location: { pathname } }))), () => {}) },
      () => saving,
    );
  }

  beforeEach(() => {
    vi.useFakeTimers();
    reload.mockReset();
    sessionStorage.clear();
    document.head.innerHTML = '<script type="module" src="/assets/index-a.js"></script><link rel="stylesheet" href="/assets/index-a.css">';
    live = 'a';
    saving = false;
    vi.stubGlobal('fetch', vi.fn(async () => new Response(front(live))));
    render(<UpdateNote />);
    start();
  });
  afterEach(() => {
    act(() => stop());
    stop = () => {};
    clearBanner();
    document.head.innerHTML = '';
    vi.unstubAllGlobals();
    vi.useRealTimers();
  });

  it('does nothing while the same release is live', async () => {
    await comeBack();
    move('/rota');
    expect(fetch).toHaveBeenCalledTimes(1);
    expect(reload).not.toHaveBeenCalled();
    expect(screen.queryByText('A new version is ready')).toBeNull();
  });

  it('updates when the leader comes back to an untouched page', async () => {
    live = 'b';
    await comeBack();
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('shows the note on a page in use, then updates on the next move', async () => {
    fireEvent.keyDown(document.body, { key: 'a' });
    live = 'b';
    await comeBack();
    expect(reload).not.toHaveBeenCalled();
    expect(screen.getByRole('status')).toHaveTextContent('A new version is ready');
    fireEvent.click(screen.getByRole('button', { name: 'Later' }));
    expect(screen.queryByText('A new version is ready')).toBeNull();
    move('/rota');
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('updates when asked, once a running save has finished', async () => {
    fireEvent.click(document.body);
    live = 'b';
    await comeBack();
    saving = true;
    const press = () => fireEvent.click(screen.getByRole('button', { name: 'Update now' }));
    const pass = () => act(async () => void (await vi.advanceTimersByTimeAsync(1000)));
    press();
    await pass();
    expect(reload).not.toHaveBeenCalled();
    // The save failed: stay, so the red message is read.
    act(() => showNotSaved('Changes not saved'));
    saving = false;
    await pass();
    expect(reload).not.toHaveBeenCalled();
    // Asked again with nothing running: update.
    press();
    await pass();
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('notices a release while the app stays on screen', async () => {
    live = 'b';
    await act(async () => void (await vi.advanceTimersByTimeAsync(10 * 60_000)));
    expect(screen.getByText('A new version is ready')).toBeInTheDocument();
    expect(reload).not.toHaveBeenCalled();
  });

  it.each([
    ['a save is on its way', () => void (saving = true)],
    ['a save message is showing', () => showSaved('Changes saved', Date.now())],
    ['something holds updates', () => void (release = holdUpdates())],
    ['a dialog is open', () => void document.body.insertAdjacentHTML('beforeend', '<div role="dialog" id="d"></div>')],
    ['the page holds unsaved words', () => window.addEventListener('beforeunload', (e) => e.preventDefault(), { once: true })],
  ])('waits while %s', async (_name, busy) => {
    fireEvent.click(document.body);
    live = 'b';
    await comeBack();
    act(busy);
    move('/rota');
    expect(reload).not.toHaveBeenCalled();
    // Clear, so the next move is safe.
    saving = false;
    release();
    act(clearBanner);
    document.getElementById('d')?.remove();
    move('/calendar');
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('never reloads the sign-in pages', async () => {
    start('/auth/confirm');
    live = 'b';
    await comeBack();
    move('/');
    expect(reload).not.toHaveBeenCalled();
    move('/rota');
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('tries each release by itself once, so it cannot loop', async () => {
    live = 'b';
    await comeBack();
    start(); // as if the reload had brought the old copy back
    await comeBack();
    expect(reload).toHaveBeenCalledTimes(1);
    expect(screen.getByText('A new version is ready')).toBeInTheDocument();
  });

  it('recovers when a page of the old release is gone, but not mid-page', async () => {
    live = 'b';
    const fail = async () => {
      window.dispatchEvent(new Event('vite:preloadError'));
      await act(async () => void (await vi.advanceTimersByTimeAsync(2000)));
    };
    document.body.insertAdjacentHTML('beforeend', '<main id="main"></main>'); // the page is still there
    await fail();
    expect(reload).not.toHaveBeenCalled();
    expect(screen.getByText('A new version is ready')).toBeInTheDocument();

    document.getElementById('main')?.remove(); // the page could not open
    await fail();
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('stays quiet offline', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => Promise.reject(new TypeError('Failed to fetch'))));
    await comeBack();
    expect(reload).not.toHaveBeenCalled();
    expect(screen.queryByText('A new version is ready')).toBeNull();
  });
});
