// Consistent, accessible loading placeholder used across every async section of the app.
// Replaces bare <LoadingState /> usage; sits flush inside card bodies and uses TEC tokens.
export function LoadingState() {
  return (
    <p className="type-caption" style={{ margin: 0 }} role="status" aria-live="polite">
      Loading…
    </p>
  );
}
