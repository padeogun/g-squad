// -------------------------------------------------------------------------------------
// The Greatness Brief: turning an issue's content (built by the database, migration 27)
// into an email, plus the small rules the Edge Functions share.
//
// Pure TypeScript with no Deno or network code, so the same file is:
//   * run by the send-newsletter Edge Function to make each member's email;
//   * imported by the app to show editors and approvers the exact email (Live Preview);
//   * unit-tested by Vitest (src/lib/newsletter-email.test.ts).
//
// Every piece of text from the database is escaped before it goes into HTML. The email uses
// tables and inline styles because many email programs ignore style sheets. Decision of
// 25 Oct 2026: the full issue is in the email; personal links (RSVP, reactions, unsubscribe)
// lead to a confirmation page in the app, so a mail scanner opening links changes nothing.
// -------------------------------------------------------------------------------------

export interface Gathering {
  id: string;
  name: string;
  starts_at: string;
  ends_at: string;
  tag: string | null;
  site: string | null;
  excluded?: boolean;
}
export interface Celebration {
  kind: 'birthday' | 'anniversary' | 'new_member';
  name: string;
  day: number | null;
  month: number | null;
}
export interface TeamUpdate {
  id: string;
  unit: string | null;
  body: string;
  excluded?: boolean;
}
export interface Recognition {
  id: string;
  letter: string;
  value: string;
  name: string;
  description: string;
  excluded?: boolean;
}
export interface Item {
  id: string;
  kind: 'win' | 'notice';
  title: string | null;
  body: string;
  names_a_person?: boolean;
  agreement_ticked?: boolean;
  // Migration 61: an editors' card (a notice) may carry one https button.
  link_label?: string | null;
  link_url?: string | null;
}
// Migration 61: this month's one ask, shown high up on navy.
export interface Ask {
  title: string;
  body: string | null;
  label: string | null;
  url: string | null;
}
// Migration 74: church public profile details configured by the G-Squad Coordinator.
export interface ChurchProfile {
  name?: string | null;
  service_times?: string | null;
  address?: string | null;
  website?: string | null;
  phone?: string | null;
  email?: string | null;
  instagram?: string | null;
  youtube?: string | null;
  facebook?: string | null;
  x?: string | null;
}
// Migration 74: picture gallery photo attached to an issue.
export interface Photo {
  id: string;
  storage_path: string;
  caption: string | null;
  alt_text: string;
  position: number;
  identifies_people?: boolean;
  agreement_ticked?: boolean;
}
export interface IssueContent {
  issue_id?: string;
  // SECURITY REVIEW 18 (Y01): the content's fingerprint (app view only); approvals send it back.
  version?: string;
  issue_month: string; // "2026-11-01"
  headline: string | null;
  standfirst: string | null;
  pastor_word: string | null;
  pastor_name: string | null;
  gatherings: Gathering[];
  celebrations: Celebration[];
  baptisms: { water: number; holy_spirit: number };
  team_updates: TeamUpdate[];
  recognitions: Recognition[];
  items: Item[];
  // Migration 61: inbox preview text, the one ask, and the editors' card order (null: standard).
  preheader?: string | null;
  ask?: Ask | null;
  layout?: string[] | null;
  // Migration 62: "You choose next month" (two or three options).
  poll?: Poll | null;
  // Migration 74: church setup details & picture gallery photos.
  church_profile?: ChurchProfile | null;
  photos?: Photo[];
}
export interface Poll {
  question: string;
  options: string[];
}

// ---------- The cards and their order (migration 61) ----------
// The built-in sections, in the standard order. Editors' own cards are 'item:<id>'. The
// masthead and "This month at a glance" always come first, the reactions and footer last.
export const BUILT_IN_CARDS = ['one_ask', 'pastor', 'gatherings', 'teams', 'celebrations', 'baptisms', 'wins', 'gallery', 'poll'] as const;
export type BuiltInCard = (typeof BUILT_IN_CARDS)[number];
export const CARD_TITLES: Record<BuiltInCard, string> = {
  one_ask: "This month's one ask",
  pastor: 'A word from Pastor',
  gatherings: 'Upcoming Gatherings',
  teams: 'From the Teams',
  celebrations: 'Celebrations',
  baptisms: 'Growing Together',
  wins: 'Wins and Testimonies',
  gallery: 'Picture Gallery',
  poll: 'You choose next month',
};
export const itemKey = (id: string) => `item:${id}`;
export const isBuiltIn = (k: string): k is BuiltInCard => (BUILT_IN_CARDS as readonly string[]).includes(k);

// The order the email uses. With no saved layout: the standard order, then every editors'
// card. With one: the saved order, dropping names that no longer exist (a deleted card), then
// any editors' card added since and not yet placed (so a new card is never lost).
export function effectiveLayout(c: Pick<IssueContent, 'layout' | 'items'>): string[] {
  const cards = (c.items ?? []).filter((i) => i.kind === 'notice').map((i) => itemKey(i.id));
  if (!c.layout) return [...BUILT_IN_CARDS, ...cards];
  const known = new Set<string>([...BUILT_IN_CARDS, ...cards]);
  const seen = new Set<string>();
  const out: string[] = [];
  for (const k of c.layout) {
    if (known.has(k) && !seen.has(k)) {
      out.push(k);
      seen.add(k);
    }
  }
  for (const k of cards) if (!seen.has(k)) out.push(k);
  return out;
}

