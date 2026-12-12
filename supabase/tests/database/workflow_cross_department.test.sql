-- 066: cross-department workflow assignment through project access.
-- One transaction, rolled back. Run: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixtures: three department workspaces (News, Creatives, Digital).
--   ad  ADMIN, News member           ad2 ADMIN, Creatives member
--   om  OPERATIONAL_MANAGER, member of no department workspace
--   wr  INDIVIDUAL News   de INDIVIDUAL Creatives   de2 INDIVIDUAL Creatives
--   pu  INDIVIDUAL Digital            sa SUPER_ADMIN
insert into auth.users (id, email, raw_user_meta_data) values
  ('c6600000-0000-4000-8000-000000000001', 'ad@x66.test',  '{"full_name":"AD"}'),
  ('c6600000-0000-4000-8000-000000000002', 'ad2@x66.test', '{"full_name":"AD2"}'),
  ('c6600000-0000-4000-8000-000000000003', 'om@x66.test',  '{"full_name":"OM"}'),
  ('c6600000-0000-4000-8000-000000000004', 'wr@x66.test',  '{"full_name":"WR"}'),
  ('c6600000-0000-4000-8000-000000000005', 'de@x66.test',  '{"full_name":"DE"}'),
  ('c6600000-0000-4000-8000-000000000006', 'de2@x66.test', '{"full_name":"DE2"}'),
  ('c6600000-0000-4000-8000-000000000007', 'pu@x66.test',  '{"full_name":"PU"}'),
  ('c6600000-0000-4000-8000-000000000008', 'sa@x66.test',  '{"full_name":"SA"}');
update public.profiles set role = 'ADMIN' where id in ('c6600000-0000-4000-8000-000000000001', 'c6600000-0000-4000-8000-000000000002');
update public.profiles set role = 'OPERATIONAL_MANAGER' where id = 'c6600000-0000-4000-8000-000000000003';
update public.profiles set role = 'SUPER_ADMIN' where id = 'c6600000-0000-4000-8000-000000000008';
insert into public.workspaces (id, name, created_by) values
  ('c6610000-0000-4000-8000-000000000001', 'X66 News', 'c6600000-0000-4000-8000-000000000008'),
  ('c6610000-0000-4000-8000-000000000002', 'X66 Creatives', 'c6600000-0000-4000-8000-000000000008'),
  ('c6610000-0000-4000-8000-000000000003', 'X66 Digital', 'c6600000-0000-4000-8000-000000000008');
insert into public.workspace_members (workspace_id, user_id) values
  ('c6610000-0000-4000-8000-000000000001', 'c6600000-0000-4000-8000-000000000001'),
  ('c6610000-0000-4000-8000-000000000001', 'c6600000-0000-4000-8000-000000000004'),
  ('c6610000-0000-4000-8000-000000000002', 'c6600000-0000-4000-8000-000000000002'),
  ('c6610000-0000-4000-8000-000000000002', 'c6600000-0000-4000-8000-000000000005'),
  ('c6610000-0000-4000-8000-000000000002', 'c6600000-0000-4000-8000-000000000006'),
  ('c6610000-0000-4000-8000-000000000003', 'c6600000-0000-4000-8000-000000000007');
insert into public.projects (id, workspace_id, name, status, created_by) values
  ('c6620000-0000-4000-8000-000000000001', 'c6610000-0000-4000-8000-000000000001', 'News client', 'ACTIVE', 'c6600000-0000-4000-8000-000000000001'),
  ('c6620000-0000-4000-8000-000000000002', 'c6610000-0000-4000-8000-000000000001', 'News other', 'ACTIVE', 'c6600000-0000-4000-8000-000000000001');
create temporary table x66 (k text primary key, v uuid);
grant all on x66 to authenticated;

-- ===========================================================================
-- ADMIN of News: cross-department stage owner and publisher
-- ===========================================================================
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000001","role":"authenticated"}';
select lives_ok($$
  insert into x66 values ('item1', public.create_work_item(
    p_project_id => 'c6620000-0000-4000-8000-000000000001', p_title => 'Cross item', p_workflow_type => 'NEWS',
    p_owner_id => 'c6600000-0000-4000-8000-000000000001',
    p_stages => jsonb_build_array(
      jsonb_build_object('title','Write','kind','WRITING','assignee_id','c6600000-0000-4000-8000-000000000004'),
      jsonb_build_object('title','Poster','kind','CREATIVE','assignee_id','c6600000-0000-4000-8000-000000000005')),
    p_publications => jsonb_build_array(jsonb_build_object('destination','WEBSITE','assignee_id','c6600000-0000-4000-8000-000000000007'))))
$$, 'Admin creates a workflow with a Creatives stage owner and a Digital publisher');
select is((select count(*)::int from public.list_workflow_assignable_employees() e where e.id = 'c6600000-0000-4000-8000-000000000005'), 1,
  'Admin lookup lists an employee from another department');
