-- 077: daily, weekly (one or several days) and monthly recurrence on the
-- workspace's own calendar day, duplicate prevention, completion, pause /
-- resume / stop, isolation of a broken schedule, and what the assignee can
-- see (the rows My Tasks and My Day read). Fixed dates through p_now; one
-- transaction, always rolled back. Run with: npx supabase test db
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
insert into auth.users (id, email, raw_user_meta_data) values ('e7000000-0000-4000-8000-000000000001', 'ad@rd.test', '{"full_name":"RD Admin"}');
insert into auth.users (id, email, raw_user_meta_data) values ('e7000000-0000-4000-8000-000000000002', 'em@rd.test', '{"full_name":"RD Employee"}');
insert into auth.users (id, email, raw_user_meta_data) values ('e7000000-0000-4000-8000-000000000003', 'ot@rd.test', '{"full_name":"RD Other"}');
insert into auth.users (id, email, raw_user_meta_data) values ('e7000000-0000-4000-8000-000000000004', 'co@rd.test', '{"full_name":"RD Collaborator"}');
insert into auth.users (id, email, raw_user_meta_data) values ('e7000000-0000-4000-8000-000000000005', 'om@rd.test', '{"full_name":"RD Manager"}');
update public.profiles set role = 'ADMIN' where id = 'e7000000-0000-4000-8000-000000000001';
update public.profiles set role = 'OPERATIONAL_MANAGER' where id = 'e7000000-0000-4000-8000-000000000005';

insert into public.workspaces (id, name, created_by, timezone) values
  ('e7100000-0000-4000-8000-000000000001', 'RD WS', 'e7000000-0000-4000-8000-000000000001', 'Asia/Kolkata'),
  ('e7100000-0000-4000-8000-000000000002', 'RD Other WS', 'e7000000-0000-4000-8000-000000000001', 'Asia/Kolkata');
insert into public.workspace_members (workspace_id, user_id) values
  ('e7100000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000002'),
  ('e7100000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000003');
insert into public.projects (id, workspace_id, name, created_by) values
  ('e7200000-0000-4000-8000-000000000001', 'e7100000-0000-4000-8000-000000000001', 'RD Project', 'e7000000-0000-4000-8000-000000000001');
insert into public.project_collaborators (project_id, user_id, granted_by) values
  ('e7200000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000004', 'e7000000-0000-4000-8000-000000000005');