// Only https links reach an email (the database refuses others; this is the second lock).
// SECURITY REVIEW 69 (Z01, Z06): printable ASCII only, the same pattern as the database's
// app.newsletter_link_ok: no invisible characters, spaces, quotes, <>, `, \ or @.
export function safeLink(u: string | null | undefined): string | null {
  if (!u || u.length > 500 || !/^https:\/\/[\x21\x23-\x26\x28-\x3b\x3d\x3f\x41-\x5b\x5d-\x5f\x61-\x7e]+$/.test(u)) return null;
  return u;
}

export const REACTIONS = [
  { key: 'heart', emoji: '❤️', label: 'Love it' },
  { key: 'pray', emoji: '🙏', label: 'Praying' },
  { key: 'fire', emoji: '🔥', label: 'On fire' },
  { key: 'clap', emoji: '👏', label: 'Well done' },
] as const;

// Raw link tokens for one member, from public.newsletter_next_recipients.
export interface MemberLinks {
  unsubscribe: string;
  react: Partial<Record<(typeof REACTIONS)[number]['key'], string>>;
  rsvp?: Record<string, string>;
  // Migration 62: one link per poll option, keyed "1" to "3".
  vote?: Record<string, string>;
}

export interface RenderOptions {
  appUrl: string; // e.g. https://tecmanchester-g-squad.netlify.app (no trailing slash)
  mediaBaseUrl?: string; // e.g. https://<project>.supabase.co/storage/v1/object/public/newsletter-media
  firstName?: string | null;
  links?: MemberLinks | null; // null: test or preview (links go to a "test link" page)
  test?: boolean; // adds [TEST] to the subject and a banner
  churchName?: string;
}

const PHOTO_PATH_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$/;

export function photoUrl(mediaBaseUrl: string | undefined, storagePath: string): string | null {
  if (!mediaBaseUrl || !PHOTO_PATH_RE.test(storagePath)) return null;
  const full = `${mediaBaseUrl.replace(/\/+$/, '')}/${storagePath}`;
  return safeLink(full);
}

// TEC colours (tokens.json): brand blue, lime accent, soft lime tint, ink, muted text, surface tint.
const C = { blue: '#1B4F93', lime: '#BFD000', limeSoft: '#F4F9C8', onLimeSoft: '#3D4300', ink: '#0E1E3A', muted: '#4A5B73', line: '#D9E3EF', page: '#F3F6FA' };
const FONT = "Inter, 'Segoe UI', Helvetica, Arial, sans-serif";
const HEAD = "Lexend, 'Segoe UI', Helvetica, Arial, sans-serif";
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

// Escapes text for HTML element content and attribute values.
export function esc(s: unknown): string {
  return String(s ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// Escaped text with line breaks kept (paragraph text typed by editors and Team Leads).
function paras(s: string | null | undefined): string {
  return esc(s ?? '').replace(/\r?\n/g, '<br>');
}

// "2026-11-01" -> "November 2026".
export function monthLabel(issueMonth: string): string {
  const m = Number(issueMonth.slice(5, 7)) - 1;
  return `${MONTHS[m] ?? ''} ${issueMonth.slice(0, 4)}`.trim();
}

// A gathering's date and time in London time, e.g. "Sat 14 Nov, 6:00pm".
export function whenLabel(startsAt: string): string {
  const d = new Date(startsAt);
  if (Number.isNaN(d.getTime())) return '';
  const date = new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/London', weekday: 'short', day: 'numeric', month: 'short' }).format(d);
  const time = new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/London', hour: 'numeric', minute: '2-digit', hour12: true })
    .format(d)
    .replace(/\s/g, '')
    .toLowerCase();
  return `${date}, ${time}`;
}

// "12 November" for celebrations (day and month only, never the year: R18).
function dayMonth(c: Celebration): string {
  if (!c.day || !c.month) return '';
  return `${c.day} ${MONTHS[c.month - 1] ?? ''}`;
}

// The page a personal link opens. Tokens are URL-safe already (hex), but encode anyway.
export function linkUrl(appUrl: string, token: string | null | undefined): string {
  return `${appUrl}/e/${token ? encodeURIComponent(token) : 'test'}`;
}

// What will actually be printed: excluded items left out (the editor view marks them).
export function visible(c: IssueContent): IssueContent {
  return {
    ...c,
    gatherings: (c.gatherings ?? []).filter((g) => !g.excluded),
    team_updates: (c.team_updates ?? []).filter((t) => !t.excluded),
    recognitions: (c.recognitions ?? []).filter((r) => !r.excluded),
    celebrations: c.celebrations ?? [],
    items: c.items ?? [],
    photos: c.photos ?? [],
    baptisms: c.baptisms ?? { water: 0, holy_spirit: 0 },
  };
}

export function subjectFor(c: IssueContent, test = false): string {
  const base = `The Greatness Brief · ${monthLabel(c.issue_month)}`;
  const s = c.headline ? `${base}: ${c.headline}` : base;
  // Subjects are a single line: no line breaks from the headline.
  // SECURITY REVIEW 18 (Y11): every control character (C0 and C1, including NEL), and the
  // Unicode line and paragraph separators, not just CR and LF: some mail software treats
  // those as line ends too, which would let a headline start a new header line.
  // oxlint-disable-next-line no-control-regex -- matching control characters is the point here.
  return (test ? '[TEST] ' : '') + s.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]+/g, ' ').trim().slice(0, 200);
}

