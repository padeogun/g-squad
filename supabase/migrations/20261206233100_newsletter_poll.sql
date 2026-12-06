-- =====================================================================================
-- Migration 62: "You choose next month", the Greatness Brief's poll (Paul, 6 Dec 2026).
--
-- Editors set a question and two or three options. Each member's email carries one personal
-- link per option (like the reactions): the link opens the app's confirmation page and only
-- Confirm records the choice, so a mail scanner opening links changes nothing. One choice per
-- member per issue; choosing again changes it. Editors and approvers see counts per option
-- only, never who chose what (newsletter_issue_stats). The table is like newsletter_reactions:
-- RLS on, no policies, no API access; only the email-link Edge Function (service role) writes.
--
-- Re-created whole with only the marked lines changed (applied migrations are never edited):
-- app.newsletter_layout_ok, app.newsletter_content, app.issue_guard (migration 61);
-- newsletter_next_recipients, redeem_email_link, peek_email_link, newsletter_issue_stats
-- (migration 27); export_person (migration 55: the member's own votes in their export).
-- =====================================================================================

-- Two or three options, each a short line with words in it, no repeats.
create or replace function app.newsletter_poll_options_ok(p text[]) returns boolean
language sql immutable set search_path = ''
as $$
  select p is null or (
    array_ndims(p) = 1 and array_lower(p, 1) = 1
    and cardinality(p) between 2 and 3
    and cardinality(p) = (select count(distinct lower(btrim(x))) from unnest(p) x)
    and not exists (select 1 from unnest(p) x
                    where x is null or length(x) > 40 or not app.newsletter_line_ok(x, false)))
$$;
revoke all on function app.newsletter_poll_options_ok(text[]) from public, anon;
grant execute on function app.newsletter_poll_options_ok(text[]) to authenticated, service_role;

alter table public.newsletter_issues
  add column poll_question text check (length(poll_question) <= 120 and app.newsletter_line_ok(poll_question, false)),
  add column poll_options  text[] check (app.newsletter_poll_options_ok(poll_options)),
  add constraint newsletter_issues_poll_whole check ((poll_question is null) = (poll_options is null));

-- A vote link names its option (1 to 3).
alter table public.email_link_tokens
  add column poll_option smallint check (poll_option between 1 and 3),
  add constraint email_link_tokens_vote check ((purpose = 'vote') = (poll_option is not null));

create table public.newsletter_poll_votes (
  church_id    uuid not null,
  issue_id     uuid not null,
  person_id    uuid not null,
  poll_option  smallint not null check (poll_option between 1 and 3),
  voted_at     timestamptz not null default now(),
  primary key (issue_id, person_id),
  foreign key (church_id, issue_id)  references public.newsletter_issues(church_id, id) on delete cascade,
  foreign key (church_id, person_id) references public.people(church_id, id) on delete cascade
);
create index newsletter_poll_votes_person on public.newsletter_poll_votes (person_id);
alter table public.newsletter_poll_votes enable row level security;
revoke all on public.newsletter_poll_votes from public, anon, authenticated;

-- -------------------------------------------------------------------------------------
-- The card name (migration 61, with 'poll').
-- -------------------------------------------------------------------------------------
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
         or not (x in ('one_ask','pastor','gatherings','teams','celebrations','baptisms','wins','poll')   -- migration 62: poll
                 or x ~ '^item:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')))
$$;

-- -------------------------------------------------------------------------------------
-- The issue's content (migration 61, with the poll).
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
    -- Migration 62: "You choose next month".
    'poll', case when i.poll_question is null then null else jsonb_build_object(
              'question', i.poll_question, 'options', to_jsonb(i.poll_options)) end,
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
-- The approval guard (migration 61, with the poll as content).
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
                        new.preheader, new.ask_title, new.ask_body, new.ask_label, new.ask_url, new.layout,
                        new.poll_question, new.poll_options)   -- migration 62
                       is distinct from (old.headline, old.standfirst, old.pastor_word, old.pastor_name, old.send_on, old.excluded,
                        old.preheader, old.ask_title, old.ask_body, old.ask_label, old.ask_url, old.layout,
                        old.poll_question, old.poll_options);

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

