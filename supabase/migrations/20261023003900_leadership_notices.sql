-- =====================================================================================
-- Migration 39: the Resident Pastor is informed of leadership appointments (decisions of
-- 29 Nov 2026, Paul).
--
-- Whenever someone is appointed, or stops being, a Purpose Head, a Team Lead or a Deputy Team
-- Lead, a notice is written for the Resident Pastor. It informs only: the appointment takes
-- effect at once, and the Pastor ticks the notice as seen. Notices appear on the Resident
-- Pastor's dashboard now; emailing them is added once the Resend key is set (emailed_at is
-- kept ready for that, and nothing leaves the app until then).
--   * Written by the database itself (a trigger on role_assignments), whoever makes the change:
--     the Operations Lead, the Coordinator, the invite function (which acts as the inviting
--     leader) or the Resident Pastor (whose own changes are marked seen at once).
--   * Read and ticked only by the Resident Pastor. Nobody writes or deletes one by hand.
--   * Loading or removing sample data writes none (it sets gsquad.sample_data for its own
--     transaction), so test runs do not fill the Pastor's list.
-- =====================================================================================

create type public.leadership_change as enum ('appointed', 'ended');

create table public.leadership_notices (
  id          uuid primary key default gen_random_uuid(),
  church_id   uuid not null references public.churches(id) on delete restrict,
  change      public.leadership_change not null,
  role        public.app_role not null check (role in ('purpose_head', 'unit_lead', 'deputy_unit_lead')),
  user_id     uuid not null,                 -- the leader appointed or stepping down
  purpose_id  uuid,
  unit_id     uuid,
  changed_by  uuid,                          -- who made the change (null: a system change)
  created_at  timestamptz not null default now(),
  seen_by     uuid,
  seen_at     timestamptz,
  emailed_at  timestamptz,                   -- for the email to come (not used yet)
  unique (church_id, id),
  check ((seen_by is null) = (seen_at is null)),
  foreign key (church_id, user_id) references public.app_users(church_id, id) on delete cascade,
  foreign key (church_id, purpose_id) references public.purposes(church_id, id) on delete cascade,
  foreign key (church_id, unit_id) references public.units(church_id, id) on delete cascade
);
create index leadership_notices_unseen on public.leadership_notices (church_id, created_at desc) where seen_at is null;
comment on table public.leadership_notices is
  'Appointments and endings of Purpose Heads, Team Leads and Deputies, for the Resident Pastor (migration 39). Inform only.';

-- Writes the notices. AFTER, so only changes that happened are told; SECURITY DEFINER, as no
-- leader may write notices directly.
create or replace function app.tell_resident_pastor() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_by uuid := (select auth.uid());
  v_rp boolean := v_by is not null and app.has_role('resident_pastor');
begin
  -- Sample data loading and removal say so for their own transaction only.
  if app.is_system() and current_setting('gsquad.sample_data', true) = 'on' then
    return null;
  end if;
  -- An ending: removed, switched off, or moved to another team or purpose.
  if tg_op in ('UPDATE', 'DELETE') and old.role in ('purpose_head', 'unit_lead', 'deputy_unit_lead') and old.is_active
     and (tg_op = 'DELETE' or not new.is_active or new.role <> old.role
          or new.unit_id is distinct from old.unit_id or new.purpose_id is distinct from old.purpose_id
          or new.user_id <> old.user_id) then
    insert into public.leadership_notices (church_id, change, role, user_id, purpose_id, unit_id, changed_by, seen_by, seen_at)
    select old.church_id, 'ended', old.role, old.user_id, old.purpose_id, old.unit_id, v_by,
           case when v_rp then v_by end, case when v_rp then now() end
    -- (not when the leader's account itself is being deleted with the role)
    where exists (select 1 from public.app_users u where u.id = old.user_id);
  end if;
  -- An appointment: added active, switched on, or moved to another team or purpose.
  if tg_op in ('INSERT', 'UPDATE') and new.role in ('purpose_head', 'unit_lead', 'deputy_unit_lead') and new.is_active
     and (tg_op = 'INSERT' or not old.is_active or new.role <> old.role
          or new.unit_id is distinct from old.unit_id or new.purpose_id is distinct from old.purpose_id
          or new.user_id <> old.user_id) then
    insert into public.leadership_notices (church_id, change, role, user_id, purpose_id, unit_id, changed_by, seen_by, seen_at)
    values (new.church_id, 'appointed', new.role, new.user_id, new.purpose_id, new.unit_id, v_by,
            case when v_rp then v_by end, case when v_rp then now() end);
  end if;
  return null;
end $$;
revoke all on function app.tell_resident_pastor() from public, anon, authenticated;
grant execute on function app.tell_resident_pastor() to service_role;
create trigger role_assignments_tell_resident_pastor after insert or update or delete on public.role_assignments
  for each row execute function app.tell_resident_pastor();

-- The Resident Pastor ticks a notice as seen (or unticks it); nothing else about it changes,
-- and who ticked it and when are recorded by the database.
create or replace function app.leadership_notice_guard() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if app.is_system() then return new; end if;
  if not app.has_role('resident_pastor') then
    raise exception 'Only the Resident Pastor marks these notices' using errcode = '42501';
  end if;
  if (to_jsonb(new) - array['seen_by', 'seen_at']) <> (to_jsonb(old) - array['seen_by', 'seen_at']) then
    raise exception 'A notice is only marked seen or not seen' using errcode = '42501';
  end if;
  if new.seen_at is not null then
    new.seen_by := (select auth.uid());
    new.seen_at := case when old.seen_at is null then now() else old.seen_at end;
  else
    new.seen_by := null;
  end if;
  return new;
end $$;
revoke all on function app.leadership_notice_guard() from public, anon, authenticated;
grant execute on function app.leadership_notice_guard() to service_role;
create trigger leadership_notices_guard before update on public.leadership_notices
  for each row execute function app.leadership_notice_guard();

alter table public.leadership_notices enable row level security;
revoke all on public.leadership_notices from public, anon, authenticated;
grant select, update on public.leadership_notices to authenticated;
create policy leadership_notices_read on public.leadership_notices for select to authenticated
  using (church_id = (select app.current_church_id()) and app.has_role('resident_pastor'));
create policy leadership_notices_update on public.leadership_notices for update to authenticated
  using (church_id = (select app.current_church_id()) and app.has_role('resident_pastor'))
  with check (church_id = (select app.current_church_id()) and app.has_role('resident_pastor'));