// ---------- HTML ----------
// Three-tier visual hierarchy across cards so members scan easily on mobile and desktop:
//   Tier 1: One Ask (deep navy hero with lime CTA — unmistakable #1 action).
//   Tier 2: Pastor's Word (tinted editorial left-accent card), Upcoming Gatherings (date
//           blocks + outline RSVP buttons), Poll (interactive pill buttons).
//   Tier 3: Digest & Warmth — From the Teams (compact left-accented rows), Wins & Values
//           in Action (soft lime-tinted cards with ASHLIE letter badge), Celebrations
//           (compact inline lists cutting vertical scroll ~60%), Baptisms (1 or 2 stat cards).
const NAVY = '#1B4F93';
const ON_NAVY_MUTED = '#DCE7F5';
const TINT = '#EAF2FB';
const ON_LIME = '#0E1E3A';
const SERVICE_LINE = 'Sundays 10:30am · University of Salford, M6 6PU';

// Estimate reading time from visible words (~200 wpm, minimum 1 min).
function estimateReadMinutes(c: IssueContent): number {
  const text = [
    c.headline,
    c.standfirst,
    c.ask?.title,
    c.ask?.body,
    c.pastor_word,
    ...c.gatherings.map((g) => g.name),
    ...c.team_updates.map((t) => `${t.unit ?? ''} ${t.body}`),
    ...c.recognitions.map((r) => `${r.name} ${r.description}`),
    ...c.items.map((i) => `${i.title ?? ''} ${i.body}`),
  ]
    .filter(Boolean)
    .join(' ');
  const words = text.trim().split(/\s+/).filter(Boolean).length;
  return Math.max(1, Math.round(words / 200));
}

// Short scannable digest pills for "In this issue" (counts only — never duplicates card copy).
function digestSummary(c: IssueContent, layout: string[], mediaBaseUrl?: string): string[] {
  const parts: string[] = [];
  for (const k of layout) {
    if (k === 'one_ask' && c.ask?.title) parts.push('1 key ask');
    else if (k === 'pastor' && c.pastor_word) parts.push("Pastor's word");
    else if (k === 'gatherings' && c.gatherings.length > 0) parts.push(`${c.gatherings.length} ${c.gatherings.length === 1 ? 'gathering' : 'gatherings'}`);
    else if (k === 'teams' && c.team_updates.length > 0) parts.push(`${c.team_updates.length} team ${c.team_updates.length === 1 ? 'update' : 'updates'}`);
    else if (k === 'wins') {
      const count = c.items.filter((i) => i.kind === 'win').length + c.recognitions.length;
      if (count > 0) parts.push(`${count} ${count === 1 ? 'win' : 'wins'}`);
    } else if (k === 'celebrations' && c.celebrations.length > 0) parts.push(`${c.celebrations.length} ${c.celebrations.length === 1 ? 'celebration' : 'celebrations'}`);
    else if (k === 'gallery') {
      const validPhotos = (c.photos ?? []).filter((p) => photoUrl(mediaBaseUrl, p.storage_path) !== null).length;
      if (validPhotos > 0) parts.push(`${validPhotos} ${validPhotos === 1 ? 'photo' : 'photos'}`);
    } else if (k === 'poll' && c.poll?.question && c.poll.options?.length) parts.push('1 quick poll');
  }
  return parts.slice(0, 6);
}

// A card: section title with a crisp lime rule, then its inside.
function card(title: string | null, inner: string, opts: { bg?: string; border?: string; leftBar?: string } = {}): string {
  const bg = opts.bg ?? '#ffffff';
  const border = opts.border ?? C.line;
  const bar = opts.leftBar ? `border-left:4px solid ${opts.leftBar};` : '';
  const head = title
    ? `<p style="margin:0;font:700 20px/26px ${HEAD};color:${C.ink};">${esc(title)}</p>
<table role="presentation" cellpadding="0" cellspacing="0" style="margin:8px 0 16px 0;"><tr><td style="width:40px;height:3px;background:${C.lime};border-radius:2px;font-size:0;line-height:0;">&nbsp;</td></tr></table>`
    : '';
  return `<tr><td style="padding:0 24px 18px 24px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="${bg}" style="background:${bg};border:1px solid ${border};${bar}border-radius:16px;">
<tr><td style="padding:22px 24px;">${head}${inner}</td></tr></table>
</td></tr>`;
}

// A pill button. Lime on navy; navy or crisp outline elsewhere. Real text, never an image.
function button(href: string, label: string, tone: 'navy' | 'lime' | 'outline' = 'navy'): string {
  const st =
    tone === 'lime'
      ? `background:${C.lime};color:${ON_LIME};border:1px solid ${C.lime};`
      : tone === 'outline'
        ? `background:#ffffff;color:${NAVY};border:1.5px solid ${NAVY};`
        : `background:${NAVY};color:#ffffff;border:1px solid ${NAVY};`;
  return `<a href="${esc(href)}" style="display:inline-block;padding:10px 18px;border-radius:999px;${st}font:600 14px ${FONT};text-decoration:none;">${esc(label)}</a>`;
}

const eyebrow = (t: string, color: string = NAVY) =>
  `<p style="margin:0 0 8px 0;font:700 11px ${HEAD};letter-spacing:.14em;text-transform:uppercase;color:${color};">${esc(t)}</p>`;

