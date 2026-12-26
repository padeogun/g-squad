// -------------------------------------------------------------------------------------
// Leader resources (migration 63, Paul 7 Dec 2026): the library of tools and resources for
// leaders. Two shelves: Grow (developing themselves and their teams) and Team toolkit
// (documents, SOPs and templates for team tasks). Each resource has numbered versions; SOP
// versions are approved by the Leadership, recorded by the Operations Lead or Resident Pastor.
//
// Access lives in the database (RLS on resources, resource_versions and the private
// "leader-resources" storage bucket). The helpers here only decide what to OFFER on screen;
// the database refuses anything a leader may not do, and its message is shown.
// -------------------------------------------------------------------------------------
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { fileLeftCheck } from '../lib/saveBanner';
import type { Database } from '../lib/database.types';
import { hasRole, type Me } from '../auth/useMe';

export type ResourceShelf = Database['public']['Enums']['resource_shelf'];
export type ResourceKind = Database['public']['Enums']['resource_kind'];
export type VersionStatus = Database['public']['Enums']['resource_version_status'];
export type LibraryRow = Database['public']['Views']['resource_library']['Row'];
export type ResourceRow = Database['public']['Tables']['resources']['Row'];
export type VersionRow = Database['public']['Tables']['resource_versions']['Row'];
export type CategoryRow = Database['public']['Tables']['resource_categories']['Row'];

// The private bucket (migration 63). Never public: files open through short-lived signed links.
export const RESOURCE_BUCKET = 'leader-resources';
// The bucket's own limit; checked here first so a leader hears it before the upload starts.
export const MAX_FILE_BYTES = 20 * 1024 * 1024;

export const SHELF_LABELS: Record<ResourceShelf, string> = { grow: 'Grow', toolkit: 'Team toolkit' };

export const KIND_LABELS: Record<ResourceKind, string> = {
  guide: 'Guide',
  sop: 'SOP',
  template: 'Template',
  document: 'Document',
  video: 'Video',
  course: 'Course',
  book: 'Book',
  article: 'Article',
  tool: 'Tool',
};

// Which kinds sit on which shelf: the same rule as app.resource_kind_fits in the database.
export const SHELF_KINDS: Record<ResourceShelf, ResourceKind[]> = {
  grow: ['book', 'course', 'video', 'article', 'guide', 'tool'],
  toolkit: ['sop', 'template', 'document', 'guide', 'tool'],
};

// Places in the app where a resource can also be shown (decision 7). Kept in step with
// app.resource_places_ok in the migration; each page that shows them names its place.
export const RESOURCE_PLACES = {
  one_to_ones: 'One-to-one form',
  sunday_operations: 'Sunday Operations',
  rota: 'Rota',
  check_in: 'Sunday check-in',
  projects: 'Project and event pages',
  newsletter: 'Greatness Brief editor',
} as const;
export type ResourcePlace = keyof typeof RESOURCE_PLACES;

export const STATUS_LABELS: Record<VersionStatus, string> = {
  draft: 'Draft',
  submitted: 'Waiting for the Leadership',
  published: 'Published',
  returned: 'Sent back',
};

// File types the bucket accepts (no HTML or SVG, which a browser could run).
export const FILE_TYPES: Record<string, string> = {
  pdf: 'application/pdf',
  doc: 'application/msword',
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  xls: 'application/vnd.ms-excel',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  ppt: 'application/vnd.ms-powerpoint',
  pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  png: 'image/png',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
};
export const FILE_ACCEPT = Object.keys(FILE_TYPES).map((e) => `.${e}`).join(',');

// ---------- Pure helpers (tested in resources.test.ts) ---------------------------------

