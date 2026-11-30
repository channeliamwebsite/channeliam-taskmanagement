-- Migration 055: daily_reports SELECT is own-report-only, or company-wide
-- for Super Admin. Proves the actual authorization boundary is RLS itself
-- (direct table reads as each role's own authenticated session), not just
-- what the app's UI chooses to query for -- exactly what 055 was meant to
-- fix: an Admin (and, before 055, the app's intent for an Operational
-- Manager) could read every other employee's and every other Admin's
-- morning/evening report in the workspace.
-- Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixtures (as postgres)
--   W1 = d6..01 (admin1, admin2, om1, emp1, emp2)
--   W2 = d6..02 (emp_w2) -- a second workspace, for the Super Admin
--   cross-workspace read proof
insert into auth.users (id, email, raw_user_meta_data) values
  ('d5000000-0000-4000-8000-000000000001', 'superadmin@drp.test', '{"full_name":"Super Admin"}'),
  ('d5000000-0000-4000-8000-000000000002', 'admin1@drp.test', '{"full_name":"Admin One"}'),
  ('d5000000-0000-4000-8000-000000000003', 'admin2@drp.test', '{"full_name":"Admin Two"}'),
  ('d5000000-0000-4000-8000-000000000004', 'om1@drp.test', '{"full_name":"Ops Manager"}'),
  ('d5000000-0000-4000-8000-000000000005', 'emp1@drp.test', '{"full_name":"Employee One"}'),
  ('d5000000-0000-4000-8000-000000000006', 'emp2@drp.test', '{"full_name":"Employee Two"}'),
  ('d5000000-0000-4000-8000-000000000007', 'empw2@drp.test', '{"full_name":"Employee W2"}');
update public.profiles set role = 'SUPER_ADMIN' where id = 'd5000000-0000-4000-8000-000000000001';
update public.profiles set role = 'ADMIN' where id in ('d5000000-0000-4000-8000-000000000002', 'd5000000-0000-4000-8000-000000000003');
update public.profiles set role = 'OPERATIONAL_MANAGER' where id = 'd5000000-0000-4000-8000-000000000004';
-- d5..05, d5..06, d5..07 keep the default INDIVIDUAL role.

insert into public.workspaces (id, name, created_by) values
  ('d6000000-0000-4000-8000-000000000001', 'DRP W1', 'd5000000-0000-4000-8000-000000000001'),
  ('d6000000-0000-4000-8000-000000000002', 'DRP W2', 'd5000000-0000-4000-8000-000000000001');
insert into public.workspace_members (workspace_id, user_id) values
  ('d6000000-0000-4000-8000-000000000001', 'd5000000-0000-4000-8000-000000000002'),
  ('d6000000-0000-4000-8000-000000000001', 'd5000000-0000-4000-8000-000000000003'),
  ('d6000000-0000-4000-8000-000000000001', 'd5000000-0000-4000-8000-000000000004'),
  ('d6000000-0000-4000-8000-000000000001', 'd5000000-0000-4000-8000-000000000005'),
  ('d6000000-0000-4000-8000-000000000001', 'd5000000-0000-4000-8000-000000000006'),
  ('d6000000-0000-4000-8000-000000000002', 'd5000000-0000-4000-8000-000000000007');

set local role authenticated;

-- Each role submits its own report (requirement 8) -- same functions every
-- role has always used (009/010), unaffected by 055's SELECT-only change.
set local request.jwt.claims to '{"sub":"d5000000-0000-4000-8000-000000000002","role":"authenticated"}';
select lives_ok($$ select public.submit_morning_plan('d6000000-0000-4000-8000-000000000001', 'Admin1 plan') $$, 'admin can submit their own morning plan');
select lives_ok($$ select public.submit_evening_report('d6000000-0000-4000-8000-000000000001', 1, 'Admin1 done') $$, 'admin can submit their own evening report');

set local request.jwt.claims to '{"sub":"d5000000-0000-4000-8000-000000000003","role":"authenticated"}';
select lives_ok($$ select public.submit_morning_plan('d6000000-0000-4000-8000-000000000001', 'Admin2 plan') $$, 'a second admin can submit their own morning plan');
select lives_ok($$ select public.submit_evening_report('d6000000-0000-4000-8000-000000000001', 1, 'Admin2 done') $$, 'a second admin can submit their own evening report');

set local request.jwt.claims to '{"sub":"d5000000-0000-4000-8000-000000000004","role":"authenticated"}';
select lives_ok($$ select public.submit_morning_plan('d6000000-0000-4000-8000-000000000001', 'OM plan') $$, 'operational manager can submit their own morning plan');
select lives_ok($$ select public.submit_evening_report('d6000000-0000-4000-8000-000000000001', 1, 'OM done') $$, 'operational manager can submit their own evening report');

set local request.jwt.claims to '{"sub":"d5000000-0000-4000-8000-000000000005","role":"authenticated"}';
select lives_ok($$ select public.submit_morning_plan('d6000000-0000-4000-8000-000000000001', 'Emp1 plan') $$, 'individual can submit their own morning plan');
select lives_ok($$ select public.submit_evening_report('d6000000-0000-4000-8000-000000000001', 1, 'Emp1 done') $$, 'individual can submit their own evening report');

set local request.jwt.claims to '{"sub":"d5000000-0000-4000-8000-000000000006","role":"authenticated"}';
select lives_ok($$ select public.submit_evening_report('d6000000-0000-4000-8000-000000000001', 1, 'Emp2 done') $$, 'a second individual can submit their own evening report');

set local request.jwt.claims to '{"sub":"d5000000-0000-4000-8000-000000000007","role":"authenticated"}';
select lives_ok($$ select public.submit_evening_report('d6000000-0000-4000-8000-000000000002', 1, 'EmpW2 done') $$, 'an individual in a second workspace can submit their own evening report');

-- Super Admin: reads every report, across both workspaces (requirement 1)
set local request.jwt.claims to '{"sub":"d5000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is((select count(*)::int from public.daily_reports where workspace_id = 'd6000000-0000-4000-8000-000000000001'), 5,
  'super admin reads every report in W1 (both admins, the operational manager, both employees)');
