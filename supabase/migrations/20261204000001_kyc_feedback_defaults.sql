-- -------------------------------------------------------------------------------------
-- Migration 47: add server-side defaults for church_id and audit columns on the
-- migration-46 tables so client inserts need not pass those values explicitly.
-- Without defaults the Supabase-generated TypeScript types require the caller to
-- supply them; with defaults they become optional in the Insert type.
-- -------------------------------------------------------------------------------------

-- kyc_invitations: church_id comes from the caller's church; created_by from their UID.
alter table public.kyc_invitations
  alter column church_id  set default app.current_church_id(),
  alter column created_by set default auth.uid();

-- app_feedback: same pattern.
alter table public.app_feedback
  alter column church_id    set default app.current_church_id(),
  alter column submitted_by set default auth.uid();
