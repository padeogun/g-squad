-- -------------------------------------------------------------------------------------
-- Migration 76 (Paul, 22 Dec 2026): one account can be both Super-Admin and Network Admin.
--
-- Paul: "Ayoola is the Network Admin, and paul.a.adeogun+superadmin@gmail.com is still the
-- email". Migration 75 refused a Super-Admin who is also a network sign-in. This lifts that
-- rule, keeping the reason behind it (a support view must never carry the Super-Admin's own
-- rights):
--   * Signed in normally (no support header), the account is the Network Admin, with the
--     network rights its role gives (two-step sign-in, as for every network leader).
--   * In a support view, the pre-request (migrations 73 and 75) answers every request as the
--     person being viewed, read-only. The Super-Admin's own id is gone from the request, so
--     their own Network Admin rights are off for the whole view.
--   * A Super-Admin can't view as themselves (that would be their own rights, read-only, and
--     shows nothing useful), so their own account is left out of the people they may choose.
-- A Super-Admin is still never a church leader (app_users, migration 73).
-- -------------------------------------------------------------------------------------

drop trigger support_admins_not_network_user on public.support_admins;
drop trigger network_users_not_support_admin on public.network_users;
drop function app.support_admin_not_network_user();

-- The people a Super-Admin may view as, as in migration 75, without the Super-Admin themself.
create or replace function public.support_view_targets()
returns table (user_id uuid, display_name text, roles text[], kind text, place text)
language plpgsql stable security definer set search_path = ''
as $fn$
declare
  v_admin uuid := (select auth.uid());
begin
  if app.my_support_church() is null then
    raise exception 'Only a Super-Admin can do this' using errcode = '42501';
  end if;
  if not app.request_is_aal2() then
    raise exception 'Finish two-step sign-in first' using errcode = '42501';
  end if;
  return query
  select u.id, u.display_name,
         coalesce(array_agg(distinct ra.role::text order by ra.role::text) filter (where ra.role is not null), '{}'),
         'church'::text, c.name
  from public.app_users u
  join public.churches c on c.id = u.church_id
  left join public.role_assignments ra on ra.user_id = u.id and ra.is_active
  where u.is_active and app.support_can_view_church(v_admin, u.church_id)
  group by u.id, u.display_name, c.name
  union all
  select nu.id, nu.display_name,
         coalesce(array_agg(distinct nr.role::text order by nr.role::text) filter (where nr.role is not null), '{}'),
         'network'::text, n.name
  from public.network_users nu
  join public.networks n on n.id = nu.network_id
  left join public.network_role_assignments nr on nr.user_id = nu.id and nr.network_id = nu.network_id and nr.is_active
  where nu.is_active and nu.id <> v_admin                 -- never themself (migration 76)
    and app.support_can_view_network(v_admin, nu.network_id)
  group by nu.id, nu.display_name, n.name
  order by 4, 5, 2;
end $fn$;

-- Starting a view checks the same: never as themself. Wrapped round migration 75's function
-- by renaming it, so its checks and logging stay exactly as reviewed.
alter function public.support_view_start(uuid, text) rename to support_view_start_checked;
revoke all on function public.support_view_start_checked(uuid, text) from public, anon, authenticated;
alter function public.support_view_start_checked(uuid, text) set schema app;

create function public.support_view_start(p_target uuid, p_kind text default 'church')
returns table (session_id uuid, expires_at timestamptz, display_name text)
language plpgsql volatile security definer set search_path = ''
as $fn$
begin
  -- Review 96 F3: the Super-Admin check first, so others get the right message.
  if app.my_support_church() is null then
    raise exception 'Only a Super-Admin can do this' using errcode = '42501';
  end if;
  if p_target = (select auth.uid()) then
    raise exception 'Choose someone other than yourself' using errcode = '22023';
  end if;
  return query select * from app.support_view_start_checked(p_target, p_kind);
end $fn$;
revoke all on function public.support_view_start(uuid, text) from public, anon;
grant execute on function public.support_view_start(uuid, text) to authenticated;

-- Review 96 F1: Edge Functions don't run the pre-request, so during a view they would act with
-- the Super-Admin's own rights (now Network Admin). Has this caller a support view open? The
-- network-admin Edge Function refuses while it is ("End the support view first"); the app
-- also refuses to call any Edge Function during a view. About the caller only.
create or replace function public.my_support_view_open() returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.support_sessions s
                 where s.admin_user_id = (select auth.uid()) and s.ended_at is null and s.expires_at > now())
$$;
revoke all on function public.my_support_view_open() from public, anon;
grant execute on function public.my_support_view_open() to authenticated;
