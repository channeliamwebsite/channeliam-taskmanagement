-- Recurring task occurrences (054, 057, 058): proves every recurrence type
-- generates the right set of independent tasks rows, the generator is
-- idempotent and never backfills before today, DAILY/WEEKDAYS generate only
-- today's occurrence regardless of horizon (058 -- tomorrow's own cron tick
-- handles tomorrow), due_at/due_date always equal the occurrence's own
-- scheduled day/instant and are never shifted by priority (058), pause/
-- resume/stop behave correctly without ever touching an already-generated
-- occurrence, a deleted occurrence is permanently excluded from
-- regeneration (057) under both the new one-day DAILY window and the
-- unaffected horizon-based types, and RLS matches the existing "who can
-- create a task/project here" rule exactly. Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();
-- "Today" is the workspace's own date since 077: make current_date below agree
-- with the Dubai fixture workspace at any hour.
set local timezone to 'Asia/Dubai';

-- ---------------------------------------------------------------------------
-- Fixtures. All dates are relative to current_date so the suite passes on
-- any run date. v_mon (a temp table, one row) is the Monday on or after
-- today, giving the horizon-based recurrence types (WEEKLY/CUSTOM_WEEKDAYS/
-- ONE_TIME) a full clean week ahead regardless of what day it actually is
-- when the suite runs.
-- ---------------------------------------------------------------------------
create temporary table rto_anchor as
  select (current_date + ((8 - extract(isodow from current_date)::int) % 7))::date as mon;

-- Employee codes from outside the real sequence (sequences do not roll back);
-- one statement per person, so each lookup sees the previous row.
create function pg_temp.rehearsal_code() returns text language sql volatile as $$
  select 'IM' || lpad(n::text, 3, '0') from generate_series(999, 100, -1) n
  where not exists (select 1 from public.hr_employee_profiles p where p.employee_code = 'IM' || lpad(n::text, 3, '0'))
  limit 1
$$;
alter table public.hr_employee_profiles alter column employee_code set default pg_temp.rehearsal_code();
insert into auth.users (id, email, raw_user_meta_data) values ('ec300000-0000-4000-8000-000000000001', 'rto-admin@rto.test', '{"full_name":"RTO Admin"}');
insert into auth.users (id, email, raw_user_meta_data) values ('ec300000-0000-4000-8000-000000000002', 'rto-outsider@rto.test', '{"full_name":"RTO Outsider"}');
insert into auth.users (id, email, raw_user_meta_data) values ('ec300000-0000-4000-8000-000000000003', 'rto-individual@rto.test', '{"full_name":"RTO Individual"}');
insert into auth.users (id, email, raw_user_meta_data) values ('ec300000-0000-4000-8000-000000000004', 'rto-assignee@rto.test', '{"full_name":"RTO Assignee"}');

update public.profiles set role = 'ADMIN' where id = 'ec300000-0000-4000-8000-000000000001';
-- rto-outsider stays ADMIN but never joins the workspace below.
update public.profiles set role = 'ADMIN' where id = 'ec300000-0000-4000-8000-000000000002';
update public.profiles set role = 'INDIVIDUAL' where id in ('ec300000-0000-4000-8000-000000000003', 'ec300000-0000-4000-8000-000000000004');

-- Dubai: fixed UTC+4, no DST -- the timezone assertions below need a fixed,
-- predictable offset.
insert into public.workspaces (id, name, created_by, timezone) values
  ('ec310000-0000-4000-8000-000000000001', 'RTO WS', 'ec300000-0000-4000-8000-000000000001', 'Asia/Dubai');
-- rto-admin is added as a member automatically (add_workspace_creator).
insert into public.workspace_members (workspace_id, user_id) values
  ('ec310000-0000-4000-8000-000000000001', 'ec300000-0000-4000-8000-000000000003'),
  ('ec310000-0000-4000-8000-000000000001', 'ec300000-0000-4000-8000-000000000004');

insert into public.projects (id, workspace_id, name, created_by) values
  ('ec320000-0000-4000-8000-000000000001', 'ec310000-0000-4000-8000-000000000001', 'RTO Project', 'ec300000-0000-4000-8000-000000000001');

-- ===========================================================================
-- 1. Every recurrence type. DAILY and WEEKDAYS (058) generate today's
-- occurrence only, regardless of how large a horizon is passed in; WEEKLY,
-- CUSTOM_WEEKDAYS and ONE_TIME are unaffected and still use the identical
-- one-week window (v_mon..v_mon+6 / v_mon+13) so their day-set selection is
-- directly comparable.
-- ===========================================================================
insert into public.recurring_schedules
  (id, workspace_id, project_id, title, priority, recurrence_type, days_of_week, start_date, end_date, scheduled_time, assignee_ids, primary_assignee_id, created_by)
