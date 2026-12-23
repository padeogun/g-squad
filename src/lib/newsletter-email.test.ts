// Tests for The Greatness Brief email (supabase/functions/_shared/newsletter.ts), used by the
// send-newsletter Edge Function and by the app's preview.
import { describe, expect, it } from 'vitest';
import {
  batchKey,
  effectiveLayout,
  esc,
  isToken,
  linkUrl,
  readLimited,
  monthLabel,
  renderHtml,
  renderText,
  safeLink,
  subjectFor,
  unsubscribeHeaders,
  validFrom,
  whenLabel,
  type IssueContent,
} from '../../supabase/functions/_shared/newsletter.ts';

const APP = 'https://tecmanchester-g-squad.netlify.app';
const G = '11111111-1111-4111-8111-111111111111';

const content = (over: Partial<IssueContent> = {}): IssueContent => ({
  issue_month: '2026-11-01',
  headline: 'Your finance and the Ministry',
  standfirst: 'One line under the headline',
  pastor_word: 'God is calling us to relevance.',
  pastor_name: 'Pastor Sample',
  gatherings: [{ id: G, name: 'G-Squad Prayer Night', starts_at: '2026-11-14T18:00:00Z', ends_at: '2026-11-14T20:00:00Z', tag: 'PRAYER', site: 'Salford' }],
  celebrations: [
    { kind: 'birthday', name: 'Ada T.', day: 12, month: 11 },
    { kind: 'new_member', name: 'Ben S.', day: 3, month: 10 },
  ],
  baptisms: { water: 2, holy_spirit: 0 },
  team_updates: [{ id: 'u1', unit: 'Production', body: 'Three new camera operators.' }],
  recognitions: [{ id: 'r1', letter: 'S', value: 'Service', name: 'Esther B.', description: 'Covered two Sundays.' }],
  items: [{ id: 'i1', kind: 'win', title: null, body: 'Twins welcomed.' }],
  ...over,
});

describe('words', () => {
  it('names the month and the subject', () => {
    expect(monthLabel('2026-11-01')).toBe('November 2026');
    expect(subjectFor(content())).toBe('The Greatness Brief · November 2026: Your finance and the Ministry');
    expect(subjectFor(content(), true)).toMatch(/^\[TEST\] /);
  });
  it('keeps the subject on one line', () => {
    expect(subjectFor(content({ headline: 'A\r\nBcc: x@example.org' }))).not.toMatch(/[\r\n]/);
  });
  // SECURITY REVIEW 18 (Y11): other line ends and control characters too.
  it('removes every control character and Unicode line separator from the subject', () => {
    for (const bad of ['\u2028', '\u2029', '\u0085', '\u000b', '\u000c', '\u0000', '\t', '\u007f']) {
      const subject = subjectFor(content({ headline: `A${bad}Bcc: x@example.org` }));
      // oxlint-disable-next-line no-control-regex -- checking that none are left.
      expect(subject).not.toMatch(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/);
      expect(subject).toContain('A Bcc: x@example.org');
    }
  });
  it('shows gatherings in London time', () => {
    expect(whenLabel('2026-11-14T18:00:00Z')).toBe('Sat 14 Nov, 6:00pm');
    expect(whenLabel('2026-07-14T18:00:00Z')).toBe('Tue 14 Jul, 7:00pm'); // British Summer Time
  });
});

