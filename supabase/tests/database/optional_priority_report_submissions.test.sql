-- Migration 078: optional priority, and the daily-report submission register.
-- Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Employee codes from outside the real sequence (sequences do not roll back).
create function pg_temp.rehearsal_code() returns text language sql volatile as $$
  select 'IM' || lpad(n::text, 3, '0') from generate_series(999, 100, -1) n
  where not exists (select 1 from public.hr_employee_profiles p where p.employee_code = 'IM' || lpad(n::text, 3, '0'))
  limit 1
$$;
alter table public.hr_employee_profiles alter column employee_code set default pg_temp.rehearsal_code();

-- One statement each: the code lookup must see the previous row.
insert into auth.users (id, email, raw_user_meta_data) values ('e8000000-0000-4000-8000-000000000001', 'sa@m078.test', '{"full_name":"Super"}');
insert into auth.users (id, email, raw_user_meta_data) values ('e8000000-0000-4000-8000-000000000002', 'admin@m078.test', '{"full_name":"Admin Manager"}');
insert into auth.users (id, email, raw_user_meta_data) values ('e8000000-0000-4000-8000-000000000003', 'om@m078.test', '{"full_name":"Ops Manager"}');
insert into auth.users (id, email, raw_user_meta_data) values ('e8000000-0000-4000-8000-000000000004', 'emp1@m078.test', '{"full_name":"Employee One"}');
insert into auth.users (id, email, raw_user_meta_data) values ('e8000000-0000-4000-8000-000000000005', 'emp2@m078.test', '{"full_name":"Employee Two"}');
insert into auth.users (id, email, raw_user_meta_data) values ('e8000000-0000-4000-8000-000000000006', 'admin2@m078.test', '{"full_name":"Other Admin"}');
update public.profiles set role = 'SUPER_ADMIN' where id = 'e8000000-0000-4000-8000-000000000001';
update public.profiles set role = 'ADMIN' where id in ('e8000000-0000-4000-8000-000000000002', 'e8000000-0000-4000-8000-000000000006');
update public.profiles set role = 'OPERATIONAL_MANAGER' where id = 'e8000000-0000-4000-8000-000000000003';
update public.profiles set manager_id = 'e8000000-0000-4000-8000-000000000002' where id = 'e8000000-0000-4000-8000-000000000004';

insert into public.workspaces (id, name, created_by) values
  ('e9000000-0000-4000-8000-000000000001', 'M078', 'e8000000-0000-4000-8000-000000000001');
insert into public.workspace_members (workspace_id, user_id)
select 'e9000000-0000-4000-8000-000000000001', id from public.profiles
where id::text like 'e8000000%' and id <> 'e8000000-0000-4000-8000-000000000001'
on conflict do nothing;
insert into public.projects (id, workspace_id, name, created_by) values
  ('ea000000-0000-4000-8000-000000000001', 'e9000000-0000-4000-8000-000000000001', 'P078', 'e8000000-0000-4000-8000-000000000002');

set local role authenticated;

-- Optional priority --------------------------------------------------------------
set local request.jwt.claims to '{"sub":"e8000000-0000-4000-8000-000000000002","role":"authenticated"}';
select lives_ok($$ select public.create_task(p_project_id => 'ea000000-0000-4000-8000-000000000001', p_title => 'No priority', p_assignee_ids => array['e8000000-0000-4000-8000-000000000004']::uuid[]) $$,
  'a task can be created without a priority or a due date');
select is((select priority::text || '/' || coalesce(due_date::text, '-') from public.tasks where title = 'No priority'), null, 'its priority is empty, not MEDIUM');
select lives_ok($$ select public.create_task(p_project_id => 'ea000000-0000-4000-8000-000000000001', p_title => 'High one', p_assignee_ids => array['e8000000-0000-4000-8000-000000000004']::uuid[], p_priority => 'HIGH') $$,
  'a priority can still be given');
select is((select priority::text from public.tasks where title = 'High one'), 'HIGH', 'and it is stored');
select lives_ok($$ update public.tasks set priority = null where title = 'High one' $$, 'its manager can clear the priority');
select lives_ok($$ update public.tasks set priority = 'URGENT' where title = 'No priority' $$, 'and set one later');
select lives_ok($$ select public.create_work_item(p_project_id => 'ea000000-0000-4000-8000-000000000001', p_title => 'Story', p_workflow_type => 'NEWS', p_owner_id => 'e8000000-0000-4000-8000-000000000002',
  p_stages => '[{"title":"Write","kind":"WRITING","assignee_id":"e8000000-0000-4000-8000-000000000004"}]'::jsonb,
  p_publications => '[{"destination":"WEBSITE"},{"destination":"INSTAGRAM"},{"destination":"FACEBOOK"},{"destination":"YOUTUBE"},{"destination":"LINKEDIN"},{"destination":"TWITTER"}]'::jsonb) $$,
  'a news item without priority can be planned on all six platforms');
