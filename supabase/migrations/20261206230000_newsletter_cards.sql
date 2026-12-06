-- =====================================================================================
-- Migration 61: The Greatness Brief as cards (Paul, 6 Dec 2026).
--
-- The issue becomes an ordered set of cards that editors arrange, add and remove:
--   1. newsletter_issues.layout: the order of the cards. Built-in sections by name
--      (one_ask, pastor, gatherings, teams, celebrations, baptisms, wins) and editors' own
--      cards as 'item:<id>'. NULL means the standard order. A section left out of the list is
--      not in the email. The masthead and "This month at a glance" always come first, and the
--      reactions and footer always last, so they are not in the list.
--   2. Editors' own cards are notice items (newsletter_items), each with an optional button
--      (link_label, link_url). Wins stay together in the Wins card.
--   3. Preview text for the inbox (preheader) and this month's one ask (ask_*), from the
--      design review of the November draft.
-- Links must be https (no javascript: or data: links in an email). The new columns are
-- content: only editors change them, a change after approval sends the issue back to the
-- G-Squad Coordinator, and they are in the content fingerprint the approvers sign (Y01).
-- app.newsletter_content (migration 27) and app.issue_guard (migration 41) are re-created
-- whole with only the marked lines added (applied migrations are never edited).
-- =====================================================================================

-- The names a layout may hold: the built-in sections, or one of the issue's own cards.
create or replace function app.newsletter_layout_ok(p text[]) returns boolean
language sql immutable set search_path = ''
as $$
  -- SECURITY REVIEW 70 (AA05): an empty list (every card taken out) is allowed on purpose.
  select p is null or cardinality(p) = 0 or (
    -- SECURITY REVIEW 69 (Z02): a flat list, counted from 1.
    array_ndims(p) = 1 and array_lower(p, 1) = 1
    and cardinality(p) <= 60
    and cardinality(p) = (select count(distinct x) from unnest(p) x)
    and not exists (
      select 1 from unnest(p) x
      where x is null
         or not (x in ('one_ask','pastor','gatherings','teams','celebrations','baptisms','wins')
                 or x ~ '^item:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')))
$$;
-- Called by the table's checks, so the roles that write issues may run it (pure, no data read).
revoke all on function app.newsletter_layout_ok(text[]) from public, anon;
grant execute on function app.newsletter_layout_ok(text[]) to authenticated, service_role;