select is((select count(*)::int from public.list_workflow_assignable_employees() e where e.id = 'c6600000-0000-4000-8000-000000000008'), 0,
  'lookup never lists a Super Admin');
reset role;
select is(
  (select array_agg(a.parameter_name::text order by a.ordinal_position) from information_schema.parameters a
   join information_schema.routines r on r.specific_name = a.specific_name
   where r.routine_schema = 'public' and r.routine_name = 'list_workflow_assignable_employees' and a.parameter_mode = 'OUT'),
  array['id', 'full_name', 'department_id'], 'lookup returns only id, full name and department');
select is((select count(*)::int from public.project_collaborators
           where project_id = 'c6620000-0000-4000-8000-000000000001' and user_id in ('c6600000-0000-4000-8000-000000000005', 'c6600000-0000-4000-8000-000000000007')), 2,
  'stage owner and publisher get access to this project');
select is((select count(*)::int from public.project_collaborators
           where project_id = 'c6620000-0000-4000-8000-000000000001' and user_id = 'c6600000-0000-4000-8000-000000000004'), 0,
  'a News member gets no grant');
select is((select count(*)::int from public.workspace_members
           where workspace_id = 'c6610000-0000-4000-8000-000000000001' and user_id in ('c6600000-0000-4000-8000-000000000005', 'c6600000-0000-4000-8000-000000000007')), 0,
  'nobody is added to the News workspace');
select is((select count(*)::int from public.project_collaborators where project_id = 'c6620000-0000-4000-8000-000000000002'), 0,
  'no access to any other project');
select is((select count(*)::int from public.activity_logs
           where action = 'COLLABORATOR_ADDED' and project_id = 'c6620000-0000-4000-8000-000000000001'
             and user_id = 'c6600000-0000-4000-8000-000000000001'), 2,
  'each grant is audited with the Admin as actor');

-- Idempotent: a second item with the same people adds nothing.
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000001","role":"authenticated"}';
select lives_ok($$
  select public.create_work_item(
    p_project_id => 'c6620000-0000-4000-8000-000000000001', p_title => 'Second item', p_workflow_type => 'NEWS',
    p_owner_id => 'c6600000-0000-4000-8000-000000000001',
    p_stages => jsonb_build_array(jsonb_build_object('title','Poster 2','kind','CREATIVE','assignee_id','c6600000-0000-4000-8000-000000000005')))
$$, 'second item with the same cross-department owner');
reset role;
select is((select count(*)::int from public.project_collaborators where project_id = 'c6620000-0000-4000-8000-000000000001'), 2,
  'grants are idempotent');
select is((select count(*)::int from public.activity_logs where action = 'COLLABORATOR_ADDED' and project_id = 'c6620000-0000-4000-8000-000000000001'), 2,
  'no duplicate audit entry');

-- The cross-department stage owner works on their stage and sees nothing else.
insert into x66 select 'poster', id from public.tasks where title = 'Poster' and parent_task_id = (select v from x66 where k = 'item1');
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000005","role":"authenticated"}';
select is((select count(*)::int from public.tasks where id = (select v from x66 where k = 'poster')), 1, 'stage owner sees their stage');
select is((select count(*)::int from public.tasks where title = 'Write'), 0, 'stage owner does not see another person''s stage');
select lives_ok($$ update public.tasks set status = 'IN_PROGRESS' where id = (select v from x66 where k = 'poster') $$, 'stage owner starts their stage');
select throws_ok($$ select public.list_workflow_assignable_employees() $$, '42501', null, 'an Individual cannot use the employee lookup');
select throws_ok($$ select public.create_work_item(
    p_project_id => 'c6620000-0000-4000-8000-000000000001', p_title => 'Ind', p_workflow_type => 'NEWS',
    p_owner_id => 'c6600000-0000-4000-8000-000000000005') $$, '42501', null, 'an Individual cannot create a workflow');
reset role;

-- Publisher with nothing to produce first: handover creates their task at once.
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000001","role":"authenticated"}';
insert into x66 values ('item3', public.create_work_item(
  p_project_id => 'c6620000-0000-4000-8000-000000000001', p_title => 'Publish only', p_workflow_type => 'NEWS',
  p_owner_id => 'c6600000-0000-4000-8000-000000000001',
  p_publications => jsonb_build_array(jsonb_build_object('destination','INSTAGRAM','assignee_id','c6600000-0000-4000-8000-000000000007'))));