select is((select count(*)::int from public.tasks t where t.priority is null and (t.title = 'Story' or t.title = 'Write')), 2, 'the item and its stage have no priority');

-- Submission register -------------------------------------------------------------
set local request.jwt.claims to '{"sub":"e8000000-0000-4000-8000-000000000004","role":"authenticated"}';
select lives_ok($$ select public.submit_morning_plan('e9000000-0000-4000-8000-000000000001', 'secret plan') $$, 'employee one submits a plan');
select lives_ok($$ select public.submit_evening_report('e9000000-0000-4000-8000-000000000001', 1, 'secret work') $$, 'and a report');
select throws_ok($$ update public.daily_reports set evening_submitted_at = '2020-01-01' where user_id = auth.uid() $$, '42501', null, 'an employee cannot change the submission time');
select throws_ok($$ update public.daily_reports set reporting_manager_id = null where user_id = auth.uid() $$, '42501', null, 'nor the recorded manager');
select is((select reporting_manager_id from public.daily_reports where user_id = auth.uid()), 'e8000000-0000-4000-8000-000000000002'::uuid, 'the reporting manager is recorded with the report');
select is((select evening_submitted_at from public.daily_reports where user_id = auth.uid()), now(), 'the submission time is the server''s own clock');
select is((select count(*)::int from public.daily_report_submissions((now() at time zone 'Asia/Kolkata')::date, (now() at time zone 'Asia/Kolkata')::date)), 0, 'an employee without direct reports sees nobody');

set local request.jwt.claims to '{"sub":"e8000000-0000-4000-8000-000000000002","role":"authenticated"}';
select is((select string_agg(employee_name || ':' || status || ':' || manager_name, ',') from public.daily_report_submissions((now() at time zone 'Asia/Kolkata')::date, (now() at time zone 'Asia/Kolkata')::date)),
  'Employee One:COMPLETE:Admin Manager', 'the reporting manager sees their direct report, the status and the manager name');
select is((select evening_submitted_at from public.daily_report_submissions((now() at time zone 'Asia/Kolkata')::date, (now() at time zone 'Asia/Kolkata')::date)), now(), 'with the exact submission time');
select is((select count(*)::int from public.daily_reports where user_id <> auth.uid()), 0, 'but still cannot read the report itself (055)');

set local request.jwt.claims to '{"sub":"e8000000-0000-4000-8000-000000000006","role":"authenticated"}';
select is((select count(*)::int from public.daily_report_submissions((now() at time zone 'Asia/Kolkata')::date, (now() at time zone 'Asia/Kolkata')::date)), 0, 'another admin, who manages nobody, sees nobody');

set local request.jwt.claims to '{"sub":"e8000000-0000-4000-8000-000000000003","role":"authenticated"}';
select is((select status from public.daily_report_submissions((now() at time zone 'Asia/Kolkata')::date, (now() at time zone 'Asia/Kolkata')::date) where employee_name = 'Employee Two'), 'NOT_SUBMITTED', 'the operational manager sees who has not submitted');
select is((select count(*)::int from public.daily_reports where user_id <> auth.uid()), 0, 'and cannot read report content either');

set local request.jwt.claims to '{"sub":"e8000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is((select count(*)::int from public.daily_report_submissions((now() at time zone 'Asia/Kolkata')::date, (now() at time zone 'Asia/Kolkata')::date) where user_id::text like 'e8000000%'), 5, 'super admin sees everyone who reports');
select throws_ok($$ select * from public.daily_report_submissions('2026-01-01', '2026-12-31') $$, '22023', null, 'the period is limited');

-- The manager is the one at submission time, not whoever manages them later.
reset role;
update public.profiles set manager_id = 'e8000000-0000-4000-8000-000000000006' where id = 'e8000000-0000-4000-8000-000000000004';
set local role authenticated;
select is((select manager_name from public.daily_report_submissions((now() at time zone 'Asia/Kolkata')::date, (now() at time zone 'Asia/Kolkata')::date) where user_id = 'e8000000-0000-4000-8000-000000000004'), 'Admin Manager', 'history keeps the manager at submission');

reset role;
set local role anon;
select throws_ok($$ select * from public.daily_report_submissions('2026-12-31', '2026-12-31') $$, '42501', null, 'signed-out visitors cannot call it');
reset role;

select * from finish();
rollback;
