-- Geofence enforcement switch (072). Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- ---------------------------------------------------------------------------
-- Fixtures (as postgres). 01 super admin, 02 admin, 03-20 employees (one
-- check-in per person per day, so one person per scenario).
-- ---------------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data)
select ('f7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'u' || n || '@enf.test', jsonb_build_object('full_name', 'E' || n)
from generate_series(1, 20) n;
update public.profiles set role = 'SUPER_ADMIN' where id = 'f7000000-0000-4000-8000-000000000001';
update public.profiles set role = 'ADMIN' where id = 'f7000000-0000-4000-8000-000000000002';
insert into public.workspaces (id, name, created_by, timezone) values
  ('f8000000-0000-4000-8000-000000000001', 'ENF', 'f7000000-0000-4000-8000-000000000001', 'Asia/Kolkata');
insert into public.workspace_members (workspace_id, user_id)
select 'f8000000-0000-4000-8000-000000000001', id from public.profiles where email like '%@enf.test'
on conflict do nothing;

create temporary table t as select (now() at time zone 'Asia/Kolkata')::date as today;
grant select on t to authenticated;

-- 08 approved WFH today, 14 pending WFH today.
insert into public.hr_leave_applications (user_id, leave_type, start_date, end_date, working_days, reason, status, decided_at)
select 'f7000000-0000-4000-8000-000000000009', 'WFH', today, today, 1, 'Approved WFH', 'APPROVED', now() from t;
insert into public.hr_leave_applications (user_id, leave_type, start_date, end_date, working_days, reason)
select 'f7000000-0000-4000-8000-000000000014', 'WFH', today, today, 1, 'Pending WFH' from t;

-- 20. An existing attendance record (yesterday, closed) that nothing may touch.
insert into public.attendance_sessions (workspace_id, user_id, work_date, check_in_at, check_out_at)
select 'f8000000-0000-4000-8000-000000000001', 'f7000000-0000-4000-8000-000000000016', today - 1,
       (today - 1) + time '09:00', (today - 1) + time '18:00' from t;
create temporary table before_rows as
select (select md5(string_agg(s::text, ',' order by s.id)) from public.attendance_sessions s) as sessions,
       (select md5(string_agg(l::text, ',' order by l.id)) from public.hr_leave_applications l) as leave;

create function pg_temp.as_user(n int) returns text language sql as $f$
  select set_config('request.jwt.claims',
    json_build_object('sub', 'f7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'), 'role', 'authenticated')::text, true)
$f$;
grant execute on function pg_temp.as_user(int) to authenticated;
create function pg_temp.check_in(lat numeric, lng numeric, acc numeric, err text) returns jsonb language sql as $f$
  select public.attendance_check_in_with_location('f8000000-0000-4000-8000-000000000001', lat, lng, acc, err)
