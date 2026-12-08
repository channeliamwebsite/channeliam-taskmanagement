-- TaskManagement 2.0: departments (062), workflow stages + status history
-- (063), publishing (064). Everything runs in one transaction and is rolled
-- back. Run: npx supabase test db   (or psql -f on staging: see
-- scripts/staging/staging-db.ps1).
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixtures: W1 department workspace. sa SUPER_ADMIN, om OPERATIONAL_MANAGER,
-- ad ADMIN (creates the item), ad2 ADMIN member, wr/de/pu INDIVIDUAL members,
-- ad3 ADMIN of W2 only.
insert into auth.users (id, email, raw_user_meta_data) values
  ('e1000000-0000-4000-8000-000000000001', 'sa@wf.test', '{"full_name":"SA"}'),
  ('e1000000-0000-4000-8000-000000000002', 'om@wf.test', '{"full_name":"OM"}'),
  ('e1000000-0000-4000-8000-000000000003', 'ad@wf.test', '{"full_name":"AD"}'),
  ('e1000000-0000-4000-8000-000000000004', 'ad2@wf.test', '{"full_name":"AD2"}'),
  ('e1000000-0000-4000-8000-000000000005', 'wr@wf.test', '{"full_name":"WR"}'),
  ('e1000000-0000-4000-8000-000000000006', 'de@wf.test', '{"full_name":"DE"}'),
  ('e1000000-0000-4000-8000-000000000007', 'pu@wf.test', '{"full_name":"PU"}'),
  ('e1000000-0000-4000-8000-000000000008', 'ad3@wf.test', '{"full_name":"AD3"}');
update public.profiles set role = 'SUPER_ADMIN' where id = 'e1000000-0000-4000-8000-000000000001';
update public.profiles set role = 'OPERATIONAL_MANAGER' where id = 'e1000000-0000-4000-8000-000000000002';
update public.profiles set role = 'ADMIN' where id in ('e1000000-0000-4000-8000-000000000003', 'e1000000-0000-4000-8000-000000000004', 'e1000000-0000-4000-8000-000000000008');
insert into public.workspaces (id, name, created_by) values
  ('e2000000-0000-4000-8000-000000000001', 'WF1', 'e1000000-0000-4000-8000-000000000001'),
  ('e2000000-0000-4000-8000-000000000002', 'WF2', 'e1000000-0000-4000-8000-000000000001');
insert into public.workspace_members (workspace_id, user_id)
select 'e2000000-0000-4000-8000-000000000001', u from unnest(array[
  'e1000000-0000-4000-8000-000000000003', 'e1000000-0000-4000-8000-000000000004', 'e1000000-0000-4000-8000-000000000005',
  'e1000000-0000-4000-8000-000000000006', 'e1000000-0000-4000-8000-000000000007']::uuid[]) u;
insert into public.workspace_members (workspace_id, user_id) values ('e2000000-0000-4000-8000-000000000002', 'e1000000-0000-4000-8000-000000000008');
create temporary table ids (k text primary key, v uuid);
grant all on ids to authenticated;
insert into ids values ('project', (select id from public.projects where workspace_id = 'e2000000-0000-4000-8000-000000000001' and is_default));

-- ===========================================================================
-- 062 departments
-- ===========================================================================
select is((select count(*)::int from public.departments), 3, 'three departments seeded');
update public.profiles set team = 'News Desk' where id = 'e1000000-0000-4000-8000-000000000005';
select is((select d.code from public.profiles p join public.departments d on d.id = p.department_id where p.id = 'e1000000-0000-4000-8000-000000000005'),
  'NEWS', 'team News Desk sets department NEWS');