-- -------------------------------------------------------------------------------------
-- Personal links (migration 27, with a vote link per option).
-- -------------------------------------------------------------------------------------
create or replace function public.newsletter_next_recipients(p_issue uuid, p_limit integer default 50)
returns table (person_id uuid, email text, first_name text, links jsonb)
language plpgsql security definer set search_path = ''
as $$
declare
  i public.newsletter_issues;
  v_live_now boolean;
  v_gatherings uuid[];
  r record;
  v_links jsonb;
  v_tok text;
  g uuid;
  x public.reaction_kind;
  v_poll_options int := 0;   -- migration 62
  o int;
  v_limit int := least(greatest(coalesce(p_limit, 50), 1), 100);
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  select * into i from public.newsletter_issues where id = p_issue;
  if not found or i.status <> 'approved' or i.send_started_at is null or i.send_live is null then
    raise exception 'This issue is not being sent' using errcode = '23514';
  end if;
  select s.newsletter_live into v_live_now from public.church_settings s where s.church_id = i.church_id;

  if not i.send_live then
    for r in
      select t.addr from unnest(app.newsletter_test_list(i.church_id)) as t(addr)
      where not exists (select 1 from public.newsletter_deliveries d where d.issue_id = p_issue and d.test_address = t.addr)
      order by t.addr
      limit v_limit
    loop
      insert into public.newsletter_deliveries (church_id, issue_id, test_address) values (i.church_id, i.id, r.addr);
      person_id := null; email := r.addr; first_name := null; links := null;
      return next;
    end loop;
    return;
  end if;

  if not coalesce(v_live_now, false) then
    raise exception 'Sending to members was switched off' using errcode = '23514';
  end if;

  select coalesce(array_agg((g2 ->> 'id')::uuid), '{}') into v_gatherings
  from jsonb_array_elements(app.newsletter_send_content(p_issue) -> 'gatherings') g2;
  -- Migration 62: vote links only for a poll that is in the approved email (its card in the
  -- layout, or the standard layout).
  select coalesce(jsonb_array_length(c -> 'poll' -> 'options'), 0) into v_poll_options
  from (select app.newsletter_send_content(p_issue) as c) q
  where jsonb_typeof(c -> 'poll') = 'object'
    and (jsonb_typeof(c -> 'layout') is distinct from 'array' or c -> 'layout' ? 'poll');
  v_poll_options := least(coalesce(v_poll_options, 0), 3);

  for r in
    select p.id, p.email, p.first_name from public.people p
    where p.church_id = i.church_id and p.status = 'active' and p.newsletter_subscribed
      and p.email is not null and p.anonymised_at is null
      and not exists (select 1 from public.newsletter_deliveries d where d.issue_id = p_issue and d.person_id = p.id)
    order by p.id
    limit v_limit
  loop
    insert into public.newsletter_deliveries (church_id, issue_id, person_id) values (i.church_id, i.id, r.id);
    v_links := '{}'::jsonb;
    -- 64 hex characters from two random UUIDs (244 random bits): matches redeem_email_link's pattern.
    v_tok := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
    insert into public.email_link_tokens (token_hash, church_id, person_id, issue_id, purpose, expires_at)
    values (pg_catalog.sha256(pg_catalog.convert_to(v_tok, 'UTF8')), i.church_id, r.id, i.id, 'unsubscribe', now() + interval '60 days');
    v_links := v_links || jsonb_build_object('unsubscribe', v_tok);
    foreach x in array enum_range(null::public.reaction_kind) loop
      v_tok := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
      insert into public.email_link_tokens (token_hash, church_id, person_id, issue_id, purpose, reaction, expires_at)
      values (pg_catalog.sha256(pg_catalog.convert_to(v_tok, 'UTF8')), i.church_id, r.id, i.id, 'react', x, now() + interval '60 days');
      v_links := jsonb_set(v_links, array['react'], coalesce(v_links -> 'react', '{}'::jsonb) || jsonb_build_object(x::text, v_tok));
    end loop;
    foreach g in array v_gatherings loop
      v_tok := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
      insert into public.email_link_tokens (token_hash, church_id, person_id, issue_id, purpose, target_project, expires_at)
      values (pg_catalog.sha256(pg_catalog.convert_to(v_tok, 'UTF8')), i.church_id, r.id, i.id, 'rsvp', g, now() + interval '60 days');
      v_links := jsonb_set(v_links, array['rsvp'], coalesce(v_links -> 'rsvp', '{}'::jsonb) || jsonb_build_object(g::text, v_tok));
    end loop;
    for o in 1 .. v_poll_options loop
      v_tok := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
      insert into public.email_link_tokens (token_hash, church_id, person_id, issue_id, purpose, poll_option, expires_at)
      values (pg_catalog.sha256(pg_catalog.convert_to(v_tok, 'UTF8')), i.church_id, r.id, i.id, 'vote', o, now() + interval '60 days');
      v_links := jsonb_set(v_links, array['vote'], coalesce(v_links -> 'vote', '{}'::jsonb) || jsonb_build_object(o::text, v_tok));
    end loop;
    person_id := r.id; email := r.email; first_name := r.first_name; links := v_links;
    return next;
  end loop;
