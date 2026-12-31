-- =====================================================================================
-- Migration 95: the Congress companion (Paul, 31 Dec 2026: "New companion linked to Planner",
-- then "Commence with the app build").
--
-- A few phone pages for G-Squad members on the day of a Congress, opened from a personal link.
-- Members never sign in, so the random token in the link is the only proof, as for the links in
-- The Greatness Brief: the database keeps only its SHA-256 hash.
--
--   The date is tentative, so nothing here holds a date. Everything follows the event in the
--   Planner: card times are minutes from its start, and links and clean-up count from its end.
--
--   congress_companions  one row per event that uses the companion: place, theme, which card is
--                        showing, and whether members' links are open
--   congress_cards       the words on each card, which the event's managers can change
--   congress_guests      who is invited: coming, table, new / serving / leading
--   congress_links       hashes of each guest's links (a printed code and a sent link may both work)
--   congress_steps       a next step, ONLY where the member chose to tell their Team Lead
--   congress_huddles     one answer per team, and the leadership's reply
--   congress_feedback    ASHLIE card and feedback. No name, no guest, no time: see below
--   congress_care        "I'd like a pastor to contact me", read only through a logged function
--
-- Whoever makes a link holds a working copy of it (review 115 R01), so a link never shows what its
-- member sent: no next step, no request for a pastor, not even that feedback was given. The
-- member's own phone remembers those.
--
-- What never reaches the server: personal notes, the dimension a member chose, and a next step
-- they keep to themselves. The page keeps those on the phone.
--
-- Access: no table has a policy, on purpose. Leaders use the functions below, each of which checks
-- who is asking; members' pages use public.congress_member, which only the server may call (the
-- congress-link Edge Function). None is on the support view's list (migration 73).
-- ASHLIE answers are shown as written: never scored, rated or compared (R20).
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- Tables
-- -------------------------------------------------------------------------------------
-- The cards in the order of the day. 'pause' (phones away) has no place in the order.
create or replace function app.congress_position(p_key text) returns integer
language sql immutable set search_path = ''
as $$
  select array_position(array['before','door','table','ashlie','word','huddle','step','declare','after'], p_key)
$$;

create table public.congress_companions (
  project_id    uuid primary key,
  church_id     uuid not null references public.churches(id) on delete restrict,
  place         text check (length(place) <= 200),
  theme         text check (length(theme) <= 80),
  stage         text not null default 'before' check (stage = 'pause' or app.congress_position(stage) is not null),
  -- The furthest card shown so far. Moving back, or to "phones away", never takes earlier cards
  -- from a member who is still on one.
  reached       integer not null default 1 check (reached between 1 and 9),
  is_open       boolean not null default false,
  -- Who said that the privacy notice covers this (or that only sample members are invited).
  confirmed_by  uuid references public.app_users(id) on delete set null,
  confirmed_at  timestamptz,
  -- Set when results are first shown: no more feedback after that, even if the event's dates are
  -- changed, so nobody can compare results before and after one person answers (R02).
  results_shown boolean not null default false,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (church_id, project_id),
  foreign key (church_id, project_id) references public.projects(church_id, id) on delete cascade
);
comment on table public.congress_companions is 'Events that use the members'' Congress companion (migration 95). Functions only.';
create trigger congress_companions_touch before update on public.congress_companions
  for each row execute function app.touch_updated_at();

create table public.congress_cards (
  project_id  uuid not null references public.congress_companions(project_id) on delete cascade,
  church_id   uuid not null references public.churches(id) on delete restrict,
  key         text not null check (key = 'pause' or app.congress_position(key) is not null),
  -- Minutes from the event's start (before it: negative). Null: no time is shown.
  minutes     integer check (minutes between -1440 and 4320),
  title       text not null check (length(btrim(title)) between 1 and 80),
  subtitle    text check (length(subtitle) <= 160),
  body        text check (length(body) <= 4000),
  questions   jsonb not null default '{}' check (jsonb_typeof(questions) = 'object' and length(questions::text) <= 2000),
  primary key (project_id, key)
);
create index congress_cards_church on public.congress_cards (church_id);
comment on table public.congress_cards is 'The words on each companion card, one set per event (migration 95). No personal data.';

create table public.congress_guests (
  id             uuid primary key default gen_random_uuid(),
  church_id      uuid not null references public.churches(id) on delete restrict,
  project_id     uuid not null,
  person_id      uuid not null,
  coming         boolean,                                      -- null: not answered
  part           text check (part in ('new','serving','leading')),
  table_no       smallint check (table_no between 1 and 100),
  feedback_sent  boolean not null default false,               -- that it was sent, never what it said
  -- Asked to be removed: the row stays, emptied, so "invite everyone" doesn't bring them back and
  -- they can't answer twice (review 115 S04). It goes with the others after 45 days.
  removed        boolean not null default false,
  unique (project_id, person_id),
  foreign key (church_id, project_id) references public.congress_companions(church_id, project_id) on delete cascade,
  foreign key (church_id, person_id) references public.people(church_id, id) on delete cascade
);
create index congress_guests_person on public.congress_guests (person_id);
create index congress_guests_church on public.congress_guests (church_id);
comment on table public.congress_guests is 'Members invited to a Congress (migration 95). Removed 45 days after it.';

create table public.congress_links (
  token_hash  bytea primary key check (octet_length(token_hash) = 32),
  church_id   uuid not null references public.churches(id) on delete restrict,
  guest_id    uuid not null references public.congress_guests(id) on delete cascade,
  created_by  uuid references public.app_users(id) on delete set null,
  created_at  timestamptz not null default now()
);
create index congress_links_guest on public.congress_links (guest_id, created_at);
create index congress_links_church on public.congress_links (church_id);
comment on table public.congress_links is 'SHA-256 of each personal companion link (migration 95). The link itself is never kept.';

create table public.congress_steps (
  id           uuid primary key default gen_random_uuid(),
  church_id    uuid not null references public.churches(id) on delete restrict,
  project_id   uuid not null,
  person_id    uuid not null,
  step         text not null check (step in ('kyc','teci','one','gc','story','grow')),
  progress     text check (progress in ('done','yet','help')),   -- the member's own word, later
  shared_at    timestamptz not null default now(),
  followed_at  timestamptz,
  followed_by  uuid references public.app_users(id) on delete set null,
  unique (project_id, person_id),
  foreign key (church_id, project_id) references public.congress_companions(church_id, project_id) on delete cascade,
  foreign key (church_id, person_id) references public.people(church_id, id) on delete cascade
);
create index congress_steps_person on public.congress_steps (person_id);
create index congress_steps_church on public.congress_steps (church_id);
comment on table public.congress_steps is 'Next steps members chose to tell their Team Lead (migration 95). One kept private is never sent.';