update public.profiles set department_id = (select id from public.departments where code = 'CREATIVE') where id = 'e1000000-0000-4000-8000-000000000006';
select is((select team from public.profiles where id = 'e1000000-0000-4000-8000-000000000006'), 'Creatives', 'department CREATIVE sets team Creatives');
update public.profiles set team = 'Digital Marketing & Website' where id = 'e1000000-0000-4000-8000-000000000007';
update public.profiles set team = 'Production' where id = 'e1000000-0000-4000-8000-000000000004';
select is((select department_id from public.profiles where id = 'e1000000-0000-4000-8000-000000000004'), null, 'unmatched team -> no department (never guessed)');
select is((select team from public.profiles where id = 'e1000000-0000-4000-8000-000000000004'), 'Production', 'unmatched team text kept as typed');

-- ===========================================================================
-- 063 workflow stages + status history
-- ===========================================================================
set local role authenticated;
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000003","role":"authenticated"}';
insert into ids values ('item', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'News item',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000003']::uuid[], p_workflow_type => 'NEWS',
  p_department_id => (select id from public.departments where code = 'NEWS')));
select is((select workflow_type::text from public.tasks where id = (select v from ids where k = 'item')), 'NEWS', 'admin creates a NEWS workflow item');
insert into ids values ('writing', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'Write',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000005']::uuid[], p_stage_kind => 'WRITING',
  p_parent_task_id => (select v from ids where k = 'item')));
insert into ids values ('poster', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'Poster',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000006']::uuid[], p_stage_kind => 'CREATIVE',
  p_parent_task_id => (select v from ids where k = 'item')));
select is((select count(*)::int from public.tasks where parent_task_id = (select v from ids where k = 'item') and stage_kind is not null), 2, 'two parallel stages');

