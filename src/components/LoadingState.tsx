// -------------------------------------------------------------------------------------
// Consistent, accessible loading placeholders used across async sections of the app.
// Uses TEC tokens and lightweight skeleton geometry to reduce layout shift while keeping
// a polite screen-reader announcement ("Loading…"). Motion stops under prefers-reduced-motion.
// -------------------------------------------------------------------------------------
export type LoadingVariant = 'inline' | 'page' | 'card' | 'table' | 'stats';

export function LoadingState({ variant = 'inline' }: { variant?: LoadingVariant }) {
  return (
    <div className={`app-skeleton app-skeleton-${variant}`} role="status" aria-live="polite">
      <span className="app-visually-hidden">Loading…</span>
      {variant === 'page' && (
        <>
          <span className="app-skel-bar app-skel-eyebrow" aria-hidden="true" />
          <span className="app-skel-bar app-skel-title" aria-hidden="true" />
          <div className="app-skel-stats" aria-hidden="true">
            <span className="app-skel-tile" />
            <span className="app-skel-tile" />
            <span className="app-skel-tile" />
          </div>
          <div className="app-skel-card" aria-hidden="true">
            <span className="app-skel-bar app-skel-w40" />
            <span className="app-skel-bar app-skel-w100" />
            <span className="app-skel-bar app-skel-w85" />
            <span className="app-skel-bar app-skel-w65" />
          </div>
        </>
      )}
      {variant === 'stats' && (
        <div className="app-skel-stats" aria-hidden="true">
          <span className="app-skel-tile" />
          <span className="app-skel-tile" />
          <span className="app-skel-tile" />
        </div>
      )}
      {variant === 'table' && (
        <div className="app-skel-table" aria-hidden="true">
          <span className="app-skel-bar app-skel-thead" />
          <span className="app-skel-bar app-skel-row" />
          <span className="app-skel-bar app-skel-row" />
          <span className="app-skel-bar app-skel-row" />
          <span className="app-skel-bar app-skel-row app-skel-w85" />
        </div>
      )}
      {variant === 'card' && (
        <div className="app-skel-stack" aria-hidden="true">
          <span className="app-skel-bar app-skel-w65" />
          <span className="app-skel-bar app-skel-w100" />
          <span className="app-skel-bar app-skel-w85" />
        </div>
      )}
      {variant === 'inline' && (
        <div className="app-skel-stack" aria-hidden="true">
          <span className="app-skel-bar app-skel-w65" />
          <span className="app-skel-bar app-skel-w40" />
        </div>
      )}
    </div>
  );
}