create table public.congress_huddles (
  id           uuid primary key default gen_random_uuid(),
  church_id    uuid not null references public.churches(id) on delete restrict,
  project_id   uuid not null,
  unit_id      uuid not null,
  attempt      text not null check (length(btrim(attempt)) between 1 and 600),
  strengthen   text not null check (length(btrim(strengthen)) between 1 and 600),
  reply        text check (length(reply) <= 1000),
  replied_by   uuid references public.app_users(id) on delete set null,
  replied_at   timestamptz,
  unique (project_id, unit_id),
  foreign key (church_id, project_id) references public.congress_companions(church_id, project_id) on delete cascade,
  foreign key (church_id, unit_id) references public.units(church_id, id) on delete cascade
);
create index congress_huddles_unit on public.congress_huddles (unit_id);
create index congress_huddles_church on public.congress_huddles (church_id);
comment on table public.congress_huddles is 'One answer from each team at a Congress, and the reply (migration 95). Says nothing of who typed it.';

-- No person, guest or time, so an answer cannot be traced to a member through the app.
create table public.congress_feedback (
  id          uuid primary key default gen_random_uuid(),     -- random, so it says nothing of the order
  church_id   uuid not null references public.churches(id) on delete restrict,
  project_id  uuid not null,
  unit_id     uuid,
  rate        smallint not null check (rate between 1 and 5),  -- the day itself, never a value
  ashlie      text check (length(ashlie) <= 600),
  keep        text check (length(keep) <= 600),
  change      text check (length(change) <= 600),
  foreign key (church_id, project_id) references public.congress_companions(church_id, project_id) on delete cascade,
  foreign key (unit_id) references public.units(id) on delete set null
);
create index congress_feedback_project on public.congress_feedback (project_id);
create index congress_feedback_unit on public.congress_feedback (unit_id);
create index congress_feedback_church on public.congress_feedback (church_id);
comment on table public.congress_feedback is 'ASHLIE cards and feedback without names (migration 95). Shown for five or more people only.';

create table public.congress_care (
  id          uuid primary key default gen_random_uuid(),
  church_id   uuid not null references public.churches(id) on delete restrict,
  project_id  uuid not null,
  person_id   uuid not null,
  asked_at    timestamptz not null default now(),
  unique (project_id, person_id),
  foreign key (church_id, project_id) references public.congress_companions(church_id, project_id) on delete cascade,
  foreign key (church_id, person_id) references public.people(church_id, id) on delete cascade
);
create index congress_care_person on public.congress_care (person_id);
create index congress_care_church on public.congress_care (church_id);
comment on table public.congress_care is 'Members who asked for a pastor (migration 95). Pastoral: read only through congress_care_list, which logs it.';

-- No policy on purpose (see the header).
alter table public.congress_companions enable row level security;
alter table public.congress_cards      enable row level security;
alter table public.congress_guests     enable row level security;
alter table public.congress_links      enable row level security;
alter table public.congress_steps      enable row level security;
alter table public.congress_huddles    enable row level security;
alter table public.congress_feedback   enable row level security;
alter table public.congress_care       enable row level security;
revoke all on public.congress_companions, public.congress_cards, public.congress_guests, public.congress_links,
  public.congress_steps, public.congress_huddles, public.congress_feedback, public.congress_care from public, anon, authenticated;

-- -------------------------------------------------------------------------------------
-- Who may do what
-- -------------------------------------------------------------------------------------
-- Running the companion: the event's owner, the Operations Lead or the G-Squad Coordinator.
create or replace function app.can_run_congress(p_project uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.projects p where p.id = p_project and p.church_id = app.current_church_id())
     and (app.can_manage_project(p_project) or app.has_role('gsquad_coordinator'))
