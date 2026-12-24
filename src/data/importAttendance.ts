// -------------------------------------------------------------------------------------
// Bulk upload of past service attendance: turns a spreadsheet into the rows that
// import_service_attendance expects, and lists every problem by spreadsheet row first.
//
// This file only reads and validates in the browser. The database still enforces its
// own constraints (future dates refused, 7-day window, section check constraints, RLS).
// Only the Operations Lead and G-Squad Coordinator may call the import RPC.
//
// One spreadsheet row = one (service_date, section) pair. For each section, only its
// own figures are relevant; unused columns are silently set to null.
// -------------------------------------------------------------------------------------

import type { Cell } from './importMembers';
import { parseDate } from './importMembers';

export const MAX_ATTENDANCE_ROWS = 2000; // generous: 10 years × 52 weeks × 6 sections ≈ 3,120

// ---------------------------------------------------------------------------
// Spreadsheet columns (order is the template order; aliases normalise variants)
// ---------------------------------------------------------------------------

export const ATTENDANCE_COLUMNS = [
  { key: 'service_date',       header: 'Service Date',      required: true },
  { key: 'section',            header: 'Section',           required: true },
  { key: 'males',              header: 'Males',             aliases: ['men', 'boys', 'male guests', 'male converts'] },
  { key: 'females',            header: 'Females',           aliases: ['women', 'girls', 'female guests', 'female converts'] },
  { key: 'infants',            header: 'Infants' },
  { key: 'cars',               header: 'Cars' },
  { key: 'male_teachers',      header: 'Male Teachers',     aliases: ['male teachers'] },
  { key: 'female_teachers',    header: 'Female Teachers',   aliases: ['female teachers'] },
  { key: 'youtube_viewers',    header: 'YouTube Viewers',   aliases: ['youtube'] },
  { key: 'instagram_viewers',  header: 'Instagram Viewers', aliases: ['instagram'] },
  { key: 'other_channel',      header: 'Other Channel' },
  { key: 'other_viewers',      header: 'Other Viewers' },
] as const;

export type AttendanceColumnKey = (typeof ATTENDANCE_COLUMNS)[number]['key'];

// A section enum value mapped from the display name or its alias.
const SECTION_MAP: Record<string, string> = {
  service_experience: 'service_experience',
  'service experience': 'service_experience',
  se: 'service_experience',
  junior_church: 'junior_church',
  'junior church': 'junior_church',
  jc: 'junior_church',
  teenz_nation: 'teenz_nation',
  'teenz nation': 'teenz_nation',
  teenz: 'teenz_nation',
  tn: 'teenz_nation',
  communications: 'communications',
  comms: 'communications',
  assimilation: 'assimilation',
  new_believers: 'new_believers',
  'new believers': 'new_believers',
  nb: 'new_believers',
};

// Which numeric columns each section must have (non-null in the database).
const SECTION_REQUIRED: Record<string, AttendanceColumnKey[]> = {
  service_experience: ['males', 'females', 'infants', 'cars'],
  junior_church:      ['males', 'females', 'male_teachers', 'female_teachers'],
  teenz_nation:       ['males', 'females', 'male_teachers', 'female_teachers'],
  communications:     [],   // all three channels are optional; other_channel/other_viewers pair-checked
  assimilation:       ['males', 'females'],
  new_believers:      ['males', 'females'],
};

// Which numeric columns MUST be null (the database check rejects any non-null value here).
const SECTION_FORBIDDEN: Record<string, AttendanceColumnKey[]> = {
  service_experience: ['male_teachers', 'female_teachers', 'youtube_viewers', 'instagram_viewers', 'other_viewers'],
  junior_church:      ['infants', 'cars', 'youtube_viewers', 'instagram_viewers', 'other_viewers'],
  teenz_nation:       ['infants', 'cars', 'youtube_viewers', 'instagram_viewers', 'other_viewers'],
  communications:     ['males', 'females', 'infants', 'cars', 'male_teachers', 'female_teachers'],
  assimilation:       ['infants', 'cars', 'male_teachers', 'female_teachers', 'youtube_viewers', 'instagram_viewers', 'other_viewers'],
  new_believers:      ['infants', 'cars', 'male_teachers', 'female_teachers', 'youtube_viewers', 'instagram_viewers', 'other_viewers'],
};

const VALID_SECTIONS = new Set(Object.keys(SECTION_REQUIRED));

