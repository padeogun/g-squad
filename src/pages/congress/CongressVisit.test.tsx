// A member's Congress page (migration 95): what it sends, what it keeps, and following the host.
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { CardWords, StageKey, Visit } from '../../data/congressVisit';
import { CongressVisit } from './CongressVisit';

const { invoke } = vi.hoisted(() => ({ invoke: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { functions: { invoke } } }));

const card = (key: StageKey, title: string, questions: Record<string, string> = {}): CardWords => ({ key, title, minutes: null, subtitle: null, body: null, questions });
const visit = (over: Partial<Visit>): Visit => ({
  state: 'ok', ref: 'g1', first_name: 'Ada', event: 'Congress', starts_at: '2027-03-13T11:00:00Z', ends_at: '2099-03-13T15:00:00Z', place: null, theme: null,
  stage: 'before', reached: 1, coming: null, part: null, table_no: 7, feedback_open: true, event_day: false, here: false,
  teams: [{ id: 't1', name: 'Ushers', attempt: null, strengthen: null, reply: null }],
  cards: [card('before', 'Invited'), card('word', 'Word and prayer', { first: 'Where?', second: 'What?' }), card('huddle', 'Team huddle', { first: 'Attempt?', second: 'Strengthen?' }), card('step', 'My next step', { first: 'ASHLIE?' }), card('after', 'How is it going?')],
  ...over,
});
let now: Visit | { state: 'invalid' };
const client = new QueryClient();
function open() {
  client.clear();
  render(
    <QueryClientProvider client={client}>
      <MemoryRouter initialEntries={['/c/tok']}><Routes><Route path="/c/:token" element={<CongressVisit />} /></Routes></MemoryRouter>
    </QueryClientProvider>,
  );
}
// Everything sent apart from looking.
const sent = () => invoke.mock.calls.map((c) => (c[1] as { body: { action: string; data: object } }).body).filter((b) => b.action !== 'see').map(({ action, data }) => ({ action, data }));

beforeEach(() => {
  localStorage.clear();
  invoke.mockReset();
  invoke.mockImplementation(() => Promise.resolve({ data: now, error: null }));
});