-- ordinary task + ordinary subtask: unchanged behaviour
insert into ids values ('plain', public.create_task(p_project_id => (select v from ids where k = 'project'), p_title => 'Plain',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000005']::uuid[]));
insert into ids values ('plainsub', public.create_task(p_project_id => (select v from ids where k = 'project'), p_title => 'Plain sub',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000005']::uuid[], p_parent_task_id => (select v from ids where k = 'plain')));
select is((select workflow_type::text || coalesce(stage_kind::text, '-') from public.tasks where id = (select v from ids where k = 'plainsub')), 'NONE-', 'ordinary subtasks are untouched');

select throws_ok($$ select public.create_task(p_project_id => (select v from ids where k = 'project'), p_title => 'x',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000005']::uuid[], p_parent_task_id => (select v from ids where k = 'writing')) $$,
  '23514', 'A workflow stage cannot have subtasks', 'no subtasks under a stage');
select throws_ok($$ update public.tasks set stage_kind = 'OTHER' where id = (select v from ids where k = 'plainsub') $$,
  '23514', 'A stage must belong to a workflow item', 'a stage needs a workflow item parent');
select throws_ok($$ update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'item') $$,
  '23514', 'Complete or cancel every stage before completing this item', 'item cannot complete while stages are open');

-- writer: work, submit, changes requested, resubmit; may not restructure
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000005","role":"authenticated"}';
select throws_ok($$ update public.tasks set stage_kind = 'OTHER' where id = (select v from ids where k = 'writing') $$,
  '42501', null, 'an assignee cannot change the stage kind');
update public.tasks set status = 'IN_PROGRESS' where id = (select v from ids where k = 'writing');
update public.tasks set status = 'IN_REVIEW' where id = (select v from ids where k = 'writing');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000003","role":"authenticated"}';
update public.tasks set status = 'IN_PROGRESS' where id = (select v from ids where k = 'writing');  -- changes requested
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000005","role":"authenticated"}';
update public.tasks set status = 'IN_REVIEW' where id = (select v from ids where k = 'writing');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000003","role":"authenticated"}';
update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'writing');   -- approved
select is((select string_agg(coalesce(from_status::text, '∅') || '>' || to_status::text, ',' order by id)
           from public.task_status_history where task_id = (select v from ids where k = 'writing')),
  '∅>TODO,TODO>IN_PROGRESS,IN_PROGRESS>IN_REVIEW,IN_REVIEW>IN_PROGRESS,IN_PROGRESS>IN_REVIEW,IN_REVIEW>COMPLETED',
  'every status change is recorded (incl. the revision round)');
select is((select count(*)::int from public.task_status_segments where task_id = (select v from ids where k = 'writing') and ended_at is null), 1,
  'segments view: exactly one open (current) segment');
select throws_ok($$ insert into public.task_status_history (task_id, to_status) values ((select v from ids where k = 'writing'), 'TODO') $$,
  '42501', null, 'history cannot be written by clients');

-- stage approval: the owner works and submits; an Individual can never complete
-- (approve) a stage, even their own; the Operational Manager can.
insert into ids values ('check', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'Fact check',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000005']::uuid[], p_stage_kind => 'REVIEW',
  p_parent_task_id => (select v from ids where k = 'item')));
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000005","role":"authenticated"}';
select throws_ok($$ update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'check') $$,
  '42501', null, 'an individual cannot complete their own stage straight from To Do');
update public.tasks set status = 'IN_PROGRESS' where id = (select v from ids where k = 'check');
update public.tasks set status = 'IN_REVIEW' where id = (select v from ids where k = 'check');
select is((select status::text from public.tasks where id = (select v from ids where k = 'check')), 'IN_REVIEW', 'the owner can still start and submit');
select throws_ok($$ update public.tasks set status = 'COMPLETED', progress = 100 where id = (select v from ids where k = 'check') $$,
  '42501', null, 'an individual cannot approve their own submitted stage');
select is((select status::text from public.tasks where id = (select v from ids where k = 'check')), 'IN_REVIEW', 'the stage stays awaiting review');
-- The Operational Manager edits only tasks it created (045), so it cannot
-- approve a stage of the Admin's item; the item's Admin coordinator can.
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000002","role":"authenticated"}';
update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'check');
select is((select status::text from public.tasks where id = (select v from ids where k = 'check')), 'IN_REVIEW', 'the Operational Manager cannot approve a stage of an item it did not create');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000003","role":"authenticated"}';
update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'check');
select is((select status::text from public.tasks where id = (select v from ids where k = 'check')), 'COMPLETED', 'the Admin coordinator approves it');
-- An item the Operational Manager created: its Individual stage owner still
-- cannot approve; the Operational Manager can.
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000002","role":"authenticated"}';
insert into ids values ('omitem', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'OM item',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000003']::uuid[], p_workflow_type => 'DIGITAL',
  p_department_id => (select id from public.departments where code = 'DIGITAL')));
insert into ids values ('omstage', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'OM stage',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000007']::uuid[], p_stage_kind => 'OTHER',
  p_parent_task_id => (select v from ids where k = 'omitem')));
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000007","role":"authenticated"}';
update public.tasks set status = 'IN_REVIEW' where id = (select v from ids where k = 'omstage');
select throws_ok($$ update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'omstage') $$,
  '42501', null, 'an individual cannot approve their stage on the Operational Manager''s item either');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000002","role":"authenticated"}';
update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'omstage');
select is((select status::text from public.tasks where id = (select v from ids where k = 'omstage')), 'COMPLETED', 'the Operational Manager approves a stage of its own item');

-- personal workspace: no workflow items
reset role;
insert into public.workspaces (id, name, created_by, is_personal) values ('e2000000-0000-4000-8000-000000000009', 'Personal AD', 'e1000000-0000-4000-8000-000000000003', true);
select throws_ok($$ insert into public.tasks (project_id, title, workflow_type, created_by)
  values ((select id from public.projects where workspace_id = 'e2000000-0000-4000-8000-000000000009' limit 1), 'p', 'NEWS', 'e1000000-0000-4000-8000-000000000003') $$,
  '23514', null, 'no workflow items in a personal workspace');

