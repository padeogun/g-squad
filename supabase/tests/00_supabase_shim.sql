-- =====================================================================================
-- LOCAL TEST SHIM ONLY. Do NOT run this on a real Supabase project.
-- Recreates the small parts of Supabase the migrations rely on, so they can be tested on
-- plain Postgres: the anon / authenticated / service_role roles, the auth schema, the
-- auth.users table and auth.uid(), which reads the signed-in user's id from the JWT claims.
-- =====================================================================================

-- API roles. service_role bypasses row-level security, exactly as on Supabase.
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin noinherit;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin noinherit;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    create role service_role nologin noinherit bypassrls;
  end if;
end $$;

create schema if not exists auth;

-- Minimal auth.users: Supabase Auth owns this table on a real project.
create table if not exists auth.users (
  id    uuid primary key,
  email text
);
-- Invitation state, as on Supabase (migration 40 reads these). Test users are created
-- unconfirmed; tests confirm the ones they need.
alter table auth.users add column if not exists invited_at timestamptz;
alter table auth.users add column if not exists email_confirmed_at timestamptz;
alter table auth.users add column if not exists last_sign_in_at timestamptz;

-- Same logic as Supabase's auth.uid(): the "sub" claim of the request's JWT.
create or replace function auth.uid() returns uuid
language sql stable
as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$$;

grant usage on schema auth to anon, authenticated, service_role;
grant execute on function auth.uid() to anon, authenticated, service_role;

-- Supabase grants table privileges on public to the API roles by default; RLS then decides
-- which rows they see. Mirror those defaults so the tests exercise RLS, not missing grants.
grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;

-- Migration 63: the small part of Supabase Storage the leader-resources rules use. On Supabase
-- the storage schema, its buckets and objects tables and storage.foldername() already exist
-- (the Storage service owns them, and its API applies the RLS rules on storage.objects).
create schema if not exists storage;
create table if not exists storage.buckets (
  id                 text primary key,
  name               text not null,
  owner              uuid,
  public             boolean default false,
  file_size_limit    bigint,
  allowed_mime_types text[],
  created_at         timestamptz default now(),
  updated_at         timestamptz default now()
);
create table if not exists storage.objects (
  id         uuid primary key default gen_random_uuid(),
  bucket_id  text references storage.buckets(id),
  name       text,
  owner      uuid,
  metadata   jsonb,
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  unique (bucket_id, name)
);
alter table storage.objects enable row level security;
grant usage on schema storage to anon, authenticated, service_role;
grant select, insert, update, delete on storage.objects to authenticated, service_role;
grant select on storage.buckets to authenticated, service_role;
