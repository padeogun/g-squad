// -------------------------------------------------------------------------------------
// Look picker (Paul, 17 Dec 2026): the Profile card where a leader switches the app between
// the TEC Design System and the alternative looks. The change applies at once and is
// remembered on this device only (src/lib/skins.ts). It changes appearance, never access.
// -------------------------------------------------------------------------------------
import { useState } from 'react';
import { TEC } from '../design-system';
import { SKINS, saveSkin, storedSkin } from '../lib/skins';

const { Card } = TEC;

export function SkinPicker() {
  // Read once: the stored look is already on the page (initSkin ran before the first render).
  const [current, setCurrent] = useState(storedSkin);

  return (
    <Card title="Look">
      {/* A fieldset with a legend, so screen readers announce the group and the choice. */}
      <fieldset className="app-skin-list">
        <legend className="type-caption" style={{ marginBottom: 'var(--space-3)' }}>
          Choose how the app looks on this device. Dark mode follows your device with Bento Command.
        </legend>
        {SKINS.map((s) => (
          <label key={s.id} className="app-skin-option">
            <span className="app-skin-head">
              <input
                type="radio"
                name="skin"
                value={s.id}
                checked={current === s.id}
                onChange={() => setCurrent(saveSkin(s.id))}
              />
              {s.name}
            </span>
            {/* Swatch colours come from tokens.json, never from user input. */}
            <span className="app-skin-swatches" aria-hidden="true">
              {s.swatches.map((c, i) => (
                <span key={i} style={{ background: c }} />
              ))}
            </span>
            <span className="type-caption">{s.note}</span>
          </label>
        ))}
      </fieldset>
    </Card>
  );
}