// The same rule as app.resource_link_ok: https, printable ASCII without quotes, spaces, angle
// brackets, backslash or backquote, at most 2000 characters, and no "@" before the host ends
// (https://tec.org@other.example/ really goes to other.example).
export function linkProblem(raw: string): string | null {
  const s = raw.trim();
  if (!s) return 'Add the link.';
  if (s.length > 2000) return 'That link is too long.';
  if (!/^https:\/\//i.test(s)) return 'Use a link that starts with https://';
  if (!/^https:\/\/[\x21\x23-\x26\x28-\x3b\x3d\x3f-\x5b\x5d-\x5f\x61-\x7e]+$/.test(s))
    return 'That link has spaces or characters a link cannot have. Copy it again from the address bar.';
  if (!/^https:\/\/[^/?#@]+([/?#]|$)/.test(s)) return 'That link hides its real website behind an @. Use the plain link.';
  return null;
}

// The site a link goes to, shown beside it so a leader knows where it opens.
export function linkHost(url: string | null | undefined): string {
  if (!url) return '';
  try {
    return new URL(url).hostname.replace(/^www\./, '');
  } catch {
    return '';
  }
}

// The extension of a file name, lower case, if the bucket accepts it.
export function fileExtension(name: string): string | null {
  const m = /\.([A-Za-z0-9]{1,5})$/.exec(name);
  const ext = m ? m[1].toLowerCase() : '';
  return ext in FILE_TYPES ? ext : null;
}

// Why a file cannot be uploaded, or null. The bucket checks the size and type again.
export function fileProblem(file: { name: string; size: number }): string | null {
  if (!fileExtension(file.name)) return 'Upload a PDF, Word, Excel or PowerPoint file, or a PNG or JPEG image.';
  if (file.size <= 0) return 'That file is empty.';
  if (file.size > MAX_FILE_BYTES) return 'That file is over 20 MB. Put it on SharePoint and add the link instead.';
  return null;
}

// Where an upload goes: <church>/<resource>/<random>.<ext>. The name is made up here, never the
// uploader's own file name (that is kept as words on the version), so a path cannot be steered.
export function storagePath(churchId: string, resourceId: string, fileName: string, random: string): string {
  const ext = fileExtension(fileName);
  if (!ext) throw new Error('Unsupported file type');
  return `${churchId}/${resourceId}/${random}.${ext}`;
}

// The file name shown and used for downloads: no folders, no control characters, 150 at most.
export function cleanFileName(name: string): string {
  const base = name.split(/[/\\]/).pop() ?? 'file';
  // oxlint-disable-next-line no-control-regex -- removing control characters on purpose.
  const clean = base.replace(/[\u0000-\u001f\u007f\u00a0\u200b-\u200f\u2028\u2029\u202a-\u202e\u2060\ufeff]/g, '').trim();
  return (clean || 'file').slice(0, 150);
}

// Is a published resource due for review today? (review_due_on from the view, ISO date.)
export function isReviewDue(dueOn: string | null | undefined, todayIso: string): boolean {
  return !!dueOn && dueOn <= todayIso;
}

// Megabytes, for the file line.
export function fileSizeLabel(bytes: number | null | undefined): string {
  if (!bytes) return '';
  return bytes < 1024 * 1024 ? `${Math.max(1, Math.round(bytes / 1024))} KB` : `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

// Who looks after a resource (decisions 1 and 4), as the screens offer it. Mirrors
// app.can_edit_resource_row; the database is the one that decides.
//   SOPs (Paul, 7 Dec 2026): written by Purpose Heads (their purpose or its teams, or the whole
//   church for an SOP they added) and maintained by the G-Squad Coordinator.
//   Everything else: Coordinator and Operations Lead anywhere, Purpose Head for their purpose
//   and its teams, Team Lead for their own team.
export function canEditResource(
  me: Me | null | undefined,
  r: { kind: ResourceKind; purpose_id: string | null; unit_id: string | null; owner_user_id?: string | null },
  unitPurpose: (unitId: string) => string | null,
): boolean {
  if (!me) return false;
  if (r.kind === 'sop') {
    if (hasRole(me, 'gsquad_coordinator')) return true;
    const heads = me.roles.filter((x) => x.role === 'purpose_head').map((x) => x.purpose_id);
    if (r.unit_id) return heads.includes(unitPurpose(r.unit_id));
    if (r.purpose_id) return heads.includes(r.purpose_id);
    return heads.length > 0 && r.owner_user_id === me.id;
  }
  return canEditScope(me, r, unitPurpose);
}

// Who looks after a resource of this scope that is not an SOP (decision 1).
export function canEditScope(
  me: Me | null | undefined,
  scope: { purpose_id: string | null; unit_id: string | null },
  unitPurpose: (unitId: string) => string | null,
): boolean {
  if (!me) return false;
  if (hasRole(me, 'gsquad_coordinator', 'operations_lead')) return true;
  if (scope.unit_id) {
    const purpose = unitPurpose(scope.unit_id);
    return me.roles.some(
      (r) => (r.role === 'unit_lead' && r.unit_id === scope.unit_id) || (r.role === 'purpose_head' && !!purpose && r.purpose_id === purpose),
    );
  }
  if (scope.purpose_id) return me.roles.some((r) => r.role === 'purpose_head' && r.purpose_id === scope.purpose_id);
  return false;
}

// The scopes this leader may add resources of this kind to: 'church', a purpose, or a team.
// For SOPs, a Purpose Head may add one for the whole church (they then look after it).
export function editableScopes(
  me: Me | null | undefined,
  units: { id: string; purpose_id: string | null; is_active: boolean; is_leadership: boolean }[],
  kind: ResourceKind | null = null,
): { church: boolean; purposeIds: string[]; unitIds: string[] } {
  if (!me) return { church: false, purposeIds: [], unitIds: [] };
  if (kind === 'sop') {
    const coord = hasRole(me, 'gsquad_coordinator');
    const heads = me.roles.filter((r) => r.role === 'purpose_head' && r.purpose_id).map((r) => r.purpose_id!);
    const serving = units.filter((u) => u.is_active && !u.is_leadership && u.purpose_id);
    return {
      church: coord || heads.length > 0,
      purposeIds: coord ? [...new Set(serving.map((u) => u.purpose_id!))] : heads,
      unitIds: serving.filter((u) => coord || heads.includes(u.purpose_id!)).map((u) => u.id),
    };
  }
  const all = hasRole(me, 'gsquad_coordinator', 'operations_lead');
  const myPurposes = me.roles.filter((r) => r.role === 'purpose_head' && r.purpose_id).map((r) => r.purpose_id!);
  const serving = units.filter((u) => u.is_active && !u.is_leadership);
  const unitIds = serving
    .filter((u) => all || (u.purpose_id && myPurposes.includes(u.purpose_id)) || me.roles.some((r) => r.role === 'unit_lead' && r.unit_id === u.id))
    .map((u) => u.id);
  const purposeIds = all ? [...new Set(serving.map((u) => u.purpose_id).filter((p): p is string => !!p))] : myPurposes;
  return { church: all, purposeIds, unitIds };
}

// The G-Squad Coordinator records the Leadership's acceptance of an SOP ("added to file"); the
// Resident Pastor or Operations Lead may instead (needed when the Coordinator changed it).
export const isResourceApprover = (me: Me | null | undefined) => hasRole(me, 'gsquad_coordinator', 'operations_lead', 'resident_pastor');

// ---------- Queries ---------------------------------------------------------------------

// Every resource this leader may see, with its latest published version (RLS decides which).
export const useResourceLibrary = () =>
  useQuery({
    queryKey: ['resources', 'library'],
    queryFn: async () => {
      const { data, error } = await supabase.from('resource_library').select('*').order('title');
      if (error) throw error;
      return (data ?? []) as LibraryRow[];
    },
  });

export const useResourceCategories = () =>
  useQuery({
    queryKey: ['resources', 'categories'],
    queryFn: async () => {
      const { data, error } = await supabase.from('resource_categories').select('*').order('position').order('name');
      if (error) throw error;
      return (data ?? []) as CategoryRow[];
    },
  });

// One resource and all the versions this leader may see (editors: all; readers: published).
export const useResource = (id: string | undefined) =>
  useQuery({
    queryKey: ['resources', 'one', id],
    enabled: !!id,
    queryFn: async () => {
      const r = await supabase.from('resources').select('*').eq('id', id!).maybeSingle();
      if (r.error) throw r.error;
      if (!r.data) return null;
      const v = await supabase.from('resource_versions').select('*').eq('resource_id', id!).order('version_no', { ascending: false });
      if (v.error) throw v.error;
      return { resource: r.data as ResourceRow, versions: (v.data ?? []) as VersionRow[] };
    },
  });

// SOP versions waiting for the Leadership (shown to the Operations Lead and Resident Pastor).
export const useWaitingForLeadership = (enabled: boolean) =>
  useQuery({
    queryKey: ['resources', 'waiting'],
    enabled,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('resource_versions')
        .select('id, resource_id, version_no, change_note, submitted_at, resources(title, kind, prepared_by)')
        .eq('status', 'submitted')
        .order('submitted_at');
      if (error) throw error;
      return data ?? [];
    },
  });

// Published resources for one place in the app (decision 7), optionally an event's type.
export const useResourcesHere = (place: ResourcePlace, projectTypeId?: string | null) =>
  useQuery({
    queryKey: ['resources', 'here', place, projectTypeId ?? null],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('resource_library')
        .select('id, title, kind, link_url, file_path, file_name, project_type_id, review_due_on, version_no')
        .contains('places', [place])
        .eq('is_retired', false)
        .not('version_id', 'is', null)
        .order('title');
      if (error) throw error;
      // Typed to one event type: shown only on events of that type.
      return (data ?? []).filter((r) => !r.project_type_id || r.project_type_id === projectTypeId);
    },
  });

// ---------- Changes ---------------------------------------------------------------------

function useInvalidate() {
  const qc = useQueryClient();
  return () => qc.invalidateQueries({ queryKey: ['resources'] });
}

export interface ResourceInput {
  shelf: ResourceShelf;
  kind: ResourceKind;
  title: string;
  summary: string | null;
  category_id: string;
  purpose_id: string | null;
  unit_id: string | null;
  prepared_by: string | null;
  review_every_months: number | null;
  places: ResourcePlace[];
  project_type_id: string | null;
}

// Add a resource (no version yet) and return its id. Who added it is recorded by the database.
export const useCreateResource = () => {
  const done = useInvalidate();
  return useMutation({
    mutationFn: async (v: ResourceInput & { church_id: string }) => {
      const { data, error } = await supabase.from('resources').insert(v).select('id').single();
      if (error) throw error;
      return data.id as string;
    },
    onSuccess: done,
  });
};

// Change a resource's details (not its kind or shelf, which the database keeps).
export const useUpdateResource = () => {
  const done = useInvalidate();
  return useMutation({
    mutationFn: async (v: { id: string; patch: Partial<Omit<ResourceInput, 'kind' | 'shelf'>> & { is_retired?: boolean } }) => {
      const { error } = await supabase.from('resources').update(v.patch).eq('id', v.id).select('id').single();
      if (error) throw error;
    },
    onSuccess: done,
  });
};

export const useDeleteResource = () => {
  const done = useInvalidate();
  return useMutation({
    mutationFn: async (id: string) => {
      const { data, error } = await supabase.from('resources').delete().eq('id', id).select('id');
      if (error) throw error;
      // RLS hides a resource that was ever published from delete: say so rather than nothing.
      if (!data?.length) throw new Error('This resource has a published or waiting version, so it is kept. Retire it instead.');
    },
    onSuccess: done,
  });
};

// A new version: a link, or a file uploaded first to the private bucket. Saved as a draft,
// submitted (SOPs) or published (other kinds). If saving the version fails, the uploaded file
// is removed again so no orphan is left behind.
export const useAddVersion = () => {
  const done = useInvalidate();
  return useMutation({
    mutationFn: async (v: {
      churchId: string;
      resourceId: string;
      link: string | null;
      file: File | null;
      changeNote: string | null;
      status: 'draft' | 'submitted' | 'published';
    }) => {
      let filePath: string | null = null;
      if (v.file) {
        const problem = fileProblem(v.file);
        if (problem) throw new Error(problem);
        filePath = storagePath(v.churchId, v.resourceId, v.file.name, crypto.randomUUID());
        const up = await supabase.storage.from(RESOURCE_BUCKET).upload(filePath, v.file, {
          contentType: FILE_TYPES[fileExtension(v.file.name)!],
          upsert: false,
        });
        if (up.error) throw up.error;
      }
      const { error } = await supabase.from('resource_versions').insert({
        church_id: v.churchId,
        resource_id: v.resourceId,
        // version_no is set by the database; the placeholder satisfies the generated type.
        version_no: 1,
        link_url: v.file ? null : v.link?.trim() || null,
        file_path: filePath,
        file_name: v.file ? cleanFileName(v.file.name) : null,
        file_size: v.file ? v.file.size : null,
        change_note: v.changeNote?.trim() || null,
        status: v.status,
      });
      if (error) {
        if (filePath) await supabase.storage.from(RESOURCE_BUCKET).remove([filePath]);
        throw error;
      }
    },
    onSuccess: done,
  });
};

// Move a version on: submit, take back, publish (not SOPs), or the Leadership's decision.
// Who and when are recorded by the database (app.resource_version_guard), never sent from here.
export const useVersionStep = () => {
  const done = useInvalidate();
  return useMutation({
    mutationFn: async (v: { id: string; status: VersionStatus; note?: string }) => {
      const patch: { status: VersionStatus; decision_note?: string | null } = { status: v.status };
      if (v.status === 'published' || v.status === 'returned') patch.decision_note = v.note?.trim() || null;
      const { data, error } = await supabase.from('resource_versions').update(patch).eq('id', v.id).select('id');
      if (error) throw error;
      if (!data?.length) throw new Error("You don't have permission to do that.");
    },
    onSuccess: done,
  });
};

// Delete a draft (or sent-back) version, and its uploaded file if it had one.
export const useDeleteVersion = () => {
  const done = useInvalidate();
  return useMutation({
    meta: { banner: { check: fileLeftCheck } },
    mutationFn: async (v: { id: string; filePath: string | null }) => {
      const { data, error } = await supabase.from('resource_versions').delete().eq('id', v.id).select('id');
      if (error) throw error;
      if (!data?.length) throw new Error('Only a draft or a version sent back can be deleted.');
      if (!v.filePath) return { fileLeft: false };
      const file = await supabase.storage.from(RESOURCE_BUCKET).remove([v.filePath]);
      return { fileLeft: !!file.error || !file.data?.length };
    },
    onSuccess: done,
  });
};

// Opens an uploaded file through a signed link that lasts one minute, as a download under its
// own name (so a document never opens as a page on the storage site).
export async function openResourceFile(filePath: string, fileName: string | null): Promise<void> {
  const { data, error } = await supabase.storage
    .from(RESOURCE_BUCKET)
    .createSignedUrl(filePath, 60, { download: fileName ?? true });
  if (error) throw error;
  window.open(data.signedUrl, '_blank', 'noopener,noreferrer');
}

// ---------- Categories (G-Squad Coordinator) ----------------------------------------------

export const useSaveCategory = () => {
  const done = useInvalidate();
  return useMutation({
    mutationFn: async (v: { id?: string; church_id: string; name: string; position: number; is_active: boolean }) => {
      const row = { name: v.name.trim(), position: v.position, is_active: v.is_active };
      const { error } = v.id
        ? await supabase.from('resource_categories').update(row).eq('id', v.id).select('id').single()
        : await supabase.from('resource_categories').insert({ ...row, church_id: v.church_id });
      if (error) throw error;
    },
    onSuccess: done,
  });
};