// ---------------------------------------------------------------------------
// A validated row ready for the RPC
// ---------------------------------------------------------------------------

export interface AttendanceImportRow {
  service_date: string;
  section: string;
  males: number | null;
  females: number | null;
  infants: number | null;
  cars: number | null;
  male_teachers: number | null;
  female_teachers: number | null;
  youtube_viewers: number | null;
  instagram_viewers: number | null;
  other_channel: string | null;
  other_viewers: number | null;
}

export interface AttendanceProblem {
  row: number;
  messages: string[];
}

// ---------------------------------------------------------------------------
// Heading mapping (reuses the same normalise pattern as importMembers)
// ---------------------------------------------------------------------------

const norm = (s: string) => s.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();

export function mapAttendanceHeadings(headings: Cell[]): {
  index: Partial<Record<AttendanceColumnKey, number>>;
  missing: string[];
} {
  const index: Partial<Record<AttendanceColumnKey, number>> = {};
  headings.forEach((h, i) => {
    const text = norm(String(h ?? ''));
    if (!text) return;
    const col = ATTENDANCE_COLUMNS.find(
      (c) => norm(c.header) === text || ('aliases' in c && (c.aliases as readonly string[]).some((a) => norm(a) === text)),
    );
    if (col && index[col.key] === undefined) index[col.key] = i;
  });
  const missing = ATTENDANCE_COLUMNS.filter(
    (c) => 'required' in c && c.required && index[c.key] === undefined,
  ).map((c) => c.header);
  return { index, missing };
}

// ---------------------------------------------------------------------------
// Row builder
// ---------------------------------------------------------------------------

function cellText(v: Cell): string {
  if (v == null) return '';
  if (v instanceof Date) return '';
  return String(v).trim();
}

function parseNonNegInt(v: Cell, label: string, msgs: string[]): number | null {
  const s = cellText(v);
  if (!s) return null;
  const n = Number(s);
  if (!Number.isInteger(n) || n < 0 || n > 100000) {
    msgs.push(`${label} must be a whole number from 0 to 100,000 (got "${s}")`);
    return null;
  }
  return n;
}

