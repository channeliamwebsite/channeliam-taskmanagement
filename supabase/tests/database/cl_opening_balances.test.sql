-- Opening CL balances and the start month of monthly credits (079).
-- Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- old: joined 2021, one opening credit. zero: joined 2025, none. newer: joins in April 2027.
insert into auth.users (id, email, raw_user_meta_data) values
  ('f7900000-0000-4000-8000-000000000001', 'sa@open.test', '{"full_name":"SA"}'),
  ('f7900000-0000-4000-8000-000000000002', 'old@open.test', '{"full_name":"Old"}'),
  ('f7900000-0000-4000-8000-000000000003', 'zero@open.test', '{"full_name":"Zero"}'),
  ('f7900000-0000-4000-8000-000000000004', 'newer@open.test', '{"full_name":"Newer"}');
update public.profiles set role = 'SUPER_ADMIN' where id = 'f7900000-0000-4000-8000-000000000001';
update public.profiles set created_at = '2021-11-10 10:00+05:30' where id = 'f7900000-0000-4000-8000-000000000002';
update public.profiles set created_at = '2025-07-07 10:00+05:30' where id = 'f7900000-0000-4000-8000-000000000003';
update public.profiles set created_at = '2027-04-12 10:00+05:30' where id = 'f7900000-0000-4000-8000-000000000004';
insert into public.hr_cl_opening_credits values ('f7900000-0000-4000-8000-000000000002', '2026-12-01');
-- Leave approved before the start month.
insert into public.hr_leave_applications (user_id, leave_type, start_date, end_date, working_days, reason, status, decided_at) values
  ('f7900000-0000-4000-8000-000000000002', 'CL', '2026-12-30', '2026-12-30', 1, 'History', 'APPROVED', now()),
  ('f7900000-0000-4000-8000-000000000003', 'CL', '2026-11-26', '2026-11-27', 2, 'History', 'APPROVED', now());

select is((select cl_credits_start_month from public.hr_settings), '2027-01-01'::date, 'monthly credits start in January 2027');

select is((select string_agg(private.hr_cl_available('f7900000-0000-4000-8000-000000000002', d::date)::text, ',' order by d)
           from unnest('{2026-12-31,2027-01-02,2027-01-31,2027-02-01,2027-02-28,2027-03-01,2027-04-01,2027-12-31}'::date[]) d),
  '1,2,2,3,3,3,3,3', 'December and January credits: 2 now although leave was taken in December; December''s expires after 28 February');
select is((select string_agg(private.hr_cl_available('f7900000-0000-4000-8000-000000000003', d::date)::text, ',' order by d)
           from unnest('{2026-12-31,2027-01-02,2027-01-31,2027-02-01,2027-03-01,2027-04-01,2027-05-01,2028-01-01}'::date[]) d),
  '0,1,1,2,3,3,3,3', 'no opening credit: 1 from January, 2 on 1 February, at most 3 unused');
select is((select string_agg(private.hr_cl_available('f7900000-0000-4000-8000-000000000004', d::date)::text, ',' order by d)
           from unnest('{2027-03-31,2027-04-12,2027-05-01}'::date[]) d),
  '0,1,2', 'someone joining later still starts in the joining month');

-- Balance, credit list and the checks agree.
set local role authenticated;
set local request.jwt.claims to '{"sub":"f7900000-0000-4000-8000-000000000003","role":"authenticated"}';
select lives_ok($$ select public.hr_apply_leave('CL', '2027-01-20', '2027-01-20', 'January') $$, 'January''s credit covers a January day');
select throws_like($$ select public.hr_apply_leave('CL', '2027-01-21', '2027-01-21', 'Again') $$,
  'Not enough Casual Leave%', 'but not a second one');
select lives_ok($$ select public.hr_apply_leave('CL', '2027-02-10', '2027-02-10', 'February') $$, 'February''s credit covers a February day');
select throws_like($$ select public.hr_apply_leave('CL', '2027-02-11', '2027-02-11', 'Again') $$,
  'Not enough Casual Leave%', 'and again only one');
select is((select count(*)::int from public.hr_cl_opening_credits), 0, 'an employee cannot see others'' opening credits');
select throws_ok($$ insert into public.hr_cl_opening_credits values ('f7900000-0000-4000-8000-000000000003', '2026-12-01') $$,
  '42501', null, 'nor add one');
select throws_ok($$ update public.hr_settings set cl_credits_start_month = '2026-01-01' $$, '42501', null, 'nor move the start month');
set local request.jwt.claims to '{"sub":"f7900000-0000-4000-8000-000000000002","role":"authenticated"}';
select throws_like($$ select public.hr_apply_leave('CL', '2026-12-28', '2026-12-28', 'Backdated') $$,
  'Not enough Casual Leave%', 'new CL dated before the start month is refused');
select lives_ok($$ select public.hr_apply_leave('CL', '2027-02-26', '2027-02-26', 'Late February') $$, 'CL on 26 February');
reset role;
set local request.jwt.claims to '';
select is((select string_agg(to_char(credit_month, 'YYYY-MM'), ',') from private.hr_cl_allocate('f7900000-0000-4000-8000-000000000002', '{APPROVED,PENDING}') where used = 1),
  '2026-12', 'uses the opening credit first');
set local role authenticated;
set local request.jwt.claims to '{"sub":"f7900000-0000-4000-8000-000000000001","role":"authenticated"}';
select is((select available from public.hr_leave_balance(u) where leave_type = 'CL'),
          (select count(*)::numeric from public.hr_cl_credits(u) where status = 'AVAILABLE'),
          'the balance equals the available credits listed on the profile')
from unnest('{f7900000-0000-4000-8000-000000000002,f7900000-0000-4000-8000-000000000003}'::uuid[]) u;
reset role;
set local request.jwt.claims to '';
select is((select count(*)::int from public.hr_leave_applications where reason = 'History' and status = 'APPROVED'), 2, 'history is untouched');

select * from finish();
rollback;
