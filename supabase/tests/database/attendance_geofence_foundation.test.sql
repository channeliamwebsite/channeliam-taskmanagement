-- Geofencing phase 1: office location, work arrangements, GPS metadata,
-- location-check logging and retention (069). Nothing is enforced yet.
-- Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- ---------------------------------------------------------------------------
-- Fixtures (as postgres). sa (super admin), iv and iv2 (individuals).
-- ---------------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('d9000000-0000-4000-8000-000000000001', 'sa@geo.test', '{"full_name":"SA"}'),
  ('d9000000-0000-4000-8000-000000000003', 'iv@geo.test', '{"full_name":"IV"}'),
  ('d9000000-0000-4000-8000-000000000004', 'iv2@geo.test', '{"full_name":"IV2"}');
update public.profiles set role = 'SUPER_ADMIN' where id = 'd9000000-0000-4000-8000-000000000001';
insert into public.workspaces (id, name, created_by, timezone) values
  ('d9100000-0000-4000-8000-000000000001', 'GEO', 'd9000000-0000-4000-8000-000000000001', 'Asia/Kolkata');
insert into public.workspace_members (workspace_id, user_id) values
  ('d9100000-0000-4000-8000-000000000001', 'd9000000-0000-4000-8000-000000000001'),
  ('d9100000-0000-4000-8000-000000000001', 'd9000000-0000-4000-8000-000000000003'),
  ('d9100000-0000-4000-8000-000000000001', 'd9000000-0000-4000-8000-000000000004')
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Policy: 50 m accuracy, 90 days, enforcement locked off
-- ---------------------------------------------------------------------------
select is((select format('%s|%s|%s', enforcement_enabled::text, gps_accuracy_max_m, location_retention_days) from public.hr_geofence_policy),
  'false|50|90', 'policy defaults: enforcement off, 50 m accuracy, 90-day retention');
select throws_ok($$ update public.hr_geofence_policy set enforcement_enabled = true $$, '42501', null,
  'enforcement cannot be switched directly, even by the database owner (072: only hr_set_geofence_enforcement)');

-- Audit list keeps earlier actions and accepts the new ones.
select lives_ok($$ select private.log_attendance(null, 'LEAVE_RECORDED', 'test', null, null) $$, 'LEAVE_RECORDED is still a valid audit action');
select lives_ok($$ select private.log_attendance(null, 'GEOFENCE_BYPASSED_REMOTE', 'test', null, null) $$, 'new location audit actions are valid');

-- Distance helper: 0.001 deg of latitude is about 111 m.
select ok(abs(private.geofence_distance_m(12.971599, 77.594566, 12.972599, 77.594566) - 111.2) < 0.5, 'haversine distance is about 111 m per 0.001 deg latitude');
select is(private.geofence_distance_m(12.97, 77.59, 12.97, 77.59), 0::double precision, 'same point is 0 m');

-- ---------------------------------------------------------------------------
-- Employees: read own arrangement only, cannot write anything
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"d9000000-0000-4000-8000-000000000003","role":"authenticated"}';
select is((select count(*)::int from public.hr_geofence_policy), 1, 'employees can read the geofence policy');
select throws_ok($$ select public.hr_save_office_location('Office', 12.97, 77.59) $$, '42501', null, 'an employee cannot set the office');
select throws_ok($$ select public.hr_set_work_arrangement('d9000000-0000-4000-8000-000000000003', 'REMOTE') $$, '42501', null,
  'an employee cannot change their own arrangement');
select throws_ok($$ insert into public.hr_work_arrangements (user_id, work_mode, effective_from) values ('d9000000-0000-4000-8000-000000000003', 'REMOTE', current_date) $$,
  '42501', null, 'nor insert it directly');
select throws_ok($$ insert into public.hr_office_locations (name, latitude, longitude) values ('X', 1, 1) $$, '42501', null, 'nor insert an office directly');
select throws_ok($$ update public.hr_geofence_policy set gps_accuracy_max_m = 500 $$, '42501', null, 'nor change the policy');
select throws_ok($$ update public.attendance_sessions set check_in_location_status = 'PASSED', check_in_location_checked_at = now() $$, '42501', null,
  'nor write GPS metadata on attendance');
select throws_ok($$ select private.log_location_check('d9000000-0000-4000-8000-000000000003', null, 'LOCATION_CHECK_PASSED') $$, '42501', null,
  'nor call the location-check logger');
select throws_ok($$ select private.purge_expired_attendance_locations() $$, '42501', null, 'nor run the retention purge');

-- Existing check-in is unchanged: one argument, no GPS needed.
select lives_ok($$ select public.attendance_check_in_with_location('d9100000-0000-4000-8000-000000000001', null, null, null, null) $$, 'the existing check-in still works without GPS');
select ok((select check_in_latitude is null and check_in_longitude is null from public.attendance_sessions), 'and stores no coordinates (since 071 the outcome is recorded: no location)');