-- Super Admin: read-only
set local role authenticated;
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000001","role":"authenticated"}';
select throws_ok($$ select public.create_workflow_task(p_project_id => (select v from ids where k = 'project'), p_title => 'sa',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000005']::uuid[], p_workflow_type => 'NEWS') $$,
  '42501', 'Super Admin is read-only', 'Super Admin cannot create workflow items');
select ok((select count(*) from public.task_status_history where task_id = (select v from ids where k = 'writing')) > 0, 'Super Admin can read status history');

-- ===========================================================================
-- 064 publishing
-- ===========================================================================
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000003","role":"authenticated"}';
insert into public.task_publications (work_item_id, destination, assignee_id, scheduled_at)
values ((select v from ids where k = 'item'), 'WEBSITE', 'e1000000-0000-4000-8000-000000000007', now() + interval '1 hour'),
       ((select v from ids where k = 'item'), 'INSTAGRAM', 'e1000000-0000-4000-8000-000000000004', now() + interval '2 hours');
select throws_ok($$ insert into public.task_publications (work_item_id, destination) values ((select v from ids where k = 'item'), 'WEBSITE') $$,
  '23505', null, 'one row per destination');
select is((select count(*)::int from public.task_publications where task_id is not null), 0, 'no handover while a production stage is open');

-- designer submits, admin approves the last production stage -> automatic handover
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000006","role":"authenticated"}';
update public.tasks set status = 'IN_REVIEW' where id = (select v from ids where k = 'poster');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000003","role":"authenticated"}';
update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'poster');
select is((select count(*)::int from public.task_publications where task_id is not null), 2, 'approval of the last stage hands over both destinations');
select is((select count(*)::int from public.tasks where parent_task_id = (select v from ids where k = 'item') and stage_kind = 'PUBLISHING'), 2, 'two publishing tasks');
select is(public.handover_work_item((select v from ids where k = 'item')), 0, 'handover again creates nothing (idempotent)');
select is((select count(*)::int from public.tasks where parent_task_id = (select v from ids where k = 'item') and stage_kind = 'PUBLISHING'), 2, 'still two publishing tasks');
select is((select ta.user_id from public.task_publications p join public.task_assignees ta on ta.task_id = p.task_id and ta.is_primary
           where p.work_item_id = (select v from ids where k = 'item') and p.destination = 'WEBSITE'),
  'e1000000-0000-4000-8000-000000000007'::uuid, 'website publishing is owned by the planned publisher');
insert into ids select 'webtask', task_id from public.task_publications where destination = 'WEBSITE' and work_item_id = (select v from ids where k = 'item');
insert into ids select 'web', id from public.task_publications where destination = 'WEBSITE' and work_item_id = (select v from ids where k = 'item');
insert into ids select 'insta', id from public.task_publications where destination = 'INSTAGRAM' and work_item_id = (select v from ids where k = 'item');

-- publisher
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000007","role":"authenticated"}';
select throws_ok($$ update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'webtask') $$,
  '23514', null, 'publishing task cannot complete before the actual publishing time is recorded');
select lives_ok($$ select public.mark_publication_published((select v from ids where k = 'web'), 'https://example.com/a') $$, 'publisher records publishing');
select is((select published_by from public.task_publications where id = (select v from ids where k = 'web')), 'e1000000-0000-4000-8000-000000000007'::uuid, 'published_by = publisher');
select is((select status::text from public.tasks where id = (select v from ids where k = 'webtask')), 'COMPLETED', 'publishing task completed');
select throws_ok($$ select public.verify_publication((select v from ids where k = 'web')) $$, '42501', null, 'an individual cannot verify');

-- ad2 publishes Instagram and may NOT verify it
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000004","role":"authenticated"}';
select lives_ok($$ select public.mark_publication_published((select v from ids where k = 'insta')) $$, 'ad2 publishes Instagram');
select throws_ok($$ select public.verify_publication((select v from ids where k = 'insta')) $$, '42501',
  'The person who published cannot verify their own publication', 'publisher cannot verify own publication');
