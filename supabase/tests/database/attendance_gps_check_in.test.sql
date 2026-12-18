-- GPS at check-in, recorded only (071). Enforcement stays off.
-- Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- ---------------------------------------------------------------------------
-- Fixtures (as postgres). One person per scenario: one check-in per day.
-- ---------------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data)
select ('e7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'u' || n || '@gps.test', jsonb_build_object('full_name', 'U' || n)
from generate_series(1, 13) n;
update public.profiles set role = 'SUPER_ADMIN' where id = 'e7000000-0000-4000-8000-000000000001';
insert into public.workspaces (id, name, created_by, timezone) values
  ('e8000000-0000-4000-8000-000000000001', 'GPS', 'e7000000-0000-4000-8000-000000000001', 'Asia/Kolkata');
insert into public.workspace_members (workspace_id, user_id)
select 'e8000000-0000-4000-8000-000000000001', id from public.profiles where email like '%@gps.test'
on conflict do nothing;
insert into public.hr_office_locations (name, latitude, longitude, radius_m) values ('GPS office', 12.971599, 77.594566, 100);

create temporary table t as select (now() at time zone 'Asia/Kolkata')::date as today;
grant select on t to authenticated;

-- Approved WFH today for 07, pending WFH today for 08.
insert into public.hr_leave_applications (user_id, leave_type, start_date, end_date, working_days, reason, status, decided_at)
select 'e7000000-0000-4000-8000-000000000007', 'WFH', today, today, 1, 'Approved WFH', 'APPROVED', now() from t;
insert into public.hr_leave_applications (user_id, leave_type, start_date, end_date, working_days, reason)
select 'e7000000-0000-4000-8000-000000000008', 'WFH', today, today, 1, 'Pending WFH' from t;

create function pg_temp.as_user(n int) returns text language sql as $f$
  select set_config('request.jwt.claims',
    json_build_object('sub', 'e7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'), 'role', 'authenticated')::text, true)
$f$;
grant execute on function pg_temp.as_user(int) to authenticated;
create function pg_temp.check_in(lat numeric, lng numeric, acc numeric, err text) returns jsonb language sql as $f$
  select public.attendance_check_in_with_location('e8000000-0000-4000-8000-000000000001', lat, lng, acc, err)
$f$;
grant execute on function pg_temp.check_in(numeric, numeric, numeric, text) to authenticated;

-- ---------------------------------------------------------------------------
-- Super admin: arrangements and hybrid schedules; cannot check in
-- ---------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user(1);
select lives_ok($$ select public.hr_set_work_arrangement('e7000000-0000-4000-8000-000000000004', 'REMOTE', (select today from t)) $$, 'SA: 04 is REMOTE');
select lives_ok($$ select public.hr_set_work_arrangement('e7000000-0000-4000-8000-000000000005', 'HYBRID', (select today from t)) $$, 'SA: 05 is HYBRID');
select lives_ok($$ select public.hr_set_work_arrangement('e7000000-0000-4000-8000-000000000006', 'HYBRID', (select today from t)) $$, 'SA: 06 is HYBRID');
select lives_ok($$ select public.hr_set_hybrid_remote_days('e7000000-0000-4000-8000-000000000005', array[((extract(dow from (select today from t))::int + 1) % 7)]::smallint[]) $$,
  'SA: 05 works remotely tomorrow''s weekday only');
select lives_ok($$ select public.hr_set_hybrid_remote_days('e7000000-0000-4000-8000-000000000006', array[extract(dow from (select today from t))]::smallint[]) $$,
  'SA: 06 works remotely on today''s weekday');
select throws_ok($$ select public.hr_set_hybrid_remote_days('e7000000-0000-4000-8000-000000000006', array[7]::smallint[]) $$, '22023', null, 'weekdays are 0-6');
select throws_ok($$ select public.hr_set_hybrid_remote_days('e7000000-0000-4000-8000-000000000001', '{}'::smallint[]) $$, '22023', null, 'not for a super admin');
select throws_ok($$ select pg_temp.check_in(12.971599, 77.594566, 10, null) $$, '42501', null, '10. super admin cannot check in with location');
select throws_ok($$ select public.attendance_check_in('e8000000-0000-4000-8000-000000000001') $$, '42501', null, '10. nor through the old check-in');
select is(public.attendance_check_in_requirement('e8000000-0000-4000-8000-000000000001') ->> 'can_check_in', 'false', 'the screen is told SA cannot check in');

