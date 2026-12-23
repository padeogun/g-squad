// -------------------------------------------------------------------------------------
// BentoRing: circular SVG readiness / ratio gauge used inside Bento Command hero cards.
// Purely presentational with an accessible img role and aria-label.
// -------------------------------------------------------------------------------------
export function BentoRing({ pct, label }: { pct: number; label: string }) {
  const clamped = Math.max(0, Math.min(100, Math.round(pct)));
  const r = 36;
  const circ = 2 * Math.PI * r;
  const offset = circ - (clamped / 100) * circ;
  return (
    <div className="bento-ring" role="img" aria-label={`${clamped}% ${label}`}>
      <svg viewBox="0 0 88 88" width={88} height={88} aria-hidden="true">
        <circle className="bento-ring-track" cx="44" cy="44" r={r} />
        <circle
          className="bento-ring-fill"
          cx="44"
          cy="44"
          r={r}
          strokeDasharray={circ}
          strokeDashoffset={offset}
        />
      </svg>
      <div className="bento-ring-center">
        <strong className="bento-ring-pct">{clamped}%</strong>
        <span className="bento-ring-lbl">{label}</span>
      </div>
    </div>
  );
}
