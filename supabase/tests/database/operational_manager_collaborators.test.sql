-- Migration 065: an Operational Manager grants and revokes project access
-- (project_collaborators) for department-workspace projects. Every 030 rule
-- still applies; Admins and Individuals still cannot grant; the Super Admin
-- reads the grants but can no longer grant or revoke (read-only). Everything
-- is rolled back.
-- Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixtures (as postgres)
--   W1 department workspace: ad1 (admin), iv1 (individual); project P1
--   W2 department workspace: co (individual from another department)
--   om = Operational Manager (member of nothing), sa = Super Admin
--   personal workspace of ad1 with its own default project
insert into auth.users (id, email, raw_user_meta_data) values
  ('f6000000-0000-4000-8000-000000000001', 'sa@omc.test', '{"full_name":"SA"}'),
  ('f6000000-0000-4000-8000-000000000002', 'om@omc.test', '{"full_name":"OM"}'),
  ('f6000000-0000-4000-8000-000000000003', 'ad1@omc.test', '{"full_name":"AD1"}'),
  ('f6000000-0000-4000-8000-000000000004', 'iv1@omc.test', '{"full_name":"IV1"}'),
  ('f6000000-0000-4000-8000-000000000005', 'co@omc.test', '{"full_name":"CO"}');
update public.profiles set role = 'SUPER_ADMIN' where id = 'f6000000-0000-4000-8000-000000000001';
update public.profiles set role = 'OPERATIONAL_MANAGER' where id = 'f6000000-0000-4000-8000-000000000002';
update public.profiles set role = 'ADMIN' where id = 'f6000000-0000-4000-8000-000000000003';
insert into public.workspaces (id, name, created_by) values
  ('f5000000-0000-4000-8000-000000000001', 'OMC One', 'f6000000-0000-4000-8000-000000000001'),
  ('f5000000-0000-4000-8000-000000000002', 'OMC Two', 'f6000000-0000-4000-8000-000000000001');
insert into public.workspaces (id, name, created_by, is_personal) values
  ('f5000000-0000-4000-8000-000000000009', 'OMC Personal', 'f6000000-0000-4000-8000-000000000003', true);
insert into public.workspace_members (workspace_id, user_id) values
  ('f5000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000003'),
  ('f5000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000004'),
  ('f5000000-0000-4000-8000-000000000002', 'f6000000-0000-4000-8000-000000000005');
insert into public.projects (id, workspace_id, name, created_by) values
  ('f4000000-0000-4000-8000-000000000001', 'f5000000-0000-4000-8000-000000000001', 'P1', 'f6000000-0000-4000-8000-000000000003');
create temporary table personal_project as
  select id from public.projects where workspace_id = 'f5000000-0000-4000-8000-000000000009' limit 1;
grant select on personal_project to authenticated;

set local role authenticated;

-- Refused for the Super Admin (read-only), Admins and Individuals
set local request.jwt.claims to '{"sub":"f6000000-0000-4000-8000-000000000001","role":"authenticated"}';
select throws_ok($$ insert into public.project_collaborators (project_id, user_id, granted_by)
  values ('f4000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000005', 'f6000000-0000-4000-8000-000000000001') $$,
  '42501', null, 'the Super Admin cannot grant project access');
set local request.jwt.claims to '{"sub":"f6000000-0000-4000-8000-000000000003","role":"authenticated"}';
select throws_ok($$ insert into public.project_collaborators (project_id, user_id, granted_by)
  values ('f4000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000005', 'f6000000-0000-4000-8000-000000000003') $$,
  '42501', null, 'an admin still cannot grant project access');
set local request.jwt.claims to '{"sub":"f6000000-0000-4000-8000-000000000004","role":"authenticated"}';
select throws_ok($$ insert into public.project_collaborators (project_id, user_id, granted_by)
  values ('f4000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000005', 'f6000000-0000-4000-8000-000000000004') $$,
  '42501', null, 'an individual cannot grant project access');

