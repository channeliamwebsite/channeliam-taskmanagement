-- =============================================================================
-- TaskManagement 2.0 -- STAGING ONLY fixtures for the Admin / Individual UI check.
-- Run by scripts/staging/staging-db.ps1 -Step scenario (one transaction,
-- ON_ERROR_STOP): any failed check rolls back everything.
--
-- Every workflow step runs AS the real staging user (role authenticated +
-- JWT claims), so RLS, triggers and RPC permission checks apply exactly as
-- in the app. Only two things run as the trusted server path:
--   1. setup: Admin staff2 is added as a collaborator on the two QA projects
--      (normally an Operational Manager does this; staging has no OM), so
--      there is a second publisher who is also an eligible verifier;
--   2. afterwards, timestamps are set to a known timeline so the turnaround
--      numbers can be checked by hand (the flow itself runs at "now").
--
-- People: QA Admin (coordinator, approver, verifier), QA Individual (writer,
-- designer, publisher), staff2 Admin (creative stage owner, publisher).
-- Data persists on staging, titled "[QA 2.0] ...".
-- =============================================================================
\set ON_ERROR_STOP 1
set client_min_messages = notice;

-- Re-runnable: each fixture set (Admin/Individual "UI:", Operational Manager
-- "OM:") is created only if none of its items exist yet. Existing fixtures
-- are never deleted or changed -- testers may already have moved them on in
-- the UI -- they are only listed and checked for structure at the end.
-- Keyed on the fixture names themselves (title before the " · time" suffix),
-- so items testers create through the UI with a "[QA 2.0] ..." title do not count.
select exists (select 1 from public.tasks where parent_task_id is null and split_part(title, ' · ', 1) in
                 ('[QA 2.0] UI: approve me (News)', '[QA 2.0] UI: verify me (Creative)', '[QA 2.0] UI: start me (Creative)')) as ui_exist,
       exists (select 1 from public.tasks where parent_task_id is null and split_part(title, ' · ', 1) in
                 ('[QA 2.0] OM: approve me (News)', '[QA 2.0] OM: verify me (Creative)')) as om_exist \gset

-- ---------------------------------------------------------------- helpers
create function pg_temp.ok(p boolean, label text) returns void language plpgsql as $$
begin
  if p is distinct from true then raise exception 'FAIL: %', label; end if;
  raise notice 'PASS: %', label;
end $$;

