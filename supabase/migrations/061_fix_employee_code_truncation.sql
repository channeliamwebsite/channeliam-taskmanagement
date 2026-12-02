-- =============================================================================
-- 061_fix_employee_code_truncation.sql   (bug fix only: no RLS, permission,
-- role, schema or FK changes; does not touch the sequence's current value
-- or any existing row)
--
-- Root cause: hr_employee_profiles.employee_code's default (051) is
-- 'IM' || lpad(nextval('hr_employee_code_seq')::text, 3, '0'). Postgres's
-- lpad TRUNCATES on the right when the input is already longer than the
-- target width -- it only pads shorter strings, it never widens past the
-- target. Once the sequence passes 999, every value's 4-digit text gets cut
-- back down to its first 3 characters (1000->'100', 1001->'100', ...,
-- 1099->'100', 1100->'110', ...), so every run of 100 consecutive sequence
-- values collapses onto the same employee_code, which the UNIQUE constraint
-- then rejects as a duplicate on the second colliding insert. The
-- CHECK constraint (051, '^IM[0-9]{3}$', exactly 3 digits) doesn't catch
-- this: a truncated 3-digit string still matches it.
--
-- This was latent since 051 (the sequence only needed to pass 999 for it to
-- surface) and finally did, after many months of pgTAP runs across this
-- session -- sequences are not transactional, so nextval() calls inside a
-- test's rolled-back transaction still permanently advance the sequence.
--
-- Fix: never truncate. Split the generator into a pure formatter
-- (private.format_employee_code, takes the integer directly -- no sequence
-- access, fully deterministic, trivially unit-testable) and
-- private.next_employee_code (calls nextval() exactly once, same as the old
-- default did, and formats the result). Below 1000: unchanged, 3-digit
-- zero-padded (001..999). At or above 1000: the plain integer, never cut
-- down (1000, 1001, 1002, ...) -- exactly the existing, unbounded growth
-- every plain sequence already has; only the display padding was ever
-- capped. The CHECK constraint is relaxed from exactly 3 digits to 3-or-more
-- (still NOT VALID, so it governs new rows only -- every existing
-- CH-0001-style and IM0xx-style code, already 3 digits, still matches).
--
-- Concurrency: unchanged and already safe. nextval() is lock-free and
-- guarantees no two concurrent callers ever receive the same integer; this
-- fix only changes how that already-unique integer is rendered as text, so
-- the uniqueness guarantee that was never actually broken is untouched.
-- Does not reset hr_employee_code_seq or modify any existing
-- hr_employee_profiles row -- new inserts only, going forward.
-- =============================================================================

create or replace function private.format_employee_code(p_n bigint)
returns text
language sql
immutable
set search_path = ''
as $$
  select 'IM' || case when p_n < 1000 then lpad(p_n::text, 3, '0') else p_n::text end
$$;

comment on function private.format_employee_code(bigint) is
  'Pure, deterministic: 1..999 -> IM001..IM999 (zero-padded); 1000+ -> IM1000, IM1001, ... (never truncated -- the 061 fix). No sequence access, so it is safe to call directly with any integer for testing.';

create or replace function private.next_employee_code()
returns text
language sql
security definer
set search_path = ''
as $$
  select private.format_employee_code(nextval('public.hr_employee_code_seq'))
$$;

comment on function private.next_employee_code() is
  'Calls nextval() exactly once (same guarantee as any plain sequence default -- concurrency-safe, never repeats) and formats it through format_employee_code (061). This is the employee_code column default; hr_employee_code_seq''s current value and every already-issued code are untouched.';

revoke all on function private.format_employee_code(bigint), private.next_employee_code() from public, anon, authenticated;

alter table public.hr_employee_profiles alter column employee_code
  set default private.next_employee_code();

alter table public.hr_employee_profiles drop constraint if exists hr_employee_profiles_employee_code_check;
alter table public.hr_employee_profiles add constraint hr_employee_profiles_employee_code_check
  check (employee_code ~ '^IM[0-9]{3,}$') not valid;