$$;
-- Reading results and answering teams: those, and the Resident Pastor.
create or replace function app.can_read_congress(p_project uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select app.can_run_congress(p_project)
      or (app.has_role('resident_pastor')
          and exists (select 1 from public.projects p where p.id = p_project and p.church_id = app.current_church_id()))
$$;
-- Those who may read pastoral notes: the same roles as app.can_see_pastoral, which then decides
-- person by person. Purpose Heads only while the church's setting lets them.
create or replace function app.can_open_congress_care() returns boolean
language sql stable security definer set search_path = ''
as $$
  select app.has_any_role(array['resident_pastor','pastoral_lead','gsquad_coordinator']::public.app_role[])
      or (app.has_role('purpose_head')
          and coalesce((select s.purpose_heads_read_pastoral from public.church_settings s where s.church_id = app.current_church_id()), false))
$$;
create or replace function app.congress_over(p_project uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.projects p where p.id = p_project and p.ends_at < now() - interval '2 hours')
$$;
-- Feedback closes three days after the event, and only then does anyone see any of it (R02).
create or replace function app.congress_feedback_closed(p_project uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.congress_companions c join public.projects p on p.id = c.project_id
                 where c.project_id = p_project and (c.results_shown or p.ends_at < now() - interval '3 days'))
$$;
create or replace function app.congress_must_run(p_project uuid) returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not coalesce(app.can_run_congress(p_project), false) then
    raise exception 'Only the event''s owner, the Operations Lead or the G-Squad Coordinator runs the companion' using errcode = '42501';
  end if;
end $$;
revoke all on function app.congress_position(text), app.can_run_congress(uuid), app.can_read_congress(uuid), app.can_open_congress_care(), app.congress_over(uuid), app.congress_feedback_closed(uuid), app.congress_must_run(uuid)
  from public, anon, authenticated;
grant execute on function app.congress_position(text), app.can_run_congress(uuid), app.can_read_congress(uuid), app.can_open_congress_care(), app.congress_over(uuid), app.congress_feedback_closed(uuid), app.congress_must_run(uuid)
  to service_role;

-- -------------------------------------------------------------------------------------
-- Setting up
-- -------------------------------------------------------------------------------------
-- Turns the companion on for an event, with the 2027 Congress cards to start from.
create or replace function public.congress_start(p_project uuid) returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_church uuid;
begin
  perform app.congress_must_run(p_project);
  select p.church_id into v_church from public.projects p
   where p.id = p_project and p.is_event and not p.is_sunday_service and p.status not in ('done', 'cancelled');
  if not found then
    raise exception 'The companion is for an event that is still to happen' using errcode = '23514';
  end if;
  insert into public.congress_companions (project_id, church_id, theme) values (p_project, v_church, 'Beyond Measure')
  on conflict do nothing;
  insert into public.congress_cards (project_id, church_id, key, minutes, title, subtitle, body, questions) values
  (p_project, v_church, 'before', null, 'You’re invited', null, null, '{}'),
  (p_project, v_church, 'door', -15, 'Welcome', null, 'You’ll be with people from other teams. Find your seat and say hello.' || E'\n\n' || 'You can put your phone away until the host asks for it.', '{}'),
  (p_project, v_church, 'table', 40, 'Meet your table', '20 minutes, phones down after this', 'Make sure everyone has spoken before the host calls time.', jsonb_build_object(
     'new', 'Tell your table one thing God has changed in you in the last year.',
     'serving', 'Tell your table how serving has changed you since last year’s Metamorphosis.',
     'leading', 'Ask the newest person at your table what God has changed in them this year, and listen.')),
  (p_project, v_church, 'ashlie', 60, 'ASHLIE in real situations', 'Talk it through as a table',
     'It’s 9:40 on Sunday. A teammate hasn’t arrived or messaged, for the third time this month. Two new members are watching what you do.', jsonb_build_object(
     'new', 'What would you hope to see your team do?',
     'serving', 'What would you say or do first?',
     'leading', 'What would you do on the day, and what would you do on Monday?')),
  (p_project, v_church, 'word', 140, 'Word and prayer', 'Beyond Measure: Ephesians 3:20–21', null, jsonb_build_object(
     'first', 'Where am I trusting God to go beyond what I can imagine?',
     'second', 'What have I stopped expecting God to do?')),
  (p_project, v_church, 'huddle', 170, 'Team huddle', 'One answer from the whole team', null, jsonb_build_object(
     'first', 'What would our team attempt for Manchester if today’s limits didn’t stop us?',
     'second', 'What must we strengthen first?')),
  (p_project, v_church, 'step', 220, 'My next step', 'One step of faith. Small is good.', null, jsonb_build_object(
     'first', 'What does living the ASHLIE values look like in your team?')),
  (p_project, v_church, 'declare', 230, 'We say this together', 'Two declarations, led from the front',
     -- A line that starts with "# " is shown as a heading. The 2027 declaration is word for word
     -- as Paul supplied it on 31 Dec 2026.
     E'# We are the G-Squad\nWe are the G-Squad of TEC Manchester.\nWe are not here by accident, we are here by purpose.\nWe serve with accountability.\nWe serve with faithfulness.\nWe serve with humility.\nWe serve with love.\nWe serve with integrity.\nWe serve with excellence.\nThis is not just what we do, this is who we are.\nASHLIE is our culture.\nService is our calling.\nGod is our strength.\nWe go now, refreshed, realigned and recommitted.\nFor His glory. Amen.\n# Beyond Measure\nIn the name of Jesus, 2027—we’re stepping into limitless possibilities, extraordinary manifestation. The work of God in our lives will be beyond measure. We will not be limited by the limitations of the past. Our history will not become our limitation. We are mounting up with wings like the eagle, flying into the next level of God’s glory in our lives and as a church.\n\nIn the name of Jesus, 2027—we are seeing the hand of God beyond measure of what we can think or imagine.\n\nIn the name of Jesus, beyond measure will manifest in my family. It will manifest in the work of my hand. I shall see God in a beyond-measure dimension—in my spiritual life, in my professional life, in my worldview. I refuse to be limited. I am transformed to express the glory of God and the gift of God within me beyond measure, in an unlimited dimension. My mind is renewed to walk with God and accomplish His purpose and fulfill the fullness of His calling over my life and over our church in the new year, in the precious name of Jesus Christ. Amen.', '{}'),
  (p_project, v_church, 'after', null, 'How is it going?', 'Since the Congress', null, '{}'),
  (p_project, v_church, 'pause', null, 'Phones away', null, 'Look up and enjoy this part. The host will tell you when you need your phone again.', '{}')
  on conflict do nothing;
  perform app.audit('congress_started', 'congress_companions', p_project);
end $$;

create or replace function public.congress_save(p_project uuid, p_place text, p_theme text) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  perform app.congress_must_run(p_project);
  update public.congress_companions set place = nullif(btrim(p_place), ''), theme = nullif(btrim(p_theme), '') where project_id = p_project;
  if not found then
    raise exception 'Turn the companion on first' using errcode = '23514';
  end if;
end $$;

-- A card keeps the questions it was made with; only their words change.
create or replace function public.congress_save_card(p_project uuid, p_key text, p_minutes integer, p_title text, p_subtitle text,
                                                     p_body text, p_questions jsonb) returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_old jsonb;
begin
  perform app.congress_must_run(p_project);
  select c.questions into v_old from public.congress_cards c where c.project_id = p_project and c.key = p_key;
  if not found then
    raise exception 'That card was not found' using errcode = '23514';
  end if;
  if jsonb_typeof(p_questions) is distinct from 'object'
     or (select coalesce(array_agg(k order by k), '{}') from jsonb_object_keys(p_questions) k)
        <> (select coalesce(array_agg(k order by k), '{}') from jsonb_object_keys(v_old) k)
     or exists (select 1 from jsonb_each(p_questions) e
                where jsonb_typeof(e.value) <> 'string' or length(btrim(e.value #>> '{}')) not between 1 and 400) then
    raise exception 'Each question needs some words, up to 400 letters' using errcode = '23514';
  end if;
  update public.congress_cards
     set minutes = p_minutes, title = btrim(p_title), subtitle = nullif(btrim(p_subtitle), ''), body = nullif(btrim(p_body), ''), questions = p_questions
   where project_id = p_project and key = p_key;
end $$;

-- Opens or closes members' links. Opening needs someone to say that the privacy notice covers it.
create or replace function public.congress_open(p_project uuid, p_open boolean, p_confirmed boolean default false) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  perform app.congress_must_run(p_project);
  if p_open and not coalesce(p_confirmed, false) then
    raise exception 'Confirm the privacy notice before opening the links' using errcode = '23514';
  end if;
  if p_open and not exists (select 1 from public.projects p where p.id = p_project and p.status in ('approved', 'in_progress')) then
    raise exception 'The event must be approved before members'' links open' using errcode = '23514';
  end if;
  update public.congress_companions
     set is_open = coalesce(p_open, false),
         confirmed_by = case when p_open then (select auth.uid()) else confirmed_by end,
         confirmed_at = case when p_open then now() else confirmed_at end
   where project_id = p_project;
  if not found then
    raise exception 'Turn the companion on first' using errcode = '23514';
  end if;
  perform app.audit(case when p_open then 'congress_opened' else 'congress_closed' end, 'congress_companions', p_project);
end $$;

-- The host's button: which card every phone shows.
create or replace function public.congress_go(p_project uuid, p_stage text) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  perform app.congress_must_run(p_project);
  if p_stage is null or (p_stage <> 'pause' and app.congress_position(p_stage) is null) then
    raise exception 'Choose one of the cards' using errcode = '23514';
  end if;
  update public.congress_companions set stage = p_stage, reached = greatest(reached, coalesce(app.congress_position(p_stage), 1))
   where project_id = p_project;
  if not found then
    raise exception 'Turn the companion on first' using errcode = '23514';
  end if;
end $$;

-- -------------------------------------------------------------------------------------
-- Guests, tables and links
-- -------------------------------------------------------------------------------------
-- Invites every active member, or one team (for a trial). Running it again adds only new people.
-- Any Team Lead can own a draft event, so names are opened only once the event is approved, and a
-- team's own event invites that team alone (review 115 R03).
create or replace function public.congress_invite(p_project uuid, p_unit uuid default null, p_confirmed boolean default false) returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  n integer;
  v record;
begin
  perform app.congress_must_run(p_project);
  select c.is_open, p.status, p.level, p.unit_id into v from public.congress_companions c join public.projects p on p.id = c.project_id where c.project_id = p_project;
  if not found then
    raise exception 'Turn the companion on first' using errcode = '23514';
  end if;
  if v.status not in ('approved', 'in_progress') then
    raise exception 'Members can be invited once the event is approved' using errcode = '23514';
  end if;
  if v.level = 'unit' and p_unit is distinct from v.unit_id then
    raise exception 'A team''s own event invites that team only' using errcode = '42501';
  end if;
  -- The privacy confirmation was given for those invited so far (R13).
  if v.is_open and not coalesce(p_confirmed, false) then
    raise exception 'The links are open: confirm the privacy notice for the new people too' using errcode = '23514';
  end if;
  insert into public.congress_guests (church_id, project_id, person_id)
  select x.church_id, p_project, x.id from public.people x
   where x.church_id = app.current_church_id() and x.status = 'active' and x.anonymised_at is null
     and (p_unit is null or exists (select 1 from public.unit_memberships m where m.person_id = x.id and m.unit_id = p_unit and m.status = 'active'))
  on conflict do nothing;
  get diagnostics n = row_count;
  perform app.audit('congress_invited', 'congress_companions', p_project, jsonb_build_object('added', n));
  return n;
end $$;

-- Gives out table numbers so that teams are spread: people are taken team by team and dealt round
-- the tables. p_keep: only those without a table, each to the emptiest one.
create or replace function public.congress_tables(p_project uuid, p_count integer, p_keep boolean default true) returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  g record;
begin
  perform app.congress_must_run(p_project);
  if p_count is null or p_count not between 1 and 100 then
    raise exception 'Choose between 1 and 100 tables' using errcode = '23514';
  end if;
  -- One at a time, so two presses never deal the same seats twice.
  perform 1 from public.congress_companions where project_id = p_project for update;
  if not coalesce(p_keep, true) then
    update public.congress_guests set table_no = null where project_id = p_project;
  end if;
  for g in
    select c.id from public.congress_guests c
     where c.project_id = p_project and c.table_no is null and c.coming is distinct from false and not c.removed
     order by (select min(m.unit_id::text) from public.unit_memberships m where m.person_id = c.person_id and m.status = 'active') nulls last, c.id
  loop
    update public.congress_guests set table_no = (
      select t from generate_series(1, p_count) t
      order by (select count(*) from public.congress_guests o where o.project_id = p_project and o.table_no = t), t limit 1)
     where id = g.id;
  end loop;
end $$;

-- Guests this leader may help: everyone for those who run it, their own members for a Team Lead.
create or replace function public.congress_people(p_project uuid)
returns table (person_id uuid, display_name text, teams text, coming boolean, table_no smallint, here boolean, links integer)
language sql stable security definer set search_path = ''
as $$
  select g.person_id, (x.first_name || ' ' || x.surname)::text,
         (select string_agg(u.name, ', ' order by u.name) from public.unit_memberships m join public.units u on u.id = m.unit_id
           where m.person_id = x.id and m.status = 'active'),
         g.coming, g.table_no,
         exists (select 1 from public.event_attendance a where a.project_id = p_project and a.person_id = x.id),
         (select count(*)::integer from public.congress_links l where l.guest_id = g.id)
  from public.congress_guests g
  join public.people x on x.id = g.person_id and x.status = 'active' and x.anonymised_at is null
  where g.project_id = p_project and g.church_id = app.current_church_id() and not g.removed
    and (app.can_run_congress(p_project) or app.can_edit_person(g.person_id))
  order by 2
$$;

-- Makes a new link for each person named and hands the tokens back once. Only the hash is kept.
-- Earlier links go on working (a printed code and a sent link), up to the newest three.
create or replace function public.congress_make_links(p_project uuid, p_people uuid[])
returns table (person_id uuid, display_name text, first_name text, table_no smallint, token text)
language plpgsql volatile security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  g record;
  v_token text;
  v_made uuid[] := '{}';
begin
  if p_people is null or cardinality(p_people) not between 1 and 500 then
    raise exception 'Choose who the links are for' using errcode = '23514';
  end if;
  for g in
    select c.id, c.person_id, c.church_id, c.table_no, (x.first_name || ' ' || x.surname)::text as name, x.first_name as first
    from public.congress_guests c join public.people x on x.id = c.person_id and x.status = 'active' and x.anonymised_at is null
    where c.project_id = p_project and c.church_id = app.current_church_id() and c.person_id = any (p_people) and not c.removed
      and (app.can_run_congress(p_project) or app.can_edit_person(c.person_id))
    order by c.table_no nulls last, name
  loop
    -- 64 hex characters from two random UUIDs (244 random bits), as the newsletter's links.
    v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    insert into public.congress_links (token_hash, church_id, guest_id, created_by)
    values (pg_catalog.sha256(pg_catalog.convert_to(v_token, 'UTF8')), g.church_id, g.id, (select auth.uid()));
    delete from public.congress_links l where l.guest_id = g.id and l.token_hash not in (
      select k.token_hash from public.congress_links k where k.guest_id = g.id order by k.created_at desc, k.token_hash limit 3);
    v_made := v_made || g.person_id;
    person_id := g.person_id; display_name := g.name; first_name := g.first; table_no := g.table_no; token := v_token;
    return next;
  end loop;
  if v_made = '{}' then
    raise exception 'You can make links only for guests you look after' using errcode = '42501';
  end if;
  -- Logged, because whoever holds a link can answer as that member.
  perform app.audit('congress_links_made', 'congress_companions', p_project,
    jsonb_build_object('people', to_jsonb(v_made)));
end $$;

create or replace function public.congress_cancel_links(p_project uuid, p_person uuid) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not (coalesce(app.can_run_congress(p_project), false) or app.can_edit_person(p_person)) then
    raise exception 'You can cancel links only for guests you look after' using errcode = '42501';
  end if;
  delete from public.congress_links l using public.congress_guests g
   where g.id = l.guest_id and g.project_id = p_project and g.person_id = p_person and g.church_id = app.current_church_id();
  perform app.audit('congress_links_cancelled', 'congress_companions', p_project, jsonb_build_object('person', p_person));
end $$;

-- -------------------------------------------------------------------------------------
-- The leader's page
-- -------------------------------------------------------------------------------------
-- What this leader may do here, the set-up for those who run it, and plain counts. No names.
create or replace function public.congress_page(p_project uuid) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  c public.congress_companions;
  v_run boolean := coalesce(app.can_run_congress(p_project), false);
  v_read boolean := coalesce(app.can_read_congress(p_project), false);
begin
  if not exists (select 1 from public.projects p where p.id = p_project and p.church_id = app.current_church_id()) then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  select * into c from public.congress_companions where project_id = p_project;
  if not found then
    return jsonb_build_object('on', false, 'can_run', v_run);
  end if;
  return jsonb_build_object(
    'on', true, 'can_run', v_run, 'can_read', v_read,
    'is_open', c.is_open, 'stage', c.stage, 'place', c.place, 'theme', c.theme,
    'guests', (select count(*) from public.congress_guests g where g.project_id = p_project and not g.removed and (v_run or app.can_edit_person(g.person_id))),
    'steps', (select count(*) from public.congress_steps s where s.project_id = p_project and app.can_edit_person(s.person_id)),
    -- How many are waiting for a pastor, for those who may read pastoral notes only.
    'care', (select count(*) from public.congress_care r where r.project_id = p_project and app.can_see_pastoral(r.person_id)),
    'can_care', app.can_open_congress_care(),
    'can_remove', app.has_any_role(array['resident_pastor','gsquad_coordinator']::public.app_role[]),
    'can_remove_guest', app.has_role('gsquad_coordinator'),
    'cards', case when v_run then (
      select jsonb_agg(jsonb_build_object('key', k.key, 'minutes', k.minutes, 'title', k.title, 'subtitle', k.subtitle, 'body', k.body, 'questions', k.questions)
                       order by app.congress_position(k.key) nulls last)
      from public.congress_cards k where k.project_id = p_project) end);
end $$;

-- Next steps members chose to share: their Team Lead and the G-Squad Coordinator only.
create or replace function public.congress_steps_list(p_project uuid)
returns table (id uuid, person_id uuid, display_name text, step text, progress text, shared_at timestamptz, followed_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select s.id, s.person_id, (x.first_name || ' ' || x.surname)::text, s.step, s.progress, s.shared_at, s.followed_at
  from public.congress_steps s join public.people x on x.id = s.person_id and x.anonymised_at is null
  where s.project_id = p_project and s.church_id = app.current_church_id() and app.can_edit_person(s.person_id)
  order by s.followed_at nulls first, (s.progress = 'help') desc nulls last, 3
$$;

create or replace function public.congress_step_followed(p_step uuid, p_done boolean) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  update public.congress_steps s
     set followed_at = case when p_done then coalesce(s.followed_at, now()) end,
         followed_by = case when p_done then (select auth.uid()) end
   where s.id = p_step and s.church_id = app.current_church_id() and app.can_edit_person(s.person_id);
  if not found then
    raise exception 'Only their Team Lead or the G-Squad Coordinator marks a next step as followed up' using errcode = '42501';
  end if;
end $$;

-- Teams' answers: all for those who read results, their own team's for a Team Lead.
create or replace function public.congress_huddles_list(p_project uuid)
returns table (id uuid, team text, attempt text, strengthen text, reply text, replied_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select h.id, u.name, h.attempt, h.strengthen, h.reply, h.replied_at
  from public.congress_huddles h join public.units u on u.id = h.unit_id
  where h.project_id = p_project and h.church_id = app.current_church_id()
    and (app.can_read_congress(p_project) or app.is_unit_lead_of(h.unit_id))
  order by u.name
$$;

-- p_attempt and p_strengthen: the answer as the leader read it. If the team has changed it since, the
-- reply waits until they have read it again (R16).
create or replace function public.congress_reply(p_huddle uuid, p_reply text, p_attempt text, p_strengthen text) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  update public.congress_huddles h
     set reply = nullif(btrim(p_reply), ''),
         replied_by = case when nullif(btrim(p_reply), '') is not null then (select auth.uid()) end,
         replied_at = case when nullif(btrim(p_reply), '') is not null then now() end
   where h.id = p_huddle and h.church_id = app.current_church_id() and app.can_read_congress(h.project_id)
     and h.attempt = p_attempt and h.strengthen = p_strengthen;
  if not found then
    if exists (select 1 from public.congress_huddles h where h.id = p_huddle and h.church_id = app.current_church_id() and app.can_read_congress(h.project_id)) then
      raise exception 'The team has just changed its answer. Reload the page and read it again.' using errcode = '23514';
    end if;
    raise exception 'Only the leadership replies to a team''s answer' using errcode = '42501';
  end if;
end $$;

-- Results. Nothing about feedback, not even how many, until it has closed; then all of it, for
-- five or more people. A team with fewer is counted under "Other teams", and that waits for five too.
create or replace function public.congress_results(p_project uuid) returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_n integer;
  v_closed boolean;
  v_show boolean;
begin
  if not coalesce(app.can_read_congress(p_project), false) then
    raise exception 'Only the leadership and those who run the event read its results' using errcode = '42501';
  end if;
  -- Locked, so an answer being saved at this moment is either counted or refused.
  perform 1 from public.congress_companions where project_id = p_project for update;
  v_closed := app.congress_feedback_closed(p_project);
  if v_closed then
    update public.congress_companions set results_shown = true where project_id = p_project and not results_shown;
  end if;
  select count(*) into v_n from public.congress_feedback f where f.project_id = p_project;
  v_show := v_closed and v_n >= 5;
  return jsonb_build_object(
    'invited',  (select count(*) from public.congress_guests g where g.project_id = p_project and not g.removed),
    'coming',   (select count(*) from public.congress_guests g where g.project_id = p_project and g.coming),
    'parts',    (select coalesce(jsonb_object_agg(q.part, q.n), '{}') from (select g.part, count(*) n from public.congress_guests g
                   where g.project_id = p_project and g.part is not null group by g.part) q),
    'here',     (select count(distinct a.person_id) from public.event_attendance a where a.project_id = p_project),
    'steps_shared',   (select count(*) from public.congress_steps s where s.project_id = p_project),
    'steps_followed', (select count(*) from public.congress_steps s where s.project_id = p_project and s.followed_at is not null),
    'closed', v_closed,
    -- Whoever makes a link could answer with it, so readers are told how many were made once the day
    -- had begun (S02: accepted, and shown).
    'late_links', (select count(*) from public.congress_links l join public.congress_guests g on g.id = l.guest_id join public.projects p on p.id = g.project_id
                   where g.project_id = p_project and l.created_at > p.starts_at),
    'feedback', case when v_closed then v_n end,
    'shown', v_show,
    'rates', case when v_show then (select jsonb_agg((select count(*) from public.congress_feedback f where f.project_id = p_project and f.rate = r) order by r)
                                      from generate_series(1, 5) r) end,
    -- Told apart from their team, and each list in the order of its own words, so that one person's
    -- answers can't be matched up (R04).
    'keep',   case when v_show then (select coalesce(jsonb_agg(f.keep order by f.keep), '[]') from public.congress_feedback f where f.project_id = p_project and f.keep is not null) end,
    'change', case when v_show then (select coalesce(jsonb_agg(f.change order by f.change), '[]') from public.congress_feedback f where f.project_id = p_project and f.change is not null) end,
    'ashlie', case when v_show then (
      with by_team as (
        select f.ashlie, case when count(*) over (partition by f.unit_id) >= 5 and f.unit_id is not null then u.name end as team
        from public.congress_feedback f left join public.units u on u.id = f.unit_id where f.project_id = p_project
      ), grouped as (
        select team, count(*) as people, coalesce(jsonb_agg(ashlie order by ashlie) filter (where ashlie is not null), '[]') as cards
        from by_team group by team
      )
      select coalesce(jsonb_agg(jsonb_build_object('team', team, 'people', people, 'cards', case when people >= 5 then cards else '[]' end)
                                order by team nulls last), '[]') from grouped) end);
end $$;

-- Who asked for a pastor. Every read is logged, as for pastoral notes.
create or replace function public.congress_care_list(p_project uuid)
returns table (id uuid, person_id uuid, display_name text, asked_at timestamptz)
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not coalesce(app.can_open_congress_care(), false)
     or not exists (select 1 from public.projects p where p.id = p_project and p.church_id = app.current_church_id()) then
    raise exception 'Only those who may read pastoral notes see who asked for a pastor' using errcode = '42501';
  end if;
  perform app.audit('read_congress_care', 'congress_care', p_project);
  return query
    select r.id, r.person_id, (x.first_name || ' ' || x.surname)::text, r.asked_at
    from public.congress_care r join public.people x on x.id = r.person_id and x.anonymised_at is null
    where r.project_id = p_project and r.church_id = app.current_church_id() and app.can_see_pastoral(r.person_id)
    order by r.asked_at;
end $$;

-- Contacted: the request goes. What was said belongs in the member's pastoral notes.
create or replace function public.congress_care_done(p_id uuid) returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_person uuid;
begin
  delete from public.congress_care r
   where r.id = p_id and r.church_id = app.current_church_id() and app.can_see_pastoral(r.person_id)
  returning r.person_id into v_person;
  if v_person is null then
    raise exception 'Only those who may read pastoral notes can do that' using errcode = '42501';
  end if;
  perform app.audit('congress_care_contacted', 'congress_care', p_id);
end $$;

-- -------------------------------------------------------------------------------------
-- Removing what we hold, when a member asks or a comment names someone (review 115 R07)
-- -------------------------------------------------------------------------------------
create or replace function app.congress_must_remove(p_project uuid) returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not app.has_any_role(array['resident_pastor','gsquad_coordinator']::public.app_role[])
     or not exists (select 1 from public.projects p where p.id = p_project and p.church_id = app.current_church_id()) then
    raise exception 'Only the Resident Pastor or the G-Squad Coordinator removes these' using errcode = '42501';
  end if;
end $$;
revoke all on function app.congress_must_remove(uuid) from public, anon, authenticated;
grant execute on function app.congress_must_remove(uuid) to service_role;

-- One member: their answers, links, shared step and request for a pastor. The Coordinator only,
-- who sees every guest. Attendance stays (it is the
-- Planner's own record), and feedback can't be found because it has no name.
create or replace function public.congress_remove_guest(p_project uuid, p_person uuid) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  perform app.congress_must_remove(p_project);
  if not app.has_role('gsquad_coordinator') then
    raise exception 'Only the G-Squad Coordinator removes a guest' using errcode = '42501';
  end if;
  delete from public.congress_links l using public.congress_guests g where g.id = l.guest_id and g.project_id = p_project and g.person_id = p_person;
  update public.congress_guests set removed = true, coming = null, part = null, table_no = null where project_id = p_project and person_id = p_person;
  delete from public.congress_steps where project_id = p_project and person_id = p_person;
  delete from public.congress_care where project_id = p_project and person_id = p_person;
  perform app.audit('congress_guest_removed', 'congress_companions', p_project, jsonb_build_object('person', p_person));
end $$;

-- Words: a team's answer, or a comment, named by its own text because results carry no ids (an id
-- would match one person's answers up again).
create or replace function public.congress_remove_words(p_project uuid, p_kind text, p_words text) returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  perform app.congress_must_remove(p_project);
  case p_kind
  when 'team' then delete from public.congress_huddles where project_id = p_project and id::text = p_words;
  when 'ashlie' then update public.congress_feedback set ashlie = null where project_id = p_project and ashlie = p_words;
  when 'keep' then update public.congress_feedback set keep = null where project_id = p_project and keep = p_words;
  when 'change' then update public.congress_feedback set change = null where project_id = p_project and change = p_words;
  else raise exception 'Choose what to remove' using errcode = '23514';
  end case;
  perform app.audit('congress_words_removed', 'congress_companions', p_project, jsonb_build_object('kind', p_kind));
end $$;

-- The Operations Lead reads the audit log, but not when pastors opened or dealt with a request (R11):
-- the policy of migration 35 with 'congress_care' added.
alter policy audit_read on public.audit_log using (
  church_id = (select app.current_church_id())
  and ((select app.has_role('resident_pastor'))
       or ((select app.has_role('operations_lead'))
           and coalesce(table_name, '') not in ('person_faith', 'pastoral_notes', 'one_to_ones', 'one_to_one_walk', 'person_pathway', 'congress_care')
           and action not in ('view_faith', 'view_pastoral', 'view_walk', 'view_pathway', 'set_pathway', 'remove_pathway'))));

-- -------------------------------------------------------------------------------------
-- The member's page (server only)
-- -------------------------------------------------------------------------------------
-- One door for everything a link can do: it finds the guest from the token, does the one thing
-- asked, and answers with what that member's page shows. A link works while the companion is open,
-- the event is on, and up to 45 days after its end.
create or replace function public.congress_member(p_token text, p_action text default 'see', p_data jsonb default '{}') returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  g public.congress_guests;
  c public.congress_companions;
  p record;
  v_first text;
  v_today date := (now() at time zone 'Europe/London')::date;
  v_day boolean;
  v_unit uuid;
begin
  if not app.is_system() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('state', 'invalid');
  end if;
  select x.* into g from public.congress_links l join public.congress_guests x on x.id = l.guest_id
   where l.token_hash = pg_catalog.sha256(pg_catalog.convert_to(p_token, 'UTF8'));
  if not found then
    return jsonb_build_object('state', 'invalid');
  end if;
  select * into c from public.congress_companions where project_id = g.project_id;
  select q.name, q.status, q.starts_at, q.ends_at into p from public.projects q where q.id = g.project_id;
  select x.first_name into v_first from public.people x where x.id = g.person_id and x.status = 'active' and x.anonymised_at is null;
  if v_first is null or not c.is_open or p.status not in ('approved', 'in_progress', 'done') or now() > p.ends_at + interval '45 days' then
    return jsonb_build_object('state', 'invalid');
  end if;
  -- Two hours after the end the last card shows by itself, in case the host never pressed it.
  if app.congress_over(g.project_id) then
    c.stage := 'after';
    c.reached := 9;
  end if;
  v_day := p.status in ('approved', 'in_progress')
       and v_today between (p.starts_at at time zone 'Europe/London')::date and (p.ends_at at time zone 'Europe/London')::date;

  -- Something asked for too early, or after its time, changes nothing: the page is told how things
  -- stand and shows that.
  case p_action
  when 'see' then
    null;
  when 'coming' then
    if now() <= p.ends_at and jsonb_typeof(p_data->'coming') = 'boolean' and p_data->>'part' in ('new', 'serving', 'leading') then
      update public.congress_guests set coming = (p_data->>'coming')::boolean, part = p_data->>'part' where id = g.id returning * into g;
    end if;
  when 'here' then
    -- Joins the Planner's own attendance, on a day of the event only.
    if v_day then
      insert into public.event_attendance (church_id, project_id, person_id, attended_on) values (g.church_id, g.project_id, g.person_id, v_today)
      on conflict do nothing;
      update public.congress_guests set coming = true where id = g.id returning * into g;
    end if;
  when 'huddle' then
    select m.unit_id into v_unit from public.unit_memberships m
     where m.person_id = g.person_id and m.status = 'active' and m.unit_id::text = p_data->>'team';
    if c.reached >= 6 and v_unit is not null
       and length(btrim(coalesce(p_data->>'attempt', ''))) between 1 and 600 and length(btrim(coalesce(p_data->>'strengthen', ''))) between 1 and 600 then
      -- Whoever writes for the team last wins, until the leadership has replied.
      insert into public.congress_huddles as h (church_id, project_id, unit_id, attempt, strengthen)
      values (g.church_id, g.project_id, v_unit, btrim(p_data->>'attempt'), btrim(p_data->>'strengthen'))
      on conflict (project_id, unit_id) do update set attempt = excluded.attempt, strengthen = excluded.strengthen where h.replied_at is null;
    end if;
  when 'step' then
    if c.reached >= 7 and p_data->>'step' in ('kyc','teci','one','gc','story','grow') then
      insert into public.congress_steps as s (church_id, project_id, person_id, step) values (g.church_id, g.project_id, g.person_id, p_data->>'step')
      on conflict (project_id, person_id) do update
        set step = excluded.step, progress = null, shared_at = now(), followed_at = null, followed_by = null
        where s.step <> excluded.step;
    end if;
  when 'unshare' then
    delete from public.congress_steps where project_id = g.project_id and person_id = g.person_id;
  when 'progress' then
    if p_data->>'progress' in ('done', 'yet', 'help') then
      update public.congress_steps set progress = p_data->>'progress' where project_id = g.project_id and person_id = g.person_id;
    end if;
  when 'care' then
    -- Asking only: a link can't take a request back, or a leader holding one could hide it (R01).
    if p_data->>'care' = 'true' and c.reached >= 5 then
      insert into public.congress_care (church_id, project_id, person_id) values (g.church_id, g.project_id, g.person_id) on conflict do nothing;
    end if;
  when 'feedback' then
    -- The lock pairs with the one in congress_results.
    perform 1 from public.congress_companions where project_id = g.project_id for update;
    if c.reached >= 7 and not app.congress_feedback_closed(g.project_id) and p_data->>'rate' ~ '^[1-5]$'
       and length(coalesce(p_data->>'ashlie', '')) <= 600 and length(coalesce(p_data->>'keep', '')) <= 600 and length(coalesce(p_data->>'change', '')) <= 600 then
      -- Once each. The mark says only that it was sent, and a second try is dropped without saying so (R02).
      update public.congress_guests set feedback_sent = true where id = g.id and not feedback_sent;
      if found then
        select m.unit_id into v_unit from public.unit_memberships m
         where m.person_id = g.person_id and m.status = 'active' and m.unit_id::text = p_data->>'team';
        insert into public.congress_feedback (church_id, project_id, unit_id, rate, ashlie, keep, change)
        values (g.church_id, g.project_id, v_unit, (p_data->>'rate')::smallint, nullif(btrim(p_data->>'ashlie'), ''),
                nullif(btrim(p_data->>'keep'), ''), nullif(btrim(p_data->>'change'), ''));
      end if;
    end if;
  else
    return jsonb_build_object('state', 'invalid');
  end case;

  return jsonb_build_object(
    'state', 'ok',
    'ref', g.id,                 -- names this guest's notes on the phone; means nothing elsewhere
    'first_name', v_first, 'event', p.name, 'starts_at', p.starts_at, 'ends_at', p.ends_at, 'place', c.place, 'theme', c.theme,
    'stage', c.stage, 'reached', c.reached,
    'coming', g.coming, 'part', g.part, 'table_no', g.table_no,
    'feedback_open', c.reached >= 7 and not app.congress_feedback_closed(g.project_id),
    'event_day', v_day,
    'here', exists (select 1 from public.event_attendance a where a.project_id = g.project_id and a.person_id = g.person_id),
    -- Their own teams, by name: the huddle needs to know which team is answering.
    'teams', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name, 'attempt', h.attempt, 'strengthen', h.strengthen, 'reply', h.reply) order by u.name), '[]')
              from public.unit_memberships m join public.units u on u.id = m.unit_id and u.is_active
              left join public.congress_huddles h on h.project_id = g.project_id and h.unit_id = u.id
              where m.person_id = g.person_id and m.status = 'active'),
    -- Left out on purpose (R01, R02): their next step, whether they asked for a pastor, and whether
    -- they gave feedback. Whoever else holds a copy of the link would see them.
    'cards', (select jsonb_agg(jsonb_build_object('key', k.key, 'minutes', k.minutes, 'title', k.title, 'subtitle', k.subtitle, 'body', k.body, 'questions', k.questions)
                               order by app.congress_position(k.key))
              from public.congress_cards k where k.project_id = g.project_id
               and (app.congress_position(k.key) <= c.reached or k.key = 'pause')));
end $$;

revoke all on function public.congress_start(uuid), public.congress_save(uuid, text, text),
  public.congress_save_card(uuid, text, integer, text, text, text, jsonb), public.congress_open(uuid, boolean, boolean),
  public.congress_go(uuid, text), public.congress_invite(uuid, uuid, boolean), public.congress_tables(uuid, integer, boolean),
  public.congress_people(uuid), public.congress_make_links(uuid, uuid[]), public.congress_cancel_links(uuid, uuid),
  public.congress_page(uuid), public.congress_steps_list(uuid), public.congress_step_followed(uuid, boolean),
  public.congress_huddles_list(uuid), public.congress_reply(uuid, text, text, text), public.congress_results(uuid),
  public.congress_care_list(uuid), public.congress_care_done(uuid), public.congress_remove_guest(uuid, uuid), public.congress_remove_words(uuid, text, text), public.congress_member(text, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.congress_start(uuid), public.congress_save(uuid, text, text),
  public.congress_save_card(uuid, text, integer, text, text, text, jsonb), public.congress_open(uuid, boolean, boolean),
  public.congress_go(uuid, text), public.congress_invite(uuid, uuid, boolean), public.congress_tables(uuid, integer, boolean),
  public.congress_people(uuid), public.congress_make_links(uuid, uuid[]), public.congress_cancel_links(uuid, uuid),
  public.congress_page(uuid), public.congress_steps_list(uuid), public.congress_step_followed(uuid, boolean),
  public.congress_huddles_list(uuid), public.congress_reply(uuid, text, text, text), public.congress_results(uuid),
  public.congress_care_list(uuid), public.congress_care_done(uuid), public.congress_remove_guest(uuid, uuid), public.congress_remove_words(uuid, text, text)
  to authenticated;
grant execute on function public.congress_member(text, text, jsonb) to service_role;

-- -------------------------------------------------------------------------------------
-- Keeping less: nightly clean-up, counted from the event's end
-- -------------------------------------------------------------------------------------
create or replace function app.congress_retention() returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  -- Guests, with their links and answers about coming: 45 days.
  delete from public.congress_guests g using public.projects p where p.id = g.project_id and p.ends_at < now() - interval '45 days';
  -- Shared next steps: 45 days after the event once followed up or done, otherwise 12 months.
  delete from public.congress_steps s using public.projects p
   where p.id = s.project_id and p.ends_at < now() - case when s.followed_at is not null or s.progress = 'done' then interval '45 days' else interval '12 months' end;
  delete from public.congress_huddles h using public.projects p where p.id = h.project_id and p.ends_at < now() - interval '12 months';
  delete from public.congress_feedback f using public.projects p where p.id = f.project_id and p.ends_at < now() - interval '12 months';
  delete from public.congress_care r using public.projects p where p.id = r.project_id and p.ends_at < now() - interval '12 months';
end $$;
revoke all on function app.congress_retention() from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('gsquad-congress-retention', '25 3 * * *', 'select app.congress_retention()');
  else
    raise notice 'pg_cron is not available: run select app.congress_retention() nightly another way';
  end if;
end $$;

-- -------------------------------------------------------------------------------------
-- A member's rights: anonymising and the copy of their data. Both re-created whole from their
-- latest definitions (migrations 36 and 62), with only the lines marked "Migration 95" added.
-- -------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.anonymise(p_person uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- Marker read by app.people_guard() so this one update may set anonymised_at.
  perform set_config('gsquad.anonymising', 'on', true);
  update public.people set
    first_name = 'Former', other_names = null, surname = 'member',
    email = null, area = null, marital_status = null,
    phones = '{}', other_emails = '{}',   -- migration 25
    birth_day = null, birth_month = null, anniversary_day = null, anniversary_month = null,
    greatness_community_id = null, available_hours_month = null, preferred_times = '{}',
    newsletter_subscribed = false, celebration_opt_in = false,
    status = 'left', date_left = coalesce(date_left, current_date),
    anonymised_at = now()
  where id = p_person and anonymised_at is null;
  delete from public.person_faith where person_id = p_person;
  delete from public.pastoral_notes where person_id = p_person;
  delete from public.one_to_ones where person_id = p_person;
  delete from public.recognitions where person_id = p_person;   -- ASHLIE: free text about the person
  delete from public.holidays where person_id = p_person;
  delete from public.checkin_flags where person_id = p_person;
  delete from public.email_link_tokens where person_id = p_person;
  -- Migration 34: settling-in steps, courses, and pairings on either side.
  delete from public.assimilation_steps where person_id = p_person;
  delete from public.course_completions where person_id = p_person;
  delete from public.member_mentors where person_id = p_person or mentor_person_id = p_person;
  -- Migration 35: their pathway stages (like faith) and leadership stage history.
  delete from public.person_pathway where person_id = p_person;
  delete from public.leadership_stage_changes where person_id = p_person;
  -- Migration 36: events they attended and committee seats.
  delete from public.event_attendance where person_id = p_person;
  delete from public.project_committee_members where person_id = p_person;
  -- Migration 95: Congress invitations (with their links), shared next steps and a request for a pastor.
  delete from public.congress_guests where person_id = p_person;
  delete from public.congress_steps where person_id = p_person;
  delete from public.congress_care where person_id = p_person;
  update public.community_support_roles set person_id = null where person_id = p_person;
  update public.app_users set person_id = null where person_id = p_person;
  -- Decision of 23 Oct 2026: an anonymised person leaves every unit, so "Former member" no
  -- longer appears on any team list. Serving history (assignments) stays as anonymous counts.
  -- SECURITY REVIEW FIX N02: date the end to when the person left (set just above), not to
  -- today. greatest() keeps the end on or after the joining date for oddly entered records.
  update public.unit_memberships m
     set status = 'ended',
         ended_on = greatest(m.joined_on, coalesce((select p.date_left from public.people p where p.id = p_person), current_date))
   where m.person_id = p_person and m.status <> 'ended';
  -- SECURITY REVIEW FIX F14: the free-text override reason can describe the person's
  -- circumstances; wipe it with the rest of their personal details.
  update public.assignments set override_reason = null where person_id = p_person and override_reason is not null;
  perform set_config('gsquad.anonymising', 'off', true);
end $function$;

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
                        where n.detail->>'member_id' = p_person::text or n.detail->>'previous_member_id' = p_person::text),
    -- Migration 95: Congress invitations and a next step they shared. A request for a pastor only for
    -- the Resident Pastor, as pastoral notes. Feedback carries no name, so it can't be found.
    'congress_invitations', (select coalesce(jsonb_agg(jsonb_build_object('event', p.name, 'coming', g.coming, 'part', g.part, 'table', g.table_no) order by p.starts_at), '[]')
                             from public.congress_guests g join public.projects p on p.id = g.project_id where g.person_id = p_person),
    -- The promise on the page is "your Team Lead and the G-Squad Coordinator"; a copy for the member
    -- can also come from the Resident Pastor. Others see that something was left out (review 115 R05).
    'congress_steps',       case when not (app.can_edit_person(p_person) or app.has_role('resident_pastor')) then to_jsonb('left out: ask the G-Squad Coordinator'::text)
                            else (select coalesce(jsonb_agg(jsonb_build_object('event', p.name, 'step', s.step, 'progress', s.progress, 'shared_on', s.shared_at::date) order by s.shared_at), '[]')
                             from public.congress_steps s join public.projects p on p.id = s.project_id where s.person_id = p_person) end,
    'congress_care',        case when app.has_role('resident_pastor')
                              then (select coalesce(jsonb_agg(jsonb_build_object('event', p.name, 'asked_on', r.asked_at::date)), '[]')
                                    from public.congress_care r join public.projects p on p.id = r.project_id where r.person_id = p_person)
                            end
  ) into v;
  perform app.audit('export_person', 'people', p_person);
  return v;
end $function$;