-- Employees cannot change schedules or the policy.
select pg_temp.as_user(5);
select throws_ok($$ select public.hr_set_hybrid_remote_days('e7000000-0000-4000-8000-000000000005', array[1,2,3]::smallint[]) $$, '42501', null, 'an employee cannot set their own remote days');
select throws_ok($$ insert into public.hr_hybrid_remote_days (user_id, weekday) values ('e7000000-0000-4000-8000-000000000005', 3) $$, '42501', null, 'nor directly');

-- ---------------------------------------------------------------------------
-- Scenarios (enforcement off: every check-in succeeds, the outcome is recorded)
-- ---------------------------------------------------------------------------
select pg_temp.as_user(2);
select is(public.attendance_check_in_requirement('e8000000-0000-4000-8000-000000000001') ->> 'location_required', 'true', 'OFFICE needs a location');
select is((select format('%s|%s|%s|%s', r ->> 'ok', r ->> 'location_status', r ->> 'reason', (r ->> 'distance_m')::numeric between 40 and 50)
           from (select pg_temp.check_in(12.972000, 77.594566, 20, null) as r) x),
  'true|PASSED|INSIDE_RADIUS|true', '1. OFFICE inside the radius (about 45 m) passes');
select is((select format('%s|%s|%s', check_in_location_status, check_in_latitude is not null, check_in_accuracy_m) from public.attendance_sessions
           where user_id = 'e7000000-0000-4000-8000-000000000002'), 'PASSED|true|20.00', '   and the session keeps the coordinates');

select pg_temp.as_user(3);
select is(pg_temp.check_in(12.981599, 77.594566, 15, null) ->> 'reason', 'OUTSIDE_RADIUS', '2. OFFICE outside the radius fails (recorded)');
select is((select format('%s|%s|%s', check_in_location_status, check_in_latitude is null, check_in_distance_m > 1000) from public.attendance_sessions
           where user_id = 'e7000000-0000-4000-8000-000000000003'), 'FAILED|true|true', '   checked in anyway (not enforced), without coordinates');

select pg_temp.as_user(4);
select is(public.attendance_check_in_requirement('e8000000-0000-4000-8000-000000000001') ->> 'location_required', 'false', '3. REMOTE needs no location');
select is(pg_temp.check_in(null, null, null, null) ->> 'reason', 'REMOTE_ARRANGEMENT', '3. REMOTE checks in from anywhere');

select pg_temp.as_user(5);
select is(pg_temp.check_in(12.981599, 77.594566, 15, null) ->> 'reason', 'OUTSIDE_RADIUS', '4. HYBRID on an office day is geofenced');
select pg_temp.as_user(6);
select is(pg_temp.check_in(null, null, null, null) ->> 'location_status', 'BYPASSED_REMOTE', '4. HYBRID on a remote day checks in anywhere');

select pg_temp.as_user(7);
select is(pg_temp.check_in(null, null, null, null) ->> 'reason', 'APPROVED_WFH', '5. approved individual WFH checks in anywhere');
select pg_temp.as_user(8);
select is(pg_temp.check_in(null, null, null, null) ->> 'reason', 'NO_LOCATION', '5. pending WFH does not bypass the geofence');

select pg_temp.as_user(9);
select is(pg_temp.check_in(null, null, null, 'permission_denied') - 'session_id',
  '{"ok": true, "reason": "PERMISSION_DENIED", "enforced": false, "location_status": "PERMISSION_DENIED"}'::jsonb, '8. permission denied is recorded');

select pg_temp.as_user(10);
select is(pg_temp.check_in(12.971599, 77.594566, 120, null) ->> 'reason', 'ACCURACY_TOO_LOW', '9. accuracy worse than 50 m is rejected (recorded)');
select is((select format('%s|%s', check_in_location_status, check_in_latitude is null) from public.attendance_sessions
           where user_id = 'e7000000-0000-4000-8000-000000000010'), 'ACCURACY_REJECTED|true', '   no coordinates kept');

