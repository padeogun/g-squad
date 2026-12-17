// App entry point. Order matters: the invite-link handler runs before the Supabase client
// reads the address bar; then the design system (styles and window.TEC); then the leader's
// chosen look; then the app.
import './lib/invite-landing';
import './design-system';
import { initSkin } from './lib/skins';
import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { RouterProvider } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { AuthProvider } from './auth/AuthProvider';
import { router } from './app/router';

// Looks (17 Dec 2026): put the leader's chosen look on the page before the first render.
initSkin();

// Server data is cached for 30 seconds before a background refresh; one retry on failure.
const queryClient = new QueryClient({
  defaultOptions: { queries: { staleTime: 30_000, retry: 1 } },
});

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <RouterProvider router={router} />
      </AuthProvider>
    </QueryClientProvider>
  </StrictMode>,
);
