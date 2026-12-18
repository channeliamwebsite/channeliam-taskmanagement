-- Rollback for 069 (geofencing phase 1). Run inside one transaction, after
-- deploying an app that does not use the 069 objects (phase 1 ships no app
-- code, so the current app is fine).
--
-- Data loss: drops the office location, work arrangements, location checks and
-- the GPS columns of attendance_sessions. In phase 1 nothing writes GPS data,
-- so those columns are empty; export hr_office_locations / hr_work_arrangements
-- first if a super admin has already filled them in. Attendance sessions,
-- breaks and their times are untouched.
--
-- Audit history is kept: the 052 action list is restored NOT VALID, so audit
-- rows already written with the 069 actions stay, while new rows are limited
-- to the 052 list again.

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from cron.job where jobname = 'attendance-location-retention') then
    perform cron.unschedule('attendance-location-retention');
  end if;
end $$;

drop function if exists public.hr_save_office_location(text, numeric, numeric, integer, uuid);
drop function if exists public.hr_set_office_location_active(uuid, boolean);
drop function if exists public.hr_set_work_arrangement(uuid, public.hr_work_mode, date);
drop function if exists private.purge_expired_attendance_locations(timestamptz);
drop function if exists private.log_location_check(uuid, uuid, text, public.hr_work_mode, numeric, numeric, numeric, numeric, uuid, integer, uuid);
drop function if exists private.geofence_distance_m(double precision, double precision, double precision, double precision);
drop function if exists private.work_mode_on(uuid, date);

drop table if exists public.attendance_location_checks;

alter table public.attendance_sessions drop constraint if exists attendance_sessions_location_check;
alter table public.attendance_sessions
  drop column if exists check_in_office_location_id,
  drop column if exists check_in_location_checked_at,
  drop column if exists check_in_location_status,
  drop column if exists check_in_distance_m,
  drop column if exists check_in_accuracy_m,
  drop column if exists check_in_longitude,
  drop column if exists check_in_latitude;

drop table if exists public.hr_work_arrangements;
drop function if exists private.audit_hr_work_arrangement();
drop type if exists public.hr_work_mode;

drop table if exists public.hr_office_locations;
drop function if exists private.audit_hr_office_location();

drop table if exists public.hr_geofence_policy;

alter table public.attendance_audit_log drop constraint if exists attendance_audit_log_action_check;
alter table public.attendance_audit_log add constraint attendance_audit_log_action_check
  check (action in ('CHECK_IN', 'CHECK_OUT', 'BREAK_START', 'BREAK_END', 'SETTINGS_UPDATED',
                    'LEAVE_APPLIED', 'LEAVE_APPROVED', 'LEAVE_REJECTED', 'LEAVE_CANCELLED', 'LEAVE_RECORDED',
                    'LEAVE_POLICY_UPDATED', 'LEAVE_ALLOWANCE_SET',
                    'HOLIDAY_CREATED', 'HOLIDAY_UPDATED', 'HOLIDAY_CANCELLED',
                    'HR_PROFILE_UPDATED', 'IDENTITY_UPDATED', 'PAN_REVEALED')) not valid;
