-- 075: Writing -> Creative -> Posting -> Completed with no approval or
-- verification, send-back and revisions, hand-off and completion notices.
-- One transaction, always rolled back.
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixtures (workspace AH1): ad ADMIN (coordinator), wr writer, de designer,
-- po posting employee, xx same workspace but no part in the item.
create function pg_temp.rehearsal_code() returns text language sql volatile as $$
  select 'IM' || lpad(n::text, 3, '0') from generate_series(999, 100, -1) n
  where not exists (select 1 from public.hr_employee_profiles p where p.employee_code = 'IM' || lpad(n::text, 3, '0'))
  limit 1
$$;
alter table public.hr_employee_profiles alter column employee_code set default pg_temp.rehearsal_code();
insert into auth.users (id, email, raw_user_meta_data) values ('f5000000-0000-4000-8000-000000000001', 'ad@ah.test', '{"full_name":"AD"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f5000000-0000-4000-8000-000000000002', 'wr@ah.test', '{"full_name":"WR"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f5000000-0000-4000-8000-000000000003', 'de@ah.test', '{"full_name":"DE"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f5000000-0000-4000-8000-000000000004', 'po@ah.test', '{"full_name":"PO"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f5000000-0000-4000-8000-000000000005', 'xx@ah.test', '{"full_name":"XX"}');
update public.profiles set role = 'ADMIN' where id = 'f5000000-0000-4000-8000-000000000001';
insert into public.workspaces (id, name, created_by) values ('f6000000-0000-4000-8000-000000000001', 'AH1', 'f5000000-0000-4000-8000-000000000001');
insert into public.workspace_members (workspace_id, user_id)
select 'f6000000-0000-4000-8000-000000000001', u from unnest(array[
  'f5000000-0000-4000-8000-000000000001', 'f5000000-0000-4000-8000-000000000002', 'f5000000-0000-4000-8000-000000000003',
  'f5000000-0000-4000-8000-000000000004', 'f5000000-0000-4000-8000-000000000005']::uuid[]) u
