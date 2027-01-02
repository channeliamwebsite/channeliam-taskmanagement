-- Account types (081): Super Admin and Developer accounts are not employees; a
-- Developer reads diagnostics and bug reports only; a former super admin gets
-- an HR record. Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, email, raw_user_meta_data) values
  ('81000000-0000-4000-8000-000000000001', 'sa@at.test', '{"full_name":"SA"}'),
  ('81000000-0000-4000-8000-000000000002', 'dev@at.test', '{"full_name":"DEV"}'),
  ('81000000-0000-4000-8000-000000000003', 'emp@at.test', '{"full_name":"EMP"}'),
  ('81000000-0000-4000-8000-000000000004', 'former@at.test', '{"full_name":"FORMER"}');
update public.profiles set role = 'SUPER_ADMIN' where id in ('81000000-0000-4000-8000-000000000001', '81000000-0000-4000-8000-000000000004');
update public.profiles set role = 'DEVELOPER' where id = '81000000-0000-4000-8000-000000000002';
insert into public.workspaces (id, name, created_by, timezone) values
  ('82000000-0000-4000-8000-000000000001', 'AT', '81000000-0000-4000-8000-000000000001', 'Asia/Kolkata');
insert into public.workspace_members (workspace_id, user_id) values
  ('82000000-0000-4000-8000-000000000001', '81000000-0000-4000-8000-000000000003') on conflict do nothing;
insert into public.tasks (id, project_id, title) values
  ('83000000-0000-4000-8000-000000000001', (select id from public.projects where workspace_id = '82000000-0000-4000-8000-000000000001' and is_default), 'AT task');
insert into public.bug_reports (workspace_id, reported_by, title, description) values ('82000000-0000-4000-8000-000000000001', '81000000-0000-4000-8000-000000000003', 'AT bug', 'Broken');

-- HR record on becoming an employee
delete from public.hr_employee_profiles where user_id = '81000000-0000-4000-8000-000000000004';
update public.profiles set role = 'INDIVIDUAL' where id = '81000000-0000-4000-8000-000000000004';
select is((select count(*)::int from public.hr_employee_profiles where user_id = '81000000-0000-4000-8000-000000000004' and employee_code is not null), 1,
  'a super admin who becomes an employee gets an HR record with an employee ID');

-- Re-running the backfill rule: a super admin keeps an HR record
select is((select count(*)::int from public.hr_employee_profiles where user_id = '81000000-0000-4000-8000-000000000001'), 1, 'a super admin has an HR record for their details');

-- Guards
select throws_matching($$ insert into public.task_assignees (task_id, user_id) values ('83000000-0000-4000-8000-000000000001', '81000000-0000-4000-8000-000000000001') $$, 'not employees', 'a super admin cannot be given a task');
select throws_matching($$ insert into public.task_assignees (task_id, user_id) values ('83000000-0000-4000-8000-000000000001', '81000000-0000-4000-8000-000000000002') $$, 'not employees', 'a developer cannot be given a task');
select lives_ok($$ insert into public.task_assignees (task_id, user_id) values ('83000000-0000-4000-8000-000000000001', '81000000-0000-4000-8000-000000000003') $$, 'an employee can');
select throws_matching($$ insert into public.attendance_sessions (user_id, workspace_id, work_date) values ('81000000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000001', current_date) $$, 'not employees', 'a super admin has no attendance');
select throws_matching($$ insert into public.workspace_members (workspace_id, user_id) values ('82000000-0000-4000-8000-000000000001', '81000000-0000-4000-8000-000000000002') $$, 'cannot be added', 'a developer cannot join a workspace');
select throws_matching($$ update public.profiles set role = 'DEVELOPER' where id = '81000000-0000-4000-8000-000000000003' $$, 'workspace and project access', 'an employee with workspace access cannot become a developer');

-- An employee's open application stays when they become a super admin; another super admin decides it.
set local role authenticated;
set local request.jwt.claims to '{"sub":"81000000-0000-4000-8000-000000000004","role":"authenticated"}';
select lives_ok($$ select public.hr_apply_leave('WFH', '2027-03-02', '2027-03-02', 'AT visit') $$, 'the new employee can apply for leave');
reset role;
set local request.jwt.claims to '';
update public.profiles set role = 'SUPER_ADMIN' where id = '81000000-0000-4000-8000-000000000004';
set local role authenticated;
set local request.jwt.claims to '{"sub":"81000000-0000-4000-8000-000000000004","role":"authenticated"}';
select throws_ok($$ select public.hr_decide_leave((select id from public.hr_leave_applications where reason = 'AT visit'), true) $$,
  '42501', 'You cannot approve or reject your own leave application.', 'nobody decides their own application');
set local request.jwt.claims to '{"sub":"81000000-0000-4000-8000-000000000001","role":"authenticated"}';
select lives_ok($$ select public.hr_decide_leave((select id from public.hr_leave_applications where reason = 'AT visit'), true) $$, 'another super admin can');
reset role;

-- Super admin
set local role authenticated;
set local request.jwt.claims to '{"sub":"81000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is((select count(*)::int from public.hr_leave_balance()), 0, 'a super admin has no leave balance');
select lives_ok($$ select public.system_diagnostics() $$, 'a super admin can read diagnostics');

-- Developer
set local request.jwt.claims to '{"sub":"81000000-0000-4000-8000-000000000002","role":"authenticated"}';
select lives_ok($$ select public.system_diagnostics() $$, 'a developer can read diagnostics');
select lives_ok($$ select * from public.scheduled_job_health() $$, 'a developer can read job health');
select is((select count(*)::int from public.bug_reports where title = 'AT bug'), 1, 'a developer reads bug reports');
select is((select count(*)::int from public.tasks), 0, 'a developer sees no tasks');
select is((select count(*)::int from public.profiles where id <> '81000000-0000-4000-8000-000000000002'), 0, 'a developer sees no colleagues');
select is((select count(*)::int from public.hr_leave_applications), 0, 'a developer sees no leave');
select is((select count(*)::int from public.attendance_sessions), 0, 'a developer sees no attendance');
select throws_ok($$ select public.hr_decide_leave(gen_random_uuid(), true) $$, '42501', null, 'a developer cannot decide leave');
select throws_ok($$ select public.retry_scheduled_job('client-reports') $$, '42501', null, 'a developer cannot run a job');

-- Employee
set local request.jwt.claims to '{"sub":"81000000-0000-4000-8000-000000000003","role":"authenticated"}';
select throws_ok($$ select public.system_diagnostics() $$, '42501', null, 'an employee cannot read diagnostics');
select is((select count(*)::int from public.app_error_log), 0, 'an employee sees no errors');
reset role;

select * from finish();
rollback;