select is((select verified_at from public.task_publications where id = (select v from ids where k = 'insta')), null, 'it stays pending');

-- item cannot complete before verification
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000003","role":"authenticated"}';
select throws_ok($$ update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'item') $$,
  '23514', 'Every required publication must be verified before this item is completed', 'item waits for verification');

-- OM verifies website (not last); outsider sees nothing; SA read-only
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000002","role":"authenticated"}';
select is(public.verify_publication((select v from ids where k = 'web')), false, 'OM verifies website; item still waiting');
select is((select verified_by from public.task_publications where id = (select v from ids where k = 'web')), 'e1000000-0000-4000-8000-000000000002'::uuid, 'verified_by = OM');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000008","role":"authenticated"}';
select is((select count(*)::int from public.task_publications), 0, 'admin of another workspace sees no publications');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is((select count(*)::int from public.task_publications where work_item_id = (select v from ids where k = 'item')), 2, 'Super Admin can read publications');
select is_empty($$ update public.task_publications set scheduled_at = now() where work_item_id = (select v from ids where k = 'item') returning id $$, 'Super Admin cannot update publications');
select throws_ok($$ select public.handover_work_item((select v from ids where k = 'item')) $$, '42501', null, 'Super Admin cannot hand over');
select throws_ok($$ select public.verify_publication((select v from ids where k = 'insta')) $$, '42501', null, 'Super Admin cannot verify');

-- the creator (an Admin, not the publisher) verifies the last one -> item completes
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000003","role":"authenticated"}';
select is(public.verify_publication((select v from ids where k = 'insta')), true, 'last verification completes the item');
select is((select status::text from public.tasks where id = (select v from ids where k = 'item')), 'COMPLETED', 'workflow item COMPLETED after all required publishing verified');

-- Automatic completion does not depend on who created the item: the
-- Operational Manager verifies the last publication of an Admin's item.
insert into ids values ('item2', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'Admin item 2',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000003']::uuid[], p_workflow_type => 'NEWS',
  p_department_id => (select id from public.departments where code = 'NEWS')));
insert into ids values ('item2stage', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'Item 2 writing',
  p_assignee_ids => array['e1000000-0000-4000-8000-000000000005']::uuid[], p_stage_kind => 'WRITING',
  p_parent_task_id => (select v from ids where k = 'item2')));
insert into public.task_publications (work_item_id, destination, assignee_id)
values ((select v from ids where k = 'item2'), 'WEBSITE', 'e1000000-0000-4000-8000-000000000007');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000005","role":"authenticated"}';
update public.tasks set status = 'IN_REVIEW' where id = (select v from ids where k = 'item2stage');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000003","role":"authenticated"}';
update public.tasks set status = 'COMPLETED' where id = (select v from ids where k = 'item2stage');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000007","role":"authenticated"}';
select lives_ok($$ select public.mark_publication_published((select id from public.task_publications where work_item_id = (select v from ids where k = 'item2'))) $$,
  'publisher records publishing of item 2');
set local request.jwt.claims to '{"sub":"e1000000-0000-4000-8000-000000000002","role":"authenticated"}';
select is(public.verify_publication((select id from public.task_publications where work_item_id = (select v from ids where k = 'item2'))), true,
  'the Operational Manager verifies the last publication of an Admin''s item');
select is((select status::text from public.tasks where id = (select v from ids where k = 'item2')), 'COMPLETED',
  'the Admin''s item is completed automatically -- no manual completion needed');
select is((select changed_by from public.task_status_history where task_id = (select v from ids where k = 'item2') and to_status = 'COMPLETED'),
  'e1000000-0000-4000-8000-000000000002'::uuid, 'the automatic completion is recorded as the verifier''s');
select is_empty($$ update public.tasks set title = 'x' where id = (select v from ids where k = 'item2') returning id $$,
  'the Operational Manager still cannot edit the Admin''s item otherwise');

select * from finish();
rollback;