describe('CongressVisit', () => {
  it('says plainly when a link is not open', async () => {
    now = { state: 'invalid' };
    open();
    expect(await screen.findByText("This link isn't open")).toBeInTheDocument();
  });

  it('tells the Planner they are coming only once they press', async () => {
    now = visit({});
    open();
    const yes = await screen.findByRole('button', { name: "I'll be there" });
    expect(yes).toBeDisabled();
    await userEvent.click(screen.getByRole('button', { name: /New to G-Squad/ }));
    expect(sent()).toEqual([]);
    await userEvent.click(yes);
    expect(sent()).toEqual([{ action: 'coming', data: { coming: true, part: 'new' } }]);
  });

  it('keeps private notes on the phone and never sends them', async () => {
    now = visit({ stage: 'word', reached: 5 });
    open();
    await userEvent.click(await screen.findByRole('button', { name: 'Work and finances' }));
    await userEvent.type(screen.getByLabelText(/What\?/), 'a private thing');
    expect(sent()).toEqual([]);
    expect(localStorage.getItem('gsquad.congress.g1')).toContain('a private thing');
  });

  it('keeps a next step private unless the box is ticked', async () => {
    now = visit({ stage: 'step', reached: 7 });
    open();
    await userEvent.click(await screen.findByRole('button', { name: /Ask for a 1-2-1/ }));
    await userEvent.click(screen.getByRole('button', { name: 'Continue' }));
    expect(await screen.findByText('ASHLIE in my words')).toBeInTheDocument();
    // Taken back in case they shared one from another phone; the step itself is never sent.
    expect(sent()).toEqual([{ action: 'unshare', data: {} }]);
  });

  it('sends the pastor request and the step, one after the other, when ticked', async () => {
    now = visit({ stage: 'step', reached: 7 });
    open();
    await userEvent.click(await screen.findByRole('button', { name: /Ask for a 1-2-1/ }));
    await userEvent.click(screen.getByLabelText(/Tell my Team Lead/));
    await userEvent.click(screen.getByLabelText(/like a pastor/));
    await userEvent.click(screen.getByRole('button', { name: 'Continue' }));
    await waitFor(() => expect(sent()).toEqual([{ action: 'care', data: { care: true } }, { action: 'step', data: { step: 'one' } }]));
  });

  it('keeps the words when feedback closed while they were written', async () => {
    now = visit({ stage: 'step', reached: 7 });
    open();
    await userEvent.click(await screen.findByRole('button', { name: /Ask for a 1-2-1/ }));
    await userEvent.click(screen.getByRole('button', { name: 'Continue' }));
    await userEvent.click(await screen.findByRole('button', { name: 'Continue' }));
    await userEvent.type(await screen.findByLabelText(/keep/), 'the food');
    await userEvent.click(screen.getByRole('button', { name: '4' }));
    now = visit({ stage: 'after', reached: 9, feedback_open: false });
    await userEvent.click(screen.getByRole('button', { name: 'Finish' }));
    expect(localStorage.getItem('gsquad.congress.g1')).toContain('the food');
    expect(localStorage.getItem('gsquad.congress.g1')).toContain('"gave":false');
  });

  it('remembers a step shared later even if the call for help after it fails', async () => {
    localStorage.setItem('gsquad.congress.g1', JSON.stringify({ until: 9e15, notes: { step: 'one', gave: true } }));
    now = visit({ stage: 'after', reached: 9, feedback_open: false });
    open();
    await userEvent.click(await screen.findByRole('button', { name: 'I need some help' }));
    invoke.mockImplementation((_n, o: { body: { action: string } }) => Promise.resolve(o.body.action === 'progress' ? { data: null, error: new Error('offline') } : { data: now, error: null }));
    await userEvent.click(screen.getByRole('button', { name: 'Yes, tell my Team Lead' }));
    expect(await screen.findByText(/Coordinator can see your step/)).toBeInTheDocument();
  });

  it('stays on a half-made next step when the host moves on', async () => {
    now = visit({ stage: 'step', reached: 7 });
    open();
    await userEvent.click(await screen.findByLabelText(/like a pastor/));
    now = visit({ stage: 'huddle', reached: 7 });
    await client.refetchQueries();
    expect(await screen.findByRole('button', { name: 'Go to where we are now' })).toBeInTheDocument();
    expect(screen.getByLabelText(/like a pastor/)).toBeChecked();
  });

  it('says so when an answer was not sent, and keeps the words', async () => {
    now = visit({ stage: 'huddle', reached: 6 });
    open();
    await userEvent.type(await screen.findByLabelText('Attempt?'), 'A');
    await userEvent.type(screen.getByLabelText('Strengthen?'), 'B');
    invoke.mockImplementation(() => Promise.resolve({ data: null, error: new Error('offline') }));
    await userEvent.click(screen.getByRole('button', { name: /Send our answer/ }));
    expect(await screen.findByText(/wasn't sent/)).toBeInTheDocument();
    expect(screen.getByLabelText('Attempt?')).toHaveValue('A');
  });

  it('follows the host, but never away from someone who is typing', async () => {
    now = visit({ stage: 'word', reached: 5 });
    open();
    const box = await screen.findByLabelText(/What\?/);
    await userEvent.type(box, 'thinking');
    now = visit({ stage: 'huddle', reached: 6 });
    await client.refetchQueries();
    const follow = await screen.findByRole('button', { name: 'Go to where we are now' });
    expect(screen.getByLabelText(/What\?/)).toHaveValue('thinking');
    await userEvent.click(follow);
    expect(screen.getByLabelText('Attempt?')).toBeInTheDocument();
    now = visit({ stage: 'step', reached: 7 });
    await client.refetchQueries();
    expect(await screen.findByRole('heading', { name: 'My next step' })).toBeInTheDocument();
  });
});
