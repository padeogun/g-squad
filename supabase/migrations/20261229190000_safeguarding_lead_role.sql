-- =====================================================================================
-- G-Squad Planner: 91. Safeguarding Lead role (Paul, 29 Dec 2026)
-- Only adds the enum value. Postgres cannot use a new enum value in the same transaction
-- that adds it, and each migration runs in one transaction, so the rules that use it are
-- in migration 92.
-- =====================================================================================

-- Safeguarding Lead: church-wide; reads the safeguarding notes on event plans, and nothing
-- else beyond what every leader sees.
alter type public.app_role add value if not exists 'safeguarding_lead' after 'pastoral_lead';
