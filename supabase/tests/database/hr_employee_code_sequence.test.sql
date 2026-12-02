-- Employee code generation (051, fixed by 061): lpad truncated once the
-- sequence passed 999, collapsing every run of 100 consecutive values onto
-- the same code. private.format_employee_code is now a pure function (no
-- sequence access), so the 998/999/1000/1001 boundary is tested directly
-- with literal integers -- no setval() needed, so hr_employee_code_seq's
-- real, already-advanced value is never touched by this file. The
-- concurrency and normal-creation checks use real inserts, same as every
-- other test in this suite; those only ever advance the sequence forward,
-- exactly like a schedule or task fixture already does, never reset it.
-- Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- ===========================================================================
-- 1. Pure formatting, no sequence involved: the exact 998/999/1000/1001
-- boundary the bug was found at, plus a later boundary (1099/1100) proving
-- it is not a one-off fix for exactly 1000.
-- ===========================================================================
select is(private.format_employee_code(1), 'IM001', '1 -> IM001, zero-padded');
select is(private.format_employee_code(998), 'IM998', '998 -> IM998, zero-padded');
select is(private.format_employee_code(999), 'IM999', '999 -> IM999, zero-padded (last 3-digit value)');
select is(private.format_employee_code(1000), 'IM1000', '061: 1000 -> IM1000, not truncated to IM100');
select is(private.format_employee_code(1001), 'IM1001', '061: 1001 -> IM1001, not truncated to IM100');
select is(private.format_employee_code(1099), 'IM1099', '061: 1099 -> IM1099, not truncated to IM100');
select is(private.format_employee_code(1100), 'IM1100', '061: 1100 -> IM1100, not truncated to IM110 (a later hundred-boundary too)');

-- Uniqueness across the boundary: every one of 995..1005 must format to a
-- distinct code (this is exactly what the old lpad truncation broke -- 1000
-- through 1099 all used to collapse onto 'IM100').
select is(
  (select count(distinct private.format_employee_code(n))::int from generate_series(995, 1005) as n),
  11,
  '061: all 11 codes from 995 to 1005 are pairwise distinct -- no truncation collision across the boundary'
);

-- ===========================================================================
-- 2. Existing employee codes are untouched: 061 does not rewrite any row.
-- (Read-only; whatever already-issued codes exist in this database, their
-- format -- CH-0001 or IM0xx -- still matches the relaxed CHECK constraint.)
-- ===========================================================================
select ok(
  (select bool_and(employee_code ~ '^(CH-[0-9]{4,}|IM[0-9]{3,})$') from public.hr_employee_profiles),
  'every existing employee_code still matches its original format -- none were rewritten by 061'
);

-- ===========================================================================
-- 3. Normal user creation still works, and produces a well-formed,
-- unique code (integration test of the real default, via the real trigger
-- path -- same as any other test file's auth.users fixture).
-- ===========================================================================
insert into auth.users (id, email, raw_user_meta_data) values
  ('ec900000-0000-4000-8000-000000000001', 'seqfix-a@hr.test', '{"full_name":"SeqFix A"}');
select isnt(
  (select employee_code from public.hr_employee_profiles where user_id = 'ec900000-0000-4000-8000-000000000001'),
  null,
  'a newly created user still gets an employee_code (normal creation keeps working)'
);
select ok(
  (select employee_code ~ '^IM[0-9]{3,}$' from public.hr_employee_profiles where user_id = 'ec900000-0000-4000-8000-000000000001'),
  'the new code is well-formed (IM followed by 3 or more digits)'
);

-- ===========================================================================
-- 4. "Concurrent" inserts (several new users in one statement, the same
-- shape Postgres uses for truly concurrent sessions -- each row's trigger
-- calls nextval() exactly once) never produce duplicate codes.
-- ===========================================================================
insert into auth.users (id, email, raw_user_meta_data) values
  ('ec900000-0000-4000-8000-000000000002', 'seqfix-b@hr.test', '{"full_name":"SeqFix B"}'),
  ('ec900000-0000-4000-8000-000000000003', 'seqfix-c@hr.test', '{"full_name":"SeqFix C"}'),
  ('ec900000-0000-4000-8000-000000000004', 'seqfix-d@hr.test', '{"full_name":"SeqFix D"}');
select is(
  (select count(distinct employee_code)::int from public.hr_employee_profiles
     where user_id in ('ec900000-0000-4000-8000-000000000002', 'ec900000-0000-4000-8000-000000000003', 'ec900000-0000-4000-8000-000000000004')),
  3,
  'three users created together all get distinct employee_codes -- no duplicates'
);

-- ===========================================================================
-- 5. The CHECK constraint (relaxed by 061 from exactly 3 digits to 3-or-
-- more) accepts a longer code and still rejects a genuinely malformed one.
-- Uses the same internal flag hr_set_employee_code (051) sets, to isolate
-- the constraint itself from the unrelated "cannot be changed" guard.
-- ===========================================================================
select set_config('private.allow_employee_code_change', 'on', true);
select throws_ok($$
  update public.hr_employee_profiles set employee_code = 'XX123' where user_id = 'ec900000-0000-4000-8000-000000000001'
$$, '23514', null, 'a malformed employee_code is still rejected by the CHECK constraint');
select lives_ok($$
  update public.hr_employee_profiles set employee_code = 'IM99999' where user_id = 'ec900000-0000-4000-8000-000000000001'
$$, '061: a 5-digit employee_code is accepted -- the constraint now allows 3 OR MORE digits, not exactly 3');
select set_config('private.allow_employee_code_change', '', true);

select * from finish();
rollback;
