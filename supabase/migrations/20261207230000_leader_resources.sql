-- =====================================================================================
-- Migration 63: Leader resources (Paul, 7 Dec 2026).
--
-- A library of tools and resources for leaders, on two shelves:
--   * Grow:         material for leaders to develop themselves and their teams (guides,
--                   books, courses, videos, articles, tools). Usually a link.
--   * Team toolkit: what teams need to carry out their tasks (SOPs, templates, documents,
--                   guides, tools). A link (TEC's files live on SharePoint / OneDrive) or a
--                   file uploaded to private storage.
--
-- Decisions (Paul, 7 Dec 2026, from the design proposal in the project thread):
--   1. Who adds and changes: the G-Squad Coordinator and Operations Lead for the whole church
--      (and any purpose or team); a Purpose Head for their own purpose and its teams; a Team
--      Lead for their own team only.
--   2. Who reads: every signed-in leader reads church-wide resources. A purpose's resources
--      are read by its Purpose Head and the Team Leads and Deputies of its teams; a team's by
--      its Team Lead, Deputy and Purpose Head. The Coordinator, Operations Lead and Resident
--      Pastor read them all. Members do not sign in, so they read none.
--   3. Files: a link, or an upload (PDF, Word, Excel, PowerPoint, images; 20 MB at most) into
--      the private "leader-resources" bucket. Files open through short-lived signed links,
--      and the storage rules below mirror the table rules, so a file is only ever served to
--      someone who may read its version.
--   4. SOPs (Paul, 7 Dec 2026): "submitted by the Purpose Heads, reviewed and accepted by the
--      Leadership, added to file and maintained by the G-Squad Coordinator"; every SOP is
--      approved before it is available as a working document. SOPs may be drafted by special
--      committees or with Team Leads ("prepared_by" names who). So an SOP is written and
--      submitted by a Purpose Head (for the whole church, their purpose or one of its teams)
--      or by the Coordinator, who maintains them all. Team Leads and the Operations Lead do
--      not change SOPs. The Coordinator records the Leadership's acceptance ("added to file");
--      the Resident Pastor or Operations Lead may record it instead, which they must when the
--      Coordinator wrote or changed that version: nobody records a decision on a version whose
--      content they wrote, changed or submitted (security review 72, AB01). Other kinds are
--      published by their editor straight away.
--   5. Categories: a short list kept by the G-Squad Coordinator (starting list below).
--   6. Versions: every change to a resource's content is a new numbered version. Published
--      versions never change and are kept as history. SOPs (and any resource given a review
--      period) show "review due" once their latest published version is older than the
--      period; reviewing without changes is a new version with the same link or file.
--   7. In context: a resource can be shown where it is needed in the app ("places"): the
--      one-to-one form, Sunday Operations, the Rota, Sunday check-in, a project or event page
--      (optionally only events of one type) and the Greatness Brief editor.
--   8. Go-live: resources are part of the church's set-up (like order-of-service templates),
--      so the go-live reset keeps them. Sample resources carry "(sample)" at the end of their
--      title and are loaded and removed with the rest of the sample data.
--
-- Access lives here (CLAUDE.md): every table has row-level security, guards on each change,
-- an audit trigger, and checks in supabase/tests/10_access_and_rules.sql (section M63).
-- =====================================================================================

-- ---------- Types ------------------------------------------------------------------------
create type public.resource_shelf as enum ('grow', 'toolkit');
create type public.resource_kind as enum ('guide', 'sop', 'template', 'document', 'video', 'course', 'book', 'article', 'tool');
-- draft -> submitted (SOPs, for the Leadership) -> published or returned; other kinds go from
-- draft straight to published. A returned version is edited and submitted again.
create type public.resource_version_status as enum ('draft', 'submitted', 'published', 'returned');

-- ---------- Small checks used by the tables ----------------------------------------------

-- Which kinds sit on which shelf: guides and tools on either; SOPs, templates and documents
-- are for doing team tasks; books, courses, videos and articles are for growing.
create or replace function app.resource_kind_fits(p_shelf public.resource_shelf, p_kind public.resource_kind) returns boolean
language sql immutable set search_path = ''
as $$
  select case
    when p_kind in ('guide', 'tool') then true
    when p_kind in ('sop', 'template', 'document') then p_shelf = 'toolkit'
    else p_shelf = 'grow'
  end
$$;

-- The places in the app where a resource may be shown. Only these names, each once.
-- (Kept in step with RESOURCE_PLACES in src/data/resources.ts.)
create or replace function app.resource_places_ok(p text[]) returns boolean
language sql immutable set search_path = ''
as $$
  select p is not null and (cardinality(p) = 0 or (
    array_ndims(p) = 1 and array_lower(p, 1) = 1 and cardinality(p) <= 10
    and cardinality(p) = (select count(distinct x) from unnest(p) x)
    and not exists (select 1 from unnest(p) x
                    where x is null or x not in ('one_to_ones', 'sunday_operations', 'rota', 'check_in',
                                                 'projects', 'newsletter'))))
$$;

-- An https link of sensible length. Printable ASCII only (no spaces, quotes, angle brackets,
-- backslash or backquote; no invisible or direction-changing characters, which ASCII rules
-- out). An "@" may appear in the path (a YouTube channel, say) but never before the host
-- ends, where it would hide the real site (https://tec.org@other.example/).
-- SharePoint links can be long, hence 2000.
create or replace function app.resource_link_ok(p text) returns boolean
language sql immutable set search_path = ''
as $$
  select p is null or (length(p) <= 2000
                       and p ~ '^https://[\x21\x23-\x26\x28-\x3b\x3d\x3f-\x5b\x5d-\x5f\x61-\x7e]+$'
                       and p ~ '^https://[^/?#@]+([/?#]|$)')
$$;

-- Words that show must have something in them; one-line fields stay on one line.
-- (Same rule as the Greatness Brief's, migration 61: no invisible or bidi characters.)
create or replace function app.resource_text_ok(p text, p_multi boolean) returns boolean
language sql immutable set search_path = ''
as $$ select p is null or (btrim(p) <> '' and (p_multi or p !~ '[\r\n]')
                           and p !~ '[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f\u00a0\u200b-\u200f\u2028\u2029\u202a-\u202e\u2060\ufeff]') $$;

-- A storage path for an uploaded file: <church id>/<resource id>/<file>. The file part is a
-- name the app makes up (a random id and the extension), never the uploader's own file name.
create or replace function app.resource_path_ok(p text) returns boolean
language sql immutable set search_path = ''
as $$
  select p is not null and length(p) <= 200
     and p ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[A-Za-z0-9_-]{1,80}\.(pdf|docx|doc|xlsx|xls|pptx|ppt|png|jpg|jpeg)$'
$$;

revoke all on function app.resource_kind_fits(public.resource_shelf, public.resource_kind) from public, anon;
revoke all on function app.resource_places_ok(text[]) from public, anon;
revoke all on function app.resource_link_ok(text) from public, anon;
revoke all on function app.resource_text_ok(text, boolean) from public, anon;
revoke all on function app.resource_path_ok(text) from public, anon;
grant execute on function app.resource_kind_fits(public.resource_shelf, public.resource_kind) to authenticated, service_role;
grant execute on function app.resource_places_ok(text[]) to authenticated, service_role;
grant execute on function app.resource_link_ok(text) to authenticated, service_role;
grant execute on function app.resource_text_ok(text, boolean) to authenticated, service_role;
grant execute on function app.resource_path_ok(text) to authenticated, service_role;

-- ---------- Categories -------------------------------------------------------------------
create table public.resource_categories (
  id         uuid primary key default gen_random_uuid(),
  -- Made with the church (below), so they go with it, as its settings row does.
  church_id  uuid not null references public.churches(id) on delete cascade,
  name       text not null check (length(name) between 1 and 60 and app.resource_text_ok(name, false)),
  position   smallint not null default 0 check (position between 0 and 999),
  -- A category no longer offered for new resources; the ones already in it keep it.
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  unique (church_id, id),
  unique (church_id, name)
);
comment on table public.resource_categories is
  'Migration 63: the G-Squad Coordinator''s list of categories for leader resources.';

-- The starting list from the design proposal: for every church already here, and for each new
-- church as it is added (as its settings row is, migration 12).
create or replace function app.add_starting_resource_categories(p_church uuid) returns void
language sql security definer set search_path = ''
as $$
  insert into public.resource_categories (church_id, name, position)
  select p_church, x.name, x.pos
  from (values ('Leading yourself', 10), ('Leading your team', 20), ('Pastoral care', 30),
               ('Sunday operations', 40), ('Events', 50), ('Communications', 60),
               ('Safeguarding', 70)) as x(name, pos)
  on conflict (church_id, name) do nothing
$$;
revoke all on function app.add_starting_resource_categories(uuid) from public, anon, authenticated;

create or replace function app.church_resource_categories() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform app.add_starting_resource_categories(new.id);
  return null;
end $$;
revoke all on function app.church_resource_categories() from public, anon, authenticated;
create trigger churches_resource_categories after insert on public.churches
  for each row execute function app.church_resource_categories();

do $$ begin perform app.add_starting_resource_categories(c.id) from public.churches c; end $$;

-- ---------- Resources --------------------------------------------------------------------
create table public.resources (
  id                  uuid primary key default gen_random_uuid(),
  church_id           uuid not null references public.churches(id) on delete restrict,
  shelf               public.resource_shelf not null,
  kind                public.resource_kind not null,
  title               text not null check (length(title) between 1 and 150 and app.resource_text_ok(title, false)),
  summary             text check (length(summary) <= 1000 and app.resource_text_ok(summary, true)),
  category_id         uuid not null,
  -- Who it is for: both empty = the whole church; a purpose; or one team. Never both.
  purpose_id          uuid,
  unit_id             uuid,
  -- Who prepared it, as words (a special committee, "Purpose Head with the Team Leads"...).
  prepared_by         text check (length(prepared_by) <= 120 and app.resource_text_ok(prepared_by, false)),
  -- Months between reviews; required for SOPs (they are kept current), optional otherwise.
  review_every_months smallint check (review_every_months between 1 and 60),
  -- Where in the app it is shown, besides the library (decision 7).
  places              text[] not null default '{}' check (app.resource_places_ok(places)),
  -- With the "projects" place: only on events of this type (empty = every project page).
  project_type_id     uuid,
  -- Who added it (set by the database). Kept as a name for history when the account goes.
  owner_user_id       uuid references public.app_users(id) on delete set null,
  -- Retired: kept (with its versions) but no longer shown to readers.
  is_retired          boolean not null default false,
  -- SECURITY REVIEW 72 (AB03): sample data, set only by the sample load (a system change),
  -- so removing sample data never takes a real resource that happens to say "(sample)".
  is_sample           boolean not null default false,
  retired_at          timestamptz,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  unique (church_id, id),
  foreign key (church_id, category_id) references public.resource_categories (church_id, id) on delete restrict,
  foreign key (church_id, purpose_id) references public.purposes (church_id, id) on delete restrict,
  foreign key (church_id, unit_id) references public.units (church_id, id) on delete restrict,
  foreign key (church_id, project_type_id) references public.project_types (church_id, id) on delete restrict,
  constraint resources_one_scope check (purpose_id is null or unit_id is null),
  constraint resources_kind_fits check (app.resource_kind_fits(shelf, kind)),
  constraint resources_sop_reviewed check (kind <> 'sop' or review_every_months is not null),
  constraint resources_type_needs_place check (project_type_id is null or 'projects' = any (places)),
  constraint resources_retired_when check (is_retired = (retired_at is not null))
);
comment on table public.resources is
  'Migration 63: leader resources (Grow and Team toolkit). Content lives in resource_versions; readers see the latest published one.';
create index resources_scope on public.resources (church_id, unit_id, purpose_id);
create index resources_places on public.resources using gin (places);

-- ---------- Versions ---------------------------------------------------------------------
create table public.resource_versions (
  id             uuid primary key default gen_random_uuid(),
  church_id      uuid not null,
  resource_id    uuid not null,
  -- 1, 2, 3... per resource, set by the database.
  version_no     integer not null check (version_no between 1 and 9999),
  -- Exactly one of: a link (SharePoint, OneDrive, a video...) or an uploaded file.
  link_url       text check (app.resource_link_ok(link_url)),
  file_path      text check (file_path is null or app.resource_path_ok(file_path)),
  file_name      text check (length(file_name) between 1 and 150 and app.resource_text_ok(file_name, false)
                             and file_name !~ '[/\\]'),
  file_size      bigint check (file_size between 1 and 20971520),
  change_note    text check (length(change_note) <= 500 and app.resource_text_ok(change_note, true)),
  status         public.resource_version_status not null default 'draft',
  created_by     uuid references public.app_users(id) on delete set null,
  created_at     timestamptz not null default now(),
  submitted_by   uuid references public.app_users(id) on delete set null,
  -- SECURITY REVIEW 72 (AB01): everyone who wrote or changed this version's content (set by the
  -- database). None of them may record the Leadership's decision on it.
  content_by     uuid[] not null default '{}',
  submitted_at   timestamptz,
  -- Who recorded the decision (the Leadership's, for an SOP; the editor's own, otherwise).
  decided_by     uuid references public.app_users(id) on delete set null,
  decided_at     timestamptz,
  decision_note  text check (length(decision_note) <= 1000 and app.resource_text_ok(decision_note, true)),
  published_at   timestamptz,
  foreign key (church_id, resource_id) references public.resources (church_id, id) on delete cascade,
  unique (resource_id, version_no),
  constraint resource_versions_one_source check ((link_url is null) <> (file_path is null)),
  constraint resource_versions_file_named check ((file_path is null) = (file_name is null)
                                                 and (file_path is null) = (file_size is null)),
  -- A version sent back says why.
  constraint resource_versions_returned_why check (status <> 'returned' or decision_note is not null),
  constraint resource_versions_published_when check ((status = 'published') = (published_at is not null)),
  -- SECURITY REVIEW 72 (AB02): a file is offered under a name with the stored file's own
  -- extension, so a PDF upload can never download as "template.exe".
  constraint resource_versions_name_matches check (file_path is null
    or lower(substring(file_name from '\.([A-Za-z0-9]+)$')) = substring(file_path from '\.([a-z]+)$'))
);
comment on table public.resource_versions is
  'Migration 63: numbered versions of a leader resource. Published versions never change; SOP versions are approved by the Leadership.';
-- One version in progress at a time per resource (draft, waiting or sent back).
create unique index resource_versions_one_open on public.resource_versions (resource_id)
  where status in ('draft', 'submitted', 'returned');
create index resource_versions_file on public.resource_versions (file_path) where file_path is not null;

-- ---------- Who may do what ---------------------------------------------------------------

-- May the signed-in leader add and change resources for this scope? (Decision 1.)
create or replace function app.can_edit_resource_scope(p_purpose uuid, p_unit uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select app.current_church_id() is not null and (
    app.has_any_role(array['gsquad_coordinator', 'operations_lead']::public.app_role[])
    or (p_unit is null and p_purpose is not null and app.is_purpose_head_of(p_purpose))
    or (p_unit is not null and (app.is_unit_lead_of(p_unit) or app.is_purpose_head_of_unit(p_unit))))
$$;

-- May the signed-in leader read resources for this scope? (Decision 2.)
create or replace function app.can_read_resource_scope(p_purpose uuid, p_unit uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select app.current_church_id() is not null and (
    (p_purpose is null and p_unit is null)
    or app.has_any_role(array['gsquad_coordinator', 'operations_lead', 'resident_pastor']::public.app_role[])
    or (p_unit is not null and (app.sees_unit(p_unit) or app.is_purpose_head_of_unit(p_unit)))
    or (p_unit is null and p_purpose is not null
        and (app.is_purpose_head_of(p_purpose)
             or exists (select 1 from public.units u where u.purpose_id = p_purpose and app.sees_unit(u.id)))))
$$;

-- May the signed-in leader add and change a resource of this kind and scope? SOPs (decision 4)
-- are the Coordinator's to maintain and a Purpose Head's to write: for their purpose or one of
-- its teams, or for the whole church (a church-wide SOP stays with the Purpose Head who added
-- it, p_owner, besides the Coordinator). Everything else follows decision 1.
create or replace function app.can_edit_resource_row(p_kind public.resource_kind, p_purpose uuid, p_unit uuid, p_owner uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select case when p_kind = 'sop' then
    app.current_church_id() is not null and (
      app.has_role('gsquad_coordinator')
      or (p_unit is not null and app.is_purpose_head_of_unit(p_unit))
      or (p_unit is null and p_purpose is not null and app.is_purpose_head_of(p_purpose))
      or (p_unit is null and p_purpose is null and app.has_role('purpose_head') and p_owner = (select auth.uid())))
  else app.can_edit_resource_scope(p_purpose, p_unit) end
$$;

-- Records the Leadership's decision on an SOP (decision 4): the Coordinator, who files it, or
-- the Resident Pastor or Operations Lead.
create or replace function app.is_resource_approver() returns boolean
language sql stable security definer set search_path = ''
as $$ select app.has_any_role(array['gsquad_coordinator', 'operations_lead', 'resident_pastor']::public.app_role[]) $$;

-- May the signed-in leader change this resource (and its versions and files)?
create or replace function app.can_edit_resource(p_resource uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.resources r
                 where r.id = p_resource and r.church_id = app.current_church_id()
                   and app.can_edit_resource_row(r.kind, r.purpose_id, r.unit_id, r.owner_user_id))
$$;

-- May the signed-in leader read this resource's published versions? (In their scope, not retired.)
create or replace function app.can_read_resource(p_resource uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.resources r
                 where r.id = p_resource and r.church_id = app.current_church_id() and not r.is_retired
                   and app.can_read_resource_scope(r.purpose_id, r.unit_id))
$$;

-- Has this resource a version with this status? (Used by the resources rules without reading
-- resource_versions under its own rules, which would loop.)
create or replace function app.resource_has_version(p_resource uuid, p_status public.resource_version_status) returns boolean
language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.resource_versions v where v.resource_id = p_resource and v.status = p_status) $$;

-- Storage: may the signed-in leader upload this object? Only into a resource they may change,
-- in their own church, under a path the app makes up.
create or replace function app.resource_file_upload_ok(p_name text) returns boolean
language sql stable security definer set search_path = ''
as $$
  -- (CASE, so the path is checked before any part of it is read as an id.)
  select case when not app.resource_path_ok(p_name) then false
              else split_part(p_name, '/', 1)::uuid = app.current_church_id()
                   and app.can_edit_resource(split_part(p_name, '/', 2)::uuid)
                   -- SECURITY REVIEW 72 (AB06): at most 30 files in one resource's folder.
                   and (select count(*) from storage.objects o
                        where o.bucket_id = 'leader-resources'
                          and o.name like split_part(p_name, '/', 1) || '/' || split_part(p_name, '/', 2) || '/%') < 30 end
$$;

-- Storage: may the signed-in leader open this object? Its editors may (including a file just
-- uploaded and not yet saved on a version); anyone who may read the version it belongs to may;
-- and the approvers may open a version waiting for the Leadership.
create or replace function app.resource_file_readable(p_name text) returns boolean
language sql stable security definer set search_path = ''
as $$
  select case when not app.resource_path_ok(p_name) then false
              else split_part(p_name, '/', 1)::uuid = app.current_church_id()
     and (app.can_edit_resource(split_part(p_name, '/', 2)::uuid)
          or exists (select 1 from public.resource_versions v
                     where v.file_path = p_name and v.church_id = app.current_church_id()
                       and ((v.status = 'published' and app.can_read_resource(v.resource_id))
                            or (v.status in ('submitted', 'returned') and app.is_resource_approver())))) end
$$;

-- Storage: may the signed-in leader delete this object? An editor, only while no version names
-- it (published files are history and stay; a draft's file goes when the draft is deleted).
create or replace function app.resource_file_deletable(p_name text) returns boolean
language sql stable security definer set search_path = ''
as $$
  select app.resource_file_upload_ok(p_name)
     -- SECURITY REVIEW 72 (AB06): nor one a draft still names (delete the draft, which takes it).
     and not exists (select 1 from public.resource_versions v where v.file_path = p_name)
$$;

do $$
declare f text;
begin
  foreach f in array array[
    'app.can_edit_resource_scope(uuid, uuid)', 'app.can_read_resource_scope(uuid, uuid)',
    'app.can_edit_resource_row(public.resource_kind, uuid, uuid, uuid)',
    'app.is_resource_approver()', 'app.can_edit_resource(uuid)', 'app.can_read_resource(uuid)',
    'app.resource_has_version(uuid, public.resource_version_status)',
    'app.resource_file_upload_ok(text)', 'app.resource_file_readable(text)', 'app.resource_file_deletable(text)'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated, service_role', f);
  end loop;
end $$;

-- ---------- Guards -------------------------------------------------------------------------

-- Resources: who added it and the church are the database's; the kind and shelf never change
-- (a new kind is a new resource, so an SOP can never become a kind that skips approval); a
-- resource is never for the Leadership team (every leader is in it: use the whole church);
-- new resources go in a category still offered.
create or replace function app.resource_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.owner_user_id := (select auth.uid());
    new.is_sample := false;   -- review 72 (AB03): only the sample load marks sample rows
    new.is_retired := false;
    new.retired_at := null;
    new.created_at := now();
  else
    if new.church_id <> old.church_id or new.owner_user_id is distinct from old.owner_user_id
       or new.created_at <> old.created_at then
      raise exception 'Who added a resource, and when, are kept as they were' using errcode = '42501';
    end if;
    if new.kind <> old.kind or new.shelf <> old.shelf then
      raise exception 'The kind of a resource stays as it was: add a new resource instead' using errcode = '42501';
    end if;
    if new.is_sample <> old.is_sample then
      raise exception 'Only sample data is marked as sample' using errcode = '42501';
    end if;
    -- SECURITY REVIEW 72 (AB05): an approved SOP's audience and review period are part of what
    -- the Leadership accepted, so only the Coordinator, who maintains SOPs, changes them.
    if old.kind = 'sop' and app.resource_has_version(old.id, 'published') and not app.has_role('gsquad_coordinator')
       and (new.purpose_id is distinct from old.purpose_id or new.unit_id is distinct from old.unit_id
            or new.review_every_months is distinct from old.review_every_months) then
      raise exception 'Who an approved SOP is for, and its review period, are changed by the G-Squad Coordinator' using errcode = '42501';
    end if;
    -- Retiring and bringing back record when (decision: kept, not shown).
    if new.is_retired and not old.is_retired then
      new.retired_at := now();
    elsif not new.is_retired then
      new.retired_at := null;
    else
      new.retired_at := old.retired_at;
    end if;
  end if;
  if new.unit_id is not null and app.is_leadership_unit(new.unit_id) then
    raise exception 'Resources for every leader are for the whole church, not the Leadership team' using errcode = '23514';
  end if;
  if (tg_op = 'INSERT' or new.category_id <> old.category_id)
     and not exists (select 1 from public.resource_categories c where c.id = new.category_id and c.is_active) then
    raise exception 'That category is no longer offered: choose another' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.resource_guard() from public, anon, authenticated;
create trigger resources_guard before insert or update on public.resources
  for each row execute function app.resource_guard();
create trigger resources_touch before update on public.resources
  for each row execute function app.touch_updated_at();

-- Versions: the steps a version may take, and by whom (decisions 4 and 6).
--   editor:   add a draft; change its content while draft or sent back; delete it then;
--             submit an SOP version (or publish any other kind); take an SOP back to draft.
--   approver: (Operations Lead or Resident Pastor, recording the Leadership's decision) publish
--             or send back a waiting SOP version, never one they wrote or submitted.
--   nobody:   change a published version, or a waiting one's content.
create or replace function app.resource_version_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  r public.resources;
  v_me uuid := (select auth.uid());
  v_sop boolean;
  v_content_changed boolean;
begin
  if app.is_system() then
    -- System rows (sample data) still get their number when none is given.
    if tg_op = 'INSERT' and new.version_no is null then
      new.version_no := coalesce((select max(version_no) from public.resource_versions where resource_id = new.resource_id), 0) + 1;
    end if;
    return new;
  end if;

  -- The resource, locked so two versions added at once get different numbers.
  select * into r from public.resources where id = new.resource_id for update;
  if not found or r.church_id <> app.current_church_id() then
    raise exception 'Resource not found' using errcode = '42501';
  end if;
  v_sop := r.kind = 'sop';

  -- An uploaded file sits under this resource's own folder, and is really there.
  if new.file_path is not null and (tg_op = 'INSERT' or new.file_path is distinct from old.file_path) then
    if not app.resource_path_ok(new.file_path) then
      raise exception 'That is not a file this app uploaded' using errcode = '23514';
    end if;
    if split_part(new.file_path, '/', 1)::uuid <> r.church_id or split_part(new.file_path, '/', 2)::uuid <> r.id then
      raise exception 'That file belongs to another resource' using errcode = '42501';
    end if;
    if not exists (select 1 from storage.objects o where o.bucket_id = 'leader-resources' and o.name = new.file_path) then
      raise exception 'Upload the file first' using errcode = '23514';
    end if;
  end if;

  -- SECURITY REVIEW 72 (AB04, AB06): nothing is submitted or published on a retired resource,
  -- and a file must still be there when its version goes forward.
  if new.status in ('submitted', 'published') and (tg_op = 'INSERT' or new.status <> old.status) then
    if r.is_retired then
      raise exception 'This resource is retired: bring it back first' using errcode = '23514';
    end if;
    if new.file_path is not null
       and not exists (select 1 from storage.objects o where o.bucket_id = 'leader-resources' and o.name = new.file_path) then
      raise exception 'The file for this version is missing: delete the version and upload it again' using errcode = '23514';
    end if;
  end if;

  if tg_op = 'INSERT' then
    if not app.can_edit_resource(r.id) then
      raise exception 'Only the leaders who look after this resource may add a version' using errcode = '42501';
    end if;
    if r.is_retired then
      raise exception 'This resource is retired: bring it back first' using errcode = '23514';
    end if;
    new.church_id := r.church_id;
    new.version_no := coalesce((select max(version_no) from public.resource_versions where resource_id = r.id), 0) + 1;
    new.created_by := v_me;
    new.content_by := array[v_me];
    new.created_at := now();
    new.decided_by := null; new.decided_at := null; new.decision_note := null;
    new.submitted_by := null; new.submitted_at := null; new.published_at := null;
    if new.status = 'submitted' and v_sop then
      new.submitted_by := v_me; new.submitted_at := now();
    elsif new.status = 'published' and not v_sop then
      new.decided_by := v_me; new.decided_at := now(); new.published_at := now();
    elsif new.status <> 'draft' then
      raise exception '%', case when v_sop then 'An SOP is submitted to the Leadership for approval'
                                else 'Save it as a draft or publish it' end using errcode = '23514';
    end if;
    return new;
  end if;

  -- UPDATE
  if new.church_id <> old.church_id or new.resource_id <> old.resource_id or new.version_no <> old.version_no
     or new.created_by is distinct from old.created_by or new.created_at <> old.created_at
     or new.content_by is distinct from old.content_by then
    raise exception 'A version''s number and author stay as they were' using errcode = '42501';
  end if;
  if old.status = 'published' then
    raise exception 'A published version never changes: add a new version' using errcode = '42501';
  end if;
  v_content_changed := new.link_url is distinct from old.link_url or new.file_path is distinct from old.file_path
                       or new.file_name is distinct from old.file_name or new.file_size is distinct from old.file_size
                       or new.change_note is distinct from old.change_note;

  if old.status = 'submitted' and new.status in ('published', 'returned') then
    -- The Leadership's decision, recorded by an approver who neither wrote nor submitted it.
    if not app.is_resource_approver() then
      raise exception 'The Operations Lead or Resident Pastor records the Leadership''s decision' using errcode = '42501';
    end if;
    if v_me = old.created_by or v_me = old.submitted_by or v_me = any (old.content_by) then
      raise exception 'Someone else records the Leadership''s decision on a version you wrote, changed or submitted' using errcode = '42501';
    end if;
    if v_content_changed then
      raise exception 'A waiting version''s content cannot change while it is decided' using errcode = '42501';
    end if;
    new.decided_by := v_me;
    new.decided_at := now();
    new.published_at := case when new.status = 'published' then now() end;
    new.submitted_by := old.submitted_by; new.submitted_at := old.submitted_at;
    return new;
  end if;

  -- Every other step is the editor's. Who decided and when are the database's to record,
  -- never the app's: whatever was sent, they start from the stored values.
  if not app.can_edit_resource(r.id) then
    raise exception 'Only the leaders who look after this resource may change it' using errcode = '42501';
  end if;
  new.decided_by := old.decided_by; new.decided_at := old.decided_at; new.decision_note := old.decision_note;
  new.submitted_by := old.submitted_by; new.submitted_at := old.submitted_at; new.published_at := old.published_at;

  -- Whoever changes the content is recorded (review 72, AB01).
  if v_content_changed and not v_me = any (old.content_by) then
    new.content_by := old.content_by || v_me;
  end if;
  if new.status = old.status and old.status in ('draft', 'returned') then
    -- Changing the content of a draft, or of a version sent back (its note stays until it is
    -- submitted again).
    return new;
  end if;
  if old.status = 'submitted' and new.status = 'draft' and not v_content_changed then
    -- Taken back to draft to change it (it must then be submitted again).
    new.submitted_by := null; new.submitted_at := null;
    return new;
  end if;
  if old.status = 'submitted' then
    raise exception 'Take it back to draft first to change it' using errcode = '42501';
  end if;
  -- From draft or returned.
  if new.status = 'submitted' and v_sop then
    new.submitted_by := v_me; new.submitted_at := now();
    new.decided_by := null; new.decided_at := null; new.decision_note := null;
    return new;
  end if;
  if new.status = 'published' and not v_sop then
    new.decided_by := v_me; new.decided_at := now(); new.published_at := now(); new.decision_note := null;
    return new;
  end if;
  raise exception '%', case when v_sop then 'An SOP is submitted to the Leadership for approval'
                            else 'Save it as a draft or publish it' end using errcode = '23514';
end $$;
revoke all on function app.resource_version_guard() from public, anon, authenticated;
create trigger resource_versions_guard before insert or update on public.resource_versions
  for each row execute function app.resource_version_guard();

-- Categories: who adds them is checked by the rules; nothing else to guard but the church.
-- Audit: who changed what (column names only; no personal data is held here).
create trigger resource_categories_audit after insert or update on public.resource_categories
  for each row execute function app.audit_row_change();
-- A category removed by the Coordinator is logged; one going with its church (a cascade) is
-- not, as the log row could not name a church that no longer exists.
create or replace function app.resource_category_deleted() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from public.churches c where c.id = old.church_id) then
    insert into public.audit_log (church_id, actor_id, action, table_name, record_id, detail)
    values (old.church_id, (select auth.uid()), 'delete', 'resource_categories', old.id, '{}'::jsonb);
  end if;
  return old;
end $$;
revoke all on function app.resource_category_deleted() from public, anon, authenticated;
create trigger resource_categories_audit_delete after delete on public.resource_categories
  for each row execute function app.resource_category_deleted();
create trigger resources_audit after insert or update or delete on public.resources
  for each row execute function app.audit_row_change();
create trigger resource_versions_audit after insert or update or delete on public.resource_versions
  for each row execute function app.audit_row_change();

-- ---------- Row-level security -------------------------------------------------------------
alter table public.resource_categories enable row level security;
alter table public.resources enable row level security;
alter table public.resource_versions enable row level security;
revoke all on public.resource_categories, public.resources, public.resource_versions from public, anon;
grant select, insert, update, delete on public.resource_categories, public.resources, public.resource_versions to authenticated;
grant all on public.resource_categories, public.resources, public.resource_versions to service_role;

-- Categories: every leader reads them; the G-Squad Coordinator keeps the list.
create policy resource_categories_read on public.resource_categories for select to authenticated
  using (church_id = (select app.current_church_id()));
create policy resource_categories_write on public.resource_categories for all to authenticated
  using (church_id = (select app.current_church_id()) and app.has_role('gsquad_coordinator'))
  with check (church_id = (select app.current_church_id()) and app.has_role('gsquad_coordinator'));

-- Resources: editors see all of theirs (drafts and retired too); readers see published,
-- current ones in their scope; approvers see one with a version waiting for the Leadership.
create policy resources_read on public.resources for select to authenticated
  using (church_id = (select app.current_church_id())
         and (app.can_edit_resource_row(kind, purpose_id, unit_id, owner_user_id)
              or (not is_retired and app.can_read_resource_scope(purpose_id, unit_id)
                  and app.resource_has_version(id, 'published'))
              or (app.is_resource_approver() and app.resource_has_version(id, 'submitted'))));
create policy resources_insert on public.resources for insert to authenticated
  with check (church_id = (select app.current_church_id()) and app.can_edit_resource_row(kind, purpose_id, unit_id, owner_user_id));
-- Moving a resource to another scope needs the right to change both.
create policy resources_update on public.resources for update to authenticated
  using (church_id = (select app.current_church_id()) and app.can_edit_resource_row(kind, purpose_id, unit_id, owner_user_id))
  with check (church_id = (select app.current_church_id()) and app.can_edit_resource_row(kind, purpose_id, unit_id, owner_user_id));
-- Deleted only while nothing of it was ever published or is waiting (otherwise retire it).
create policy resources_delete on public.resources for delete to authenticated
  using (church_id = (select app.current_church_id()) and app.can_edit_resource_row(kind, purpose_id, unit_id, owner_user_id)
         and not app.resource_has_version(id, 'published') and not app.resource_has_version(id, 'submitted'));

create policy resource_versions_read on public.resource_versions for select to authenticated
  using (church_id = (select app.current_church_id())
         and (app.can_edit_resource(resource_id)
              or (status = 'published' and app.can_read_resource(resource_id))
              -- Approvers see what waits for the Leadership, and what they sent back.
              or (status in ('submitted', 'returned') and app.is_resource_approver())));
create policy resource_versions_insert on public.resource_versions for insert to authenticated
  with check (church_id = (select app.current_church_id()) and app.can_edit_resource(resource_id));
-- The guard decides which step each may take.
create policy resource_versions_update on public.resource_versions for update to authenticated
  using (church_id = (select app.current_church_id())
         and (app.can_edit_resource(resource_id) or (status = 'submitted' and app.is_resource_approver())))
  with check (church_id = (select app.current_church_id())
              and (app.can_edit_resource(resource_id) or app.is_resource_approver()));
create policy resource_versions_delete on public.resource_versions for delete to authenticated
  using (church_id = (select app.current_church_id()) and app.can_edit_resource(resource_id)
         and status in ('draft', 'returned'));

-- ---------- What readers see: each resource with its latest published version ----------------
-- security_invoker: the rules above apply to whoever asks, so the view shows nothing extra.
create view public.resource_library with (security_invoker = true) as
select r.id, r.church_id, r.shelf, r.kind, r.title, r.summary, r.category_id, c.name as category_name,
       r.purpose_id, r.unit_id, r.prepared_by, r.review_every_months, r.places, r.project_type_id,
       r.is_retired, r.created_at, r.updated_at,
       v.id as version_id, v.version_no, v.link_url, v.file_path, v.file_name, v.file_size,
       v.change_note, v.published_at,
       -- Review due once the latest published version is older than the review period.
       case when r.review_every_months is not null and v.published_at is not null
            then ((v.published_at at time zone 'Europe/London')::date + make_interval(months => r.review_every_months))::date
       end as review_due_on
from public.resources r
join public.resource_categories c on c.id = r.category_id
left join lateral (
  select * from public.resource_versions x
  where x.resource_id = r.id and x.status = 'published'
  order by x.version_no desc limit 1
) v on true;
revoke all on public.resource_library from public, anon;
grant select on public.resource_library to authenticated, service_role;

-- ---------- Storage: the private bucket and its rules ----------------------------------------
-- Private (no public links), 20 MB at most, and only document and image types (no HTML or SVG,
-- which a browser could run). Files are opened through short-lived signed links.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('leader-resources', 'leader-resources', false, 20971520, array[
  'application/pdf',
  'application/msword', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.ms-excel', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.ms-powerpoint', 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'image/png', 'image/jpeg'])
on conflict (id) do update
  set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

create policy leader_resources_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'leader-resources' and app.resource_file_upload_ok(name));
create policy leader_resources_read on storage.objects for select to authenticated
  using (bucket_id = 'leader-resources' and app.resource_file_readable(name));
create policy leader_resources_delete on storage.objects for delete to authenticated
  using (bucket_id = 'leader-resources' and app.resource_file_deletable(name));
-- No update rule: a file is never replaced in place (a new version uploads a new file).

-- ---------- Sample data (decision 8) -----------------------------------------------------------
-- The sample load and removal (migration 59) are long functions; rather than copy them here,
-- each is renamed and called by a short new function of the same name that adds the sample
-- resources. Callers (the workflow's SQL, the in-app buttons, the go-live reset) are unchanged.
alter function app.sample_data_load(uuid) rename to sample_data_load_m59;
alter function app.sample_data_remove(uuid, boolean, jsonb, uuid) rename to sample_data_remove_m59;
-- SECURITY REVIEW 72 (AB08): only the new wrappers are called; nobody calls the old ones directly.
revoke all on function app.sample_data_load_m59(uuid) from public, anon, authenticated, service_role;
revoke all on function app.sample_data_remove_m59(uuid, boolean, jsonb, uuid) from public, anon, authenticated, service_role;

create or replace function app.sample_data_load(p_church uuid) returns void
language plpgsql security definer set search_path = ''
as $fn$
declare
  v_cat jsonb;
  v_unit uuid;
  v_purpose uuid;
  v_type uuid;
  v_id uuid;
  x record;
begin
  perform app.sample_data_load_m59(p_church);
  -- Already loaded (the load may run twice): nothing more.
  if exists (select 1 from public.resources where church_id = p_church and is_sample) then
    return;
  end if;
  select jsonb_object_agg(name, id) into v_cat from public.resource_categories where church_id = p_church;
  if v_cat is null or not (v_cat ? 'Leading yourself' and v_cat ? 'Sunday operations' and v_cat ? 'Events'
                           and v_cat ? 'Leading your team' and v_cat ? 'Pastoral care') then
    raise notice 'Sample resources skipped: the starting categories have been renamed';
    return;
  end if;
  -- A sample team and its purpose (the first sample team by name), and an event type, if any.
  select u.id, u.purpose_id into v_unit, v_purpose from public.units u
   where u.church_id = p_church and not u.is_leadership and u.purpose_id is not null
     and exists (select 1 from public.unit_memberships m join public.people p on p.id = m.person_id
                 where m.unit_id = u.id and p.email like '%@g-squad.example')
   order by u.name limit 1;
  select t.id into v_type from public.project_types t where t.church_id = p_church order by t.name limit 1;

  -- Links only (no stored files), all to example.org, which is reserved and reaches nobody.
  for x in
    select * from (values
      ('grow',    'book',     'The Leader''s Habits (sample)', 'A short book on the daily habits that keep a leader healthy.', 'Leading yourself', 'church', null::text, null::smallint, '{}'::text[], false, 'https://example.org/sample/leaders-habits'),
      ('grow',    'course',   'Coaching your team, four sessions (sample)', 'A free online course on coaching conversations, with a workbook.', 'Leading your team', 'church', null, null, '{one_to_ones}', false, 'https://example.org/sample/coaching-course'),
      ('grow',    'video',    'Giving feedback that helps (sample)', 'A 12-minute talk on kind, clear feedback.', 'Leading your team', 'church', null, null, '{one_to_ones}', false, 'https://example.org/sample/feedback-talk'),
      ('toolkit', 'guide',    'One-to-one conversation guide (sample)', 'Questions and a simple flow for the quarterly one-to-one.', 'Pastoral care', 'church', 'G-Squad Coordinator', 12::smallint, '{one_to_ones}', false, 'https://example.org/sample/one-to-one-guide'),
      ('toolkit', 'sop',      'Sunday set-up and close-down SOP (sample)', 'Steps for opening, setting up and closing the venue on a Sunday.', 'Sunday operations', 'church', 'Sunday Operations committee', 12::smallint, '{sunday_operations,check_in}', false, 'https://example.org/sample/sunday-setup-sop'),
      ('toolkit', 'sop',      'Event planning SOP (sample)', 'From idea to review: the stages, who approves, and the planning form.', 'Events', 'church', 'Events committee', 12::smallint, '{projects}', true, 'https://example.org/sample/event-planning-sop'),
      ('toolkit', 'template', 'Event budget template (sample)', 'A spreadsheet for the budget section of the event planning form.', 'Events', 'church', null, 24::smallint, '{projects}', false, 'https://example.org/sample/event-budget.xlsx'),
      ('toolkit', 'sop',      'Team rota swap SOP (sample)', 'How a member swaps a rota slot and who is told.', 'Sunday operations', 'team', 'Purpose Head with the Team Leads', 12::smallint, '{rota}', false, 'https://example.org/sample/rota-swap-sop'),
      ('toolkit', 'document', 'Team welcome pack (sample)', 'What a new member of the team needs on their first Sunday.', 'Leading your team', 'purpose', null, null, '{}', false, 'https://example.org/sample/welcome-pack')
    ) as t(shelf, kind, title, summary, cat, scope, prepared_by, review, places, typed, link)
  loop
    if x.scope <> 'church' and v_unit is null then
      continue;   -- no sample team: only the church-wide ones
    end if;
    insert into public.resources (church_id, shelf, kind, title, summary, category_id, purpose_id, unit_id,
                                  prepared_by, review_every_months, places, project_type_id, is_sample)
    values (p_church, x.shelf::public.resource_shelf, x.kind::public.resource_kind, x.title, x.summary,
            (v_cat ->> x.cat)::uuid,
            case when x.scope = 'purpose' then v_purpose end,
            case when x.scope = 'team' then v_unit end,
            x.prepared_by, x.review, x.places, case when x.typed then v_type end, true)
    returning id into v_id;
    -- One published version each (the Leadership's approval is shown as a system decision).
    insert into public.resource_versions (church_id, resource_id, version_no, link_url, change_note, status,
                                          decided_at, published_at, decision_note)
    values (p_church, v_id, 1, x.link, 'First version (sample)', 'published', now() - interval '400 days',
            now() - case when x.kind = 'sop' and x.title like 'Sunday%' then interval '400 days' else interval '30 days' end,
            case when x.kind = 'sop' then 'Approved at the Leadership meeting (sample)' end);
  end loop;
  -- One SOP change waiting for the Leadership, so the approvers' list has something in it.
  insert into public.resource_versions (church_id, resource_id, version_no, link_url, change_note, status, submitted_at)
  select p_church, r.id, 2, 'https://example.org/sample/event-planning-sop-v2', 'Adds the safeguarding step (sample)', 'submitted', now() - interval '2 days'
  from public.resources r where r.church_id = p_church and r.is_sample and r.title = 'Event planning SOP (sample)';
end;
$fn$;
revoke all on function app.sample_data_load(uuid) from public, anon, authenticated;
grant execute on function app.sample_data_load(uuid) to service_role;

create or replace function app.sample_data_remove(p_church uuid, p_revoke_roles boolean, p_detail jsonb,
                                                  p_keep_user uuid default null)
returns void
language plpgsql security definer set search_path = ''
as $fn$
declare
  v_n bigint;
begin
  -- Sample resources first (their versions go with them). A resource a leader added is kept,
  -- whatever its title (review 72, AB03).
  delete from public.resources where church_id = p_church and is_sample;
  get diagnostics v_n = row_count;
  if v_n > 0 then
    raise notice 'Removed % sample resources', v_n;
  end if;
  perform app.sample_data_remove_m59(p_church, p_revoke_roles, p_detail, p_keep_user);
end;
$fn$;
revoke all on function app.sample_data_remove(uuid, boolean, jsonb, uuid) from public, anon, authenticated;
grant execute on function app.sample_data_remove(uuid, boolean, jsonb, uuid) to service_role;