$f$;
grant execute on function pg_temp.check_in(numeric, numeric, numeric, text) to authenticated;
create function pg_temp.sessions(n int) returns int language sql security definer as $f$
  select count(*)::int from public.attendance_sessions where user_id = ('f7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid
$f$;
grant execute on function pg_temp.sessions(int) to authenticated;

-- ---------------------------------------------------------------------------
-- Shape after 072
-- ---------------------------------------------------------------------------
select is((select enforcement_enabled::text from public.hr_geofence_policy), 'false', 'enforcement is off after the migration');
select is((select count(*)::int from pg_constraint where conname = 'hr_geofence_policy_enforcement_disabled'), 0, '069''s lock is replaced');
select is((select count(*)::int from pg_trigger where tgname = 'guard_geofence_policy'), 1, 'by the guard trigger');
select is((select format('%s|%s', gps_accuracy_max_m, location_retention_days) from public.hr_geofence_policy), '50|90', '50 m accuracy and 90-day retention kept');
select ok(to_regprocedure('public.attendance_check_in(uuid)') is null, 'the 1-argument check-in is gone');
select ok(to_regprocedure('public.attendance_check_in_with_location(uuid,numeric,numeric,numeric,text)') is not null, 'the supported check-in is there');

-- ---------------------------------------------------------------------------
-- Super Admin: preconditions
-- ---------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user(1);
select throws_ok($$ select public.hr_set_geofence_enforcement(true, 'Start office check-in') $$,
  '22023', 'Add an active office location before turning geofence enforcement on.', '13. enabling without an active office is rejected');
reset role;
insert into public.hr_office_locations (name, latitude, longitude, radius_m) values ('Test office', 12.971599, 77.594566, 100);
set local role authenticated;
select pg_temp.as_user(1);
select throws_ok($$ select public.hr_set_geofence_enforcement(true, null) $$, '22023', null, '14. a missing reason is rejected');
select throws_ok($$ select public.hr_set_geofence_enforcement(true, '   ') $$, '22023', null, '14. a blank reason is rejected');
select throws_ok($$ select public.hr_set_geofence_enforcement(true, 'abc') $$, '22023', null, '14. a 3-character reason is rejected');
select throws_ok($$ select public.hr_set_geofence_enforcement(null, 'Some reason') $$, '22023', null, 'on or off must be chosen');

-- 11. Admins and employees cannot change it.
select pg_temp.as_user(2);
select throws_ok($$ select public.hr_set_geofence_enforcement(true, 'Admin tries this') $$, '42501', null, '11. an admin cannot enable enforcement');
select throws_ok($$ select public.hr_set_geofence_enforcement(false, null) $$, '42501', null, '11. nor disable it');
select is((select count(*)::int from public.hr_geofence_enforcement_changes), 0, '11. nor read the history');
select pg_temp.as_user(3);
select throws_ok($$ select public.hr_set_geofence_enforcement(true, 'Employee tries') $$, '42501', null, 'an employee cannot enable enforcement');

-- 12. Direct writes cannot bypass the function.
select pg_temp.as_user(1);
select throws_ok($$ update public.hr_geofence_policy set enforcement_enabled = true $$, '42501', null, '12. a super admin cannot update the policy directly');
select throws_ok($$ insert into public.hr_geofence_enforcement_changes (enabled, reason) values (true, 'forged entry') $$, '42501', null,
  '12. nor write the history');
select throws_ok($$ select private.guard_geofence_policy() $$, '42501', null, '12. nor call the private helpers');
reset role;
select throws_ok($$ update public.hr_geofence_policy set enforcement_enabled = true $$, '42501',
  'Geofence enforcement can only be changed by a super admin with hr_set_geofence_enforcement.', '12. even the table owner cannot switch it directly');
select throws_ok($$ update public.hr_geofence_policy set enforcement_reason = 'forged' $$, '42501', null, '12. nor forge who/why');
select throws_ok($$ delete from public.hr_geofence_policy $$, '42501', null, '12. nor delete the policy');
select lives_ok($$ update public.hr_geofence_policy set updated_at = now() $$, 'other policy columns are not blocked by the guard');
select is((select enforcement_enabled::text from public.hr_geofence_policy), 'false', '12. still off');
set local role anon;
select throws_ok($$ select public.hr_set_geofence_enforcement(false, null) $$, '42501', null, 'anon cannot call the switch');

-- ---------------------------------------------------------------------------
-- Set up arrangements, then switch on
-- ---------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user(1);
select lives_ok($$ select public.hr_set_work_arrangement('f7000000-0000-4000-8000-000000000006', 'REMOTE', (select today from t)) $$, 'SA: 06 REMOTE');
select lives_ok($$ select public.hr_set_work_arrangement('f7000000-0000-4000-8000-000000000007', 'HYBRID', (select today from t)) $$, 'SA: 07 HYBRID');
select lives_ok($$ select public.hr_set_work_arrangement('f7000000-0000-4000-8000-000000000008', 'HYBRID', (select today from t)) $$, 'SA: 08 HYBRID');
select lives_ok($$ select public.hr_set_hybrid_remote_days('f7000000-0000-4000-8000-000000000007',
  array[((extract(dow from (select today from t))::int + 1) % 7)]::smallint[]) $$, 'SA: 07 remote tomorrow only (today is an office day)');
select lives_ok($$ select public.hr_set_hybrid_remote_days('f7000000-0000-4000-8000-000000000008',
  array[extract(dow from (select today from t))]::smallint[]) $$, 'SA: 08 remote today');

select is((select format('%s|%s|%s', r ->> 'enabled', r ->> 'changed', r ->> 'office_name')
           from (select public.hr_set_geofence_enforcement(true, '  Office check-in starts  ') as r) x),
  'true|true|Test office', 'a super admin turns enforcement on with a reason');
select is((select format('%s|%s|%s', enforcement_enabled::text, enforcement_reason, enforcement_changed_by) from public.hr_geofence_policy),
  'true|Office check-in starts|f7000000-0000-4000-8000-000000000001', 'the policy records who and why (reason trimmed)');
select is(public.hr_set_geofence_enforcement(true, 'Again, already on') ->> 'changed', 'false', 'switching on again changes nothing');

-- ---------------------------------------------------------------------------
-- Enforced check-ins
-- ---------------------------------------------------------------------------
select pg_temp.as_user(3);
select is(public.attendance_check_in_requirement('f8000000-0000-4000-8000-000000000001') ->> 'enforced', 'true', 'the screen is told enforcement is on');
select is((select format('%s|%s|%s|%s', r ->> 'ok', r ->> 'location_status', r ->> 'reason', r ->> 'enforced')
           from (select pg_temp.check_in(12.971800, 77.594566, 20, null) as r) x),
  'true|PASSED|INSIDE_RADIUS|true', '1. OFFICE inside the radius checks in');

select pg_temp.as_user(4);
select is((select format('%s|%s|%s|%s', r ->> 'ok', r ->> 'code', r ->> 'reason', ((r ->> 'distance_m')::numeric > 1000)::text)
           from (select pg_temp.check_in(12.981599, 77.594566, 15, null) as r) x),
  'false|LOCATION_REFUSED|OUTSIDE_RADIUS|true', '2. OFFICE outside the radius is refused');
select is(pg_temp.sessions(4), 0, '2. no session is created');
select ok(pg_temp.check_in(12.981599, 77.594566, 15, null) ->> 'message' like 'You are about % m from the office. Check in within 100 m of the office.',
  '2. the refusal says how far and the radius');

select pg_temp.as_user(5);
select is((select format('%s|%s|%s|%s', r ->> 'code', r ->> 'reason', (r ->> 'accuracy_m')::numeric, r ->> 'accuracy_max_m')
           from (select pg_temp.check_in(12.971599, 77.594566, 120, null) as r) x),
  'LOCATION_REFUSED|ACCURACY_TOO_LOW|120.00|50', '3. accuracy worse than 50 m is refused');
select is(pg_temp.sessions(5), 0, '3. no session');

select pg_temp.as_user(11);
select is((select format('%s|%s|%s', r ->> 'code', r ->> 'location_status', r ->> 'reason')
           from (select pg_temp.check_in(null, null, null, 'PERMISSION_DENIED') as r) x),
  'LOCATION_REFUSED|PERMISSION_DENIED|PERMISSION_DENIED', '4. GPS permission denied is refused');
select ok(pg_temp.check_in(null, null, null, 'PERMISSION_DENIED') ->> 'message' like 'Location access is blocked%', '4. with how to fix it');
select pg_temp.as_user(12);
select is(pg_temp.check_in(null, null, null, 'POSITION_UNAVAILABLE') ->> 'reason', 'POSITION_UNAVAILABLE', 'location unavailable is refused');
select pg_temp.as_user(13);
select is(pg_temp.check_in(null, null, null, null) ->> 'reason', 'NO_LOCATION', 'no location at all is refused');

select pg_temp.as_user(6);
select is(public.attendance_check_in_requirement('f8000000-0000-4000-8000-000000000001') ->> 'location_required', 'false', '5. REMOTE needs no location');
select is((select format('%s|%s', r ->> 'ok', r ->> 'reason') from (select pg_temp.check_in(null, null, null, null) as r) x),
  'true|REMOTE_ARRANGEMENT', '5. REMOTE checks in without GPS');

select pg_temp.as_user(7);
select is(pg_temp.check_in(12.981599, 77.594566, 15, null) ->> 'code', 'LOCATION_REFUSED', '6. HYBRID on an office day is geofenced');
select pg_temp.as_user(8);
select is((select format('%s|%s', r ->> 'ok', r ->> 'reason') from (select pg_temp.check_in(null, null, null, null) as r) x),
  'true|HYBRID_REMOTE_DAY', '7. HYBRID on a remote day checks in anywhere');

select pg_temp.as_user(9);
select is((select format('%s|%s', r ->> 'ok', r ->> 'reason') from (select pg_temp.check_in(null, null, null, null) as r) x),
  'true|APPROVED_WFH', '8. approved individual WFH checks in anywhere');
select pg_temp.as_user(14);
select is(pg_temp.check_in(null, null, null, null) ->> 'code', 'LOCATION_REFUSED', '8. pending WFH does not bypass the geofence');

-- 10. Super admin still cannot check in.
select pg_temp.as_user(1);
select throws_ok($$ select pg_temp.check_in(12.971599, 77.594566, 10, null) $$, '42501', 'Super Admin oversees attendance and does not check in.',
  '10. a super admin cannot check in');

-- 18. Retrying after a refusal: no duplicates.
select pg_temp.as_user(4);
select is(pg_temp.check_in(12.981599, 77.594566, 15, null) ->> 'code', 'LOCATION_REFUSED', '18. refused a third time from outside');
select is(pg_temp.sessions(4), 0, '18. still no session after repeated refusals');
select is(pg_temp.check_in(12.971700, 77.594566, 10, null) ->> 'ok', 'true', '18. retry from inside checks in');
select is(pg_temp.check_in(12.971700, 77.594566, 10, null) ->> 'code', 'ALREADY_CHECKED_IN', '18. another retry is refused as already checked in');
select is(pg_temp.sessions(4), 1, '18. exactly one session');

-- 19. Breaks and check-out are unchanged.
select pg_temp.as_user(3);
select lives_ok($$ select public.attendance_start_break() $$, '19. break starts');
select lives_ok($$ select public.attendance_end_break() $$, '19. break ends');
select lives_ok($$ select public.attendance_check_out() $$, '19. check-out works');
select is(pg_temp.check_in(12.971800, 77.594566, 20, null) ->> 'code', 'ALREADY_CHECKED_OUT', '19. one check-in per day still holds');

-- ---------------------------------------------------------------------------
-- Office protection while on
-- ---------------------------------------------------------------------------
select pg_temp.as_user(1);
select throws_ok($$ select public.hr_set_office_location_active((select id from public.hr_office_locations where is_active), false) $$,
  '23514', null, 'the last active office cannot be deactivated while enforcement is on');
select lives_ok($$ select public.hr_save_office_location('Test office (moved)', 12.971599, 77.594566, 150) $$,
  'replacing the office with a new active one is allowed');
select is((select count(*)::int from public.hr_office_locations), 2, 'the old office is kept as history');
reset role;
set constraints geofence_office_required immediate;
select throws_ok($$ update public.hr_office_locations set is_active = false where is_active $$, '23514', null,
  'a direct deactivation is caught by the constraint trigger');
set constraints geofence_office_required deferred;
set local role authenticated;

-- ---------------------------------------------------------------------------
-- 15. Emergency disable
-- ---------------------------------------------------------------------------
select pg_temp.as_user(1);
select is((select format('%s|%s', r ->> 'enabled', r ->> 'changed') from (select public.hr_set_geofence_enforcement(false, null) as r) x),
  'false|true', '15. a super admin turns enforcement off with no reason needed');
select pg_temp.as_user(15);
select is((select format('%s|%s|%s', r ->> 'ok', r ->> 'reason', r ->> 'enforced') from (select pg_temp.check_in(12.981599, 77.594566, 15, null) as r) x),
  'true|OUTSIDE_RADIUS|false', '15. at once, an office employee outside checks in again (recorded only)');
select pg_temp.as_user(1);
select is(public.hr_set_geofence_enforcement(false, 'already off') ->> 'changed', 'false', 'switching off again changes nothing');
select lives_ok($$ select public.hr_set_office_location_active((select id from public.hr_office_locations where is_active), false) $$,
  'with enforcement off the office can be deactivated');
select throws_ok($$ select public.hr_set_geofence_enforcement(true, 'Back on without an office') $$, '22023', null,
  '13. and enforcement cannot come back on without one');

-- 9. Company-wide WFH (added as postgres; while off is enough to show the rule, so switch on again first).
select lives_ok($$ select public.hr_set_office_location_active((select id from public.hr_office_locations order by created_at desc limit 1), true) $$, 'office reactivated');
select is(public.hr_set_geofence_enforcement(true, 'Second activation') ->> 'enabled', 'true', 'enforcement on again');
reset role;
insert into public.hr_company_wfh_days (name, wfh_date) select 'Enforcement company WFH', today from t;
set local role authenticated;
select pg_temp.as_user(10);
select is((select format('%s|%s', r ->> 'ok', r ->> 'reason') from (select pg_temp.check_in(null, null, null, null) as r) x),
  'true|COMPANY_WFH', '9. company-wide WFH checks in anywhere while enforced');
select pg_temp.as_user(1);
select is(public.hr_set_geofence_enforcement(false, 'End of test') ->> 'enabled', 'false', 'off again');

-- ---------------------------------------------------------------------------
-- 16, 17, 20. What was stored (as postgres)
-- ---------------------------------------------------------------------------
reset role;
select is((select count(*)::int from public.attendance_location_checks c
           where c.user_id::text like 'f7000000%' and c.outcome <> 'LOCATION_CHECK_PASSED' and (c.latitude is not null or c.longitude is not null)), 0,
  '16. refused and failed attempts store no coordinates');
select is((select count(*)::int from public.attendance_location_checks c
           where c.user_id::text like 'f7000000%' and c.enforced and c.outcome <> 'LOCATION_CHECK_PASSED' and c.outcome not like 'GEOFENCE_BYPASSED%'
             and c.session_id is null), 10, '16. every refused attempt is kept (10), with no session');
select is((select count(*)::int from public.attendance_sessions s
           where s.user_id::text like 'f7000000%' and s.check_in_latitude is not null and s.check_in_location_status <> 'PASSED'), 0,
  '16. no session holds coordinates unless it passed');
select is((select count(*)::int from public.attendance_audit_log where details ?| array['latitude', 'longitude']), 0,
  '16. the audit log holds no coordinates');

select is((select string_agg(format('%s:%s:%s', enabled::text, coalesce(reason, '-'), right(changed_by::text, 2)), ',' order by id)
           from public.hr_geofence_enforcement_changes),
  'true:Office check-in starts:01,false:-:01,true:Second activation:01,false:End of test:01', '17. the history lists every change, who and why');
select is((select string_agg(action, ',' order by id) from public.attendance_audit_log where action like 'GEOFENCE_ENFORCEMENT%'),
  'GEOFENCE_ENFORCEMENT_ENABLED,GEOFENCE_ENFORCEMENT_DISABLED,GEOFENCE_ENFORCEMENT_ENABLED,GEOFENCE_ENFORCEMENT_DISABLED',
  '17. and the audit log has each one');
select is((select count(*)::int from public.attendance_audit_log
           where action like 'GEOFENCE_ENFORCEMENT%' and actor_id is distinct from 'f7000000-0000-4000-8000-000000000001'), 0,
  '17. with the super admin as the actor');
select is((select office_name || '|' || radius_m || '|' || accuracy_max_m from public.hr_geofence_enforcement_changes order by id limit 1),
  'Test office|100|50', '17. each entry keeps the office and limits in force');
select throws_ok($$ update public.hr_geofence_enforcement_changes set reason = 'edited' $$, '42501', null, '17. the history cannot be edited');
select throws_ok($$ delete from public.hr_geofence_enforcement_changes $$, '42501', null, '17. nor deleted');

select is((select md5(string_agg(s::text, ',' order by s.id)) from public.attendance_sessions s where s.work_date < (select today from t)),
          (select sessions from before_rows),
  '20. the existing attendance record is unchanged');
select is((select md5(string_agg(l::text, ',' order by l.id)) from public.hr_leave_applications l), (select leave from before_rows),
  '20. leave records are unchanged');

-- Employees can read the policy (to show the screen) but not the history.
set local role authenticated;
select pg_temp.as_user(3);
select is((select enforcement_enabled::text from public.hr_geofence_policy), 'false', 'employees see the current state');
select is((select count(*)::int from public.hr_geofence_enforcement_changes), 0, 'but not the history');

select * from finish();
rollback;