on conflict do nothing;
create temporary table ids (k text primary key, v uuid);
grant all on ids to authenticated, service_role;
insert into ids values ('project', (select id from public.projects where workspace_id = 'f6000000-0000-4000-8000-000000000001' and is_default));
create function pg_temp.id(text) returns uuid language sql stable as $$ select v from ids where k = $1 $$;
create function pg_temp.as_user(text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', $1, 'role', 'authenticated')::text, true)
$$;
create function pg_temp.notes(p_user text, p_title text) returns int language sql stable as $$
  select count(*)::int from public.notifications n
  where n.user_id = p_user::uuid and n.title = p_title
    and (n.task_id = pg_temp.id('item') or n.task_id in (select id from public.tasks where parent_task_id = pg_temp.id('item')))
$$;

set local role authenticated;
select pg_temp.as_user('f5000000-0000-4000-8000-000000000001');
insert into ids values ('item', public.create_workflow_task(p_project_id => pg_temp.id('project'), p_title => 'Launch post',
  p_assignee_ids => array['f5000000-0000-4000-8000-000000000001']::uuid[], p_workflow_type => 'CREATIVE'));
insert into ids values ('writing', public.create_workflow_task(p_project_id => pg_temp.id('project'), p_title => 'Caption',
  p_assignee_ids => array['f5000000-0000-4000-8000-000000000002']::uuid[], p_stage_kind => 'WRITING', p_parent_task_id => pg_temp.id('item')));
insert into ids values ('creative', public.create_workflow_task(p_project_id => pg_temp.id('project'), p_title => 'Reel',
  p_assignee_ids => array['f5000000-0000-4000-8000-000000000003']::uuid[], p_stage_kind => 'CREATIVE', p_parent_task_id => pg_temp.id('item')));
insert into public.task_publications (work_item_id, destination, assignee_id)
values (pg_temp.id('item'), 'INSTAGRAM', 'f5000000-0000-4000-8000-000000000004');
insert into ids values ('pub', (select id from public.task_publications where work_item_id = pg_temp.id('item')));
reset role;

-- ---------------------------------------------------------------------------
-- Writing hands off on submit; no "Review requested" for the coordinator
-- ---------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user('f5000000-0000-4000-8000-000000000002');
select lives_ok(format($$ update public.tasks set status = 'IN_PROGRESS' where id = %L $$, pg_temp.id('writing')), 'the writer starts writing');
select lives_ok(format($$ update public.tasks set status = 'IN_REVIEW' where id = %L $$, pg_temp.id('writing')), 'the writer submits (recorded step)');
select lives_ok(format($$ update public.tasks set status = 'COMPLETED' where id = %L $$, pg_temp.id('writing')), 'the writer hands off (no approval)');
reset role;
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000001', 'Review requested'), 0, 'no "Review requested" for the coordinator');
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000003', 'Writing ready for design'), 1, 'the designer is told the writing is ready');
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000005', 'Writing ready for design'), 0, 'an unrelated employee is not told');
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000002', 'Writing ready for design'), 0, 'the writer is not told about their own hand-off');

-- ---------------------------------------------------------------------------
-- Send back and revise; history keeps both rounds
-- ---------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user('f5000000-0000-4000-8000-000000000003');
select is_empty(format($$ update public.tasks set status = 'IN_PROGRESS' where id = %L returning id $$, pg_temp.id('writing')),
  'the designer cannot reopen the writing stage');
reset role;
select is((select status::text from public.tasks where id = pg_temp.id('writing')), 'COMPLETED', 'writing is still handed off');
set local role authenticated;
select pg_temp.as_user('f5000000-0000-4000-8000-000000000001');
select lives_ok(format($$ update public.tasks set status = 'IN_PROGRESS' where id = %L $$, pg_temp.id('writing')), 'the admin sends the writing back');
reset role;
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000002', 'Sent back for revision'), 1, 'the writer is told it was sent back');
set local role authenticated;
select pg_temp.as_user('f5000000-0000-4000-8000-000000000002');
select lives_ok(format($$ update public.tasks set status = 'IN_REVIEW' where id = %L $$, pg_temp.id('writing')), 'the writer resubmits');
select lives_ok(format($$ update public.tasks set status = 'COMPLETED' where id = %L $$, pg_temp.id('writing')), 'and hands off again');
reset role;
select is((select count(*)::int from public.task_status_history where task_id = pg_temp.id('writing') and to_status = 'IN_REVIEW'), 2,
  'both submissions stay in the history');
select is((select count(*)::int from public.task_status_history where task_id = pg_temp.id('writing') and from_status = 'COMPLETED' and to_status = 'IN_PROGRESS'), 1,
  'the send-back stays in the history');

-- ---------------------------------------------------------------------------
-- Creative hands off; the handover assigns the posting stage (one notice)
-- ---------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user('f5000000-0000-4000-8000-000000000003');
select lives_ok(format($$ update public.tasks set status = 'IN_PROGRESS' where id = %L $$, pg_temp.id('creative')), 'the designer starts');
select lives_ok(format($$ update public.tasks set status = 'IN_REVIEW' where id = %L $$, pg_temp.id('creative')), 'the designer submits');
select lives_ok(format($$ update public.tasks set status = 'COMPLETED' where id = %L $$, pg_temp.id('creative')), 'the designer hands off (no approval)');
reset role;
insert into ids values ('posting', (select task_id from public.task_publications where id = pg_temp.id('pub')));
select isnt(pg_temp.id('posting'), null, 'the posting stage was created automatically');
select is((select ta.user_id from public.task_assignees ta where ta.task_id = pg_temp.id('posting')), 'f5000000-0000-4000-8000-000000000004'::uuid,
  'and assigned to the posting employee');
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000004', 'Design ready to post'), 0, 'no duplicate "Design ready" next to the assignment');
select is((select count(*)::int from public.notifications where user_id = 'f5000000-0000-4000-8000-000000000004' and task_id = pg_temp.id('posting')), 1,
  'the posting employee gets exactly one notice for the hand-off');
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000001', 'Review requested'), 0, 'still no "Review requested" for the coordinator');

-- ---------------------------------------------------------------------------
-- Posting publishes -> workflow completed, no second person
-- ---------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user('f5000000-0000-4000-8000-000000000004');
select lives_ok(format($$ select public.mark_publication_published(%L, 'https://instagram.com/p/x') $$, pg_temp.id('pub')),
  'the posting employee records the post');
reset role;
select is((select status::text from public.tasks where id = pg_temp.id('posting')), 'COMPLETED', 'the posting stage is completed');
select is((select status::text from public.tasks where id = pg_temp.id('item')), 'COMPLETED', 'the workflow is completed without verification');
select is((select verified_at from public.task_publications where id = pg_temp.id('pub')), null, 'nothing was verified');
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000002', 'Workflow completed'), 1, 'the writer is told it is completed');
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000003', 'Workflow completed'), 1, 'the designer is told');
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000001', 'Workflow completed'), 1, 'the coordinator is told');
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000004', 'Workflow completed'), 0, 'the poster (who completed it) is not');
select is(pg_temp.notes('f5000000-0000-4000-8000-000000000005', 'Workflow completed'), 0, 'an unrelated employee is not');

-- An item still needs every required post published.
set local role authenticated;
select pg_temp.as_user('f5000000-0000-4000-8000-000000000001');
insert into ids values ('item2', public.create_workflow_task(p_project_id => pg_temp.id('project'), p_title => 'Second',
  p_assignee_ids => array['f5000000-0000-4000-8000-000000000001']::uuid[], p_workflow_type => 'CREATIVE'));
insert into public.task_publications (work_item_id, destination, assignee_id)
values (pg_temp.id('item2'), 'FACEBOOK', 'f5000000-0000-4000-8000-000000000004');
select throws_ok(format($$ update public.tasks set status = 'COMPLETED' where id = %L $$, pg_temp.id('item2')), '23514', null,
  'an item with an unpublished required post cannot be completed');
reset role;

-- ---------------------------------------------------------------------------
-- Nobody can record a new verification; old ones stay
-- ---------------------------------------------------------------------------
-- A verification recorded before 075 (written on the trusted path here).
select set_config('request.jwt.claims', '', true);
update public.task_publications set verified_at = now(), verified_by = 'f5000000-0000-4000-8000-000000000001'
where id = pg_temp.id('pub');
select pg_temp.as_user('f5000000-0000-4000-8000-000000000001');
set local role authenticated;
select is((select verified_by from public.task_publications where id = pg_temp.id('pub')),
  'f5000000-0000-4000-8000-000000000001'::uuid, 'an earlier verification stays recorded and readable');
select is((select published_url from public.task_publications where id = pg_temp.id('pub')),
  'https://instagram.com/p/x', 'the published URL is recorded');
select throws_ok(format($$ select public.verify_publication(%L) $$, pg_temp.id('pub')), '42501', null,
  'verify_publication can no longer be called');
select throws_ok(format($$ update public.task_publications set verified_at = now() where work_item_id = %L $$, pg_temp.id('item2')),
  '42501', null, 'nobody can record a verification directly');
select throws_ok(format($$ update public.task_publications set verified_at = null where id = %L $$, pg_temp.id('pub')),
  '42501', null, 'nor remove an earlier one');
reset role;
select * from finish();
rollback;