select is((select count(*)::int from public.daily_reports where workspace_id = 'd6000000-0000-4000-8000-000000000002'), 1,
  'super admin reads W2''s report too, company-wide, without being a member');
select is((select count(*)::int from public.daily_reports), 6, 'super admin reads all 6 reports across both workspaces');

-- Admin: own reports only (requirements 2, 3, 4)
set local request.jwt.claims to '{"sub":"d5000000-0000-4000-8000-000000000002","role":"authenticated"}';
select is((select count(*)::int from public.daily_reports where user_id = 'd5000000-0000-4000-8000-000000000002'), 1,
  'admin reads their own report');
select is((select count(*)::int from public.daily_reports where user_id = 'd5000000-0000-4000-8000-000000000003'), 0,
  'admin cannot read another admin''s report');
select is((select count(*)::int from public.daily_reports where user_id = 'd5000000-0000-4000-8000-000000000005'), 0,
  'admin cannot read an employee''s report');
select is((select count(*)::int from public.daily_reports where workspace_id = 'd6000000-0000-4000-8000-000000000001'), 1,
  'admin''s workspace-wide query still returns only their own row');
select is((select count(*)::int from public.daily_reports), 1, 'admin reads exactly one row total: their own');

-- Operational Manager: own reports only (requirements 5, 6)
set local request.jwt.claims to '{"sub":"d5000000-0000-4000-8000-000000000004","role":"authenticated"}';
select is((select count(*)::int from public.daily_reports where user_id = 'd5000000-0000-4000-8000-000000000004'), 1,
  'operational manager reads their own report');
select is((select count(*)::int from public.daily_reports where user_id = 'd5000000-0000-4000-8000-000000000005'), 0,
  'operational manager cannot read an employee''s report');
select is((select count(*)::int from public.daily_reports where user_id = 'd5000000-0000-4000-8000-000000000002'), 0,
  'operational manager cannot read an admin''s report');
select is((select count(*)::int from public.daily_reports), 1, 'operational manager reads exactly one row total: their own');

-- Individual: own reports only (requirement 7)
set local request.jwt.claims to '{"sub":"d5000000-0000-4000-8000-000000000005","role":"authenticated"}';
select is((select count(*)::int from public.daily_reports where user_id = 'd5000000-0000-4000-8000-000000000005'), 1,
  'individual reads their own report');
select is((select count(*)::int from public.daily_reports where user_id = 'd5000000-0000-4000-8000-000000000006'), 0,
  'individual cannot read another individual''s report');
select is((select count(*)::int from public.daily_reports), 1, 'individual reads exactly one row total: their own');

reset role;
select * from finish();
rollback;