// "2026-11-14T18:00:00Z" -> { day: "14", mon: "NOV" } in London time, for the date block.
function dateBlock(startsAt: string): { day: string; mon: string } {
  const d = new Date(startsAt);
  if (Number.isNaN(d.getTime())) return { day: '', mon: '' };
  const day = new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/London', day: 'numeric' }).format(d);
  const mon = new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/London', month: 'short' }).format(d).slice(0, 3).toUpperCase();
  return { day, mon };
}

// One card's HTML, or '' when it has nothing to show (empty sections are left out).
function cardHtml(key: string, c: IssueContent, o: RenderOptions): string {
  switch (key) {
    case 'one_ask': {
      const a = c.ask;
      if (!a?.title) return '';
      const href = safeLink(a.url);
      return card(
        null,
        `${eyebrow(CARD_TITLES.one_ask, C.lime)}<p style="margin:0;font:700 22px/28px ${HEAD};color:#ffffff;">${esc(a.title)}</p>
${a.body ? `<p style="margin:10px 0 0 0;font:400 15px/23px ${FONT};color:${ON_NAVY_MUTED};">${paras(a.body)}</p>` : ''}
${href && a.label ? `<p style="margin:18px 0 0 0;">${button(href, a.label, 'lime')}</p>` : ''}`,
        { bg: NAVY, border: NAVY },
      );
    }
    case 'pastor': {
      if (!c.pastor_word) return '';
      return card(
        null,
        `${eyebrow(CARD_TITLES.pastor)}<p style="margin:0;font:500 18px/28px ${HEAD};color:${C.ink};">${paras(c.pastor_word)}</p>
${c.pastor_name ? `<p style="margin:14px 0 0 0;font:600 13px ${FONT};color:${C.muted};">— ${esc(c.pastor_name)}</p>` : ''}`,
        { bg: TINT, border: TINT, leftBar: NAVY },
      );
    }
    case 'gatherings': {
      if (!c.gatherings.length) return '';
      const rows = c.gatherings
        .map((g, n) => {
          const rsvp = o.links ? o.links.rsvp?.[g.id] : undefined;
          const href = linkUrl(o.appUrl, o.links ? rsvp : null);
          const where = [whenLabel(g.starts_at), g.site].filter(Boolean).join(' · ');
          const d = dateBlock(g.starts_at);
          const rule = n < c.gatherings.length - 1 ? `border-bottom:1px solid ${C.line};` : '';
          return `<tr><td style="padding:14px 0;${rule}">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>
<td width="60" valign="top" style="width:60px;"><table role="presentation" cellpadding="0" cellspacing="0" bgcolor="${NAVY}" style="width:60px;background:${NAVY};border-radius:12px;"><tr><td align="center" style="padding:10px 0;">
<span style="font:700 22px/26px ${HEAD};color:#ffffff;">${esc(d.day)}</span><br><span style="font:600 10px ${FONT};letter-spacing:.14em;color:${ON_NAVY_MUTED};">${esc(d.mon)}</span>
</td></tr></table></td>
<td valign="top" style="padding-left:16px;">
${g.tag ? `<span style="font:700 11px ${HEAD};letter-spacing:.12em;text-transform:uppercase;color:${NAVY};">${esc(g.tag)}</span><br>` : ''}
<span style="font:700 17px/22px ${HEAD};color:${C.ink};">${esc(g.name)}</span><br>
<span style="font:400 14px/20px ${FONT};color:${C.muted};">${esc(where)}</span>
${o.links && !rsvp ? '' : `<p style="margin:10px 0 0 0;">${button(href, "I'll be there", 'outline')}</p>`}
</td></tr></table></td></tr>`;
        })
        .join('');
      return card(CARD_TITLES.gatherings, `<table role="presentation" width="100%" cellpadding="0" cellspacing="0">${rows}</table>`);
    }
    case 'teams': {
      if (!c.team_updates.length) return '';
      const rows = c.team_updates
        .map(
          (t, idx) => `<tr><td style="padding:${idx === 0 ? '0' : '12px'} 0 ${idx === c.team_updates.length - 1 ? '0' : '12px'} 0;${idx < c.team_updates.length - 1 ? `border-bottom:1px solid ${C.line};` : ''}">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>
<td width="4" bgcolor="${NAVY}" style="width:4px;background:${NAVY};border-radius:2px;">&nbsp;</td>
<td style="padding-left:12px;">
<p style="margin:0 0 3px 0;font:700 14px/20px ${HEAD};color:${C.ink};">${esc(t.unit ?? 'Team')}</p>
<p style="margin:0;font:400 14px/21px ${FONT};color:${C.muted};">${paras(t.body)}</p>
</td></tr></table></td></tr>`,
        )
        .join('');
      return card(CARD_TITLES.teams, `<table role="presentation" width="100%" cellpadding="0" cellspacing="0">${rows}</table>`);
    }
    case 'celebrations': {
      const groups: [Celebration['kind'], string][] = [
        ['birthday', 'Birthdays'],
        ['anniversary', 'Anniversaries'],
        ['new_member', 'Welcome to the G-Squad'],
      ];
      const inner = groups
        .map(([kind, label]) => {
          const list = c.celebrations.filter((x) => x.kind === kind);
          if (!list.length) return '';
          // Compact inline format cuts vertical scroll ~60% while keeping day-and-month only (R18).
          const names = list
            .map((x) => (kind === 'new_member' ? `<strong>${esc(x.name)}</strong>` : `<strong>${esc(x.name)}</strong> <span style="color:${C.muted};">(${esc(dayMonth(x))})</span>`))
            .join(` &nbsp;<span style="color:${C.line};">&bull;</span>&nbsp; `);
          return `<p style="margin:0 0 4px 0;font:700 12px ${HEAD};letter-spacing:.08em;text-transform:uppercase;color:${NAVY};">${esc(label)}</p>
<p style="margin:0 0 14px 0;font:400 14px/24px ${FONT};color:${C.ink};">${names}</p>`;
        })
        .join('');
      if (!inner) return '';
      return card(CARD_TITLES.celebrations, `${inner}<p style="margin:0;font:400 12px ${FONT};color:${C.muted};">Members who chose to share, by day and month.</p>`);
    }
    case 'baptisms': {
      const b = c.baptisms;
      if (!(b.water > 0 || b.holy_spirit > 0)) return '';
      const tile = (label: string, value: number, brand: boolean, width: string) =>
        `<td width="${width}" valign="top" style="padding:0 6px;"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="${brand ? NAVY : '#ffffff'}" style="background:${brand ? NAVY : '#ffffff'};border:1px solid ${brand ? NAVY : C.line};border-radius:14px;"><tr><td style="padding:16px 18px;">
<span style="font:600 12px ${FONT};color:${brand ? ON_NAVY_MUTED : C.muted};">${esc(label)}</span><br>
<span style="font:700 32px/38px ${HEAD};color:${brand ? '#ffffff' : C.ink};">${value}</span><br>
<span style="font:400 12px ${FONT};color:${brand ? ON_NAVY_MUTED : C.muted};">last month</span></td></tr></table></td>`;
      const cells =
        b.water > 0 && b.holy_spirit > 0
          ? `${tile('Water Baptism', b.water, true, '50%')}${tile('Holy Spirit Baptism', b.holy_spirit, false, '50%')}`
          : b.water > 0
            ? tile('Water Baptism', b.water, true, '100%')
            : tile('Holy Spirit Baptism', b.holy_spirit, true, '100%');
      return card(
        CARD_TITLES.baptisms,
        `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0 -6px;"><tr>${cells}</tr></table>`,
      );
    }
    case 'wins': {
      const wins = c.items.filter((i) => i.kind === 'win');
      if (!wins.length && !c.recognitions.length) return '';
      // Soft lime-tinted cards with a crisp lime left bar + circular ASHLIE badge (warmer & easier to scan).
      const band = (inner: string) =>
        `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="${C.limeSoft}" style="margin:0 0 10px 0;background:${C.limeSoft};border-left:4px solid ${C.lime};border-radius:12px;"><tr><td style="padding:14px 16px;font:400 15px/22px ${FONT};color:${C.ink};">${inner}</td></tr></table>`;
      const inner = [
        ...wins.map((w) => band(`${w.title ? `<strong style="font:700 16px ${HEAD};color:${C.ink};">${esc(w.title)}</strong><br>` : ''}${paras(w.body)}`)),
        ...c.recognitions.map((r) =>
          band(`<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>
<td width="30" valign="top" style="width:30px;padding-top:2px;"><table role="presentation" cellpadding="0" cellspacing="0" bgcolor="${C.lime}" style="width:26px;height:26px;background:${C.lime};border-radius:13px;"><tr><td align="center" style="font:700 13px/26px ${HEAD};color:${ON_LIME};">${esc(r.letter)}</td></tr></table></td>
<td valign="top" style="padding-left:10px;"><span style="font:700 11px ${HEAD};letter-spacing:.12em;text-transform:uppercase;color:${C.onLimeSoft};">${esc(r.value)} · Values in Action</span><br><strong>${esc(r.name)}</strong>: ${paras(r.description)}</td>
</tr></table>`),
        ),
      ].join('');
      return card(CARD_TITLES.wins, inner);
    }
    case 'gallery': {
      const photos = (c.photos ?? [])
        .map((p) => ({ ...p, url: photoUrl(o.mediaBaseUrl, p.storage_path) }))
        .filter((p): p is Photo & { url: string } => p.url !== null);
      if (!photos.length) return '';
      const cell = (p: Photo & { url: string }, width: string, pad: string) =>
        `<td width="${width}" valign="top" style="padding:${pad};">
<img src="${esc(p.url)}" alt="${esc(p.alt_text)}" width="${width === '100%' ? '504' : '246'}" style="display:block;width:100%;height:auto;border-radius:12px;border:1px solid ${C.line};">
${p.caption ? `<p style="margin:6px 0 0 0;font:400 12px/17px ${FONT};color:${C.muted};">${esc(p.caption)}</p>` : ''}
</td>`;
      const rows: string[] = [];
      for (let idx = 0; idx < photos.length; idx += 2) {
        const a = photos[idx];
        const b = photos[idx + 1];
        const rowPad = idx === 0 ? '0' : '12px';
        if (b) {
          rows.push(`<tr>${cell(a, '50%', `${rowPad} 6px 0 0`)}${cell(b, '50%', `${rowPad} 0 0 6px`)}</tr>`);
        } else {
          rows.push(`<tr><td colspan="2" style="padding:${rowPad} 0 0 0;">
<img src="${esc(a.url)}" alt="${esc(a.alt_text)}" width="504" style="display:block;width:100%;height:auto;border-radius:12px;border:1px solid ${C.line};">
${a.caption ? `<p style="margin:6px 0 0 0;font:400 12px/17px ${FONT};color:${C.muted};">${esc(a.caption)}</p>` : ''}
</td></tr>`);
        }
      }
      return card(CARD_TITLES.gallery, `<table role="presentation" width="100%" cellpadding="0" cellspacing="0">${rows.join('')}</table>`);
    }
    case 'poll': {
      // Migration 62: one personal link per option; the app's page confirms before counting.
      const p = c.poll;
      if (!p?.question || !p.options?.length) return '';
      const buttons = p.options
        .slice(0, 3)
        .map((opt, n) => {
          const tok = o.links ? o.links.vote?.[String(n + 1)] : null;
          if (o.links && !tok) return '';
          return `<a href="${esc(linkUrl(o.appUrl, tok))}" style="display:inline-block;margin:0 8px 8px 0;padding:10px 18px;border-radius:999px;background:#ffffff;border:1.5px solid ${NAVY};color:${NAVY};font:600 14px ${FONT};text-decoration:none;">${esc(opt)}</a>`;
        })
        .join('');
      return card(
        null,
        `${eyebrow(CARD_TITLES.poll)}<p style="margin:0 0 14px 0;font:700 19px/25px ${HEAD};color:${C.ink};">${esc(p.question)}</p>${buttons}
<p style="margin:6px 0 0 0;font:400 13px/20px ${FONT};color:${C.muted};">One tap to choose; tap another to change. Something else on your heart? Reply to this email.</p>`,
        { bg: TINT, border: TINT },
      );
    }
    default: {
      // An editors' own card ('item:<id>'): its title, its words and an optional button.
      if (!key.startsWith('item:')) return '';
      const it = c.items.find((i) => i.kind === 'notice' && itemKey(i.id) === key);
      if (!it) return '';
      const href = safeLink(it.link_url);
      return card(
        it.title ?? null,
        `<p style="margin:0;font:400 15px/23px ${FONT};color:${C.ink};">${paras(it.body)}</p>
${href && it.link_label ? `<p style="margin:16px 0 0 0;">${button(href, it.link_label, 'outline')}</p>` : ''}`,
      );
    }
  }
}