end $$;
revoke all on function public.newsletter_next_recipients(uuid, integer) from public, anon, authenticated;
grant execute on function public.newsletter_next_recipients(uuid, integer) to service_role;

create or replace function public.redeem_email_link(p_token text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  t public.email_link_tokens%rowtype;
begin
  -- SECURITY REVIEW FIX F13: defence in depth on top of the EXECUTE grant: refuse any caller
  -- with a signed-in or anonymous API identity, so only the service role / jobs can redeem.
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  -- Tokens are URL-safe random strings; reject anything else before hashing.
  if p_token is null or length(p_token) < 32 or length(p_token) > 256 or p_token !~ '^[A-Za-z0-9_-]+$' then
    return 'invalid';
  end if;
  select * into t from public.email_link_tokens
  where token_hash = pg_catalog.sha256(pg_catalog.convert_to(p_token, 'UTF8'));   -- core SHA-256, no extension needed
  if not found or t.expires_at < now() or not app.email_link_usable(t) then   -- SECURITY REVIEW 18 (Y12)
    return 'invalid';
  end if;
  if t.purpose = 'rsvp' then
    insert into public.newsletter_rsvps (church_id, project_id, person_id, issue_id)
    values (t.church_id, t.target_project, t.person_id, t.issue_id)
    on conflict do nothing;
  elsif t.purpose = 'react' then
    insert into public.newsletter_reactions (church_id, issue_id, person_id, reaction)
    values (t.church_id, t.issue_id, t.person_id, t.reaction)
    on conflict do nothing;
  elsif t.purpose = 'vote' then
    -- Migration 62: one choice per member per issue; tapping another option changes it.
    insert into public.newsletter_poll_votes (church_id, issue_id, person_id, poll_option)
    values (t.church_id, t.issue_id, t.person_id, t.poll_option)
    on conflict (issue_id, person_id) do update set poll_option = excluded.poll_option, voted_at = now();
  else
    update public.people set newsletter_subscribed = false where id = t.person_id;
  end if;
  update public.email_link_tokens set used_at = coalesce(used_at, now()) where token_hash = t.token_hash;
  return t.purpose::text;
end $$;
revoke all on function public.redeem_email_link(text) from public, anon, authenticated;
grant execute on function public.redeem_email_link(text) to service_role;

create or replace function public.peek_email_link(p_token text) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  t public.email_link_tokens%rowtype;
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  if p_token is null or length(p_token) < 32 or length(p_token) > 256 or p_token !~ '^[A-Za-z0-9_-]+$' then
    return jsonb_build_object('purpose', 'invalid');
  end if;
  select * into t from public.email_link_tokens
  where token_hash = pg_catalog.sha256(pg_catalog.convert_to(p_token, 'UTF8'));
  if not found or t.expires_at < now() or not app.email_link_usable(t) then
    return jsonb_build_object('purpose', 'invalid');
  end if;
  return jsonb_build_object(
    'purpose',  t.purpose,
    'reaction', t.reaction,
    'event',    (select p.name from public.projects p where p.id = t.target_project),
    -- Migration 62: the words of the option this link chooses.
    'option',   (select i.poll_options[t.poll_option] from public.newsletter_issues i where i.id = t.issue_id),
    'used',     t.used_at is not null);
end $$;
revoke all on function public.peek_email_link(text) from public, anon, authenticated;
grant execute on function public.peek_email_link(text) to service_role;

-- -------------------------------------------------------------------------------------
-- Counts only (migration 27, with votes per option).
-- -------------------------------------------------------------------------------------
create or replace function public.newsletter_issue_stats(p_issue uuid)
returns table (item text, label text, total integer)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not app.has_any_role(array['newsletter_editor','gsquad_coordinator','resident_pastor',
                                'operations_lead']::public.app_role[])
     or not exists (select 1 from public.newsletter_issues i
                    where i.id = p_issue and i.church_id = app.current_church_id()) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  return query
    select 'delivered'::text, 'Received'::text, count(*)::int
    from public.newsletter_deliveries d where d.issue_id = p_issue
      and d.provider_id is not null   -- SECURITY REVIEW 18 (Y03): accepted by the email service
    union all
    select 'rsvp'::text, pr.name, count(r.person_id)::int
    from public.newsletter_rsvps r join public.projects pr on pr.id = r.project_id
    where r.issue_id = p_issue group by pr.name
    union all
    select 'reaction', x.reaction::text, count(*)::int
    from public.newsletter_reactions x where x.issue_id = p_issue group by x.reaction
    union all
    -- Migration 62: poll votes per option, counts only (never who chose what).
    select 'poll'::text, coalesce(i.poll_options[v.poll_option], 'Option ' || v.poll_option), count(*)::int
    from public.newsletter_poll_votes v join public.newsletter_issues i on i.id = v.issue_id
    where v.issue_id = p_issue group by v.poll_option, i.poll_options;
end $$;
revoke all on function public.newsletter_issue_stats(uuid) from public, anon;
grant execute on function public.newsletter_issue_stats(uuid) to authenticated, service_role;

-- -------------------------------------------------------------------------------------
-- Subject access export (latest definition, with the member's own poll votes).
-- -------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.export_person(p_person uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v jsonb;
begin
  if not (app.has_role('operations_lead') or app.has_role('resident_pastor'))
     or not exists (select 1 from public.people p where p.id = p_person and p.church_id = app.current_church_id()) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'person',        (select to_jsonb(p) - 'created_by' from public.people p where p.id = p_person),
    'memberships',   (select coalesce(jsonb_agg(to_jsonb(m)), '[]') from public.unit_memberships m where m.person_id = p_person),
    'holidays',      (select coalesce(jsonb_agg(to_jsonb(h)), '[]') from public.holidays h where h.person_id = p_person),
    'assignments',   (select coalesce(jsonb_agg(to_jsonb(a) - 'override_reason'), '[]') from public.assignments a where a.person_id = p_person),
    'one_to_ones',   case when app.has_role('resident_pastor')
                          then (select coalesce(jsonb_agg(to_jsonb(o)), '[]') from public.one_to_ones o where o.person_id = p_person)
                     end,
    'one_to_one_walk', case when app.has_role('resident_pastor')
                          then (select coalesce(jsonb_agg(to_jsonb(w)), '[]') from public.one_to_one_walk w
                                join public.one_to_ones o on o.id = w.one_to_one_id where o.person_id = p_person)
                     end,
    'one_to_one_answers', case when app.has_role('resident_pastor')
                          then (select coalesce(jsonb_agg(jsonb_build_object('question', q.question, 'answer', a.answer, 'quarter', o.quarter_start)), '[]')
                                from public.one_to_one_answers a
                                join public.one_to_ones o on o.id = a.one_to_one_id
                                join public.one_to_one_prompts q on q.id = a.prompt_id
                                where o.person_id = p_person)
                     end,
    'faith',         case when app.can_see_faith(p_person)
                          then (select to_jsonb(f) from public.person_faith f where f.person_id = p_person)
                     end,
    'pastoral_notes', case when app.has_role('resident_pastor')
                          then (select coalesce(jsonb_agg(to_jsonb(n)), '[]') from public.pastoral_notes n where n.person_id = p_person)
                     end,
    'recognitions',  (select coalesce(jsonb_agg(to_jsonb(r)), '[]') from public.recognitions r where r.person_id = p_person),
    'newsletter_rsvps', (select coalesce(jsonb_agg(to_jsonb(r)), '[]') from public.newsletter_rsvps r where r.person_id = p_person),
    'newsletter_reactions', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.newsletter_reactions x where x.person_id = p_person),
    -- Migration 62 (SECURITY REVIEW 70 AA02): in words, so the member can read it.
    'newsletter_poll_votes', (select coalesce(jsonb_agg(jsonb_build_object(
                                 'issue_month', i.issue_month, 'question', i.poll_question,
                                 'chose', i.poll_options[x.poll_option], 'on', x.voted_at::date) order by i.issue_month), '[]')
                              from public.newsletter_poll_votes x join public.newsletter_issues i on i.id = x.issue_id
                              where x.person_id = p_person),
    -- Migration 27: which issues were emailed to them, and when.
    'newsletter_deliveries', (select coalesce(jsonb_agg(jsonb_build_object('issue_month', i.issue_month, 'sent_at', d.sent_at)), '[]')
                              from public.newsletter_deliveries d join public.newsletter_issues i on i.id = d.issue_id
                              where d.person_id = p_person and d.provider_id is not null),   -- Y03: confirmed only
    'checkin_flags',    (select coalesce(jsonb_agg(to_jsonb(cf)), '[]') from public.checkin_flags cf where cf.person_id = p_person),
    'community_roles',  (select coalesce(jsonb_agg(to_jsonb(c)), '[]') from public.community_support_roles c where c.person_id = p_person),
    -- Migration 34: settling-in steps, courses completed, and pairings (the other person by name only).
    'settling_in',      (select coalesce(jsonb_agg(jsonb_build_object('step', s.step, 'done_on', s.done_on) order by s.done_on), '[]')
                         from public.assimilation_steps s where s.person_id = p_person),
    'courses',          (select coalesce(jsonb_agg(jsonb_build_object('course', t.name, 'completed_on', c.completed_on) order by c.completed_on), '[]')
                         from public.course_completions c join public.course_types t on t.id = c.course_type_id
                         where c.person_id = p_person
                           -- SECURITY REVIEW 26 (T01), all courses the same (25 Nov 2026): only for
                           -- a caller who may see the member's faith, as for 'faith' above.
                           and app.can_see_faith(p_person)),
    'pairings',         (select coalesce(jsonb_agg(jsonb_build_object(
                           'kind', mm.kind, 'role', case when mm.person_id = p_person then 'supported by' else 'supporting' end,
                           'other_person', (select o.first_name || ' ' || o.surname from public.people o
                                            where o.id = case when mm.person_id = p_person then mm.mentor_person_id else mm.person_id end),
                           'started_on', mm.started_on, 'ended_on', mm.ended_on) order by mm.started_on), '[]')
                         from public.member_mentors mm where mm.person_id = p_person or mm.mentor_person_id = p_person),
    -- Migration 35: leadership stage history, and pathway stages only for a caller who may
    -- see the member's faith (treated like the faith fields, decision of 25 Nov 2026).
    'leadership_stages', (select coalesce(jsonb_agg(jsonb_build_object(
                            'team', u.name, 'from', fs.name, 'to', ts.name, 'changed_on', c.changed_on) order by c.changed_on, c.changed_at), '[]')
                          from public.leadership_stage_changes c
                          join public.units u on u.id = c.unit_id
                          left join public.leadership_stages fs on fs.id = c.from_stage_id
                          left join public.leadership_stages ts on ts.id = c.to_stage_id
                          where c.person_id = p_person),
    'pathway',          case when app.can_see_faith(p_person)
                          then (select coalesce(jsonb_agg(jsonb_build_object('stage', s.name, 'reached_on', x.reached_on)
                                                          order by x.reached_on, x.recorded_at), '[]')
                                from public.person_pathway x join public.pathway_stages s on s.id = x.stage_id
                                where x.person_id = p_person)
                     end,
    -- Migration 36: events attended and planning committee seats.
    -- SECURITY REVIEW 28 (Ann A01): maturity events only for a caller who may see the
    -- member's faith (the Resident Pastor) and the Operations Lead (decision of 27 Nov 2026).
    'events_attended', (select coalesce(jsonb_agg(jsonb_build_object('event', p.name, 'attended_on', ea.attended_on)
                                                  order by ea.attended_on), '[]')
                        from public.event_attendance ea join public.projects p on p.id = ea.project_id
                        where ea.person_id = p_person
                          and (app.can_see_faith(p_person) or app.has_role('operations_lead')   -- Ops Lead: decision of 27 Nov 2026
                               or not app.is_maturity_event(ea.project_id))),
    'committees',      (select coalesce(jsonb_agg(jsonb_build_object('event', p.name, 'role', cm.role) order by p.starts_at), '[]')
                        from public.project_committee_members cm join public.projects p on p.id = cm.project_id
                        where cm.person_id = p_person),
    -- Migration 43: action points and milestones given to them as a committee member.
    'committee_tasks', (select coalesce(jsonb_agg(t.x order by t.due_on nulls last), '[]') from (
                          select a.due_on, jsonb_build_object('project', p.name, 'task', a.description, 'due_on', a.due_on, 'status', a.status) as x
                            from public.event_plan_actions a join public.projects p on p.id = a.project_id
                           where a.person_id = p_person
                          union all
                          select m.due_on, jsonb_build_object('project', p.name, 'task', m.title, 'due_on', m.due_on, 'done_on', m.done_on)
                            from public.project_milestones m join public.projects p on p.id = m.project_id
                           where m.person_id = p_person) t),
    -- Migration 51 (review 54, Q07): on the newsletter team, and what they help with.
    'newsletter_team', (select jsonb_build_object('helps_with', t.contribution, 'added_on', t.created_at::date)
                          from public.newsletter_team t where t.person_id = p_person),
    -- Migration 53 (review 56, S05): notices that name this member (as a linked leader).
    'leader_notices', (select coalesce(jsonb_agg(jsonb_build_object('kind', n.kind, 'on', n.created_at::date)), '[]'::jsonb)
                         from public.leader_notices n
                        where n.detail->>'member_id' = p_person::text or n.detail->>'previous_member_id' = p_person::text)
  ) into v;
  perform app.audit('export_person', 'people', p_person);
  return v;
end $function$;
