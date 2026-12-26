// -------------------------------------------------------------------------------------
// The app's one TanStack Query client. Reads are cached for 30 seconds before a background
// refresh, with one retry. Every save reports to the banner at the top of the app from here
// (src/lib/saveBanner.ts), so no screen has to remember to.
// -------------------------------------------------------------------------------------
import { MutationCache, QueryClient, type Mutation } from '@tanstack/react-query';
import { friendlyError, isConnectionError } from '../data/errors';
import { currentSignIn, isPartlySaved, showNotSaved, showSaved, type BannerCheck, type BannerOptions } from './saveBanner';

// Runs a mutation's own check. An error inside it must not turn a save that worked into a
// failed one, so it is reported to the console and the save counts as saved.
function runCheck(banner: BannerOptions | undefined, data: unknown): BannerCheck {
  try {
    return banner?.check?.(data) ?? null;
  } catch (e) {
    console.error('Save banner check failed', e);
    return null;
  }
}

type AnyMutation = Mutation<unknown, unknown, unknown>;

export function createQueryClient(): QueryClient {
  // What was true when each save was sent: whose sign-in it was, and whether there was a connection.
  const started = new WeakMap<AnyMutation, { signIn: number; online: boolean }>();
  const isStale = (m: AnyMutation) => started.get(m)?.signIn !== currentSignIn();

  return new QueryClient({
    mutationCache: new MutationCache({
      onMutate: (_variables, mutation) => {
        started.set(mutation, { signIn: currentSignIn(), online: navigator.onLine });
      },
      onSuccess: (data, _variables, _onMutateResult, mutation) => {
        const banner = mutation.meta?.banner;
        if (banner === false || isStale(mutation)) return;
        const problem = runCheck(banner, data);
        if (problem === 'none') return;
        if (problem) showNotSaved(problem.title, problem.detail);
        else showSaved(banner?.saved ?? 'Changes saved', mutation.state.submittedAt);
      },
      onError: (error, _variables, _onMutateResult, mutation) => {
        const banner = mutation.meta?.banner;
        if (banner === false || isStale(mutation)) return;
        if (isConnectionError(error) && started.get(mutation)?.online) {
          // The connection dropped part-way: the change may have arrived and only the answer
          // been lost. Saying "not saved" could lead to the same thing being added twice.
          showNotSaved("We couldn't confirm that was saved", 'The connection dropped. Reload the page and check before trying again.');
          return;
        }
        const title = isPartlySaved(error) ? 'Only some changes were saved' : (banner?.notSaved ?? 'Changes not saved');
        // The same sentence the screen itself shows, so nothing new is revealed here.
        showNotSaved(title, friendlyError(error));
      },
    }),
    defaultOptions: {
      queries: { staleTime: 30_000, retry: 1 },
      // By default a save made offline waits silently and is sent when the connection returns,
      // so the leader would see neither banner, and closing the tab would lose the change.
      // 'always' tries at once, so an offline save fails straight away and says so.
      mutations: { networkMode: 'always' },
    },
  });
}