reset role;
select is((select count(*)::int from public.tasks t join public.task_assignees ta on ta.task_id = t.id
           where t.parent_task_id = (select v from x66 where k = 'item3') and t.stage_kind = 'PUBLISHING'
             and ta.user_id = 'c6600000-0000-4000-8000-000000000007'), 1,
  'cross-department publisher gets the publishing task at handover');

-- Changing the publisher grants the new one.
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000001","role":"authenticated"}';
select lives_ok($$ update public.task_publications set assignee_id = 'c6600000-0000-4000-8000-000000000006'
  where work_item_id = (select v from x66 where k = 'item1') and destination = 'WEBSITE' $$, 'Admin changes the publisher');
reset role;
select is((select count(*)::int from public.project_collaborators
           where project_id = 'c6620000-0000-4000-8000-000000000001' and user_id = 'c6600000-0000-4000-8000-000000000006'), 1,
  'the new publisher gets access');

-- ===========================================================================
-- Normal task creation and assignment are unchanged
-- ===========================================================================
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000001","role":"authenticated"}';
select throws_ok($$ select public.create_task(p_project_id => 'c6620000-0000-4000-8000-000000000002', p_title => 'Plain',
    p_assignee_ids => array['c6600000-0000-4000-8000-000000000006']::uuid[]) $$,
  '23514', 'Assignee must be an active member of the task''s workspace', 'ordinary task: other department still refused');
select throws_ok($$ select public.create_workflow_task(p_project_id => 'c6620000-0000-4000-8000-000000000002', p_title => 'Plain 2',
    p_assignee_ids => array['c6600000-0000-4000-8000-000000000006']::uuid[]) $$,
  '23514', 'Assignee must be an active member of the task''s workspace', 'non-workflow call through create_workflow_task: unchanged');
select lives_ok($$ select public.create_task(p_project_id => 'c6620000-0000-4000-8000-000000000002', p_title => 'Plain ok',
    p_assignee_ids => array['c6600000-0000-4000-8000-000000000004']::uuid[]) $$, 'ordinary task with a member still works');
reset role;
select is((select count(*)::int from public.project_collaborators where project_id = 'c6620000-0000-4000-8000-000000000002'), 0,
  'ordinary tasks never grant project access');

-- An Admin of another department cannot create here, and grants nothing.
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000002","role":"authenticated"}';
select throws_ok($$ select public.create_work_item(
    p_project_id => 'c6620000-0000-4000-8000-000000000002', p_title => 'Not mine', p_workflow_type => 'NEWS',
    p_owner_id => 'c6600000-0000-4000-8000-000000000006',
    p_stages => jsonb_build_array(jsonb_build_object('title','x','kind','CREATIVE','assignee_id','c6600000-0000-4000-8000-000000000006'))) $$,
  '42501', null, 'an Admin of another department cannot create a workflow in this project');
reset role;
select is((select count(*)::int from public.project_collaborators where project_id = 'c6620000-0000-4000-8000-000000000002'), 0,
  'the refused Admin granted nothing');

-- ===========================================================================
-- An independently existing grant is preserved
-- ===========================================================================
-- 1. An OM gives de2 (Creatives) access to "News other" by hand (065 path).
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000003","role":"authenticated"}';
select lives_ok($$ insert into public.project_collaborators (project_id, user_id, granted_by)
    values ('c6620000-0000-4000-8000-000000000002', 'c6600000-0000-4000-8000-000000000006', 'c6600000-0000-4000-8000-000000000003') $$,
  'OM grants project access by hand');
-- 2. The News Admin then makes de2 a cross-department stage owner there.
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000001","role":"authenticated"}';
select lives_ok($$
  select public.create_work_item(
    p_project_id => 'c6620000-0000-4000-8000-000000000002', p_title => 'Existing grant item', p_workflow_type => 'NEWS',
    p_owner_id => 'c6600000-0000-4000-8000-000000000001',
    p_stages => jsonb_build_array(jsonb_build_object('title','Existing grant poster','kind','CREATIVE','assignee_id','c6600000-0000-4000-8000-000000000006')))
$$, 'Admin assigns the already-granted employee as a stage owner');
reset role;
-- 3. The grant and its original granter are kept.
select is((select granted_by from public.project_collaborators
           where project_id = 'c6620000-0000-4000-8000-000000000002' and user_id = 'c6600000-0000-4000-8000-000000000006'),
  'c6600000-0000-4000-8000-000000000003'::uuid, 'existing grant keeps the OM as its granter');