export function renderHtml(content: IssueContent, o: RenderOptions): string {
  const c = visible(content);
  const month = monthLabel(c.issue_month);
  const prof = c.church_profile;
  const church = prof?.name?.trim() || o.churchName || 'The Elevation Church Manchester';
  const serviceLine = [prof?.service_times?.trim(), prof?.address?.trim()].filter(Boolean).join(' · ') || SERVICE_LINE;
  const contactLine = [prof?.phone?.trim(), prof?.email?.trim()].filter(Boolean).join(' · ');
  const footerLinks = [
    ['Website', safeLink(prof?.website)],
    ['Instagram', safeLink(prof?.instagram)],
    ['YouTube', safeLink(prof?.youtube)],
    ['Facebook', safeLink(prof?.facebook)],
    ['X', safeLink(prof?.x)],
  ].filter((x): x is [string, string] => x[1] !== null);
  const layout = effectiveLayout(c);
  const readMins = estimateReadMinutes(c);
  const digest = digestSummary(c, layout, o.mediaBaseUrl);
  const parts: string[] = [];

  if (o.test) {
    parts.push(`<tr><td bgcolor="#FFF1CC" style="padding:12px 24px;background:#FFF1CC;color:#6E4600;font:600 13px ${FONT};">
Test email: links in it do nothing. Members have not been sent this.</td></tr>`);
  }

  // Masthead: the TEC mark on a white circle, the church, the title, month and read time.
  parts.push(`<tr><td align="center" bgcolor="${NAVY}" style="padding:30px 24px;background:${NAVY};">
<img src="${esc(o.appUrl)}/tec-mark.png" width="52" height="52" alt="The Elevation Church" style="display:block;width:52px;height:52px;border-radius:26px;background:#ffffff;padding:2px;">
<p style="margin:12px 0 0 0;font:600 11px ${HEAD};letter-spacing:.2em;text-transform:uppercase;color:#ffffff;">${esc(church)}</p>
<p style="margin:8px 0 0 0;font:700 15px ${HEAD};letter-spacing:.18em;text-transform:uppercase;color:${C.lime};">The Greatness Brief</p>
<p style="margin:6px 0 0 0;font:400 13px ${FONT};color:${ON_NAVY_MUTED};">G-Squad &middot; ${esc(month)} &middot; ${readMins} min read</p>
</td></tr>`);

  // This month at a glance: always first, with optional compact "In this issue" digest bar.
  const hello = o.firstName ? `<p style="margin:0 0 12px 0;font:400 15px ${FONT};color:${C.ink};">Hi ${esc(o.firstName)},</p>` : '';
  const digestHtml =
    digest.length > 0
      ? `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="${C.page}" style="margin:18px 0 0 0;background:${C.page};border-radius:10px;"><tr><td style="padding:10px 14px;font:600 12px/18px ${FONT};color:${C.muted};"><span style="color:${NAVY};text-transform:uppercase;letter-spacing:.08em;">In this issue:</span> &nbsp;${esc(digest.join(' · '))}</td></tr></table>`
      : '';
  parts.push(`<tr><td style="padding:28px 24px 20px 24px;">${hello}${eyebrow('This month at a glance')}
${c.headline ? `<h1 style="margin:0;font:700 28px/34px ${HEAD};color:${C.ink};">${esc(c.headline)}</h1>
<table role="presentation" cellpadding="0" cellspacing="0" style="margin:12px 0 0 0;"><tr><td style="width:48px;height:4px;background:${C.lime};border-radius:2px;font-size:0;line-height:0;">&nbsp;</td></tr></table>` : ''}
${c.standfirst ? `<p style="margin:14px 0 0 0;font:400 15px/23px ${FONT};color:${C.muted};">${esc(c.standfirst)}</p>` : ''}
${digestHtml}
</td></tr>`);

  // The cards, in the editors' order.
  for (const key of layout) parts.push(cardHtml(key, c, o));

  // Reactions: one tap, with a word beside each emoji (the only emoji in the email).
  const react = REACTIONS.map((r) => {
    const tok = o.links ? o.links.react?.[r.key] : null;
    if (o.links && !tok) return '';
    return `<a href="${esc(linkUrl(o.appUrl, tok))}" style="display:inline-block;margin:4px;padding:9px 14px;border-radius:999px;border:1px solid ${C.line};background:#ffffff;font:600 13px ${FONT};color:${C.ink};text-decoration:none;">${r.emoji} ${esc(r.label)}</a>`;
  }).join('');
  parts.push(`<tr><td style="padding:4px 24px 26px 24px;"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="${C.page}" style="background:${C.page};border:1px solid ${C.line};border-radius:16px;"><tr><td align="center" style="padding:20px 16px;">
<p style="margin:0 0 4px 0;font:700 16px ${HEAD};color:${C.ink};">How did this issue land with you?</p>
<p style="margin:0 0 10px 0;font:400 13px ${FONT};color:${C.muted};">One tap, no sign-in needed. Or reply to this email.</p>${react}</td></tr></table></td></tr>`);

  // Footer: navy, church details (service times, address, contact, socials), why they get it, and unsubscribe.
  const unsub = linkUrl(o.appUrl, o.links ? o.links.unsubscribe : null);
  const socialsHtml =
    footerLinks.length > 0
      ? `<p style="margin:0 0 12px 0;font:600 12px/18px ${FONT};">${footerLinks
          .map(([label, href]) => `<a href="${esc(href)}" style="color:${C.lime};text-decoration:none;">${esc(label)}</a>`)
          .join(` &nbsp;<span style="color:${ON_NAVY_MUTED};">&middot;</span>&nbsp; `)}</p>`
      : '';
  parts.push(`<tr><td align="center" bgcolor="${NAVY}" style="padding:28px 24px;background:${NAVY};font:400 13px/20px ${FONT};color:${ON_NAVY_MUTED};">
<p style="margin:0 0 6px 0;font:700 12px ${HEAD};letter-spacing:.18em;text-transform:uppercase;color:#ffffff;">${esc(church)}</p>
<p style="margin:0 0 ${contactLine ? '4px' : '12px'} 0;">${esc(serviceLine)}</p>
${contactLine ? `<p style="margin:0 0 12px 0;font-size:12px;">${esc(contactLine)}</p>` : ''}
${socialsHtml}
<p style="margin:0;font-size:12px;">You receive The Greatness Brief as a member of the G-Squad. Celebrations appear only for members who chose to share them.<br>
<a href="${esc(unsub)}" style="color:${ON_NAVY_MUTED};">Stop receiving The Greatness Brief</a></p>
</td></tr>`);

  // Preview text: hidden in the email, padded with invisible joiners so inbox snippets stay clean.
  const prePad = '&#847; &zwnj; &nbsp; '.repeat(14);
  const pre = c.preheader
    ? `<div style="display:none;max-height:0;overflow:hidden;mso-hide:all;font-size:1px;line-height:1px;color:${C.page};">${esc(c.preheader)} ${prePad}</div>`
    : '';

  return `<!doctype html>
<html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="color-scheme" content="light"><title>${esc(subjectFor(c, o.test))}</title></head>
<body style="margin:0;padding:0;background:${C.page};">${pre}
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="${C.page}" style="background:${C.page};"><tr><td align="center" style="padding:24px 12px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="#ffffff" style="max-width:600px;background:#ffffff;border-radius:20px;overflow:hidden;">
${parts.filter(Boolean).join('\n')}
</table></td></tr></table></body></html>`;
}

