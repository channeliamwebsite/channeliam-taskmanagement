-- Rollback for 070 (company-wide WFH dates). Run inside one transaction, after
-- deploying an app that does not use hr_company_wfh_days.
--
-- Data loss: drops the company WFH dates (export hr_company_wfh_days first if
-- any were added). Attendance, leave and holidays are untouched.
--
-- Audit history is kept: 069's action list is restored NOT VALID, so rows
-- already written with COMPANY_WFH_* stay; new rows use 069's list again.

drop function if exists public.hr_save_company_wfh_day(text, date, text, uuid);
drop function if exists public.hr_cancel_company_wfh_day(uuid);
drop table if exists public.hr_company_wfh_days;
drop function if exists private.audit_hr_company_wfh_day();

alter table public.attendance_audit_log drop constraint if exists attendance_audit_log_action_check;
alter table public.attendance_audit_log add constraint attendance_audit_log_action_check
  check (action in ('CHECK_IN', 'CHECK_OUT', 'BREAK_START', 'BREAK_END', 'SETTINGS_UPDATED',
                    'LEAVE_APPLIED', 'LEAVE_APPROVED', 'LEAVE_REJECTED', 'LEAVE_CANCELLED', 'LEAVE_RECORDED',
                    'LEAVE_POLICY_UPDATED', 'LEAVE_ALLOWANCE_SET',
                    'HOLIDAY_CREATED', 'HOLIDAY_UPDATED', 'HOLIDAY_CANCELLED',
                    'HR_PROFILE_UPDATED', 'IDENTITY_UPDATED', 'PAN_REVEALED',
                    'LOCATION_CHECK_PASSED', 'LOCATION_CHECK_FAILED', 'LOCATION_PERMISSION_DENIED',
                    'GPS_ACCURACY_REJECTED', 'GEOFENCE_BYPASSED_WFH', 'GEOFENCE_BYPASSED_REMOTE',
                    'OFFICE_LOCATION_UPDATED', 'WORK_ARRANGEMENT_SET')) not valid;
