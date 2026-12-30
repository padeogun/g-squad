// -------------------------------------------------------------------------------------
// Holds the signed-in session for the whole app and keeps it in step with Supabase Auth.
// Screens read it with useAuth(); nothing else talks to supabase.auth directly except the
// sign-in form.
// -------------------------------------------------------------------------------------
import { createContext, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import type { Session } from '@supabase/supabase-js';
import { useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { endBannerSession } from '../lib/saveBanner';
import { getSupportView, setSupportView } from '../lib/supportView';
import { forgetPushOnSignOut } from '../lib/push';
import { holdUpdates } from '../lib/appUpdate';

interface AuthState {
  session: Session | null;
  // True until the stored session (or a sign-in link's code) has been checked.
  loading: boolean;
  signOut: () => Promise<void>;
}

const AuthContext = createContext<AuthState | null>(null);

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(true);
  const queryClient = useQueryClient();

  useEffect(() => {
    // Read the session already stored in this browser, if any.
    supabase.auth.getSession().then(({ data }) => {
      setSession(data.session);
      setLoading(false);
    });

    // Follow sign-in, sign-out and token refresh from here on.
    const { data: sub } = supabase.auth.onAuthStateChange((event, next) => {
      // SECURITY REVIEW 36 Q03: drop every cached result when the session ends (sign-out here,
      // in another tab, or expiry), so the next person on this browser never sees the last
      // leader's names, roles or lists, even for a moment. Some lists are not keyed by user.
      if (event === 'SIGNED_OUT') {
        queryClient.clear();
        endBannerSession(); // no save message reaches the next person either
        setSupportView(null); // migration 73: a support view never outlives its sign-in
      }
      setSession(next);
      setLoading(false);
    });
    return () => sub.subscription.unsubscribe();
  }, [queryClient]);

  const value = useMemo<AuthState>(
    () => ({
      session,
      loading,
      signOut: async () => {
        // SECURITY REVIEW 114 Q02: an update reloading the page part-way would leave them signed in.
        const release = holdUpdates();
        try {
          // Migration 73: end a Super-Admin's support view in the database first (as themselves).
          const view = getSupportView();
          if (view) {
            setSupportView(null);
            await supabase.rpc('support_view_end', { p_session: view.sessionId });
          }
          // Migration 94: this device stops getting this leader's notifications (while still signed in).
          await forgetPushOnSignOut();
          // 'local' ends this browser's session only; other devices stay signed in.
          await supabase.auth.signOut({ scope: 'local' });
        } finally {
          release();
        }
      },
    }),
    [session, loading],
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

// oxlint-disable-next-line react/only-export-components -- the hook belongs with its provider
export function useAuth(): AuthState {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used inside <AuthProvider>');
  return ctx;
}