// ---------- Plain text (for email programs that prefer it, and for accessibility) ----------
function cardText(key: string, c: IssueContent, o: RenderOptions): string[] {
  const out: string[] = [];
  switch (key) {
    case 'one_ask': {
      const a = c.ask;
      if (!a?.title) break;
      out.push('', CARD_TITLES.one_ask.toUpperCase(), a.title);
      if (a.body) out.push(a.body);
      const href = safeLink(a.url);
      if (href && a.label) out.push(`${a.label}: ${href}`);
      break;
    }
    case 'pastor':
      if (c.pastor_word) out.push('', 'A WORD FROM PASTOR', c.pastor_word, c.pastor_name ?? '');
      break;
    case 'gatherings':
      if (!c.gatherings.length) break;
      out.push('', 'UPCOMING GATHERINGS');
      for (const g of c.gatherings) {
        const tok = o.links ? o.links.rsvp?.[g.id] : null;
        out.push(`- ${g.name}, ${whenLabel(g.starts_at)}${g.site ? `, ${g.site}` : ''}`);
        if (!o.links || tok) out.push(`  I'll be there: ${linkUrl(o.appUrl, tok)}`);
      }
      break;
    case 'teams':
      if (!c.team_updates.length) break;
      out.push('', 'FROM THE TEAMS');
      for (const t of c.team_updates) out.push(`${t.unit ?? 'Team'}: ${t.body}`);
      break;
    case 'celebrations':
      if (!c.celebrations.length) break;
      out.push('', 'CELEBRATIONS');
      for (const x of c.celebrations) out.push(`- ${x.name}${x.kind === 'new_member' ? ' (new to the G-Squad)' : `, ${dayMonth(x)}${x.kind === 'anniversary' ? ' (anniversary)' : ''}`}`);
      break;
    case 'baptisms':
      if (c.baptisms.water > 0 || c.baptisms.holy_spirit > 0) out.push('', 'GROWING TOGETHER', `Last month: Water Baptism ${c.baptisms.water}, Holy Spirit Baptism ${c.baptisms.holy_spirit}.`);
      break;
    case 'wins': {
      const wins = c.items.filter((i) => i.kind === 'win');
      if (!wins.length && !c.recognitions.length) break;
      out.push('', 'WINS AND TESTIMONIES');
      for (const w of wins) out.push(`- ${w.title ? `${w.title}: ` : ''}${w.body}`);
      for (const r of c.recognitions) out.push(`- ${r.name} (${r.value}): ${r.description}`);
      break;
    }
    case 'gallery': {
      const photos = c.photos ?? [];
      if (!photos.length) break;
      out.push('', CARD_TITLES.gallery.toUpperCase());
      for (const p of photos) {
        const line = p.caption ? `${p.caption} (${p.alt_text})` : p.alt_text;
        out.push(`- [Photo] ${line}`);
      }
      break;
    }
    case 'poll': {
      const p = c.poll;
      if (!p?.question || !p.options?.length) break;
      out.push('', CARD_TITLES.poll.toUpperCase(), p.question);
      p.options.slice(0, 3).forEach((opt, n) => {
        const tok = o.links ? o.links.vote?.[String(n + 1)] : null;
        if (!o.links || tok) out.push(`- ${opt}: ${linkUrl(o.appUrl, tok)}`);
      });
      break;
    }
    default: {
      const it = c.items.find((i) => i.kind === 'notice' && itemKey(i.id) === key);
      if (!it) break;
      out.push('', (it.title ?? 'Notice').toUpperCase(), it.body);
      const href = safeLink(it.link_url);
      if (href && it.link_label) out.push(`${it.link_label}: ${href}`);
    }
  }
  return out;
}