-- ---------------------------------------------------------------------------
-- Super admin: office and arrangements
-- ---------------------------------------------------------------------------
set local request.jwt.claims to '{"sub":"d9000000-0000-4000-8000-000000000001","role":"authenticated"}';
select throws_ok($$ select public.hr_save_office_location('Office', 95, 77.59) $$, '22023', null, 'latitude must be valid');
select throws_ok($$ select public.hr_save_office_location('Office', 12.97, 77.59, 10) $$, '22023', null, 'radius must be 25 to 1000 m');
select lives_ok($$ select public.hr_save_office_location('Head office', 12.971599, 77.594566) $$, 'super admin sets the office');
select is((select radius_m from public.hr_office_locations where is_active), 100, 'the default radius is 100 m');
select lives_ok($$ select public.hr_save_office_location('New office', 12.98, 77.60, 120) $$, 'a new office replaces the active one');
select is((select count(*)::int from public.hr_office_locations), 2, 'the old office is kept');
select is((select name from public.hr_office_locations where is_active), 'New office', 'only the new office is active');
select lives_ok($$ select public.hr_set_office_location_active((select id from public.hr_office_locations where name = 'Head office'), true) $$,
  'reactivating the old office');
select is((select count(*)::int from public.hr_office_locations where is_active), 1, 'still leaves exactly one active office');
select ok((select updated_by = 'd9000000-0000-4000-8000-000000000001' from public.hr_office_locations where is_active), 'office changes record who made them');
select ok(exists (select 1 from public.attendance_audit_log where action = 'OFFICE_LOCATION_UPDATED'), 'office changes are audited');

select lives_ok($$ select public.hr_set_work_arrangement('d9000000-0000-4000-8000-000000000004', 'HYBRID', current_date + 1) $$,
  'super admin sets a future arrangement');
select lives_ok($$ select public.hr_set_work_arrangement('d9000000-0000-4000-8000-000000000004', 'REMOTE', current_date + 1) $$,
  'setting the same date again updates it');
select is((select count(*)::int from public.hr_work_arrangements where user_id = 'd9000000-0000-4000-8000-000000000004'), 1, 'one row per date');
select ok(exists (select 1 from public.attendance_audit_log where action = 'WORK_ARRANGEMENT_SET'
                  and target_user_id = 'd9000000-0000-4000-8000-000000000004'), 'arrangement changes are audited');
select throws_ok($$ select public.hr_set_work_arrangement('d9000000-0000-4000-8000-000000000001', 'OFFICE') $$, '22023', null,
  'super admins get no arrangement (they do not check in)');

-- iv2 reads their own arrangement, not other people's.
set local request.jwt.claims to '{"sub":"d9000000-0000-4000-8000-000000000004","role":"authenticated"}';
select is((select count(*)::int from public.hr_work_arrangements), 1, 'an employee reads only their own arrangement');
select is((select count(*)::int from public.hr_office_locations), 0, 'employees cannot read the office location');
reset role;

select is(private.work_mode_on('d9000000-0000-4000-8000-000000000004', current_date)::text, 'OFFICE',
  'without an arrangement in force, an employee counts as OFFICE');
select is(private.work_mode_on('d9000000-0000-4000-8000-000000000004', current_date + 1)::text, 'REMOTE', 'the arrangement applies from its date');

-- ---------------------------------------------------------------------------
-- Location checks persist even when the check-in fails
-- ---------------------------------------------------------------------------
create function pg_temp.refused_check_in() returns text language plpgsql as $$
begin
  -- What the later check-in RPC must do on a refusal: log, then RETURN.
  perform private.log_location_check('d9000000-0000-4000-8000-000000000004', 'd9100000-0000-4000-8000-000000000001',
    'LOCATION_CHECK_FAILED', 'OFFICE', 12.990000, 77.620000, 12.5, 3400, null, 100);
  return 'refused';
end $$;
select is(pg_temp.refused_check_in(), 'refused', 'a refused check-in returns its refusal');
select is((select count(*)::int from public.attendance_location_checks where outcome = 'LOCATION_CHECK_FAILED' and user_id = 'd9000000-0000-4000-8000-000000000004'), 1, 'the refused attempt is stored');
select ok((select details ? 'distance_m' and not (details ? 'latitude') from public.attendance_audit_log where action = 'LOCATION_CHECK_FAILED' and target_user_id = 'd9000000-0000-4000-8000-000000000004'),
  'its audit entry has the distance but no coordinates');
select throws_ok($$ select private.log_location_check('d9000000-0000-4000-8000-000000000004', null, 'CHECK_IN') $$, '23514', null,
  'only location outcomes can be logged as checks');
select throws_ok($$ update public.attendance_sessions set check_in_latitude = 12.97 $$, '23514', null,
  'latitude without longitude is refused');

-- Retention: coordinates older than 90 days are cleared, outcome kept.
update public.attendance_location_checks set created_at = now() - interval '91 days';
select is(private.purge_expired_attendance_locations(), 1, 'the purge clears expired coordinates');
select ok((select latitude is null and accuracy_m is null and distance_m is not null and outcome = 'LOCATION_CHECK_FAILED'
           from public.attendance_location_checks where user_id = 'd9000000-0000-4000-8000-000000000004'), 'coordinates are gone, outcome and distance stay');

select * from finish();
rollback;
