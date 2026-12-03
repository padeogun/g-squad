-- -------------------------------------------------------------------------------------
-- Migration 47: server-side defaults for church_id and the "who" columns on the
-- migration-46 tables (kyc_invitations, app_feedback).
--
-- Why: the browser should never choose its own church or claim to be someone else, so
-- these come from the signed-in user (app.current_church_id(), auth.uid()); RLS still
-- checks them. It also makes them optional in the generated Insert types, so the screens
-- can use plain supabase.from(...) calls without casts.
--
-- The live project already has these defaults (applied with migration 46 on 3 Dec 2026);
-- SET DEFAULT is idempotent, so this only brings the repo's migrations in line with it.
-- -------------------------------------------------------------------------------------
alter table public.kyc_invitations
  alter column church_id  set default app.current_church_id(),
  alter column created_by set default auth.uid();

alter table public.app_feedback
  alter column church_id    set default app.current_church_id(),
  alter column submitted_by set default auth.uid();
