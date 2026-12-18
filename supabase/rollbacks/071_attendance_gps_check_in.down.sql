-- Rollback for 071 (GPS at check-in, recorded only). Run inside one
-- transaction, after deploying an app that calls only attendance_check_in(uuid).
--
-- Data loss: hybrid remote weekdays and the reason/enforced columns of
-- attendance_location_checks (outcomes, distances and sessions stay).
-- Audit history is kept: 070's action list is restored NOT VALID.

drop function if exists public.attendance_check_in_with_location(uuid, numeric, numeric, numeric, text);
drop function if exists public.attendance_check_in_requirement(uuid);
drop function if exists public.hr_set_hybrid_remote_days(uuid, smallint[]);
drop function if exists private.check_in_location_rule(uuid, date);
drop table if exists public.hr_hybrid_remote_days;
alter table public.attendance_location_checks drop constraint if exists attendance_location_checks_reason_check;
alter table public.attendance_location_checks drop column if exists reason, drop column if exists enforced;

-- The 1-argument check-in exactly as 033 left it.
create or replace function public.attendance_check_in(p_workspace_id uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_date date;
  v_id uuid;
begin
  if v_uid is null or private.current_user_role() is null then
    raise exception 'Sign in with an active account to record attendance' using errcode = '42501';
  end if;
  if p_workspace_id is null or not private.is_workspace_member(p_workspace_id) then
    raise exception 'You can only record attendance in a workspace you belong to' using errcode = '42501';
  end if;

  perform pg_advisory_xact_lock(hashtext('public.attendance_sessions:' || v_uid::text));

  if exists (select 1 from public.attendance_sessions where user_id = v_uid and check_out_at is null) then
    raise exception 'You are already checked in. Check out first.' using errcode = '23505';
  end if;
  v_date := (now() at time zone private.workspace_timezone(p_workspace_id))::date;
  if exists (select 1 from public.attendance_sessions where user_id = v_uid and work_date = v_date) then
    raise exception 'You have already checked out today. Attendance allows one check-in per day.' using errcode = '23505';
  end if;

  insert into public.attendance_sessions (workspace_id, user_id, work_date, check_in_at)
  values (p_workspace_id, v_uid, v_date, now())
  returning id into v_id;

  perform private.log_attendance(p_workspace_id, 'CHECK_IN', 'attendance_session', v_id, v_uid);
  return v_id;
end;
$$;
revoke all on function public.attendance_check_in(uuid) from public, anon;
grant execute on function public.attendance_check_in(uuid) to authenticated;

alter table public.attendance_audit_log drop constraint if exists attendance_audit_log_action_check;
alter table public.attendance_audit_log add constraint attendance_audit_log_action_check
  check (action in ('CHECK_IN', 'CHECK_OUT', 'BREAK_START', 'BREAK_END', 'SETTINGS_UPDATED',
                    'LEAVE_APPLIED', 'LEAVE_APPROVED', 'LEAVE_REJECTED', 'LEAVE_CANCELLED', 'LEAVE_RECORDED',
                    'LEAVE_POLICY_UPDATED', 'LEAVE_ALLOWANCE_SET',
                    'HOLIDAY_CREATED', 'HOLIDAY_UPDATED', 'HOLIDAY_CANCELLED',
                    'HR_PROFILE_UPDATED', 'IDENTITY_UPDATED', 'PAN_REVEALED',
                    'LOCATION_CHECK_PASSED', 'LOCATION_CHECK_FAILED', 'LOCATION_PERMISSION_DENIED',
                    'GPS_ACCURACY_REJECTED', 'GEOFENCE_BYPASSED_WFH', 'GEOFENCE_BYPASSED_REMOTE',
                    'OFFICE_LOCATION_UPDATED', 'WORK_ARRANGEMENT_SET',
                    'COMPANY_WFH_CREATED', 'COMPANY_WFH_UPDATED', 'COMPANY_WFH_CANCELLED')) not valid;
