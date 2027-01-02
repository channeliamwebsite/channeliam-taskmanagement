-- 080: the Developer role.
--
-- Alone in its own migration: Postgres cannot use a new enum value in the
-- transaction that adds it. Its rules are in 081. Until an account is given
-- this role, nothing changes.

alter type public.user_role add value if not exists 'DEVELOPER';
