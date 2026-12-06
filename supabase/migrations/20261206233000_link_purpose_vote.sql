-- =====================================================================================
-- Migration 62a: a new kind of email link, 'vote', for the Greatness Brief's poll.
-- On its own because Postgres cannot use a new enum value in the transaction that adds it.
-- =====================================================================================
alter type public.link_purpose add value if not exists 'vote';