values
  ('ec330000-0000-4000-8000-000000000001', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Daily', 'MEDIUM', 'DAILY', null, current_date, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000004', 'ec300000-0000-4000-8000-000000000001'),
  ('ec330000-0000-4000-8000-000000000002', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Weekdays', 'MEDIUM', 'WEEKDAYS', null, current_date, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000004', 'ec300000-0000-4000-8000-000000000001'),
  ('ec330000-0000-4000-8000-000000000003', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Weekly (Wed)', 'MEDIUM', 'WEEKLY', array[3]::smallint[], (select mon from rto_anchor), (select mon + 13 from rto_anchor), '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000004', 'ec300000-0000-4000-8000-000000000001'),
  ('ec330000-0000-4000-8000-000000000004', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Custom (Mon/Wed/Fri)', 'MEDIUM', 'CUSTOM_WEEKDAYS', array[1, 3, 5]::smallint[], (select mon from rto_anchor), (select mon + 6 from rto_anchor), '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000004', 'ec300000-0000-4000-8000-000000000001'),
  ('ec330000-0000-4000-8000-000000000005', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO One-time', 'MEDIUM', 'ONE_TIME', null, (select mon + 2 from rto_anchor), null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000004', 'ec300000-0000-4000-8000-000000000001');

select private.generate_recurring_task_occurrences(14);

select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000001'),
  1,
  '058: DAILY generates only today''s occurrence, even with a 14-day horizon passed in'
);
select is(
  (select occurrence_date from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000001'),
  current_date,
  'DAILY: the one occurrence generated is dated today'
);
select results_eq(
  $$ select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000002' $$,
  $$ select case when extract(isodow from current_date) between 1 and 5 then 1 else 0 end $$,
  '058: WEEKDAYS generates only today''s occurrence (none on a weekend), even with a 14-day horizon passed in'
);

-- Re-running with a much larger horizon still never adds tomorrow's (or any
-- future) DAILY occurrence -- the cap is independent of p_horizon_days, not
-- just coincidentally smaller than it.
select private.generate_recurring_task_occurrences(60);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000001'),
  1,
  '058: a 60-day horizon still generates only today''s DAILY occurrence'
);

select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000003'),
  2,
  'WEEKLY (Wednesday): exactly the 2 Wednesdays in a 14-day window'
);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000004'),
  3,
  'CUSTOM_WEEKDAYS (Mon/Wed/Fri): exactly those 3 days in the window'
);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000005'),
  1,
  'ONE_TIME: exactly one occurrence, regardless of end_date'
);
select results_eq(
  $$ select occurrence_date from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000005' $$,
  $$ select mon + 2 from rto_anchor $$,
  'ONE_TIME: generated on start_date itself'
);

-- Weekday selection: the WEEKLY schedule's two occurrences really are
-- Wednesdays (isodow 3), not just the right count.
select is(
  (select bool_and(extract(isodow from occurrence_date) = 3) from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000003'),
  true,
  'WEEKLY: every generated occurrence actually falls on the chosen weekday'
);

-- Each occurrence is an independently assigned, independently notifiable
-- task: the existing AFTER INSERT trigger on task_assignees fired once per
-- occurrence (no new notification code, 054's header comment).
select is(
  (select count(*)::int from public.notifications n
     join public.tasks t on t.id = n.task_id
     where t.recurring_schedule_id = 'ec330000-0000-4000-8000-000000000001' and n.type = 'TASK_ASSIGNED'),
  1,
  'Existing task-assignment notification trigger fires once per generated occurrence, unchanged'
);

-- ===========================================================================
-- 2. Start/end date boundaries: never generates before start_date, never
-- generates past end_date, and never backfills before today even when
-- start_date is in the past.
-- ===========================================================================
insert into public.recurring_schedules
  (id, workspace_id, project_id, title, recurrence_type, start_date, end_date, scheduled_time, assignee_ids, created_by)
values
  ('ec330000-0000-4000-8000-000000000010', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Entirely past', 'DAILY', current_date - 10, current_date - 1, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001'),
  ('ec330000-0000-4000-8000-000000000011', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Far future', 'DAILY', current_date + 30, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001'),
  ('ec330000-0000-4000-8000-000000000012', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Started in the past, no end', 'DAILY', current_date - 10, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001');

select private.generate_recurring_task_occurrences(7);

select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000010'),
  0,
  'A schedule whose end_date is entirely in the past generates nothing'
);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000011'),
  0,
  'A schedule starting in the future generates nothing yet'
);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000012' and occurrence_date < current_date),
  0,
  'Never backfills before today, even when start_date is 10 days in the past'
);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000012' and occurrence_date = current_date),
  1,
  'A still-running schedule with a past start_date generates from today forward'
);