-- An https link of a sensible length. SECURITY REVIEW 69 (Z01, Z06): printable ASCII only,
-- the same pattern as safeLink in supabase/functions/_shared/newsletter.ts, so no invisible
-- or right-to-left characters, no spaces, quotes, angle brackets, backquote, backslash or @
-- (which can hide the real host: https://tec.org@other.example/).
create or replace function app.newsletter_link_ok(p text) returns boolean
language sql immutable set search_path = ''
as $$ select p is null or (length(p) <= 500 and p ~ '^https://[\x21\x23-\x26\x28-\x3b\x3d\x3f\x41-\x5b\x5d-\x5f\x61-\x7e]+$') $$;

-- SECURITY REVIEW 69 (Z04): words that show must have something in them, and one-line fields
-- stay on one line (a line break would fake extra lines in the plain-text email).
create or replace function app.newsletter_line_ok(p text, p_multi boolean) returns boolean
language sql immutable set search_path = ''
-- SECURITY REVIEW 70 (AA04): nor invisible or direction-changing characters (non-breaking and
-- zero-width spaces, line and paragraph separators, bidi controls, word joiner, BOM), which
-- make look-alike or blank options and buttons.
as $$ select p is null or (btrim(p) <> '' and (p_multi or p !~ '[\r\n]')
                           and p !~ '[\u00a0\u200b-\u200f\u2028\u2029\u202a-\u202e\u2060\ufeff]') $$;
revoke all on function app.newsletter_link_ok(text) from public, anon;
grant execute on function app.newsletter_link_ok(text) to authenticated, service_role;
revoke all on function app.newsletter_line_ok(text, boolean) from public, anon;
grant execute on function app.newsletter_line_ok(text, boolean) to authenticated, service_role;

alter table public.newsletter_issues
  add column preheader text check (length(preheader) <= 120 and app.newsletter_line_ok(preheader, false)),
  add column ask_title text check (length(ask_title) <= 80 and app.newsletter_line_ok(ask_title, false)),
  add column ask_body  text check (length(ask_body) <= 400 and app.newsletter_line_ok(ask_body, true)),
  add column ask_label text check (length(ask_label) <= 40 and app.newsletter_line_ok(ask_label, false)),
  add column ask_url   text check (app.newsletter_link_ok(ask_url)),
  add column layout    text[] check (app.newsletter_layout_ok(layout)),
  -- A button needs both its words and its link; the ask needs a title for either.
  add constraint newsletter_issues_ask_button check ((ask_label is null) = (ask_url is null)),
  add constraint newsletter_issues_ask_titled check (ask_title is not null or (ask_body is null and ask_label is null));

alter table public.newsletter_items
  add column link_label text check (length(link_label) <= 40 and app.newsletter_line_ok(link_label, false)),
  add column link_url   text check (app.newsletter_link_ok(link_url)),
  add constraint newsletter_items_button check ((link_label is null) = (link_url is null)),
  -- Only a notice (an editors' card) carries a button; wins stay as they were.
  add constraint newsletter_items_button_notice check (link_url is null or kind = 'notice');

-- SECURITY REVIEW 69 (Z05): an item marked as naming a person stays marked. Unticking it would
-- step round R18 (agreement needed) with no record; remove the item and add it again instead.
create or replace function app.newsletter_item_named_stays() returns trigger
language plpgsql set search_path = ''
as $$
begin
  if old.names_a_person and not new.names_a_person and not app.is_system() then
    raise exception 'An item that names a person stays marked. Remove it and add it again if that was a mistake'
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function app.newsletter_item_named_stays() from public, anon, authenticated;
create trigger newsletter_item_named_stays before update of names_a_person on public.newsletter_items
  for each row execute function app.newsletter_item_named_stays();

-- -------------------------------------------------------------------------------------
-- The issue's content (migration 27), with the new fields.
-- -------------------------------------------------------------------------------------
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
    -- Migration 61: preview text, this month's one ask, and the editors' card order.
    'preheader',   i.preheader,
    'ask', case when i.ask_title is null then null else jsonb_build_object(
             'title', i.ask_title, 'body', i.ask_body, 'label', i.ask_label, 'url', i.ask_url) end,
    'layout',      to_jsonb(i.layout),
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
      from public.newsletter_items it where it.issue_id = i.id)
  );
end $$;
revoke all on function app.newsletter_content(uuid, text) from public, anon, authenticated;
grant execute on function app.newsletter_content(uuid, text) to service_role;

