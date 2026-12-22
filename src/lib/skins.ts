// -------------------------------------------------------------------------------------
// Looks (Paul, 17 Dec 2026): besides the TEC Design System, a leader can switch the app to
// Glow, Mist or Mist TEC on their Profile. A look only changes colours, fonts and corner
// radii (tokens.json "skins", turned into :root[data-skin] rules by build-tokens.mjs); layout,
// content and access are untouched, and the database still decides what each leader sees.
//
// The choice is kept in this browser's localStorage (per device, no personal data, nothing
// sent to the server). Looks are light-only, so data-theme="light" is set while one is on.
// -------------------------------------------------------------------------------------
import tokens from '../design-system/tokens.json';

export interface Skin {
  id: string;
  name: string;
  note: string;
  // Four colours that sum up the look, for the picker's swatches (from tokens.json only).
  swatches: string[];
}

const STORAGE_KEY = 'gsq.skin';
export const DEFAULT_SKIN = 'bento';

// The TEC light value of a colour token, used when a look does not override it.
// SECURITY REVIEW 86 S4: an unknown name falls back to the ink token, not a raw colour.
function tecLight(name: string): string {
  const find = (n: string) => tokens.color.tokens.find((t) => t.name === n)?.value.light;
  return find(name) ?? find('ink')!;
}

export const SKINS: Skin[] = tokens.skins.list.map((s) => {
  const colors = s.colors as Record<string, string>;
  const pick = (n: string) => colors[n] ?? tecLight(n);
  return { id: s.id, name: s.name, note: s.note, swatches: [pick('nav-bg'), pick('navy'), pick('lime'), pick('surface')] };
});

// Only ids listed in tokens.json are ever used: anything else in storage (an old or edited
// value) falls back to TEC, so the attribute can only take a known value.
export function isSkin(id: unknown): id is string {
  return typeof id === 'string' && SKINS.some((s) => s.id === id);
}

export function storedSkin(): string {
  try {
    const v = window.localStorage.getItem(STORAGE_KEY);
    return isSkin(v) ? v : DEFAULT_SKIN;
  } catch {
    // Storage can be blocked (private mode, strict settings): use the default look.
    return DEFAULT_SKIN;
  }
}

// Puts the look on the page: data-skin for the colours, data-theme="light" because looks
// have no dark values. The default look removes both, so dark mode follows the device again.
export function applySkin(id: string, root: HTMLElement = document.documentElement): void {
  const skin = isSkin(id) ? id : DEFAULT_SKIN;
  if (skin === DEFAULT_SKIN) {
    root.removeAttribute('data-skin');
    root.removeAttribute('data-theme');
  } else {
    root.setAttribute('data-skin', skin);
    root.setAttribute('data-theme', 'light');
  }
}

export function saveSkin(id: string): string {
  const skin = isSkin(id) ? id : DEFAULT_SKIN;
  try {
    if (skin === DEFAULT_SKIN) window.localStorage.removeItem(STORAGE_KEY);
    else window.localStorage.setItem(STORAGE_KEY, skin);
  } catch {
    // Not saved (storage blocked): the look still applies until the page is reloaded.
  }
  applySkin(skin);
  return skin;
}

// Called once before the first render, so the page never flashes the TEC look first.
export function initSkin(): void {
  applySkin(storedSkin());
}