-- act as a user: claims are transaction-local; caller then runs SET LOCAL ROLE authenticated
create function pg_temp.act(key text) returns void language plpgsql as $$
declare v text := current_setting(key);
begin
  perform set_config('request.jwt.claims', json_build_object('sub', v, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v, true);
end $$;

create function pg_temp.trusted() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end $$;


-- set a task's status-history timestamps (rows in insertion order)
create function pg_temp.timeline(p_task uuid, p_times timestamptz[]) returns void language plpgsql as $$
declare r record; i int := 0;
begin
  if (select count(*) from public.task_status_history where task_id = p_task) <> array_length(p_times, 1) then
    raise exception 'FAIL: history rows for % = %, expected %', p_task,
      (select count(*) from public.task_status_history where task_id = p_task), array_length(p_times, 1);
  end if;
  for r in select id from public.task_status_history where task_id = p_task order by id loop
    i := i + 1;
    update public.task_status_history set changed_at = p_times[i] where id = r.id;
  end loop;
end $$;

-- ---------------------------------------------------------------- ids
select set_config('qa.admin',  (select id::text from public.profiles where email = 'qa-admin@channeliam-qa.test'), true),
       set_config('qa.ind',    (select id::text from public.profiles where email = 'qa-individual@channeliam-qa.test'), true),
       set_config('qa.staff2', (select id::text from public.profiles where email = 'staff2@staging.taskmanagement.test'), true),
       set_config('qa.sa',     (select id::text from public.profiles where email = 'qa-superadmin@channeliam-qa.test'), true),
       set_config('qa.p_news', (select pr.id::text from public.projects pr join public.workspaces w on w.id = pr.workspace_id
                                where w.name = 'QA Workspace' and pr.name = 'QA Website Project'), true),
       set_config('qa.p_cre',  (select pr.id::text from public.projects pr join public.workspaces w on w.id = pr.workspace_id
                                where w.name = 'QA Workspace' and pr.name = 'Project 1'), true),
       set_config('qa.d_news', (select id::text from public.departments where code = 'NEWS'), true),
       set_config('qa.d_cre',  (select id::text from public.departments where code = 'CREATIVE'), true);
select pg_temp.ok(current_setting('qa.admin')::uuid is not null and current_setting('qa.ind')::uuid is not null and current_setting('qa.staff2')::uuid is not null
                  and current_setting('qa.p_news')::uuid is not null and current_setting('qa.p_cre')::uuid is not null, 'staging accounts and projects found');


-- Each run gets its own title suffix, so repeated runs are easy to tell apart.
select set_config('qa.sfx', ' · ' || to_char(now() at time zone 'Asia/Kolkata', 'DD Mon HH24:MI'), true);

\if :ui_exist
\echo == [QA 2.0] UI fixtures already present -- not inserted again
\else
-- X: stage submitted, waiting for the Admin's approval in the UI
select pg_temp.act('qa.admin'); set local role authenticated;
select set_config('qa.x', public.create_work_item(current_setting('qa.p_news')::uuid, '[QA 2.0] UI: approve me (News)' || current_setting('qa.sfx'), 'NEWS', current_setting('qa.admin')::uuid,
  current_setting('qa.d_news')::uuid, 'UI check: Admin approves', 'MEDIUM', null,
  jsonb_build_array(jsonb_build_object('kind', 'WRITING', 'title', 'Write: UI approval story', 'assignee_id', current_setting('qa.ind'))),
  jsonb_build_array(jsonb_build_object('destination', 'WEBSITE', 'assignee_id', current_setting('qa.ind'))))::text, true);
-- Y: published by Individual, waiting for the Admin's verification in the UI
select set_config('qa.y', public.create_work_item(current_setting('qa.p_cre')::uuid, '[QA 2.0] UI: verify me (Creative)' || current_setting('qa.sfx'), 'CREATIVE', current_setting('qa.admin')::uuid,
  current_setting('qa.d_cre')::uuid, 'UI check: Admin verifies', 'MEDIUM', null, '[]'::jsonb,
  jsonb_build_array(jsonb_build_object('destination', 'FACEBOOK', 'assignee_id', current_setting('qa.ind'))))::text, true);
-- Z: stage to be started and submitted by the Individual in the UI
select set_config('qa.z', public.create_work_item(current_setting('qa.p_cre')::uuid, '[QA 2.0] UI: start me (Creative)' || current_setting('qa.sfx'), 'CREATIVE', current_setting('qa.admin')::uuid,
  current_setting('qa.d_cre')::uuid, 'UI check: Individual starts and submits', 'MEDIUM', null,
  jsonb_build_array(jsonb_build_object('kind', 'CREATIVE', 'title', 'Design: UI story card', 'assignee_id', current_setting('qa.ind'))),
  jsonb_build_array(jsonb_build_object('destination', 'INSTAGRAM', 'assignee_id', current_setting('qa.staff2'))))::text, true);
reset role;

select pg_temp.act('qa.ind'); set local role authenticated;
update public.tasks set status = 'IN_PROGRESS' where parent_task_id = current_setting('qa.x')::uuid;
update public.tasks set status = 'IN_REVIEW' where parent_task_id = current_setting('qa.x')::uuid;
select public.mark_publication_published((select id from public.task_publications where work_item_id = current_setting('qa.y')::uuid), 'https://facebook.example.test/qa-ui');
reset role;

select pg_temp.ok((select status from public.tasks where parent_task_id = current_setting('qa.x')::uuid) = 'IN_REVIEW', 'X: stage waiting for approval');
select pg_temp.ok((select published_at is not null and verified_at is null from public.task_publications where work_item_id = current_setting('qa.y')::uuid), 'Y: published, waiting for verification');
select pg_temp.ok((select status from public.tasks where parent_task_id = current_setting('qa.z')::uuid and stage_kind = 'CREATIVE') = 'TODO', 'Z: stage not started');
\endif

\if :om_exist
\echo == [QA 2.0] OM fixtures already present -- not inserted again
\else
-- OX / OY: the same two states for the Operational Manager's UI check
select pg_temp.act('qa.admin'); set local role authenticated;
select set_config('qa.ox', public.create_work_item(current_setting('qa.p_news')::uuid, '[QA 2.0] OM: approve me (News)' || current_setting('qa.sfx'), 'NEWS', current_setting('qa.admin')::uuid,
  current_setting('qa.d_news')::uuid, 'UI check: Operational Manager approves', 'MEDIUM', null,
  jsonb_build_array(jsonb_build_object('kind', 'WRITING', 'title', 'Write: OM approval story', 'assignee_id', current_setting('qa.ind'))),
  jsonb_build_array(jsonb_build_object('destination', 'WEBSITE', 'assignee_id', current_setting('qa.ind'))))::text, true);
select set_config('qa.oy', public.create_work_item(current_setting('qa.p_cre')::uuid, '[QA 2.0] OM: verify me (Creative)' || current_setting('qa.sfx'), 'CREATIVE', current_setting('qa.admin')::uuid,
  current_setting('qa.d_cre')::uuid, 'UI check: Operational Manager verifies', 'MEDIUM', null, '[]'::jsonb,
  jsonb_build_array(jsonb_build_object('destination', 'FACEBOOK', 'assignee_id', current_setting('qa.ind'))))::text, true);
reset role;

select pg_temp.act('qa.ind'); set local role authenticated;
update public.tasks set status = 'IN_PROGRESS' where parent_task_id = current_setting('qa.ox')::uuid;
update public.tasks set status = 'IN_REVIEW' where parent_task_id = current_setting('qa.ox')::uuid;
select public.mark_publication_published((select id from public.task_publications where work_item_id = current_setting('qa.oy')::uuid), 'https://facebook.example.test/qa-om');
reset role;

select pg_temp.ok((select status from public.tasks where parent_task_id = current_setting('qa.ox')::uuid) = 'IN_REVIEW', 'OX: stage waiting for the OM''s approval');
select pg_temp.ok((select published_at is not null and verified_at is null from public.task_publications where work_item_id = current_setting('qa.oy')::uuid), 'OY: published, waiting for the OM''s verification');
\endif

-- Inventory of every fixture item (new or pre-existing), with its current state.
\echo == UI fixture rows (title | id | item status | stages | publications)
select '  ' || t.title || ' | ' || t.id || ' | ' || t.status
       || ' | stages: ' || coalesce((select string_agg(s.stage_kind || '=' || s.status, ', ' order by s.stage_kind)
                                     from public.tasks s where s.parent_task_id = t.id), 'none')
       || ' | publications: ' || coalesce((select string_agg(p.destination || '=' || case when p.verified_at is not null then 'verified'
                                                  when p.published_at is not null then 'published' else 'pending' end, ', ' order by p.destination)
                                          from public.task_publications p where p.work_item_id = t.id), 'none')
from public.tasks t
where t.parent_task_id is null and (t.title like '[QA 2.0] UI:%' or t.title like '[QA 2.0] OM:%')
order by t.title;

-- Structure check of what is there (states are not asserted: UI testing moves them on).
select pg_temp.ok(
  (select count(distinct split_part(title, ' · ', 1)) from public.tasks
    where parent_task_id is null and split_part(title, ' · ', 1) in
      ('[QA 2.0] UI: approve me (News)', '[QA 2.0] UI: verify me (Creative)', '[QA 2.0] UI: start me (Creative)',
       '[QA 2.0] OM: approve me (News)', '[QA 2.0] OM: verify me (Creative)')) = 5,
  'fixtures: all 5 items present (UI approve/verify/start, OM approve/verify)');
select pg_temp.ok(not exists (
    select 1 from public.tasks t
    where t.parent_task_id is null and (t.title like '[QA 2.0] UI:%' or t.title like '[QA 2.0] OM:%')
      and (t.department_id is null or not exists (select 1 from public.task_publications p where p.work_item_id = t.id))),
  'fixtures: every item has a department and at least one planned publication');
select pg_temp.ok(not exists (
    select 1 from public.tasks t
    where t.parent_task_id is null and split_part(t.title, ' · ', 1) in ('[QA 2.0] UI: approve me (News)', '[QA 2.0] UI: start me (Creative)',
                                                                        '[QA 2.0] OM: approve me (News)')
      and not exists (select 1 from public.tasks s where s.parent_task_id = t.id)),
  'fixtures: every approve/start item has its stage');