// `sections` is the church's own list of section names. A file may use those or the names in
// SECTION_MAP, so a file made before a section was renamed still imports.
export function buildAttendanceImport(rows: Cell[][], sections: { section: string; name: string }[] = []): {
  rows: AttendanceImportRow[];
  problems: AttendanceProblem[];
  headingProblem: string | null;
} {
  const out: AttendanceImportRow[] = [];
  const problems: AttendanceProblem[] = [];
  if (rows.length === 0) return { rows: out, problems, headingProblem: 'The file is empty.' };

  const { index, missing } = mapAttendanceHeadings(rows[0]);
  if (missing.length)
    return {
      rows: out,
      problems,
      headingProblem: `Missing column${missing.length > 1 ? 's' : ''}: ${missing.join(', ')}.`,
    };

  const dataRows = rows
    .slice(1)
    .map((cells, i) => ({ cells, row: i + 2 }))
    .filter(({ cells }) => cells.some((c) => cellText(c) !== ''));

  if (dataRows.length > MAX_ATTENDANCE_ROWS)
    return {
      rows: out,
      problems,
      headingProblem: `The file has ${dataRows.length} rows; upload at most ${MAX_ATTENDANCE_ROWS} at a time.`,
    };

  // The church's names, compared without case or punctuation ("Junior Church – Seeds" matches).
  const ownNames = new Map(sections.map((s) => [norm(s.name), s.section]));
  const validNames = sections.length
    ? sections.map((s) => s.name).join(', ')
    : 'Service Experience, Junior Church, Teenz Nation, Communications, Assimilation, New Believers';

  // Check for duplicate (date, section) pairs within the spreadsheet.
  const seen = new Set<string>();

  for (const { cells, row } of dataRows) {
    const get = (k: AttendanceColumnKey): Cell =>
      index[k] === undefined ? null : cells[index[k]!];

    const msgs: string[] = [];

    // Date.
    const rawDate = get('service_date');
    const dateVal = parseDate(rawDate);
    let serviceDate = '';
    if (dateVal === null || dateVal === '') {
      msgs.push('Service Date is missing');
    } else if (dateVal === 'invalid') {
      msgs.push(`Service Date "${cellText(rawDate)}" is not a date (use DD/MM/YYYY)`);
    } else {
      if (dateVal < '2020-01-01') msgs.push('Service Date is before 2020 (the earliest allowed)');
      else serviceDate = dateVal;
    }

    // Section.
    const rawSection = cellText(get('section')).toLowerCase();
    // SECURITY REVIEW 104 G3: own keys only, so a cell saying "constructor" is just a wrong name.
    const section = (Object.hasOwn(SECTION_MAP, rawSection) ? SECTION_MAP[rawSection] : undefined) ?? ownNames.get(norm(rawSection)) ?? '';
    if (!rawSection) msgs.push('Section is missing');
    else if (!section) msgs.push(`"${cellText(get('section'))}" is not a valid section (use: ${validNames})`);
    else if (!VALID_SECTIONS.has(section)) msgs.push(`Unknown section "${section}"`);

    // Duplicate check.
    const key = `${serviceDate}|${section}`;
    if (serviceDate && section) {
      if (seen.has(key)) msgs.push(`Duplicate: row already has (${serviceDate}, ${section.replace(/_/g, ' ')})`);
      else seen.add(key);
    }

    // Numeric columns per section.
    const numCols: AttendanceColumnKey[] = [
      'males', 'females', 'infants', 'cars',
      'male_teachers', 'female_teachers',
      'youtube_viewers', 'instagram_viewers', 'other_viewers',
    ];
    const nums: Partial<Record<AttendanceColumnKey, number | null>> = {};
    for (const k of numCols) {
      nums[k] = parseNonNegInt(get(k), ATTENDANCE_COLUMNS.find((c) => c.key === k)!.header, msgs);
    }

    const otherChannel = cellText(get('other_channel')) || null;
    if (otherChannel && otherChannel.length > 60)
      msgs.push('Other Channel name is longer than 60 characters');

    if (section) {
      // Required columns must have a value.
      for (const k of SECTION_REQUIRED[section]) {
        if (nums[k] === null && !msgs.some((m) => m.includes(ATTENDANCE_COLUMNS.find((c) => c.key === k)!.header))) {
          msgs.push(`${ATTENDANCE_COLUMNS.find((c) => c.key === k)!.header} is required for ${section.replace(/_/g, ' ')}`);
        }
      }
      // For communications, other_channel and other_viewers must be paired.
      if (section === 'communications') {
        const hasChannel = !!otherChannel;
        const hasViewers = nums.other_viewers !== null;
        if (hasChannel && !hasViewers) msgs.push('Other Viewers is required when Other Channel is given');
        if (!hasChannel && hasViewers) msgs.push('Other Channel name is required when Other Viewers is given');
      }
    }

    if (msgs.length) {
      problems.push({ row, messages: msgs });
      continue;
    }

    // Build the final row: forbidden columns are set to null.
    const forbidden = section ? new Set(SECTION_FORBIDDEN[section]) : new Set<string>();
    const setNum = (k: AttendanceColumnKey) =>
      (section && SECTION_REQUIRED[section].includes(k as never)) ? (nums[k] ?? null) :
      forbidden.has(k) ? null :
      nums[k] ?? null;

    out.push({
      service_date: serviceDate,
      section,
      males:             setNum('males'),
      females:           setNum('females'),
      infants:           setNum('infants'),
      cars:              setNum('cars'),
      male_teachers:     setNum('male_teachers'),
      female_teachers:   setNum('female_teachers'),
      youtube_viewers:   forbidden.has('youtube_viewers') ? null : (nums.youtube_viewers ?? null),
      instagram_viewers: forbidden.has('instagram_viewers') ? null : (nums.instagram_viewers ?? null),
      other_channel:     (section === 'communications') ? otherChannel : null,
      other_viewers:     setNum('other_viewers'),
    });
  }

  return { rows: out, problems, headingProblem: null };
}

// A CSV template: headings row only (no example data, so nothing fictional is uploaded).
export function attendanceTemplateCsv(): string {
  return ATTENDANCE_COLUMNS.map((c) => c.header).join(',') + '\r\n';
}

// Summary description of an array of rows for a preview.
export function summariseRows(rows: AttendanceImportRow[]): {
  dates: number;
  sections: number;
  earliest: string | null;
  latest: string | null;
} {
  const dates = new Set(rows.map((r) => r.service_date));
  const sections = new Set(rows.map((r) => r.section));
  const sorted = [...dates].sort();
  return {
    dates: dates.size,
    sections: sections.size,
    earliest: sorted[0] ?? null,
    latest: sorted[sorted.length - 1] ?? null,
  };
}