create function pg_temp.as_user(text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', $1, 'role', 'authenticated')::text, true)
$$;
create function pg_temp.sid(n int) returns uuid language sql immutable as $$ select ('e7300000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.sched(n int, p_title text, p_type text, p_days smallint[], p_dom int, p_start date,
                              p_assignees uuid[] default array['e7000000-0000-4000-8000-000000000002']::uuid[])
returns void language sql as $$
  insert into public.recurring_schedules (id, workspace_id, project_id, title, description, priority, recurrence_type, days_of_week, day_of_month,
                                          start_date, scheduled_time, assignee_ids, primary_assignee_id, created_by)
  values (pg_temp.sid(n), 'e7100000-0000-4000-8000-000000000001', 'e7200000-0000-4000-8000-000000000001', p_title, 'Details', 'HIGH',
          p_type::public.recurrence_type, p_days, p_dom, p_start, '09:00', p_assignees, p_assignees[1], 'e7000000-0000-4000-8000-000000000001')
$$;
-- One schedule, run at 07:00 IST on every day of the range: what the cron job does.
create function pg_temp.run_days(n int, p_from date, p_to date) returns void language sql as $$
  select private.generate_recurring_task_occurrences(0, pg_temp.sid(n), (d + time '07:00') at time zone 'Asia/Kolkata')
  from generate_series(p_from, p_to, interval '1 day') d
$$;
create function pg_temp.dates(n int) returns text language sql as $$
  select coalesce(string_agg(occurrence_date::text, ' ' order by occurrence_date), 'none') from public.tasks where recurring_schedule_id = pg_temp.sid(n)
$$;

-- ---------------------------------------------------------------------------
-- Recurrence rules (2030-07-01 is a Monday)
-- ---------------------------------------------------------------------------
select pg_temp.sched(1, 'Daily', 'DAILY', null, null, '2030-07-01');
select pg_temp.run_days(1, '2030-06-29', '2030-07-04');
select is(pg_temp.dates(1), '2030-07-01 2030-07-02 2030-07-03 2030-07-04', 'daily: one task a day from the start date');

select pg_temp.sched(2, 'Every Monday', 'WEEKLY', array[1]::smallint[], null, '2030-07-01');
select pg_temp.run_days(2, '2030-07-01', '2030-07-21');
select is(pg_temp.dates(2), '2030-07-01 2030-07-08 2030-07-15', 'every Monday: only Mondays, each on its own day');

select pg_temp.sched(3, 'Mon Wed Sun', 'WEEKLY', array[1, 3, 7]::smallint[], null, '2030-07-02');
select pg_temp.run_days(3, '2030-07-01', '2030-07-10');
select is(pg_temp.dates(3), '2030-07-03 2030-07-07 2030-07-08 2030-07-10', 'several weekdays: every chosen day after the start date');

select pg_temp.sched(4, 'Every 29th', 'MONTHLY', null, 29, '2030-01-01');
select pg_temp.run_days(4, '2030-01-01', '2030-04-30');
select is(pg_temp.dates(4), '2030-01-29 2030-02-28 2030-03-29 2030-04-29', 'monthly on the 29th: February uses its last day');
select pg_temp.sched(5, 'Every 29th, leap year', 'MONTHLY', null, 29, '2032-02-01');
select pg_temp.run_days(5, '2032-02-01', '2032-03-31');
select is(pg_temp.dates(5), '2032-02-29 2032-03-29', 'monthly on the 29th: 29 February in a leap year');
select pg_temp.sched(6, 'Every 31st', 'MONTHLY', null, 31, '2030-03-01');
select pg_temp.run_days(6, '2030-03-01', '2030-07-31');
select is(pg_temp.dates(6), '2030-03-31 2030-04-30 2030-05-31 2030-06-30 2030-07-31', 'monthly on the 31st: 30-day months use the 30th');
select pg_temp.sched(7, 'Every 1st across the year end', 'MONTHLY', null, 1, '2030-11-15');
select pg_temp.run_days(7, '2030-11-15', '2031-01-31');
select is(pg_temp.dates(7), '2030-12-01 2031-01-01', 'monthly on the 1st: across the year end');

select throws_ok($$ select pg_temp.sched(90, 'x', 'MONTHLY', null, null, '2030-07-01') $$, '23514', null, 'monthly needs a date');
select throws_ok($$ select pg_temp.sched(90, 'x', 'MONTHLY', null, 32, '2030-07-01') $$, '23514', null, 'the 32nd is refused');
select throws_ok($$ select pg_temp.sched(90, 'x', 'DAILY', null, 5, '2030-07-01') $$, '23514', null, 'a date of the month is for monthly only');
select throws_ok($$ select pg_temp.sched(90, 'x', 'WEEKLY', null, null, '2030-07-01') $$, '23514', null, 'weekly needs weekdays');

-- ---------------------------------------------------------------------------
-- Task details, duplicates
-- ---------------------------------------------------------------------------
select is((select count(*)::int from public.tasks t where recurring_schedule_id = pg_temp.sid(4)
             and (start_date, scheduled_date, due_date) is distinct from (occurrence_date, occurrence_date, occurrence_date)), 0,
  'start, scheduled and due date are all the occurrence''s own day');
select is((select title || '|' || description || '|' || priority || '|' || status || '|' || workspace_id from public.tasks
             where recurring_schedule_id = pg_temp.sid(2) and occurrence_date = '2030-07-08'),
  'Every Monday|Details|HIGH|TODO|e7100000-0000-4000-8000-000000000001', 'the details come from the schedule');
select is((select string_agg(distinct ta.user_id::text || ta.is_primary::text, ',') from public.task_assignees ta
             join public.tasks t on t.id = ta.task_id where t.recurring_schedule_id = pg_temp.sid(2)),
  'e7000000-0000-4000-8000-000000000002true', 'every occurrence keeps the assignee');
create temporary table n0 as select count(*) as n from public.notifications where user_id = 'e7000000-0000-4000-8000-000000000002';
select pg_temp.run_days(2, '2030-07-15', '2030-07-15');
select pg_temp.run_days(2, '2030-07-15', '2030-07-15');
select is(pg_temp.dates(2), '2030-07-01 2030-07-08 2030-07-15', 'running again on the same day creates no duplicate');
select is((select count(*) from public.notifications where user_id = 'e7000000-0000-4000-8000-000000000002'), (select n from n0),
  'and sends no second notification');

-- ---------------------------------------------------------------------------
-- Timezone: the India calendar day, not the UTC day
-- ---------------------------------------------------------------------------
select pg_temp.sched(10, 'Midnight', 'DAILY', null, null, '2030-07-01');
select private.generate_recurring_task_occurrences(0, pg_temp.sid(10), '2030-06-30 18:29:00+00');
select is(pg_temp.dates(10), 'none', '23:59 IST on 30 June: nothing yet');
select private.generate_recurring_task_occurrences(0, pg_temp.sid(10), '2030-06-30 18:30:00+00');
select is(pg_temp.dates(10), '2030-07-01', '00:00 IST on 1 July (still 30 June in UTC): 1 July''s task');
select is((select due_at from public.tasks where recurring_schedule_id = pg_temp.sid(10)), '2030-07-01 03:30:00+00'::timestamptz, '09:00 IST is stored as 03:30 UTC');

-- ---------------------------------------------------------------------------
-- The assignee: every occurrence, nobody else; completion stays per occurrence
-- ---------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user('e7000000-0000-4000-8000-000000000002');
-- The predicates of My Tasks (assigned, open) and My Day (scheduled on the day).
select is((select count(*)::int from public.tasks t join public.task_assignees a on a.task_id = t.id and a.user_id = 'e7000000-0000-4000-8000-000000000002'
             where t.recurring_schedule_id = pg_temp.sid(2) and t.status not in ('COMPLETED', 'CANCELLED')), 3,
  'My Tasks: the assignee sees every open occurrence');
select is((select string_agg(t.due_date::text, ',') from public.tasks t join public.task_assignees a on a.task_id = t.id and a.user_id = 'e7000000-0000-4000-8000-000000000002'
             where t.recurring_schedule_id = pg_temp.sid(2) and t.scheduled_date = '2030-07-08'), '2030-07-08',
  'My Day on 8 July: exactly that Monday''s task, due that day');
update public.tasks set status = 'COMPLETED' where recurring_schedule_id = pg_temp.sid(2) and occurrence_date = '2030-07-01';
select is((select string_agg(status::text, ',' order by occurrence_date) from public.tasks where recurring_schedule_id = pg_temp.sid(2)),
  'COMPLETED,TODO,TODO', 'completing one occurrence leaves the others open');
select pg_temp.as_user('e7000000-0000-4000-8000-000000000003');
select is((select count(*)::int from public.tasks where recurring_schedule_id = pg_temp.sid(2)), 0, 'a colleague who is not assigned sees none of them');
select throws_ok($$ select pg_temp.sched(91, 'x', 'DAILY', null, null, '2030-07-01') $$, '42501', null, 'an employee cannot create a recurring schedule');
select throws_ok($$ select public.generate_first_occurrence(pg_temp.sid(2)) $$, '42501', null, 'or generate its tasks');
reset role;
select pg_temp.run_days(2, '2030-07-22', '2030-07-22');
select is((select status::text from public.tasks where recurring_schedule_id = pg_temp.sid(2) and occurrence_date = '2030-07-22'), 'TODO',
  'the next occurrence is still generated after a completion');

-- ---------------------------------------------------------------------------
-- Pause, resume, stop
-- ---------------------------------------------------------------------------
select pg_temp.sched(20, 'Pausable', 'DAILY', null, null, (now() at time zone 'Asia/Kolkata')::date);
set local role authenticated;
select pg_temp.as_user('e7000000-0000-4000-8000-000000000001');
update public.recurring_schedules set status = 'PAUSED' where id = pg_temp.sid(20);
select is(public.generate_first_occurrence(pg_temp.sid(20)), 0, 'paused: nothing is generated');
select pg_temp.as_user('e7000000-0000-4000-8000-000000000005');
update public.recurring_schedules set status = 'ACTIVE' where id = pg_temp.sid(20);
select is(public.generate_first_occurrence(pg_temp.sid(20)), 1, 'resumed by another manager: today''s task is created at once');
update public.recurring_schedules set status = 'STOPPED' where id = pg_temp.sid(20);
reset role;
select pg_temp.run_days(20, (now() at time zone 'Asia/Kolkata')::date + 1, (now() at time zone 'Asia/Kolkata')::date + 2);
select is((select count(*)::int from public.tasks where recurring_schedule_id = pg_temp.sid(20)), 1, 'stopped: no further tasks, the existing one stays');

-- ---------------------------------------------------------------------------
-- Collaborators, ineligible assignees, one broken schedule
-- ---------------------------------------------------------------------------
select pg_temp.sched(30, 'Collaborator', 'DAILY', null, null, '2030-07-01', array['e7000000-0000-4000-8000-000000000004']::uuid[]);
select pg_temp.run_days(30, '2030-07-01', '2030-07-01');
set local role authenticated;
select pg_temp.as_user('e7000000-0000-4000-8000-000000000004');
select is((select count(*)::int from public.tasks where recurring_schedule_id = pg_temp.sid(30)), 1, 'a project collaborator from another department sees the occurrence');
select is((select workspace_id from public.projects where id = 'e7200000-0000-4000-8000-000000000001'), 'e7100000-0000-4000-8000-000000000001'::uuid,
  'and can read its project''s workspace id, which My Day uses to find it');
reset role;
select throws_ok($$ select pg_temp.sched(92, 'x', 'DAILY', null, null, '2030-07-01', array['e7000000-0000-4000-8000-000000000005']::uuid[]) $$,
  '23514', 'Assignee must be an active member of the task''s workspace', 'a schedule for someone who cannot be assigned is refused');
-- The workspace always follows the project.
insert into public.recurring_schedules (id, workspace_id, project_id, title, recurrence_type, start_date, scheduled_time, assignee_ids, created_by)
values (pg_temp.sid(31), 'e7100000-0000-4000-8000-000000000002', 'e7200000-0000-4000-8000-000000000001', 'Wrong workspace', 'DAILY', '2030-07-01', '09:00',
        array['e7000000-0000-4000-8000-000000000002']::uuid[], 'e7000000-0000-4000-8000-000000000001');
select is((select workspace_id from public.recurring_schedules where id = pg_temp.sid(31)), 'e7100000-0000-4000-8000-000000000001'::uuid, 'the schedule takes its project''s workspace');

select pg_temp.sched(32, 'Two people', 'DAILY', null, null, '2030-07-01',
  array['e7000000-0000-4000-8000-000000000003', 'e7000000-0000-4000-8000-000000000002']::uuid[]);
select pg_temp.sched(33, 'Only the leaver', 'DAILY', null, null, '2030-07-01', array['e7000000-0000-4000-8000-000000000003']::uuid[]);
select set_config('request.jwt.claims', '', true);
update public.profiles set is_active = false where id = 'e7000000-0000-4000-8000-000000000003';
select lives_ok($$ select private.generate_recurring_task_occurrences(0, null, '2030-07-01 01:30:00+00') $$, 'the full run survives a deactivated assignee');
select is((select string_agg(ta.user_id::text || ta.is_primary::text, ',') from public.task_assignees ta join public.tasks t on t.id = ta.task_id
             where t.recurring_schedule_id = pg_temp.sid(32)), 'e7000000-0000-4000-8000-000000000002true', 'the remaining person gets the task, as its primary assignee');
select is(pg_temp.dates(33), 'none', 'a schedule with nobody left creates nothing');
select is(pg_temp.dates(31), '2030-07-01', 'and the other schedules still run');

select * from finish();
rollback;