-- ===========================================================================
-- 3. Duplicate prevention: running the generator again creates nothing new,
-- for any of the schedules above (idempotent, safe to run on any schedule,
-- any number of times -- the function's own comment). For DAILY this also
-- means never advancing past today, no matter how large a horizon is passed.
-- ===========================================================================
select private.generate_recurring_task_occurrences(14);

select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000001'),
  1,
  'Duplicate prevention: re-running the generator does not add a second DAILY occurrence, and does not advance past today'
);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000003'),
  2,
  'Duplicate prevention: re-running the generator does not add a second WEEKLY occurrence per week'
);
select is(
  (select count(distinct (recurring_schedule_id, occurrence_date))::int from public.tasks where recurring_schedule_id is not null),
  (select count(*)::int from public.tasks where recurring_schedule_id is not null),
  'tasks_occurrence_unique holds: never two rows for the same (schedule, day)'
);

-- ===========================================================================
-- 4. Independent occurrences: completing one never completes another, even
-- from the same schedule. Uses the WEEKLY schedule (horizon-based, unaffected
-- by 058's DAILY/WEEKDAYS cap) since it has two occurrences coexisting.
-- ===========================================================================
update public.tasks set status = 'COMPLETED', progress = 100
  where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000003' and occurrence_date = (select mon + 2 from rto_anchor);

select is(
  (select status from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000003' and occurrence_date = (select mon + 2 from rto_anchor)),
  'COMPLETED',
  'Completing one occurrence only changes that occurrence'
);
select is(
  (select status from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000003' and occurrence_date = (select mon + 9 from rto_anchor)),
  'TODO',
  'Completing one Wednesday''s occurrence never completes the next Wednesday''s'
);

-- ===========================================================================
-- 5. due_date/due_at (058): always the occurrence's own scheduled day/
-- instant -- never shifted by priority. scheduled_time 23:00 Dubai with
-- URGENT (previously crossed midnight via its 2h target) is the direct
-- regression case: due_date must now stay on the SAME calendar day as
-- occurrence_date.
-- ===========================================================================
insert into public.recurring_schedules
  (id, workspace_id, project_id, title, priority, recurrence_type, start_date, end_date, scheduled_time, assignee_ids, created_by)
values
  ('ec330000-0000-4000-8000-000000000020', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Urgent late', 'URGENT', 'ONE_TIME', current_date + 1, null, '23:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001'),
  ('ec330000-0000-4000-8000-000000000021', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO High', 'HIGH', 'ONE_TIME', current_date + 1, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001'),
  ('ec330000-0000-4000-8000-000000000022', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Normal', 'MEDIUM', 'ONE_TIME', current_date + 1, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001'),
  ('ec330000-0000-4000-8000-000000000023', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Low', 'LOW', 'ONE_TIME', current_date + 1, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001');

select private.generate_recurring_task_occurrences(7);

select is(
  (select due_date from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000020'),
  current_date + 1,
  '058 regression: URGENT at 23:00 (previously crossed midnight via its 2h target) keeps due_date on the occurrence''s own day'
);
select is(
  (select to_char(due_at at time zone 'Asia/Dubai', 'HH24:MI') from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000020'),
  '23:00',
  '058: due_at equals the occurrence''s own scheduled instant exactly -- no priority-hours addition'
);
select is(
  (select due_date - occurrence_date from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000021'),
  0,
  '058: HIGH no longer adds 6h to due_date -- same day as occurrence_date'
);
select is(
  (select due_date - occurrence_date from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000022'),
  0,
  '058: MEDIUM no longer adds 48h (2 days) to due_date -- same day as occurrence_date'
);
select is(
  (select due_date - occurrence_date from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000023'),
  0,
  '058: LOW no longer adds 120h (5 days) to due_date -- same day as occurrence_date'
);
-- Preserved, not recalculated: an existing due_date column reader (isOverdue
-- etc.) keeps working unchanged for a generated occurrence too.
select isnt(
  (select due_date from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000022'),
  null,
  'due_date (existing, date-only column) is populated for a generated occurrence, same as any manually-created task'
);

-- ===========================================================================
-- 6. Pause / resume / stop: a PAUSED schedule generates nothing; resuming to
-- ACTIVE picks up from today with no special bookkeeping; stopping preserves
-- every occurrence already generated, including a completed one. DAILY now
-- generates only today (058), so end_date being 2 days out no longer
-- produces 3 occurrences up front -- just the same one, today's.
-- ===========================================================================
insert into public.recurring_schedules
  (id, workspace_id, project_id, title, recurrence_type, status, start_date, end_date, scheduled_time, assignee_ids, created_by)
values
  ('ec330000-0000-4000-8000-000000000030', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Pause-resume-stop', 'DAILY', 'PAUSED', current_date, current_date + 2, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001');

select private.generate_recurring_task_occurrences(7);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000030'),
  0,
  'PAUSED: generates nothing'
);

update public.recurring_schedules set status = 'ACTIVE' where id = 'ec330000-0000-4000-8000-000000000030';
select private.generate_recurring_task_occurrences(7);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000030'),
  1,
  'Resumed to ACTIVE: generation picks up immediately -- today''s occurrence only (058)'
);

update public.tasks set status = 'COMPLETED', progress = 100
  where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000030' and occurrence_date = current_date;

update public.recurring_schedules set status = 'STOPPED' where id = 'ec330000-0000-4000-8000-000000000030';
select private.generate_recurring_task_occurrences(7);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000030'),
  1,
  'STOPPED: no new occurrences beyond what was already generated'
);
select is(
  (select status from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000030' and occurrence_date = current_date),
  'COMPLETED',
  'STOPPED: an already-completed occurrence is left untouched, never reset or deleted'
);

-- Editing a schedule's own fields never retouches an occurrence already
-- generated from it (occurrences are snapshotted, not computed live).
update public.recurring_schedules set title = 'Renamed after the fact', scheduled_time = '14:00' where id = 'ec330000-0000-4000-8000-000000000001';
select is(
  (select title from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000001' limit 1),
  'RTO Daily',
  'Editing a schedule''s title/time never changes an already-generated occurrence''s own title'
);

-- ===========================================================================
-- 7. Authorization is re-checked on every run, not just at schedule creation:
-- a since-deactivated creator must not go on generating tasks silently.
-- ===========================================================================
insert into public.recurring_schedules
  (id, workspace_id, project_id, title, recurrence_type, start_date, end_date, scheduled_time, assignee_ids, created_by)
values
  ('ec330000-0000-4000-8000-000000000040', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Orphaned by deactivation', 'DAILY', current_date, current_date + 2, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001');

update public.profiles set is_active = false where id = 'ec300000-0000-4000-8000-000000000001';
select private.generate_recurring_task_occurrences(7);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000040'),
  0,
  'A schedule whose creator was deactivated after creation generates nothing, even while still ACTIVE'
);
update public.profiles set is_active = true where id = 'ec300000-0000-4000-8000-000000000001';

-- ===========================================================================
-- 8. RLS on recurring_schedules itself: exactly the existing
-- "can this caller create a task/project here" rule -- no new authorization
-- logic, matching 054's own design comment.
-- ===========================================================================
set local role authenticated;

-- An Individual with no can_create_clients_projects flag (the default) cannot create a schedule.
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000003","role":"authenticated"}';
select throws_ok($$
  insert into public.recurring_schedules (workspace_id, project_id, title, recurrence_type, start_date, scheduled_time, assignee_ids, created_by)
  values ('ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001', 'Sneaky', 'DAILY', current_date, '09:00',
          array['ec300000-0000-4000-8000-000000000003']::uuid[], 'ec300000-0000-4000-8000-000000000003')
$$, '42501', null, 'RLS: an Individual without can_create_clients_projects cannot create a recurring schedule');

-- An Admin who is not a member of this workspace at all cannot create one either.
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000002","role":"authenticated"}';
select throws_ok($$
  insert into public.recurring_schedules (workspace_id, project_id, title, recurrence_type, start_date, scheduled_time, assignee_ids, created_by)
  values ('ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001', 'Outsider', 'DAILY', current_date, '09:00',
          array['ec300000-0000-4000-8000-000000000002']::uuid[], 'ec300000-0000-4000-8000-000000000002')
$$, '42501', null, 'RLS: an Admin who is not a member of this workspace cannot create a recurring schedule here');
select is_empty(
  $$ select 1 from public.recurring_schedules where workspace_id = 'ec310000-0000-4000-8000-000000000001' $$,
  'RLS: the same outsider cannot even see this workspace''s schedules'
);

-- The genuine member Admin (reactivated above) can create one, and can see it.
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000001","role":"authenticated"}';
select lives_ok($$
  insert into public.recurring_schedules (workspace_id, project_id, title, recurrence_type, start_date, scheduled_time, assignee_ids, created_by)
  values ('ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001', 'RLS ok', 'DAILY', current_date, '09:00',
          array['ec300000-0000-4000-8000-000000000001']::uuid[], 'ec300000-0000-4000-8000-000000000001')
$$, 'RLS: a genuine member Admin can create a recurring schedule in their own workspace');
select isnt_empty(
  $$ select 1 from public.recurring_schedules where workspace_id = 'ec310000-0000-4000-8000-000000000001' and title = 'RLS ok' $$,
  'RLS: its creator can read the schedule back'
);

reset role;
set local request.jwt.claims to '';

-- ===========================================================================
-- 9. Permanent occurrence exclusion (057), horizon-based recurrence types:
-- deleting a generated occurrence permanently excludes that date from
-- regeneration; other dates, including later ones newly in horizon, are
-- unaffected; bulk deletion and parent-cascade deletion both record an
-- exclusion for every occurrence removed; a trusted call with no signed-in
-- user records nothing; workspace teardown leaves no orphaned exclusion
-- rows. Uses CUSTOM_WEEKDAYS (every day of the week -- functionally
-- identical to the old DAILY fixture) since 058 leaves horizon-based types
-- untouched; DAILY's own exclusion behaviour under its new one-day window
-- is covered separately in section 10 below.
-- ===========================================================================
insert into public.recurring_schedules
  (id, workspace_id, project_id, title, recurrence_type, days_of_week, start_date, end_date, scheduled_time, assignee_ids, created_by)
values
  ('ec330000-0000-4000-8000-000000000050', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'RTO Exclusion target (horizon-based)', 'CUSTOM_WEEKDAYS', array[1, 2, 3, 4, 5, 6, 7]::smallint[], current_date, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001');

select private.generate_recurring_task_occurrences(7);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050'),
  8,
  'Exclusion fixture: current_date..current_date+7 (8 days) generated before any deletion'
);

-- 9a. Deleting one occurrence (as a signed-in user) permanently excludes it.
set local role authenticated;
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000001","role":"authenticated"}';

select lives_ok($$
  delete from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050' and occurrence_date = current_date
$$, 'deleting a single occurrence as its creator succeeds');

reset role;
set local request.jwt.claims to '';

select is(
  (select count(*)::int from public.recurring_occurrence_exclusions
     where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050' and occurrence_date = current_date),
  1,
  'The deleted occurrence''s date is recorded in recurring_occurrence_exclusions'
);
select is(
  (select deleted_by from public.recurring_occurrence_exclusions
     where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050' and occurrence_date = current_date),
  'ec300000-0000-4000-8000-000000000001'::uuid,
  'deleted_by is correctly attributed to the signed-in user who deleted it'
);

-- 9b. Re-running the generator on the same horizon does not recreate the
-- excluded date; every other date already generated is untouched.
select private.generate_recurring_task_occurrences(7);
select is(
  (select count(*)::int from public.tasks
     where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050' and occurrence_date = current_date),
  0,
  'The excluded date is not regenerated by a later generator run'
);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050'),
  7,
  'The other 7 occurrences already generated are untouched by the exclusion'
);

-- 9c. Other future occurrences continue generating normally: extending the
-- horizon still produces newly-in-range dates; the excluded date stays gone.
select private.generate_recurring_task_occurrences(10);
select is(
  (select count(*)::int from public.tasks
     where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050' and occurrence_date = current_date + 10),
  1,
  'A later date newly in horizon still generates normally -- the exclusion is per-date, not per-schedule'
);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050'),
  10,
  '7 previously-generated + 3 newly-in-horizon (+8,+9,+10) = 10; the excluded date still does not count'
);

-- 9d. Bulk deletion (one statement removing several rows) excludes every
-- selected occurrence, not just the first.
set local role authenticated;
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000001","role":"authenticated"}';

select lives_ok($$
  delete from public.tasks
  where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050'
    and occurrence_date in (current_date + 1, current_date + 2)
$$, 'bulk-deleting two occurrences in one statement succeeds');

reset role;
set local request.jwt.claims to '';

select is(
  (select count(*)::int from public.recurring_occurrence_exclusions
     where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050'
       and occurrence_date in (current_date + 1, current_date + 2)),
  2,
  'Bulk deletion in one statement records an exclusion for every row it removed, not just one'
);
select private.generate_recurring_task_occurrences(10);
select is(
  (select count(*)::int from public.tasks
     where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050'
       and occurrence_date in (current_date + 1, current_date + 2)),
  0,
  'Neither bulk-deleted date is regenerated'
);

-- 9e. Parent-task cascade deletion: an occurrence that also happens to be a
-- subtask of another task (schema-permitted; the app itself never creates
-- this combination) is excluded when removed only as a cascade side effect
-- of its parent being deleted directly -- not just when it is the direct
-- delete target.
insert into public.tasks (id, workspace_id, project_id, title, created_by) values
  ('ec340000-0000-4000-8000-000000000001', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'Cascade parent', 'ec300000-0000-4000-8000-000000000001');
insert into public.tasks (id, workspace_id, project_id, parent_task_id, title, recurring_schedule_id, occurrence_date, created_by) values
  ('ec340000-0000-4000-8000-000000000002', 'ec310000-0000-4000-8000-000000000001', 'ec320000-0000-4000-8000-000000000001',
   'ec340000-0000-4000-8000-000000000001', 'Cascaded occurrence subtask', 'ec330000-0000-4000-8000-000000000050', current_date + 20, 'ec300000-0000-4000-8000-000000000001');

set local role authenticated;
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000001","role":"authenticated"}';

select lives_ok($$ delete from public.tasks where id = 'ec340000-0000-4000-8000-000000000001' $$,
  'deleting the parent task (whose subtask happens to be a recurring occurrence) cascades successfully');

reset role;
set local request.jwt.claims to '';

select is(
  (select count(*)::int from public.tasks where id in ('ec340000-0000-4000-8000-000000000001', 'ec340000-0000-4000-8000-000000000002')),
  0,
  'The parent and its cascaded occurrence subtask are both gone'
);
select is(
  (select count(*)::int from public.recurring_occurrence_exclusions
     where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050' and occurrence_date = current_date + 20),
  1,
  'An occurrence removed only as a cascade side effect of its parent''s deletion is still recorded as excluded'
);

-- 9f. A trusted call with no signed-in user (service role / the generator's
-- own context) records no exclusion even though a row with a
-- recurring_schedule_id is deleted.
delete from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050' and occurrence_date = current_date + 10;
select is(
  (select count(*)::int from public.recurring_occurrence_exclusions
     where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050' and occurrence_date = current_date + 10),
  0,
  'A delete with no signed-in user (service role / trusted call) records no exclusion'
);

-- 9g. Workspace teardown: deleting the whole workspace cascades away the
-- schedule and, transitively, every exclusion row recorded against it --
-- nothing orphaned. (Last use of this workspace in the suite.)
delete from public.workspaces where id = 'ec310000-0000-4000-8000-000000000001';
select is(
  (select count(*)::int from public.recurring_occurrence_exclusions where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000050'),
  0,
  'Deleting the workspace cascades away the schedule and every exclusion row recorded against it -- nothing orphaned'
);

-- ===========================================================================
-- 10. DAILY-specific exclusion check (057 + 058 interaction): under the new
-- one-day window, deleting today's only DAILY occurrence still permanently
-- excludes it -- the next generator run (same day) must not recreate it.
-- Uses a fresh workspace since section 9 tore its own down above.
-- ===========================================================================
insert into public.workspaces (id, name, created_by, timezone) values
  ('ec310000-0000-4000-8000-000000000002', 'RTO WS 2', 'ec300000-0000-4000-8000-000000000001', 'Asia/Dubai');
insert into public.workspace_members (workspace_id, user_id) values
  ('ec310000-0000-4000-8000-000000000002', 'ec300000-0000-4000-8000-000000000004');
insert into public.projects (id, workspace_id, name, created_by) values
  ('ec320000-0000-4000-8000-000000000002', 'ec310000-0000-4000-8000-000000000002', 'RTO Project 2', 'ec300000-0000-4000-8000-000000000001');
insert into public.recurring_schedules
  (id, workspace_id, project_id, title, recurrence_type, start_date, end_date, scheduled_time, assignee_ids, created_by)
values
  ('ec330000-0000-4000-8000-000000000060', 'ec310000-0000-4000-8000-000000000002', 'ec320000-0000-4000-8000-000000000002',
   'RTO Daily exclusion (058)', 'DAILY', current_date, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001');

select private.generate_recurring_task_occurrences(7);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000060'),
  1,
  'DAILY exclusion fixture: today''s single occurrence generated'
);

set local role authenticated;
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000001","role":"authenticated"}';
select lives_ok($$
  delete from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000060' and occurrence_date = current_date
$$, 'deleting today''s DAILY occurrence as its creator succeeds');
reset role;
set local request.jwt.claims to '';

select is(
  (select count(*)::int from public.recurring_occurrence_exclusions
     where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000060' and occurrence_date = current_date),
  1,
  'Excluded even under the new one-day DAILY window'
);

select private.generate_recurring_task_occurrences(7);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000060'),
  0,
  'The next generator run (same day) does not recreate today''s deleted DAILY occurrence'
);

-- ===========================================================================
-- 11. Atomicity: if recording the exclusion fails, the whole deletion rolls
-- back -- the occurrence is NOT deleted either. Forces a failure with a
-- temporary, impossible-to-satisfy CHECK constraint on
-- recurring_occurrence_exclusions (added NOT VALID so it only applies to new
-- rows, never re-validated against existing ones), then removes it again.
-- ===========================================================================
insert into public.workspaces (id, name, created_by, timezone) values
  ('ec310000-0000-4000-8000-000000000003', 'RTO WS 3', 'ec300000-0000-4000-8000-000000000001', 'Asia/Dubai');
insert into public.workspace_members (workspace_id, user_id) values
  ('ec310000-0000-4000-8000-000000000003', 'ec300000-0000-4000-8000-000000000004');
insert into public.projects (id, workspace_id, name, created_by) values
  ('ec320000-0000-4000-8000-000000000003', 'ec310000-0000-4000-8000-000000000003', 'RTO Project 3', 'ec300000-0000-4000-8000-000000000001');
insert into public.recurring_schedules
  (id, workspace_id, project_id, title, recurrence_type, start_date, end_date, scheduled_time, assignee_ids, created_by)
values
  ('ec330000-0000-4000-8000-000000000070', 'ec310000-0000-4000-8000-000000000003', 'ec320000-0000-4000-8000-000000000003',
   'RTO Atomicity', 'DAILY', current_date, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001');

select private.generate_recurring_task_occurrences(7);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000070'),
  1,
  'Atomicity fixture: today''s occurrence generated'
);

alter table public.recurring_occurrence_exclusions add constraint tmp_force_exclusion_failure check (false) not valid;

set local role authenticated;
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000001","role":"authenticated"}';
select throws_ok($$
  delete from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000070' and occurrence_date = current_date
$$, '23514', null, 'a delete whose exclusion-recording trigger fails raises, instead of silently succeeding');
reset role;
set local request.jwt.claims to '';

alter table public.recurring_occurrence_exclusions drop constraint tmp_force_exclusion_failure;

select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000070'),
  1,
  'Atomic rollback: the task itself is still there -- the delete did not partially apply when its AFTER DELETE trigger failed'
);
select is(
  (select count(*)::int from public.recurring_occurrence_exclusions where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000070'),
  0,
  'Atomic rollback: no exclusion row leaked through either'
);

-- ===========================================================================
-- 12. Rolling daily generation (059): generate_first_occurrence creates a
-- schedule's first occurrence immediately (any recurrence type), is
-- idempotent and ownership-checked, start_date now equals occurrence_date,
-- an unresolved previous occurrence never blocks the next one, and the
-- cron's own time-of-day is irrelevant -- the generator has no "did today
-- already run" state, so calling it at any point in the day (a missed-9AM
-- catch-up, or an accidental double-call) is always safe.
-- ===========================================================================
insert into public.workspaces (id, name, created_by, timezone) values
  ('ec310000-0000-4000-8000-000000000004', 'RTO WS 4', 'ec300000-0000-4000-8000-000000000001', 'Asia/Dubai');
insert into public.workspace_members (workspace_id, user_id) values
  ('ec310000-0000-4000-8000-000000000004', 'ec300000-0000-4000-8000-000000000004');
insert into public.projects (id, workspace_id, name, created_by) values
  ('ec320000-0000-4000-8000-000000000004', 'ec310000-0000-4000-8000-000000000004', 'RTO Project 4', 'ec300000-0000-4000-8000-000000000001');
insert into public.recurring_schedules
  (id, workspace_id, project_id, title, recurrence_type, start_date, end_date, scheduled_time, assignee_ids, created_by)
values
  ('ec330000-0000-4000-8000-000000000080', 'ec310000-0000-4000-8000-000000000004', 'ec320000-0000-4000-8000-000000000004',
   'RTO Immediate', 'DAILY', current_date, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001');

-- 12a. Immediate first occurrence, as the creator would get right after
-- createRecurringSchedule's insert.
set local role authenticated;
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000001","role":"authenticated"}';

select is(
  (select public.generate_first_occurrence('ec330000-0000-4000-8000-000000000080'::uuid)),
  1,
  '059: generate_first_occurrence creates the schedule''s first occurrence immediately, not on the next cron tick'
);
select is(
  (select format('%s|%s|%s|%s', start_date, scheduled_date, due_date, occurrence_date)
     from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000080'),
  (select format('%s|%s|%s|%s', current_date, current_date, current_date, current_date)),
  '059: start_date, scheduled_date and due_date all equal occurrence_date (today)'
);

-- 12b. Repeated execution (accidental double-call, or a cron race) creates
-- no duplicate -- same idempotent path as the scheduler.
select is(
  (select public.generate_first_occurrence('ec330000-0000-4000-8000-000000000080'::uuid)),
  0,
  '059: calling generate_first_occurrence again creates nothing new'
);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000080'),
  1,
  '059: still exactly one occurrence after the repeat call'
);

-- 12c. Ownership check: a different admin cannot generate occurrences for a
-- schedule they did not create.
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000002","role":"authenticated"}';
select throws_ok($$
  select public.generate_first_occurrence('ec330000-0000-4000-8000-000000000080'::uuid)
$$, '42501', null, '059: an admin who did not create the schedule cannot call generate_first_occurrence for it');

reset role;
set local request.jwt.claims to '';
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000080'),
  1,
  '059: the unauthorized attempt created nothing'
);

-- 12d. A previous occurrence left pending/overdue never blocks the next
-- one. Simulates "yesterday" (still TODO) coexisting with today's.
insert into public.tasks (id, workspace_id, project_id, title, status, recurring_schedule_id, occurrence_date, scheduled_date, due_date, start_date, created_by) values
  ('ec340000-0000-4000-8000-000000000003', 'ec310000-0000-4000-8000-000000000004', 'ec320000-0000-4000-8000-000000000004',
   'RTO Immediate', 'TODO', 'ec330000-0000-4000-8000-000000000080', current_date - 1, current_date - 1, current_date - 1, current_date - 1, 'ec300000-0000-4000-8000-000000000001');

select private.generate_recurring_task_occurrences(7);
select is(
  (select status from public.tasks where id = 'ec340000-0000-4000-8000-000000000003'),
  'TODO',
  '059: yesterday''s unresolved (pending/overdue) occurrence is left exactly as it was'
);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000080' and occurrence_date = current_date),
  1,
  '059: today''s occurrence still exists alongside yesterday''s unresolved one -- never blocked by it'
);

-- 12e. Deleted occurrence still never regenerates through the new
-- immediate-generation path (057 unaffected).
set local role authenticated;
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000001","role":"authenticated"}';
select lives_ok($$
  delete from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000080' and occurrence_date = current_date
$$, 'deleting today''s immediate-generation occurrence succeeds');
reset role;
set local request.jwt.claims to '';

select private.generate_recurring_task_occurrences(7, 'ec330000-0000-4000-8000-000000000080'::uuid);
select is(
  (select count(*)::int from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000080' and occurrence_date = current_date),
  0,
  '059: the deleted occurrence is not regenerated even when the run is scoped to just this schedule'
);

-- 12f. Weekly schedules get the same immediate-first-occurrence benefit,
-- and remain otherwise unaffected: chosen for today's own weekday so the
-- test is deterministic on any run date. Since 077 the default horizon is 0:
-- only today's occurrence, next week's is created on its own day.
insert into public.recurring_schedules
  (id, workspace_id, project_id, title, recurrence_type, days_of_week, start_date, end_date, scheduled_time, assignee_ids, created_by)
values
  ('ec330000-0000-4000-8000-000000000081', 'ec310000-0000-4000-8000-000000000004', 'ec320000-0000-4000-8000-000000000004',
   'RTO Immediate Weekly', 'WEEKLY', array[extract(isodow from current_date)::smallint], current_date, null, '09:00',
   array['ec300000-0000-4000-8000-000000000004']::uuid[], 'ec300000-0000-4000-8000-000000000001');

set local role authenticated;
set local request.jwt.claims to '{"sub":"ec300000-0000-4000-8000-000000000001","role":"authenticated"}';
select is(
  (select public.generate_first_occurrence('ec330000-0000-4000-8000-000000000081'::uuid)),
  1,
  '077: generate_first_occurrence creates only today''s WEEKLY occurrence (default horizon 0), not next week''s'
);
reset role;
set local request.jwt.claims to '';
select isnt_empty(
  $$ select 1 from public.tasks where recurring_schedule_id = 'ec330000-0000-4000-8000-000000000081' and occurrence_date = current_date $$,
  'WEEKLY: unaffected by 059 -- today''s occurrence is among those generated immediately'
);

select * from finish();
rollback;