describe('renderHtml', () => {
  it('escapes everything typed by people', () => {
    const html = renderHtml(content({ headline: '<script>alert(1)</script>', team_updates: [{ id: 'u', unit: '"x"', body: '<img src=x onerror=alert(1)>' }] }), { appUrl: APP });
    expect(html).not.toContain('<script>alert');
    expect(html).not.toContain('<img src=x');
    expect(html).toContain('&lt;script&gt;');
    expect(esc(`a"b'c`)).toBe('a&quot;b&#39;c');
  });
  it('puts each member\'s own links in their email', () => {
    const html = renderHtml(content(), {
      appUrl: APP,
      firstName: 'Ada',
      links: { unsubscribe: 'u'.repeat(64), react: { heart: 'h'.repeat(64) }, rsvp: { [G]: 'r'.repeat(64) } },
    });
    expect(html).toContain('Hi Ada,');
    expect(html).toContain(`${APP}/e/${'r'.repeat(64)}`);
    expect(html).toContain(`${APP}/e/${'u'.repeat(64)}`);
    expect(html).toContain(`${APP}/e/${'h'.repeat(64)}`);
    // Reactions without a link are left out rather than pointing nowhere.
    expect(html.match(/\/e\//g)?.length).toBe(3);
  });
  it('points test and preview links at the test page and says it is a test', () => {
    const html = renderHtml(content(), { appUrl: APP, links: null, test: true });
    expect(html).toContain(`${APP}/e/test`);
    expect(html).toContain('Test email');
  });
  it('leaves out what editors excluded and empty sections', () => {
    const html = renderHtml(
      content({ gatherings: [{ ...content().gatherings[0], excluded: true }], team_updates: [], baptisms: { water: 0, holy_spirit: 0 } }),
      { appUrl: APP },
    );
    expect(html).not.toContain('G-Squad Prayer Night');
    expect(html).not.toContain('From the Teams');
    expect(html).not.toContain('Growing Together');
  });
  it('shows celebrations by day and month only', () => {
    const html = renderHtml(content(), { appUrl: APP });
    expect(html).toContain('12 November');
    expect(html).not.toContain('2026-11-12');
  });
});

// Migration 61: the Brief as cards, in the editors' order.
describe('cards', () => {
  const N = '22222222-2222-4222-8222-222222222222';
  const card = { id: N, kind: 'notice' as const, title: 'Car park', body: 'Use the side entrance.', link_label: 'See the map', link_url: 'https://example.org/map' };
  it('uses the standard order with no saved layout, then the editors\' cards', () => {
    expect(effectiveLayout(content({ items: [card] }))).toEqual(['one_ask', 'pastor', 'gatherings', 'teams', 'celebrations', 'baptisms', 'wins', 'gallery', 'poll', `item:${N}`]);
  });
  it('follows the saved order, drops unknown names and never loses a new card', () => {
    expect(effectiveLayout(content({ items: [card], layout: ['wins', 'item:gone', 'pastor', 'wins'] }))).toEqual(['wins', 'pastor', `item:${N}`]);
  });
  it('puts the cards in the email in that order and leaves out removed sections', () => {
    const html = renderHtml(content({ items: [...content().items, card], layout: [`item:${N}`, 'wins', 'pastor'] }), { appUrl: APP });
    const at = (t: string) => html.indexOf(t);
    expect(at('Car park')).toBeGreaterThan(-1);
    expect(at('Car park')).toBeLessThan(at('Twins welcomed.'));
    expect(at('Twins welcomed.')).toBeLessThan(at('God is calling us to relevance.'));
    expect(html).not.toContain('G-Squad Prayer Night');
    expect(html).toContain('href="https://example.org/map"');
    const t = renderText(content({ items: [card], layout: ['pastor', `item:${N}`] }), { appUrl: APP });
    expect(t.indexOf('A WORD FROM PASTOR')).toBeLessThan(t.indexOf('CAR PARK'));
    expect(t).not.toContain('UPCOMING GATHERINGS');
  });
  it('shows the one ask with its button, padded preview text, and an In this issue digest', () => {
    const html = renderHtml(
      content({ preheader: 'Pastor\'s word & two gatherings', ask: { title: 'Join the workshop', body: 'Saturday', label: 'Save my place', url: 'https://example.org/w' } }),
      { appUrl: APP },
    );
    expect(html).toContain('Join the workshop');
    expect(html).toContain('href="https://example.org/w"');
    expect(html).toContain('display:none');
    expect(html).toContain('Pastor&#39;s word &amp; two gatherings');
    expect(html).toContain('&zwnj;');
    expect(html).toContain('In this issue:');
    expect(html).toContain('min read');
  });
  it('drops any link that is not plain https', () => {
    for (const bad of ['javascript:alert(1)', 'http://example.org', 'https://a.org/x y', 'https://a.org/"onmouseover=x', 'data:text/html,x', 'https://a.org/\u00a0x', 'https://a.org/\u202ex', 'https://tec.org@other.example/', null]) {
      expect(safeLink(bad)).toBeNull();
      const html = renderHtml(content({ items: [{ ...card, link_url: bad }] }), { appUrl: APP });
      expect(html).not.toContain('See the map');
    }
    expect(safeLink('https://example.org/a?b=c')).toBe('https://example.org/a?b=c');
  });
  it('escapes the editors\' cards', () => {
    const html = renderHtml(content({ items: [{ ...card, title: '<b>x</b>', body: '<img src=x onerror=y>' }] }), { appUrl: APP });
    expect(html).not.toContain('<img src=x');
    expect(html).toContain('&lt;b&gt;x&lt;/b&gt;');
  });
});

// Migration 62: "You choose next month".
describe('poll', () => {
  const poll = { question: 'What should January cover?', options: ['Prayer and fasting', 'Careers & calling'] };
  it('gives each member a personal link per option, and leaves out options with no link', () => {
    const html = renderHtml(content({ poll }), {
      appUrl: APP,
      links: { unsubscribe: 'u'.repeat(64), react: {}, vote: { '1': 'v'.repeat(64) } },
    });
    expect(html).toContain('What should January cover?');
    expect(html).toContain(`${APP}/e/${'v'.repeat(64)}`);
    expect(html).toContain('Prayer and fasting');
    expect(html).not.toContain('Careers &amp; calling');
  });
  it('shows every option in a preview, escaped, and in plain text', () => {
    const html = renderHtml(content({ poll }), { appUrl: APP, links: null });
    expect(html).toContain('Careers &amp; calling');
    const t = renderText(content({ poll }), { appUrl: APP });
    expect(t).toContain('YOU CHOOSE NEXT MONTH');
    expect(t).toContain(`- Careers & calling: ${APP}/e/test`);
  });
  it('is left out with no question or when taken out of the layout', () => {
    expect(renderHtml(content(), { appUrl: APP })).not.toContain('You choose next month');
    expect(renderHtml(content({ poll, layout: ['pastor'] }), { appUrl: APP })).not.toContain('What should January cover?');
  });
});

// Migration 74: church public profile details & picture gallery.
describe('church profile and picture gallery', () => {
  const MEDIA = 'https://example.supabase.co/storage/v1/object/public/newsletter-media';
  const P1 = '11111111-1111-4111-8111-111111111111/22222222-2222-4222-8222-222222222222/33333333-3333-4333-8333-333333333333.jpg';
  const P2 = '11111111-1111-4111-8111-111111111111/22222222-2222-4222-8222-222222222222/44444444-4444-4444-8444-444444444444.png';

  it('prints configured church details and https socials in masthead and footer', () => {
    const html = renderHtml(
      content({
        church_profile: {
          name: 'TEC Manchester North',
          service_times: 'Sundays 9:30am & 11:30am',
          address: '10 Deansgate, M3 1AA',
          website: 'https://tecmanchester.org',
          phone: '+44 161 123 4567',
          email: 'hello@tecmanchester.org',
          instagram: 'https://instagram.com/tecmanchester',
          youtube: 'javascript:alert(1)',
        },
      }),
      { appUrl: APP },
    );
    expect(html).toContain('TEC Manchester North');
    expect(html).toContain('Sundays 9:30am &amp; 11:30am · 10 Deansgate, M3 1AA');
    expect(html).toContain('+44 161 123 4567 · hello@tecmanchester.org');
    expect(html).toContain('href="https://tecmanchester.org"');
    expect(html).toContain('href="https://instagram.com/tecmanchester"');
    expect(html).not.toContain('javascript:alert(1)');
    expect(html).not.toContain('YouTube');
  });

  it('renders picture gallery photos with escaped alt text and captions, and rejects bad paths', () => {
    const html = renderHtml(
      content({
        photos: [
          { id: 'p1', storage_path: P1, alt_text: 'Choir <singing>', caption: 'Sunday worship', position: 1 },
          { id: 'p2', storage_path: P2, alt_text: 'Welcome team', caption: null, position: 2 },
          { id: 'bad', storage_path: '../../evil.svg', alt_text: 'Bad', caption: 'Should drop', position: 3 },
        ],
      }),
      { appUrl: APP, mediaBaseUrl: MEDIA },
    );
    expect(html).toContain('Picture Gallery');
    expect(html).toContain(`${MEDIA}/${P1}`);
    expect(html).toContain(`${MEDIA}/${P2}`);
    expect(html).toContain('alt="Choir &lt;singing&gt;"');
    expect(html).toContain('Sunday worship');
    expect(html).toContain('2 photos');
    expect(html).not.toContain('evil.svg');
    expect(html).not.toContain('Should drop');

    const text = renderText(
      content({ photos: [{ id: 'p1', storage_path: P1, alt_text: 'Choir', caption: 'Sunday worship', position: 1 }] }),
      { appUrl: APP, mediaBaseUrl: MEDIA },
    );
    expect(text).toContain('PICTURE GALLERY');
    expect(text).toContain('- [Photo] Sunday worship (Choir)');
  });
});

describe('renderText', () => {
  it('has the same content in plain text', () => {
    const t = renderText(content(), { appUrl: APP });
    expect(t).toContain('UPCOMING GATHERINGS');
    expect(t).toContain('Production: Three new camera operators.');
    expect(t).toContain('Esther B. (Service)');
  });
});

describe('sending helpers', () => {
  it('gives the same key to the same batch', async () => {
    expect(await batchKey('i', ['a', 'b'])).toBe(await batchKey('i', ['a', 'b']));
    expect(await batchKey('i', ['a', 'b'])).not.toBe(await batchKey('i', ['a']));
  });
  // SECURITY REVIEW 18 (Y03): the old key was the first recipient and the count only.
  it('gives different batches of the same size and first recipient different keys, whatever the order', async () => {
    expect(await batchKey('i', ['a', 'b'])).not.toBe(await batchKey('i', ['a', 'c']));
    expect(await batchKey('i', ['b', 'a'])).toBe(await batchKey('i', ['a', 'b']));
    expect(await batchKey('i', ['a'])).not.toBe(await batchKey('j', ['a']));
    expect((await batchKey('00000000-0000-4000-8000-000000000000', ['a'])).length).toBeLessThanOrEqual(256);
  });
  // SECURITY REVIEW 18 (Y10): bodies are read only up to the limit.
  it('reads a body only up to the limit', async () => {
    const post = (body: string, headers: Record<string, string> = {}) => new Request('https://x.test/', { method: 'POST', body, headers });
    expect(await readLimited(post('{"action":"tick"}'), 100)).toBe('{"action":"tick"}');
    expect(await readLimited(post('x'.repeat(101)), 100)).toBeNull();
    expect(await readLimited(post('x', { 'Content-Length': '5000' }), 100)).toBeNull();
    expect(await readLimited(new Request('https://x.test/'), 100)).toBe('');
  });
  it('builds one-click unsubscribe headers', () => {
    expect(unsubscribeHeaders('https://x.supabase.co/functions/v1', 'abc')).toEqual({
      'List-Unsubscribe': '<https://x.supabase.co/functions/v1/email-link?t=abc>',
      'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click',
    });
  });
  it('accepts only well-formed tokens and From addresses', () => {
    expect(isToken('a'.repeat(64))).toBe(true);
    expect(isToken('short')).toBe(false);
    expect(isToken('a'.repeat(40) + '<')).toBe(false);
    expect(validFrom('The Greatness Brief <brief@example.org>')).toBe('The Greatness Brief <brief@example.org>');
    expect(validFrom('x\r\nBcc: y@example.org <a@b.co>')).toBeNull();
    expect(validFrom(undefined)).toBeNull();
    expect(linkUrl(APP, null)).toBe(`${APP}/e/test`);
  });
});