-- The Operational Manager grants, within every 030 rule
set local request.jwt.claims to '{"sub":"f6000000-0000-4000-8000-000000000002","role":"authenticated"}';
select throws_ok($$ insert into public.project_collaborators (project_id, user_id, granted_by)
  values ('f4000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000005', 'f6000000-0000-4000-8000-000000000003') $$,
  '42501', null, 'granted_by must be the Operational Manager itself');
select lives_ok($$ insert into public.project_collaborators (project_id, user_id, granted_by)
  values ('f4000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000005', 'f6000000-0000-4000-8000-000000000002') $$,
  'the Operational Manager (not a member) gives a person from another department access to one project');
select throws_ok($$ insert into public.project_collaborators (project_id, user_id, granted_by)
  values ('f4000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000004', 'f6000000-0000-4000-8000-000000000002') $$,
  '23514', null, 'a member of the workspace still needs no grant');
select throws_ok($$ insert into public.project_collaborators (project_id, user_id, granted_by)
  values ('f4000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000002', 'f6000000-0000-4000-8000-000000000002') $$,
  '42501', null, 'the Operational Manager cannot grant itself access');
select throws_ok($$ insert into public.project_collaborators (project_id, user_id, granted_by)
  values ((select id from personal_project), 'f6000000-0000-4000-8000-000000000005', 'f6000000-0000-4000-8000-000000000002') $$,
  '42501', null, 'never on a project of a personal workspace');
select is((select count(*)::int from public.project_collaborators where project_id = 'f4000000-0000-4000-8000-000000000001'), 1,
  'the Operational Manager sees who has access to the project');
select is((select count(*)::int from public.workspace_members where user_id = 'f6000000-0000-4000-8000-000000000005'
           and workspace_id = 'f5000000-0000-4000-8000-000000000001'), 0, 'the grant does not make them a member');
reset role;
select is((select user_id from public.activity_logs where action = 'COLLABORATOR_ADDED' and target_user_id = 'f6000000-0000-4000-8000-000000000005'
           and project_id = 'f4000000-0000-4000-8000-000000000001'),
  'f6000000-0000-4000-8000-000000000002'::uuid, 'the grant is audited with the Operational Manager as actor');
set local role authenticated;
set local request.jwt.claims to '{"sub":"f6000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is((select count(*)::int from public.project_collaborators where project_id = 'f4000000-0000-4000-8000-000000000001'), 1,
  'the Super Admin still reads project access');
select is_empty($$ delete from public.project_collaborators where project_id = 'f4000000-0000-4000-8000-000000000001' returning user_id $$,
  'the Super Admin cannot revoke project access');

-- The collaborator is then assignable by the project's Admin (030 unchanged)
set local request.jwt.claims to '{"sub":"f6000000-0000-4000-8000-000000000003","role":"authenticated"}';
select lives_ok($$ select public.create_task('f4000000-0000-4000-8000-000000000001', 'Cross-department work', array['f6000000-0000-4000-8000-000000000005']::uuid[]) $$,
  'the admin assigns the collaborator in the granted project');

-- Revoking: refused while open assignments remain, then allowed
set local request.jwt.claims to '{"sub":"f6000000-0000-4000-8000-000000000002","role":"authenticated"}';
select throws_ok($$ delete from public.project_collaborators where project_id = 'f4000000-0000-4000-8000-000000000001'
  and user_id = 'f6000000-0000-4000-8000-000000000005' $$, '55000', null, 'revoking is refused while the person has open work there');
reset role;
update public.tasks set status = 'COMPLETED' where title = 'Cross-department work';
set local role authenticated;
set local request.jwt.claims to '{"sub":"f6000000-0000-4000-8000-000000000003","role":"authenticated"}';
select is_empty($$ delete from public.project_collaborators where project_id = 'f4000000-0000-4000-8000-000000000001' returning user_id $$,
  'an admin still cannot revoke');
set local request.jwt.claims to '{"sub":"f6000000-0000-4000-8000-000000000002","role":"authenticated"}';
select isnt_empty($$ delete from public.project_collaborators where project_id = 'f4000000-0000-4000-8000-000000000001'
  and user_id = 'f6000000-0000-4000-8000-000000000005' returning user_id $$, 'the Operational Manager revokes the access');

select * from finish();
rollback;
