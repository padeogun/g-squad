-- =====================================================================================
-- Migration 79: Church public profile details (G-Squad Coordinator setup) and
-- The Greatness Brief Picture Gallery (Paul, 23 Dec 2026).
--
-- 1. Church profile details on church_settings (edited only by gsquad_coordinator):
--    church_display_name, service_times, church_address, church_website, church_phone,
--    church_email, and social links (Instagram, YouTube, Facebook, X). Every leader in
--    the church reads them; the Greatness Brief embeds them in its masthead & footer.
-- 2. Greatness Brief Picture Gallery:
--    * public.newsletter_photos (up to 6 photos per issue, caption, alt_text, position,
--      plus R18 identifies_people / agreement_ticked consent flags).
--    * storage.buckets 'newsletter-media' (public read so email clients can display
--      photos; authenticated upload/delete restricted to newsletter editors & Ops Lead
--      within their own church and non-sent issue path; 5 MB JPEG/PNG/WebP only).
--    * Built-in 'gallery' card added to app.newsletter_layout_ok, app.newsletter_content,
--      and R18 consent enforced in app.issue_guard.
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- 1. Church profile details on church_settings
-- -------------------------------------------------------------------------------------
alter table public.church_settings
  add column church_display_name text check (length(church_display_name) <= 120 and app.newsletter_line_ok(church_display_name, false)),
  add column service_times       text check (length(service_times) <= 160 and app.newsletter_line_ok(service_times, false)),
  add column church_address      text check (length(church_address) <= 240 and app.newsletter_line_ok(church_address, false)),
  add column church_website      text check (app.newsletter_link_ok(church_website)),
  add column church_phone        text check (length(church_phone) <= 40 and app.newsletter_line_ok(church_phone, false)),
  add column church_email        text check (length(church_email) <= 120 and app.newsletter_line_ok(church_email, false)
                                             and church_email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  add column social_instagram    text check (app.newsletter_link_ok(social_instagram)),
  add column social_youtube      text check (app.newsletter_link_ok(social_youtube)),
  add column social_facebook     text check (app.newsletter_link_ok(social_facebook)),
  add column social_x            text check (app.newsletter_link_ok(social_x));

comment on column public.church_settings.church_display_name is
  'Migration 74: church name printed in The Greatness Brief and public outputs; falls back to churches.name when null.';

-- Seed existing TEC Manchester defaults cleanly without overwriting anything already filled.
update public.church_settings s
   set service_times  = coalesce(s.service_times, 'Sundays 10:30am'),
       church_address = coalesce(s.church_address, 'University of Salford, M6 6PU')
  from public.churches c
 where c.id = s.church_id
   and c.slug = 'tec-manchester';

-- Re-create app.church_settings_guard whole from migration 41 with the Coordinator-only
-- rule for the church profile fields.
create or replace function app.church_settings_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if new.church_id <> old.church_id then
    raise exception 'Church cannot be changed' using errcode = '42501';
  end if;
  if new.purpose_heads_read_pastoral is distinct from old.purpose_heads_read_pastoral
     and not app.has_any_role(array['resident_pastor','gsquad_coordinator']::public.app_role[]) then
    raise exception 'Only the Resident Pastor or G-Squad Coordinator decides whether Purpose Heads read pastoral notes'
      using errcode = '42501';
  end if;
  -- Migration 74: church public profile details (used in The Greatness Brief) are set up
  -- by the G-Squad Coordinator only.
  if (new.church_display_name, new.service_times, new.church_address, new.church_website,
      new.church_phone, new.church_email, new.social_instagram, new.social_youtube,
      new.social_facebook, new.social_x)
     is distinct from
     (old.church_display_name, old.service_times, old.church_address, old.church_website,
      old.church_phone, old.church_email, old.social_instagram, old.social_youtube,
      old.social_facebook, old.social_x)
     and not app.has_role('gsquad_coordinator') then
    raise exception 'Only the G-Squad Coordinator changes the church setup details' using errcode = '42501';
  end if;
  -- Migration 41 (Paul, 2 Dec 2026): the G-Squad Coordinator switches on sending to members
  -- at go-live. Anyone listed below may still STOP sending.
  if new.newsletter_live and not old.newsletter_live and not app.has_role('gsquad_coordinator') then
    raise exception 'Only the G-Squad Coordinator switches on sending to members (after the privacy notice is given)' using errcode = '42501';
  end if;
  if new.newsletter_live and not old.newsletter_live
     and exists (select 1 from public.people p
                 where p.church_id = new.church_id and p.email like '%@g-squad.example') then
    raise exception 'Remove the sample data before switching on sending to members' using errcode = '23514';
  end if;
  if new.newsletter_live and not old.newsletter_live
     and exists (select 1 from public.role_assignments ra
                 where ra.church_id = new.church_id and ra.is_active
                   and ra.role in ('resident_pastor', 'gsquad_coordinator', 'operations_lead')
                 group by ra.user_id having count(distinct ra.role) > 1) then
    raise exception 'Someone still holds two of Resident Pastor, G-Squad Coordinator and Operations Lead. End one on Leaders before switching on sending to members'
      using errcode = '23514';
  end if;
  if not new.newsletter_live and old.newsletter_live
     and not app.has_any_role(array['resident_pastor','gsquad_coordinator','operations_lead']::public.app_role[]) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  if not app.has_any_role(array['operations_lead','gsquad_coordinator']::public.app_role[])
     and (to_jsonb(new) - array['purpose_heads_read_pastoral','newsletter_live','updated_at'])
         <> (to_jsonb(old) - array['purpose_heads_read_pastoral','newsletter_live','updated_at']) then
    raise exception 'Only the Operations Lead or G-Squad Coordinator changes the other settings' using errcode = '42501';
  end if;
  if new.newsletter_send_hour is distinct from old.newsletter_send_hour
     and not app.has_role('gsquad_coordinator')
     and exists (select 1 from public.newsletter_issues i
                 where i.church_id = new.church_id and i.status = 'approved' and i.send_now_at is null
                   and i.send_on is not null
                   and i.pastor_approved_at > ((i.send_on::timestamp + make_interval(hours => old.newsletter_send_hour)) at time zone 'Europe/London')) then
    raise exception 'An issue is waiting for the G-Squad Coordinator''s Send now. Only the Coordinator can change the send time until then'
      using errcode = '42501';
  end if;
  if new.newsletter_test_recipients is distinct from old.newsletter_test_recipients
     and exists (select 1 from unnest(new.newsletter_test_recipients) t(addr) where not app.is_leader_email(new.church_id, t.addr)) then
    raise exception 'Test addresses must be the sign-in addresses of leaders in the app' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.church_settings_guard() from public, anon, authenticated;
grant execute on function app.church_settings_guard() to service_role;

-- -------------------------------------------------------------------------------------
-- 2. Greatness Brief Picture Gallery: public.newsletter_photos + storage bucket
-- -------------------------------------------------------------------------------------
create table public.newsletter_photos (
  id                uuid primary key default gen_random_uuid(),
  church_id         uuid not null default app.current_church_id() references public.churches(id) on delete cascade,
  issue_id          uuid not null,
  storage_path      text not null unique
                    check (storage_path ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$'),
  caption           text check (length(caption) <= 160 and app.newsletter_line_ok(caption, false)),
  alt_text          text not null check (length(alt_text) <= 200 and app.newsletter_line_ok(alt_text, false)),
  position          smallint not null default 1 check (position between 1 and 12),
  identifies_people boolean not null default false,
  agreement_ticked  boolean not null default false,
  created_at        timestamptz not null default now(),
  constraint newsletter_photos_agreement check (not agreement_ticked or identifies_people),
  foreign key (church_id, issue_id) references public.newsletter_issues(church_id, id) on delete cascade
);
create index newsletter_photos_issue on public.newsletter_photos (issue_id, position, created_at);
alter table public.newsletter_photos enable row level security;

create policy photos_read on public.newsletter_photos for select to authenticated
  using (church_id = (select app.current_church_id())
         and (select app.has_any_role(array['newsletter_editor','gsquad_coordinator','resident_pastor','operations_lead']::public.app_role[])));

create policy photos_write on public.newsletter_photos for all to authenticated
  using (church_id = (select app.current_church_id())
         and (select app.has_any_role(array['newsletter_editor','operations_lead']::public.app_role[])))
  with check (church_id = (select app.current_church_id())
         and (select app.has_any_role(array['newsletter_editor','operations_lead']::public.app_role[])));

-- R18 guard: once a photo is marked as identifying people, it stays marked (remove & re-add if a slip).
create or replace function app.newsletter_photo_identifies_stays() returns trigger
language plpgsql set search_path = ''
as $$
begin
  if old.identifies_people and not new.identifies_people and not app.is_system() then
    raise exception 'A photo that identifies people stays marked. Remove it and add it again if that was a mistake'
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.newsletter_photo_identifies_stays() from public, anon, authenticated;
create trigger newsletter_photo_identifies_stays before update of identifies_people on public.newsletter_photos
  for each row execute function app.newsletter_photo_identifies_stays();

-- Photo lifecycle guard: path prefix matches church/issue, max 6 photos per issue, no edits
-- once sent or sending, and edits after approval return the issue to the Coordinator.
create or replace function app.issue_photo_changed() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_issue uuid := coalesce(new.issue_id, old.issue_id);
  v_church uuid := coalesce(new.church_id, old.church_id);
  v_status public.issue_status;
  v_started timestamptz;
begin
  if tg_op = 'DELETE' and app.is_system() and current_setting('gsquad.data_reset', true) = 'on' then
    return old;
  end if;
  select i.status, i.send_started_at into v_status, v_started
  from public.newsletter_issues i where i.id = v_issue;

  if v_status = 'sent'
     or (v_started is not null and v_started > now() - interval '15 minutes')
     or exists (select 1 from public.newsletter_deliveries d where d.issue_id = v_issue and d.person_id is not null) then
    raise exception 'A sent or sending issue cannot be changed' using errcode = '23514';
  end if;

  if tg_op = 'UPDATE' and (new.issue_id <> old.issue_id or new.church_id <> old.church_id or new.storage_path <> old.storage_path) then
    raise exception 'A photo cannot move to another issue or file' using errcode = '42501';
  end if;

  if tg_op = 'INSERT' then
    if left(new.storage_path, 74) <> (v_church::text || '/' || v_issue::text || '/') then
      raise exception 'Photo path does not belong to this issue' using errcode = '42501';
    end if;
    if (select count(*) from public.newsletter_photos p where p.issue_id = v_issue) >= 6 then
      raise exception 'Up to 6 photos per issue' using errcode = '23514';
    end if;
  end if;

  if v_status in ('awaiting_pastor', 'approved') then
    update public.newsletter_issues
       set status = 'awaiting_coordinator',
           coordinator_approved_by = null, coordinator_approved_at = null,
           pastor_approved_by = null, pastor_approved_at = null,
           send_now_at = null, approved_version = null,
           send_attempts = 0, send_error = null, send_started_at = null, send_live = null
     where id = v_issue;
  end if;
  return coalesce(new, old);
end $$;
revoke all on function app.issue_photo_changed() from public, anon, authenticated;
grant execute on function app.issue_photo_changed() to service_role;
create trigger issue_photo_changed before insert or update or delete on public.newsletter_photos
  for each row execute function app.issue_photo_changed();

-- Storage bucket for Greatness Brief gallery images: public read (email clients fetch
-- images without auth), 5 MB cap, JPEG/PNG/WebP only (never SVG or HTML).
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('newsletter-media', 'newsletter-media', true, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
  set public = true, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

create or replace function app.newsletter_media_writable(p_name text) returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$'
     and split_part(p_name, '/', 1) = app.current_church_id()::text
     and app.has_any_role(array['newsletter_editor','operations_lead']::public.app_role[])
     and exists (
       select 1 from public.newsletter_issues i
       where i.id::text = split_part(p_name, '/', 2)
         and i.church_id = app.current_church_id()
         and i.status <> 'sent'
     )
$$;
revoke all on function app.newsletter_media_writable(text) from public, anon;
grant execute on function app.newsletter_media_writable(text) to authenticated, service_role;

create policy newsletter_media_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'newsletter-media' and app.newsletter_media_writable(name));
create policy newsletter_media_delete on storage.objects for delete to authenticated
  using (bucket_id = 'newsletter-media' and app.newsletter_media_writable(name));
create policy newsletter_media_read on storage.objects for select to public
  using (bucket_id = 'newsletter-media');

-- -------------------------------------------------------------------------------------
-- 3. Newsletter layout, content & approval guard updates (adding 'gallery' & church_profile)
-- -------------------------------------------------------------------------------------
create or replace function app.newsletter_layout_ok(p text[]) returns boolean
language sql immutable set search_path = ''
as $$
  select p is null or cardinality(p) = 0 or (
    array_ndims(p) = 1 and array_lower(p, 1) = 1
    and cardinality(p) <= 60
    and cardinality(p) = (select count(distinct x) from unnest(p) x)
    and not exists (
      select 1 from unnest(p) x
      where x is null
         or not (x in ('one_ask','pastor','gatherings','teams','celebrations','baptisms','wins','gallery','poll')
                 or x ~ '^item:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')))
$$;

create or replace function app.newsletter_content(p_issue uuid, p_mode text) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  i public.newsletter_issues;
  v_prev date;
  v_next date;
  v_ids boolean := p_mode = 'snapshot';
  v_all boolean := p_mode = 'editor';
begin
  select * into i from public.newsletter_issues where id = p_issue;
  if not found then return null; end if;
  v_prev := (i.issue_month - interval '1 month')::date;
  v_next := (i.issue_month + interval '1 month')::date;

  return jsonb_build_object(
    'issue_id',    i.id,
    'issue_month', i.issue_month,
    'headline',    i.headline,
    'standfirst',  i.standfirst,
    'pastor_word', i.pastor_word,
    'pastor_name', i.pastor_name,
    'preheader',   i.preheader,
    'ask', case when i.ask_title is null then null else jsonb_build_object(
             'title', i.ask_title, 'body', i.ask_body, 'label', i.ask_label, 'url', i.ask_url) end,
    'layout',      to_jsonb(i.layout),
    'poll', case when i.poll_question is null then null else jsonb_build_object(
              'question', i.poll_question, 'options', to_jsonb(i.poll_options)) end,
    -- Migration 74: church public profile details configured by the G-Squad Coordinator.
    'church_profile', (
      select jsonb_build_object(
               'name',      coalesce(s.church_display_name, c.name),
               'service_times', s.service_times,
               'address',   s.church_address,
               'website',   s.church_website,
               'phone',     s.church_phone,
               'email',     s.church_email,
               'instagram', s.social_instagram,
               'youtube',   s.social_youtube,
               'facebook',  s.social_facebook,
               'x',         s.social_x)
      from public.churches c
      left join public.church_settings s on s.church_id = c.id
      where c.id = i.church_id),
    'gatherings', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', p.id, 'name', p.name, 'starts_at', p.starts_at, 'ends_at', p.ends_at,
               'tag', t.newsletter_tag, 'site', s.name, 'excluded', p.id = any (i.excluded))
             order by p.starts_at), '[]')
      from public.projects p
      left join public.project_types t on t.id = p.type_id
      left join public.sites s on s.id = p.site_id
      where p.church_id = i.church_id and p.level = 'church'
        and p.status in ('approved', 'in_progress') and not p.is_sunday_service
        and not exists (select 1 from public.newsletter_issues ni where ni.project_id = p.id)
        and (p.starts_at at time zone 'Europe/London')::date >= i.issue_month
        and (p.starts_at at time zone 'Europe/London')::date < v_next
        and (v_all or not p.id = any (i.excluded))),
    'celebrations', (
      select coalesce(jsonb_agg(c.j order by c.kind, c.month, c.day), '[]') from (
        select x.kind, x.month, x.day,
               jsonb_build_object('kind', x.kind, 'name', x.display_name, 'day', x.day, 'month', x.month)
               || case when v_ids then jsonb_build_object('person_id', x.person_id) else '{}'::jsonb end as j
        from (
          select 'birthday'::text as kind, p.id as person_id, p.first_name || ' ' || left(p.surname, 1) || '.' as display_name,
                 p.birth_day::int as day, p.birth_month::int as month
          from public.people p
          where p.church_id = i.church_id and p.status = 'active' and p.anonymised_at is null
            and p.celebration_opt_in and p.birth_month = extract(month from i.issue_month)
          union all
          select 'anniversary', p.id, p.first_name || ' ' || left(p.surname, 1) || '.', p.anniversary_day, p.anniversary_month
          from public.people p
          where p.church_id = i.church_id and p.status = 'active' and p.anonymised_at is null
            and p.celebration_opt_in and p.anniversary_month = extract(month from i.issue_month)
          union all
          select 'new_member', p.id, p.first_name || ' ' || left(p.surname, 1) || '.',
                 extract(day from p.date_joined)::int, extract(month from p.date_joined)::int
          from public.people p
          where p.church_id = i.church_id and p.status = 'active' and p.anonymised_at is null
            and p.celebration_opt_in and p.date_joined >= v_prev and p.date_joined < i.issue_month
        ) x
      ) c),
    'baptisms', (
      select jsonb_build_object(
               'water',       count(*) filter (where f.water_baptism_date >= v_prev and f.water_baptism_date < i.issue_month),
               'holy_spirit', count(*) filter (where f.holy_spirit_baptism_date >= v_prev and f.holy_spirit_baptism_date < i.issue_month))
      from public.person_faith f where f.church_id = i.church_id),
    'team_updates', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', pi.id, 'unit', u.name, 'body', pi.body, 'excluded', pi.id = any (i.excluded))
             order by u.name), '[]')
      from public.project_inputs pi
      left join public.units u on u.id = pi.unit_id
      where pi.project_id = i.project_id and pi.status = 'received' and nullif(btrim(pi.body), '') is not null
        and (v_all or not pi.id = any (i.excluded))),
    'recognitions', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', r.id, 'letter', v.letter, 'value', v.name,
               'name', p.first_name || ' ' || left(p.surname, 1) || '.',
               'description', r.description, 'excluded', r.id = any (i.excluded))
             || case when v_ids then jsonb_build_object('person_id', p.id) else '{}'::jsonb end
             order by v.sort_order, r.recognised_on), '[]')
      from public.recognitions r
      join public.core_values v on v.id = r.value_id
      join public.people p on p.id = r.person_id
      where r.church_id = i.church_id and r.offered_to_newsletter and r.person_agreed
        and p.status = 'active' and p.anonymised_at is null
        and r.recognised_on >= v_prev and r.recognised_on < i.issue_month
        and (v_all or not r.id = any (i.excluded))),
    'items', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', it.id, 'kind', it.kind, 'title', it.title, 'body', it.body,
               'names_a_person', it.names_a_person, 'agreement_ticked', it.agreement_ticked,
               'link_label', it.link_label, 'link_url', it.link_url)
             order by it.kind, it.position, it.created_at), '[]')
      from public.newsletter_items it where it.issue_id = i.id),
    -- Migration 74: Picture Gallery photos.
    'photos', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', ph.id, 'storage_path', ph.storage_path, 'caption', ph.caption,
               'alt_text', ph.alt_text, 'position', ph.position,
               'identifies_people', ph.identifies_people, 'agreement_ticked', ph.agreement_ticked)
             order by ph.position, ph.created_at), '[]')
      from public.newsletter_photos ph where ph.issue_id = i.id)
  );