-- -------------------------------------------------------------------------------------
-- The approval guard (migration 41), with the new content columns.
-- -------------------------------------------------------------------------------------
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
      new.send_live := null; new.approved_version := null;   -- SECURITY REVIEW 18 (Y01, Y02)
    end if;
    return new;
  end if;

  if new.project_id <> old.project_id or new.church_id <> old.church_id or new.issue_month <> old.issue_month then
    raise exception 'An issue cannot move' using errcode = '42501';
  end if;

  -- Sending is done by the email job (service role) only; a sent issue is final.
  if old.status = 'sent' then
    raise exception 'A sent issue cannot be changed' using errcode = '23514';
  end if;
  if app.is_system() then
    if new.status = 'sent' and old.status <> 'approved' then
      raise exception 'Only an approved issue can be sent' using errcode = '23514';
    end if;
    -- SECURITY REVIEW FIX F06 (R18): re-checked at every step, see below.
    if new.status = 'sent' and exists (select 1 from public.newsletter_items i
               where i.issue_id = new.id and i.names_a_person and not i.agreement_ticked) then
      raise exception 'A named item is missing the person''s agreement (R18)' using errcode = '23514';
    end if;
    if new.status = 'sent' then new.sent_at := coalesce(new.sent_at, now()); end if;
    return new;
  end if;
  if new.status = 'sent' then
    raise exception 'Issues are sent by the email job' using errcode = '42501';
  end if;

  v_in_progress := old.send_started_at is not null and old.send_started_at > now() - interval '15 minutes';

  -- "Send now": the G-Squad Coordinator, on an approved issue, changing nothing else.
  -- Migration 41 (Paul, 2 Dec 2026): the Resident Pastor approves but does not send.
  -- SECURITY REVIEW 18 (Y08): also "Try again" once sending has given up (5 attempts), even
  -- part-sent: nobody could restart such an issue, and it stayed approved and unsent for good.
  -- Checked before the "already received" lock below, which would refuse it.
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

  -- Migration 27: once sending has begun, or anyone has received the issue, it is fixed.
  if exists (select 1 from public.newsletter_deliveries d where d.issue_id = old.id and d.person_id is not null)
     or v_in_progress then
    raise exception 'This issue is being sent and cannot be changed' using errcode = '23514';
  end if;
  -- The sending job's own columns.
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
  -- Migration 61: preview text, the one ask and the card order are content too.
  v_content_changed := (new.headline, new.standfirst, new.pastor_word, new.pastor_name, new.send_on, new.excluded,
                        new.preheader, new.ask_title, new.ask_body, new.ask_label, new.ask_url, new.layout)
                       is distinct from (old.headline, old.standfirst, old.pastor_word, old.pastor_name, old.send_on, old.excluded,
                        old.preheader, old.ask_title, old.ask_body, old.ask_label, old.ask_url, old.layout);

  if v_content_changed and not v_editor then
    raise exception 'Only newsletter editors change the content' using errcode = '42501';
  end if;
  if new.send_on is distinct from old.send_on and new.send_on is not null and new.send_on < current_date then
    raise exception 'The send date cannot be in the past' using errcode = '23514';
  end if;

  -- An edit after any approval sends the issue back to the Coordinator.
  if v_content_changed and old.status in ('awaiting_pastor', 'approved') then
    new.status := 'awaiting_coordinator';
    new.coordinator_approved_by := null; new.coordinator_approved_at := null;
    new.pastor_approved_by := null; new.pastor_approved_at := null;
    new.send_now_at := null; new.approved_version := null;
    new.send_attempts := 0; new.send_error := null; new.send_started_at := null; new.send_live := null;
    return new;
  end if;

  if new.status = old.status then return new; end if;

  -- SECURITY REVIEW FIX F06 (R18): every forward step re-checks named items.
  if new.status in ('awaiting_coordinator', 'awaiting_pastor', 'approved')
     and exists (select 1 from public.newsletter_items i
                 where i.issue_id = new.id and i.names_a_person and not i.agreement_ticked) then
    raise exception 'A named item is missing the person''s agreement (R18)' using errcode = '23514';
  end if;

  -- Leaving "approved" in any direction cancels a pending "Send now".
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
    -- SECURITY REVIEW 18 (Y01): the Coordinator approves the version they were shown.
    v_version := app.newsletter_content_version(new.id);
    if new.approved_version is distinct from v_version then
      raise exception 'The issue has changed since you opened it. Look at it again, then approve' using errcode = '40001';
    end if;
    new.coordinator_approved_by := (select auth.uid()); new.coordinator_approved_at := now();
    new.pastor_approved_by := null; new.pastor_approved_at := null;   -- F10: cannot be pre-filled
  elsif new.status = 'approved' then
    if old.status <> 'awaiting_pastor' or not app.has_role('resident_pastor') then
      raise exception 'The Resident Pastor approves after the Coordinator' using errcode = '42501';
    end if;
    -- SECURITY REVIEW 18 (Y01, R17): the Resident Pastor approves the version they were shown,
    -- and it must be the one the Coordinator approved. A team update, recognition or gathering
    -- that arrived or changed in between would otherwise go out without the Coordinator's
    -- approval (and, if it changed after the page was opened, without the Pastor's either).
    v_version := app.newsletter_content_version(new.id);
    if new.approved_version is distinct from v_version then
      raise exception 'The issue has changed since you opened it. Look at it again, then approve' using errcode = '40001';
    end if;
    if old.approved_version is distinct from v_version then
      raise exception 'The issue has changed since the G-Squad Coordinator approved it. Return it to the editors so it is approved again'
        using errcode = '23514';
    end if;
    new.pastor_approved_by := (select auth.uid()); new.pastor_approved_at := now();
    -- F10: the Coordinator's approval record cannot be rewritten by the second approver.
    new.coordinator_approved_by := old.coordinator_approved_by; new.coordinator_approved_at := old.coordinator_approved_at;
  elsif new.status = 'draft' then
    if not (v_editor or app.has_any_role(array['gsquad_coordinator','resident_pastor']::public.app_role[])) then
      raise exception 'You cannot return this issue to draft' using errcode = '42501';
    end if;
    new.coordinator_approved_by := null; new.coordinator_approved_at := null;
    new.pastor_approved_by := null; new.pastor_approved_at := null;
    new.approved_version := null;
  end if;
  -- A fresh approval round starts with a clean sending record (and no fixed mode, Y02).
  new.send_attempts := 0; new.send_error := null; new.send_started_at := null; new.send_live := null;
  return new;
end $$;
revoke all on function app.issue_guard() from public, anon, authenticated;
grant execute on function app.issue_guard() to service_role;