-- 4. No duplicate grant and no second audit entry.
select is((select count(*)::int from public.project_collaborators
           where project_id = 'c6620000-0000-4000-8000-000000000002' and user_id = 'c6600000-0000-4000-8000-000000000006'), 1,
  'no duplicate grant');
select is((select count(*)::int from public.activity_logs
           where action = 'COLLABORATOR_ADDED' and project_id = 'c6620000-0000-4000-8000-000000000002'
             and target_user_id = 'c6600000-0000-4000-8000-000000000006'), 1,
  'only the OM''s grant is audited');
select is((select user_id from public.activity_logs
           where action = 'COLLABORATOR_ADDED' and project_id = 'c6620000-0000-4000-8000-000000000002'
             and target_user_id = 'c6600000-0000-4000-8000-000000000006'),
  'c6600000-0000-4000-8000-000000000003'::uuid, 'the audit entry names the OM as actor');

-- ===========================================================================
-- OPERATIONAL MANAGER: across departments, as coordinator too
-- ===========================================================================
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000003","role":"authenticated"}';
select lives_ok($$
  select public.create_work_item(
    p_project_id => 'c6620000-0000-4000-8000-000000000002', p_title => 'OM item', p_workflow_type => 'CREATIVE',
    p_owner_id => 'c6600000-0000-4000-8000-000000000003',
    p_stages => jsonb_build_array(
      jsonb_build_object('title','Design','kind','CREATIVE','assignee_id','c6600000-0000-4000-8000-000000000005'),
      jsonb_build_object('title','Copy','kind','WRITING','assignee_id','c6600000-0000-4000-8000-000000000004')))
$$, 'OM creates a workflow in a department they are not in, coordinating it themselves');
select is((select count(*)::int from public.list_workflow_assignable_employees()), (select count(*)::int from public.profiles where is_active and role <> 'SUPER_ADMIN'),
  'OM lookup lists every active employee except Super Admins');
-- Revocation: refused while the stage is open, and while a planned publication waits.
select throws_ok($$ delete from public.project_collaborators
    where project_id = 'c6620000-0000-4000-8000-000000000002' and user_id = 'c6600000-0000-4000-8000-000000000005' $$,
  '55000', null, 'OM cannot revoke while the stage is open');
select throws_ok($$ delete from public.project_collaborators
    where project_id = 'c6620000-0000-4000-8000-000000000001' and user_id = 'c6600000-0000-4000-8000-000000000006' $$,
  '55000', null, 'OM cannot revoke a planned publisher before publishing');
reset role;
select is((select count(*)::int from public.project_collaborators
           where project_id = 'c6620000-0000-4000-8000-000000000002' and user_id in ('c6600000-0000-4000-8000-000000000003', 'c6600000-0000-4000-8000-000000000005')), 2,
  'OM coordinator and the Creatives stage owner have access to that project only');

-- An existing grant is kept as it is (who granted it is not overwritten).
select is((select granted_by from public.project_collaborators
           where project_id = 'c6620000-0000-4000-8000-000000000001' and user_id = 'c6600000-0000-4000-8000-000000000005'),
  'c6600000-0000-4000-8000-000000000001'::uuid, 'first grant keeps its granter');

-- Once nothing is open, the OM can revoke as before.
update public.tasks set status = 'CANCELLED' where title = 'Design';
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000003","role":"authenticated"}';
select lives_ok($$ delete from public.project_collaborators
    where project_id = 'c6620000-0000-4000-8000-000000000002' and user_id = 'c6600000-0000-4000-8000-000000000005' $$,
  'OM revokes once nothing is open');
reset role;

-- ===========================================================================
-- SUPER ADMIN stays read-only
-- ===========================================================================
set local role authenticated;
set local request.jwt.claims to '{"sub":"c6600000-0000-4000-8000-000000000008","role":"authenticated"}';
select throws_ok($$ select public.create_workflow_task(p_project_id => 'c6620000-0000-4000-8000-000000000001', p_title => 'sa',
    p_assignee_ids => array['c6600000-0000-4000-8000-000000000006']::uuid[], p_workflow_type => 'NEWS') $$,
  '42501', 'Super Admin is read-only', 'Super Admin cannot create a workflow');
select throws_ok($$ select public.list_workflow_assignable_employees() $$, '42501', null, 'Super Admin cannot use the employee lookup');
reset role;

select * from finish();
rollback;