select pg_temp.as_user(12);
select lives_ok($$ select public.attendance_check_in('e8000000-0000-4000-8000-000000000001') $$, 'the old 1-argument check-in still works');
select throws_ok($$ select public.attendance_check_in('e8000000-0000-4000-8000-000000000001') $$, '23505', null, '   with its old error on a second try');
select is(pg_temp.check_in(12.971599, 77.594566, 10, null) ->> 'code', 'ALREADY_CHECKED_IN', 'a second check-in is returned, not raised');

-- 6. Company-wide WFH today (added as postgres: the RPC refuses weekly offs).
reset role;
insert into public.hr_company_wfh_days (name, wfh_date) select 'GPS company WFH', today from t;
set local role authenticated;
select pg_temp.as_user(11);
select is(pg_temp.check_in(null, null, null, null) ->> 'reason', 'COMPANY_WFH', '6. company-wide WFH checks in anywhere');

-- 12. Check-out and breaks are unchanged.
select pg_temp.as_user(2);
select lives_ok($$ select public.attendance_start_break() $$, '12. break starts');
select lives_ok($$ select public.attendance_end_break() $$, '12. break ends');
select lives_ok($$ select public.attendance_check_out() $$, '12. check-out works');

-- Employees see their own checks only.
select is((select count(*)::int from public.attendance_location_checks), 1, 'an employee sees only their own location checks');
select throws_ok($$ update public.attendance_location_checks set reason = 'INSIDE_RADIUS' $$, '42501', null, 'and cannot change them');

-- ---------------------------------------------------------------------------
-- 11. Audit and storage (as postgres)
-- ---------------------------------------------------------------------------
reset role;
select is((select string_agg(format('%s:%s:%s', right(user_id::text, 2), outcome, reason), ',' order by user_id)
           from public.attendance_location_checks where user_id::text like 'e7000000%'),
  '02:LOCATION_CHECK_PASSED:INSIDE_RADIUS,03:LOCATION_CHECK_FAILED:OUTSIDE_RADIUS,04:GEOFENCE_BYPASSED_REMOTE:REMOTE_ARRANGEMENT,'
  || '05:LOCATION_CHECK_FAILED:OUTSIDE_RADIUS,06:GEOFENCE_BYPASSED_REMOTE:HYBRID_REMOTE_DAY,07:GEOFENCE_BYPASSED_WFH:APPROVED_WFH,'
  || '08:LOCATION_CHECK_FAILED:NO_LOCATION,09:LOCATION_PERMISSION_DENIED:PERMISSION_DENIED,10:GPS_ACCURACY_REJECTED:ACCURACY_TOO_LOW,'
  || '11:GEOFENCE_BYPASSED_WFH:COMPANY_WFH,12:LOCATION_CHECK_FAILED:NO_LOCATION',
  '11. every attempt is logged with its outcome and reason');
select is((select count(*)::int from public.attendance_location_checks where user_id::text like 'e7000000%' and latitude is not null), 1,
  '11. only the passed check stores coordinates');
select is((select count(*)::int from public.attendance_location_checks where user_id::text like 'e7000000%' and (enforced or session_id is null)), 0,
  '   nothing enforced, every check linked to its session');
select is((select count(*)::int from public.attendance_audit_log a join public.attendance_location_checks c on c.id = a.record_id
           where c.user_id::text like 'e7000000%' and a.details ? 'latitude'), 0, '   the audit log never holds coordinates');
select is((select count(*)::int from public.attendance_audit_log where action = 'HYBRID_SCHEDULE_SET'), 2, 'hybrid schedule changes are audited');
select is((select enforcement_enabled::text from public.hr_geofence_policy), 'false', 'enforcement is still off');
select throws_ok($$ update public.hr_geofence_policy set enforcement_enabled = true $$, '23514', null, 'and still locked');

-- 7. Holidays and weekly offs: no special location rule; the existing day classification is untouched.
select is((select count(*)::int from pg_proc where proname in ('hr_working_days', 'hr_cl_credits', 'hr_leave_balance')), 3,
  '7. leave and working-day functions are still there');

-- Anonymous: nothing.
set local role anon;
select throws_ok($$ select public.attendance_check_in_with_location('e8000000-0000-4000-8000-000000000001', 1, 1, 1, null) $$, '42501', null, 'anon cannot check in');

select * from finish();
rollback;
