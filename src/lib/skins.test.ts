// Looks (17 Dec 2026): the switcher only ever applies known looks, and every look keeps the
// text contrast the TEC tokens promise (WCAG AA: 4.5:1 for text, 3:1 for control edges).
import { afterEach, describe, expect, it } from 'vitest';
import tokens from '../design-system/tokens.json';
import { applySkin, isSkin, saveSkin, SKINS, storedSkin } from './skins';

// Relative luminance and contrast ratio, as defined by WCAG 2.1.
function lum(hex: string): number {
  const v = hex.replace('#', '').match(/../g)!.map((h) => parseInt(h, 16) / 255);
  const [r, g, b] = v.map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}
function contrast(a: string, b: string): number {
  const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p);
  return (x + 0.05) / (y + 0.05);
}

// Text/background pairs the app relies on, with the minimum ratio each needs.
const PAIRS: [string, string, number][] = [
  ['ink', 'surface', 4.5], ['ink', 'surface-raised', 4.5], ['ink', 'surface-tint', 4.5],
  ['ink-muted', 'surface', 4.5], ['ink-muted', 'surface-raised', 4.5], ['ink-muted', 'surface-tint', 4.5],
  ['link', 'surface-raised', 4.5], ['link', 'surface', 4.5],
  ['on-navy', 'navy', 4.5], ['on-navy', 'navy-deep', 4.5], ['on-navy-muted', 'navy', 4.5],
  ['on-lime', 'lime', 4.5], ['on-lime-soft', 'lime-soft', 4.5],
  ['ok', 'ok-soft', 4.5], ['warn', 'warn-soft', 4.5], ['danger', 'danger-soft', 4.5],
  ['on-nav', 'nav-bg', 4.5], ['on-nav-muted', 'nav-bg', 4.5], ['on-nav', 'nav-hover', 4.5],
  ['on-nav-active', 'nav-active', 4.5],
  ['control-border', 'surface-raised', 3], ['control-border', 'surface', 3], ['control-border', 'surface-tint', 3],
  ['focus', 'surface-raised', 3],
];

describe('looks', () => {
  afterEach(() => {
    localStorage.clear();
    applySkin('bento');
  });

  it('lists Bento Command first and every look in tokens.json', () => {
    expect(SKINS[0].id).toBe('bento');
    expect(SKINS.map((s) => s.id)).toEqual(['bento', 'tec', 'glow', 'mist', 'mist-tec']);
  });

  it('accepts only known looks', () => {
    expect(isSkin('mist')).toBe(true);
    expect(isSkin('tec')).toBe(true);
    expect(isSkin('"]{}body{display:none')).toBe(false);
    expect(isSkin(null)).toBe(false);
    localStorage.setItem('gsq.skin', 'not-a-look');
    expect(storedSkin()).toBe('bento');
  });

  it('sets data-skin and light mode for a look, and clears both for the default look', () => {
    const root = document.documentElement;
    saveSkin('glow');
    expect(root.getAttribute('data-skin')).toBe('glow');
    expect(root.getAttribute('data-theme')).toBe('light');
    expect(storedSkin()).toBe('glow');
    saveSkin('bento');
    expect(root.hasAttribute('data-skin')).toBe(false);
    expect(root.hasAttribute('data-theme')).toBe(false);
    expect(localStorage.getItem('gsq.skin')).toBeNull();
  });

  it('ignores an unknown look when applying', () => {
    applySkin('evil');
    expect(document.documentElement.hasAttribute('data-skin')).toBe(false);
  });

  // Each look's colour = its override, else the TEC light value.
  for (const s of tokens.skins.list) {
    it(`${s.name} meets the contrast minimums`, () => {
      const colors = s.colors as Record<string, string>;
      const val = (n: string) => colors[n] ?? tokens.color.tokens.find((t) => t.name === n)!.value.light;
      // Review 86 S2: the current-page bar (on-nav-active) must stand out from the sidebar.
      if (s.id !== 'bento' && s.id !== 'tec') expect(contrast(val('on-nav-active'), val('nav-bg'))).toBeGreaterThanOrEqual(3);
      for (const [fg, bg, min] of PAIRS) {
        const ratio = contrast(val(fg), val(bg));
        expect(ratio, `${s.name}: ${fg} on ${bg} is ${ratio.toFixed(2)}:1`).toBeGreaterThanOrEqual(min);
      }
    });
  }

  it('only uses plain colour, font and length values (nothing that could break out of CSS)', () => {
    for (const s of tokens.skins.list) {
      expect(s.id).toMatch(/^[a-z][a-z-]{1,20}$/);
      // Review 86 S1: names, notes and keys can't end a CSS comment or rule.
      expect(s.name + s.note).toMatch(/^[^*/{}<>]*$/);
      for (const k of [...Object.keys(s.colors), ...Object.keys(s.radius), ...Object.keys(s.families)]) expect(k).toMatch(/^[a-z0-9-]+$/);
      for (const v of Object.values(s.colors as Record<string, string>)) expect(v).toMatch(/^(#[0-9A-Fa-f]{6}|transparent)$/);
      for (const v of Object.values(s.radius as Record<string, string>)) expect(v).toMatch(/^\d{1,3}px$/);
      for (const v of Object.values(s.families as Record<string, string>)) expect(v).toMatch(/^[A-Za-z0-9 ",-]+$/);
    }
  });
});
