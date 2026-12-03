-- -------------------------------------------------------------------------------------
-- Migration 46: KYC session invites and in-app feedback
--
-- Part A: Marks project types as Know Your Church session types (is_teci_kyc flag).
--         Invite senders pick KYC events from projects whose type has this flag.
--
-- Part B: kyc_invitations — one row per invitee per KYC session. Tracks who was invited,
--         by which channels (email / WhatsApp), and whether the message was sent.
--         person_id is null for new contacts who are not yet in the system; it is set
--         when the coordinator links the invitation to an existing person.
--
-- Part C: kyc_duplicate_check(p_contacts) — given a JSON list of {email?, phone?} pairs,
--         returns any matching people with their current TECi stage and assignment status.
--         The invite UI uses this to warn before sending to someone already serving.
--
-- Part D: app_feedback — in-app feedback from every signed-in leader. The Operations Lead
--         and G-Squad Coordinator review it at /admin/feedback.
-- -------------------------------------------------------------------------------------

-- ------------------------------------------------------------------ Part A
alter table public.project_types
  add column if not exists is_teci_kyc boolean not null default false;

comment on column public.project_types.is_teci_kyc is
  'When true, projects of this type appear in the KYC invite session picker.';

-- ------------------------------------------------------------------ Part B
create table public.kyc_invitations (
  id               uuid primary key default gen_random_uuid(),
  church_id        uuid not null references public.churches(id) on delete restrict,
  project_id       uuid not null,
  -- null for new contacts not yet registered as people in the system.
  person_id        uuid references public.people(id) on delete set null,
  invitee_name     text not null check (length(invitee_name) between 1 and 100),
  invitee_email    text check (length(invitee_email) <= 254),
  invitee_phone    text check (length(invitee_phone) <= 30),
  channels         text[] not null,
  sent_at          timestamptz,
  -- pending → not yet sent; sent → all channels succeeded; partial → one channel failed; failed → all failed.
  status           text not null default 'pending'
                     check (status in ('pending','sent','partial','failed')),
  error_detail     text check (length(error_detail) <= 500),
  created_by       uuid not null references auth.users(id),
  created_at       timestamptz not null default now(),
  -- At least one contact method must be present.
  constraint kyc_needs_contact check (invitee_email is not null or invitee_phone is not null),
  -- channels must be a non-empty subset of {email, whatsapp}.
  constraint kyc_channels_valid check (
    array_length(channels, 1) > 0
    and channels <@ array['email','whatsapp']
  ),
  -- Email channel requires an email address; WhatsApp channel requires a phone number.
  constraint kyc_email_needs_address check (
    not ('email' = any(channels)) or invitee_email is not null
  ),
  constraint kyc_whatsapp_needs_phone check (
    not ('whatsapp' = any(channels)) or invitee_phone is not null
  ),
  unique (church_id, id),
  foreign key (church_id, project_id) references public.projects(church_id, id) on delete restrict
);

alter table public.kyc_invitations enable row level security;

-- TECi Coordinator and Operations Lead may read all invitations for their church.
create policy "kyc_invitations_read" on public.kyc_invitations
  for select using (
    church_id = app.current_church_id()
    and app.has_any_role(
      array['teci_coordinator','operations_lead']::public.app_role[]
    )
  );

-- Only these roles may insert invitations; church_id must match.
create policy "kyc_invitations_insert" on public.kyc_invitations
  for insert with check (
    church_id = app.current_church_id()
    and app.has_any_role(
      array['teci_coordinator','operations_lead']::public.app_role[]
    )
    and created_by = auth.uid()
  );

-- The Edge Function updates status/sent_at via the service role (bypasses RLS).
-- No browser-side update policy is needed.

-- ------------------------------------------------------------------ Part C
-- Returns matches for a list of contact queries ({email?, phone?}) against people
-- in the caller's church. The UI uses the results to show duplicate warnings before
-- sending invites. Declared STABLE (read-only) and SECURITY DEFINER so it can join
-- across people, teci_stages and assignments without exposing those tables directly.
create or replace function public.kyc_duplicate_check(p_contacts jsonb)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = ''
as $$
declare
  v_church_id  uuid := app.current_church_id();
  results      jsonb := '[]'::jsonb;
  c            record;
  p            record;
  stage_no_val smallint;
  has_assign   boolean;
begin
  -- Caller must be allowed to send invites.
  if not app.has_any_role(
    array['teci_coordinator','operations_lead']::public.app_role[]
  ) then
    raise exception 'permission denied';
  end if;

  for c in
    select (x.email)::text as email, (x.phone)::text as phone
    from jsonb_to_recordset(p_contacts) as x(email text, phone text)
  loop
    for p in
      select per.id,
             per.first_name,
             per.surname,
             per.teci_stage_id,
             per.email      as person_email,
             per.mobile_number
      from   public.people per
      where  per.church_id = v_church_id
        and  (
               (c.email is not null and lower(per.email) = lower(c.email))
               or
               (c.phone is not null and per.mobile_number = c.phone)
             )
    loop
      -- Look up the stage number (1–5) for the matched person.
      select ts.stage_no into stage_no_val
      from   public.teci_stages ts
      where  ts.id = p.teci_stage_id;

      -- Check whether they have any non-cancelled assignment (i.e. actively serving or planned).
      select count(*) > 0 into has_assign
      from   public.assignments a
      where  a.person_id = p.id
        and  a.status not in ('cancelled','no_show');

      results := results || jsonb_build_object(
        'match_email',          c.email,
        'match_phone',          c.phone,
        'person_id',            p.id,
        'name',                 p.first_name || ' ' || p.surname,
        'teci_stage_no',        stage_no_val,
        'has_active_assignment', has_assign
      );
    end loop;
  end loop;

  return results;
end;
$$;

grant execute on function public.kyc_duplicate_check(jsonb) to authenticated;

-- ------------------------------------------------------------------ Part D
create table public.app_feedback (
  id            uuid primary key default gen_random_uuid(),
  church_id     uuid not null references public.churches(id) on delete restrict,
  submitted_by  uuid not null references auth.users(id),
  page_path     text check (length(page_path) <= 200),
  category      text not null
                  check (category in ('bug','suggestion','question','other')),
  body          text not null check (length(body) between 10 and 2000),
  created_at    timestamptz not null default now(),
  unique (church_id, id)
);

alter table public.app_feedback enable row level security;

-- Every signed-in leader may submit feedback for their own church.
create policy "app_feedback_insert" on public.app_feedback
  for insert with check (
    church_id    = app.current_church_id()
    and submitted_by = auth.uid()
  );

-- Operations Lead and G-Squad Coordinator see all feedback; others see only their own rows.
create policy "app_feedback_read" on public.app_feedback
  for select using (
    church_id = app.current_church_id()
    and (
      app.has_any_role(
        array['operations_lead','gsquad_coordinator']::public.app_role[]
      )
      or submitted_by = auth.uid()
    )
  );
