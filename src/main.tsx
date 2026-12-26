// App entry point. Order matters: the invite-link handler runs before the Supabase client
// reads the address bar; then the design system (styles and window.TEC); then the leader's
// chosen look; then the app.
import './lib/invite-landing';
import './design-system';
import { initSkin } from './lib/skins';
import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { RouterProvider } from 'react-router-dom';
import { QueryClientProvider } from '@tanstack/react-query';
import { AuthProvider } from './auth/AuthProvider';
import { router } from './app/router';
import { createQueryClient } from './lib/queryClient';

// Looks (17 Dec 2026): put the leader's chosen look on the page before the first render.
initSkin();

// Caching rules and the "Changes saved" banner are set up in lib/queryClient.ts.
const queryClient = createQueryClient();

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <RouterProvider router={router} />
      </AuthProvider>
    </QueryClientProvider>
  </StrictMode>,
);