end $$;
revoke all on function app.newsletter_content(uuid, text) from public, anon, authenticated;
grant execute on function app.newsletter_content(uuid, text) to service_role;

-- Re-create app.issue_guard whole from migration 62, adding R18 photo consent enforcement.
create or replace function app.issue_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_content_changed boolean;
  v_editor boolean;
  v_in_progress boolean;
  v_version text;
begin
  if tg_op = 'INSERT' then
    if not app.is_system() then
      new.status := 'draft';
      new.coordinator_approved_by := null; new.coordinator_approved_at := null;
      new.pastor_approved_by := null; new.pastor_approved_at := null; new.sent_at := null;
      new.send_now_at := null; new.send_started_at := null; new.send_attempts := 0;
      new.send_error := null; new.sent_as_test := false;
      new.send_live := null; new.approved_version := null;
    end if;
    return new;
  end if;

  if new.project_id <> old.project_id or new.church_id <> old.church_id or new.issue_month <> old.issue_month then
    raise exception 'An issue cannot move' using errcode = '42501';
  end if;

  if old.status = 'sent' then
    raise exception 'A sent issue cannot be changed' using errcode = '23514';
  end if;
  if app.is_system() then
    if new.status = 'sent' and old.status <> 'approved' then
      raise exception 'Only an approved issue can be sent' using errcode = '23514';
    end if;
    if new.status = 'sent' and (
         exists (select 1 from public.newsletter_items i
                 where i.issue_id = new.id and i.names_a_person and not i.agreement_ticked)
         or exists (select 1 from public.newsletter_photos p
                    where p.issue_id = new.id and p.identifies_people and not p.agreement_ticked)
       ) then
      raise exception 'A named item or photo is missing the person''s agreement (R18)' using errcode = '23514';
    end if;
    if new.status = 'sent' then new.sent_at := coalesce(new.sent_at, now()); end if;
    return new;
  end if;
  if new.status = 'sent' then
    raise exception 'Issues are sent by the email job' using errcode = '42501';
  end if;

  v_in_progress := old.send_started_at is not null and old.send_started_at > now() - interval '15 minutes';

  if new.send_now_at is distinct from old.send_now_at then
    if v_in_progress then
      raise exception 'This issue is being sent and cannot be changed' using errcode = '23514';
    end if;
    if new.send_now_at is null or old.status <> 'approved' or new.status <> 'approved'
       or (old.send_now_at is not null and old.send_attempts < 5)
       or not app.has_role('gsquad_coordinator')
       or (to_jsonb(new) - array['send_now_at','updated_at']) <> (to_jsonb(old) - array['send_now_at','updated_at']) then
      raise exception 'Only the G-Squad Coordinator can send an approved issue now' using errcode = '42501';
    end if;
    new.send_now_at := now();
    new.send_attempts := 0;
    return new;
  end if;

  if exists (select 1 from public.newsletter_deliveries d where d.issue_id = old.id and d.person_id is not null)
     or v_in_progress then
    raise exception 'This issue is being sent and cannot be changed' using errcode = '23514';
  end if;
  if (new.send_started_at, new.send_attempts, new.send_error, new.sent_as_test, new.sent_at, new.send_live)
     is distinct from (old.send_started_at, old.send_attempts, old.send_error, old.sent_as_test, old.sent_at, old.send_live) then
    raise exception 'Sending is recorded automatically' using errcode = '42501';
  end if;

  if (new.coordinator_approved_by, new.coordinator_approved_at, new.pastor_approved_by, new.pastor_approved_at, new.approved_version)
     is distinct from (old.coordinator_approved_by, old.coordinator_approved_at, old.pastor_approved_by, old.pastor_approved_at, old.approved_version)
     and new.status = old.status then
    raise exception 'Approvals are recorded automatically' using errcode = '42501';
  end if;

  v_editor := app.has_any_role(array['newsletter_editor','operations_lead']::public.app_role[]);
  v_content_changed := (new.headline, new.standfirst, new.pastor_word, new.pastor_name, new.send_on, new.excluded,
                        new.preheader, new.ask_title, new.ask_body, new.ask_label, new.ask_url, new.layout,
                        new.poll_question, new.poll_options)
                       is distinct from (old.headline, old.standfirst, old.pastor_word, old.pastor_name, old.send_on, old.excluded,
                        old.preheader, old.ask_title, old.ask_body, old.ask_label, old.ask_url, old.layout,
                        old.poll_question, old.poll_options);

  if v_content_changed and not v_editor then
    raise exception 'Only newsletter editors change the content' using errcode = '42501';
  end if;
  if new.send_on is distinct from old.send_on and new.send_on is not null and new.send_on < current_date then
    raise exception 'The send date cannot be in the past' using errcode = '23514';
  end if;

  if v_content_changed and old.status in ('awaiting_pastor', 'approved') then
    new.status := 'awaiting_coordinator';
    new.coordinator_approved_by := null; new.coordinator_approved_at := null;
    new.pastor_approved_by := null; new.pastor_approved_at := null;
    new.send_now_at := null; new.approved_version := null;
    new.send_attempts := 0; new.send_error := null; new.send_started_at := null; new.send_live := null;
    return new;
  end if;

  if new.status = old.status then return new; end if;

  -- R18: every forward step re-checks named items AND photos identifying people.
  if new.status in ('awaiting_coordinator', 'awaiting_pastor', 'approved')
     and (
       exists (select 1 from public.newsletter_items i
               where i.issue_id = new.id and i.names_a_person and not i.agreement_ticked)
       or exists (select 1 from public.newsletter_photos p
                  where p.issue_id = new.id and p.identifies_people and not p.agreement_ticked)
     ) then
    raise exception 'A named item or photo is missing the person''s agreement (R18)' using errcode = '23514';
  end if;

  new.send_now_at := null;

  if new.status = 'awaiting_coordinator' then
    if not v_editor then
      raise exception 'Only newsletter editors submit an issue' using errcode = '42501';
    end if;
    new.coordinator_approved_by := null; new.coordinator_approved_at := null;
    new.pastor_approved_by := null; new.pastor_approved_at := null;
    new.approved_version := null;
  elsif new.status = 'awaiting_pastor' then
    if old.status <> 'awaiting_coordinator' or not app.has_role('gsquad_coordinator') then
      raise exception 'The G-Squad Coordinator approves first' using errcode = '42501';
    end if;
    v_version := app.newsletter_content_version(new.id);
    if new.approved_version is distinct from v_version then
      raise exception 'The issue has changed since you opened it. Look at it again, then approve' using errcode = '40001';
    end if;
    new.coordinator_approved_by := (select auth.uid()); new.coordinator_approved_at := now();
    new.pastor_approved_by := null; new.pastor_approved_at := null;
  elsif new.status = 'approved' then
    if old.status <> 'awaiting_pastor' or not app.has_role('resident_pastor') then
      raise exception 'The Resident Pastor approves after the Coordinator' using errcode = '42501';
    end if;
    v_version := app.newsletter_content_version(new.id);
    if new.approved_version is distinct from v_version then
      raise exception 'The issue has changed since you opened it. Look at it again, then approve' using errcode = '40001';
    end if;
    if old.approved_version is distinct from v_version then
      raise exception 'The issue has changed since the G-Squad Coordinator approved it. Return it to the editors so it is approved again'
        using errcode = '23514';
    end if;
    new.pastor_approved_by := (select auth.uid()); new.pastor_approved_at := now();
    new.coordinator_approved_by := old.coordinator_approved_by; new.coordinator_approved_at := old.coordinator_approved_at;
  elsif new.status = 'draft' then
    if not (v_editor or app.has_any_role(array['gsquad_coordinator','resident_pastor']::public.app_role[])) then
      raise exception 'You cannot return this issue to draft' using errcode = '42501';
    end if;
    new.coordinator_approved_by := null; new.coordinator_approved_at := null;
    new.pastor_approved_by := null; new.pastor_approved_at := null;
    new.approved_version := null;
  end if;
  new.send_attempts := 0; new.send_error := null; new.send_started_at := null; new.send_live := null;
  return new;
end $$;
revoke all on function app.issue_guard() from public, anon, authenticated;
grant execute on function app.issue_guard() to service_role;