export function renderText(content: IssueContent, o: RenderOptions): string {
  const c = visible(content);
  const out: string[] = [];
  if (o.test) out.push('TEST EMAIL: links in it do nothing.', '');
  out.push(`THE GREATNESS BRIEF · ${monthLabel(c.issue_month)}`, '');
  if (o.firstName) out.push(`Hi ${o.firstName},`, '');
  if (c.headline) out.push(c.headline);
  if (c.standfirst) out.push(c.standfirst);
  for (const key of effectiveLayout(c)) out.push(...cardText(key, c, o));
  const prof = c.church_profile;
  const serviceLine = [prof?.service_times?.trim(), prof?.address?.trim()].filter(Boolean).join(' · ') || SERVICE_LINE;
  const contactLine = [prof?.phone?.trim(), prof?.email?.trim(), safeLink(prof?.website)].filter(Boolean).join(' · ');
  out.push('', serviceLine);
  if (contactLine) out.push(contactLine);
  out.push('', `Stop receiving The Greatness Brief: ${linkUrl(o.appUrl, o.links ? o.links.unsubscribe : null)}`);
  return out.join('\n');
}

// ---------- Sending helpers ----------

// Resend accepts at most 100 emails per batch call.
export const BATCH_MAX = 100;

// A key that is the same if the same batch is sent again (after a failure part-way), so the
// email service sends it only once. Recipients come back in a stable order (by person id).
// SECURITY REVIEW 18 (Y03): the key was the first recipient and the batch size only, so two
// different batches (someone subscribing or leaving in between) shared a key; the email service
// then refused the second one as a repeat (409) and those members never got the issue. The key
// is now a SHA-256 of every recipient in the batch, in any order.
export async function batchKey(issueId: string, recipientIds: string[]): Promise<string> {
  const data = new TextEncoder().encode([...recipientIds].sort().join('\n'));
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', data));
  const hex = Array.from(hash, (b) => b.toString(16).padStart(2, '0')).join('');
  return `gsquad-${issueId}-${hex}`;
}

// readLimited and validFrom live in ./http.ts (plain request helpers shared by every Edge
// Function, with no Unicode escapes, so a function can be deployed without this whole file);
// re-exported here so existing imports keep working unchanged.
export { readLimited, validFrom } from './http.ts';

// The one-click unsubscribe headers (RFC 8058) for a member's email.
export function unsubscribeHeaders(functionsUrl: string, token: string): Record<string, string> {
  return {
    'List-Unsubscribe': `<${functionsUrl}/email-link?t=${encodeURIComponent(token)}>`,
    'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click',
  };
}

// Email link tokens: 32 to 256 URL-safe characters (as public.redeem_email_link checks).
export function isToken(t: unknown): t is string {
  return typeof t === 'string' && t.length >= 32 && t.length <= 256 && /^[A-Za-z0-9_-]+$/.test(t);
}
