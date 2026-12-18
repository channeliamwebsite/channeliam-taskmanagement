-- Rollback for 072 (geofence enforcement switch). Run inside ONE transaction,
-- as postgres, AFTER deploying an app that does not call
-- hr_set_geofence_enforcement (the phase 3 app, 538057a, is such an app).
--
-- Effect: enforcement is switched OFF (recorded in the audit log), 069's lock
-- comes back, the refusal messages and the 1-argument check-in return to 071.
-- Data loss: the enforcement history table and the who/when/why columns of
-- hr_geofence_policy (the audit log keeps every GEOFENCE_ENFORCEMENT_* entry).
-- Attendance sessions, location checks, offices and arrangements are untouched.

-- 0. The office-required constraint triggers go first: switching off below would
--    otherwise queue a deferred event, and ALTER TABLE refuses pending events.
drop trigger if exists geofence_office_required on public.hr_geofence_policy;
drop trigger if exists geofence_office_required on public.hr_office_locations;

-- 1. Off, through the same flag the guard trigger accepts.
do $$
begin
  if exists (select 1 from public.hr_geofence_policy where id and enforcement_enabled) then
    perform set_config('app.geofence_enforcement_change', 'audited', true);
    update public.hr_geofence_policy set enforcement_enabled = false, enforcement_changed_at = now(),
      enforcement_changed_by = null, enforcement_reason = 'Rollback of migration 072', updated_at = now()
    where id;
    perform set_config('app.geofence_enforcement_change', '', true);
    perform private.log_attendance(null, 'GEOFENCE_ENFORCEMENT_DISABLED', 'hr_geofence_policy', null, null,
      jsonb_build_object('reason', 'Rollback of migration 072'));
  end if;
end;
$$;

-- 2. Remove 072's objects.
drop function if exists public.hr_set_geofence_enforcement(boolean, text);
drop trigger if exists guard_geofence_policy on public.hr_geofence_policy;
drop function if exists private.guard_geofence_policy();
drop function if exists private.check_geofence_office_required();
drop table if exists public.hr_geofence_enforcement_changes;
drop function if exists private.protect_geofence_enforcement_changes();
alter table public.hr_geofence_policy
  drop column if exists enforcement_changed_at,
  drop column if exists enforcement_changed_by,
  drop column if exists enforcement_reason;
comment on column public.hr_geofence_policy.enforcement_enabled is null;

-- 3. 069's lock (the row is off, so it validates).
alter table public.hr_geofence_policy drop constraint if exists hr_geofence_policy_enforcement_disabled;
alter table public.hr_geofence_policy add constraint hr_geofence_policy_enforcement_disabled check (not enforcement_enabled);

-- 4. Functions as 069 / 071 left them.
create or replace function public.hr_set_office_location_active(p_id uuid, p_active boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if (select auth.uid()) is null or not private.is_super_admin() then
    raise exception 'Only a super admin can change the office location.' using errcode = '42501';
  end if;
  if p_active is null then
    raise exception 'Choose active or inactive.' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtext('public.hr_office_locations'));
  if not exists (select 1 from public.hr_office_locations where id = p_id) then
    raise exception 'Office location not found.' using errcode = 'P0002';
  end if;
  if p_active then
    update public.hr_office_locations set is_active = false where is_active and id <> p_id;
  end if;
  update public.hr_office_locations set is_active = p_active where id = p_id and is_active is distinct from p_active;
end;
$$;

create or replace function public.attendance_check_in_with_location(
  p_workspace_id   uuid,
  p_latitude       numeric,
  p_longitude      numeric,
  p_accuracy_m     numeric,
  p_location_error text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_date date;
  v_rule record;
  v_policy public.hr_geofence_policy;
  v_office public.hr_office_locations;
  v_enforce boolean;
  v_outcome text;
  v_status text;
  v_reason text;
  v_distance numeric;
  v_keep_coords boolean := false;
  v_accuracy numeric;
  v_check uuid;
  v_refused boolean;
  v_id uuid;
begin
  if v_uid is null or private.current_user_role() is null then
    raise exception 'Sign in with an active account to record attendance' using errcode = '42501';
  end if;
  if private.is_super_admin() then
    raise exception 'Super Admin oversees attendance and does not check in.' using errcode = '42501';
  end if;
  if p_workspace_id is null or not private.is_workspace_member(p_workspace_id) then
    raise exception 'You can only record attendance in a workspace you belong to' using errcode = '42501';
  end if;

  perform pg_advisory_xact_lock(hashtext('public.attendance_sessions:' || v_uid::text));

  -- Session rules first (as 033): these are not location attempts.
  if exists (select 1 from public.attendance_sessions where user_id = v_uid and check_out_at is null) then
    return jsonb_build_object('ok', false, 'code', 'ALREADY_CHECKED_IN', 'message', 'You are already checked in. Check out first.');
  end if;
  v_date := (now() at time zone private.workspace_timezone(p_workspace_id))::date;
  if exists (select 1 from public.attendance_sessions where user_id = v_uid and work_date = v_date) then
    return jsonb_build_object('ok', false, 'code', 'ALREADY_CHECKED_OUT',
      'message', 'You have already checked out today. Attendance allows one check-in per day.');
  end if;

  select * into v_rule from private.check_in_location_rule(v_uid, v_date);
  select * into v_policy from public.hr_geofence_policy where id;
  v_enforce := coalesce(v_policy.enforcement_enabled, false);

  if v_rule.bypass in ('REMOTE_ARRANGEMENT', 'HYBRID_REMOTE_DAY') then
    v_outcome := 'GEOFENCE_BYPASSED_REMOTE'; v_status := 'BYPASSED_REMOTE'; v_reason := v_rule.bypass;
  elsif v_rule.bypass in ('APPROVED_WFH', 'COMPANY_WFH') then
    v_outcome := 'GEOFENCE_BYPASSED_WFH'; v_status := 'BYPASSED_WFH'; v_reason := v_rule.bypass;
  elsif p_location_error is not null then
    v_outcome := 'LOCATION_PERMISSION_DENIED'; v_status := 'PERMISSION_DENIED';
    v_reason := case when upper(p_location_error) in ('PERMISSION_DENIED', 'POSITION_UNAVAILABLE', 'TIMEOUT', 'UNSUPPORTED')
                     then upper(p_location_error) else 'NO_LOCATION' end;
  elsif p_latitude is null or p_longitude is null then
    v_outcome := 'LOCATION_CHECK_FAILED'; v_status := 'FAILED'; v_reason := 'NO_LOCATION';
  elsif p_latitude not between -90 and 90 or p_longitude not between -180 and 180
        or p_accuracy_m is null or p_accuracy_m <= 0 or p_accuracy_m > 100000 then
    v_outcome := 'LOCATION_CHECK_FAILED'; v_status := 'FAILED'; v_reason := 'INVALID_LOCATION';
  elsif p_accuracy_m > coalesce(v_policy.gps_accuracy_max_m, 50) then
    v_outcome := 'GPS_ACCURACY_REJECTED'; v_status := 'ACCURACY_REJECTED'; v_reason := 'ACCURACY_TOO_LOW';
  else
    select * into v_office from public.hr_office_locations where is_active limit 1;
    if v_office.id is null then
      v_outcome := 'LOCATION_CHECK_FAILED'; v_status := 'FAILED'; v_reason := 'NO_OFFICE_CONFIGURED';
    else
      v_distance := round(private.geofence_distance_m(p_latitude::double precision, p_longitude::double precision,
                                                      v_office.latitude::double precision, v_office.longitude::double precision)::numeric, 2);
      if v_distance <= v_office.radius_m then
        v_outcome := 'LOCATION_CHECK_PASSED'; v_status := 'PASSED'; v_reason := 'INSIDE_RADIUS'; v_keep_coords := true;
      else
        v_outcome := 'LOCATION_CHECK_FAILED'; v_status := 'FAILED'; v_reason := 'OUTSIDE_RADIUS';
      end if;
    end if;
  end if;

  -- Accuracy is kept only for a real reading (never for a bypass or an invalid value).
  v_accuracy := case when v_reason in ('INSIDE_RADIUS', 'OUTSIDE_RADIUS', 'ACCURACY_TOO_LOW', 'NO_OFFICE_CONFIGURED') then round(p_accuracy_m, 2) end;

  v_refused := v_enforce and v_status not in ('PASSED', 'BYPASSED_REMOTE', 'BYPASSED_WFH');

  if not v_refused then
    begin
      insert into public.attendance_sessions
        (workspace_id, user_id, work_date, check_in_at, check_in_latitude, check_in_longitude, check_in_accuracy_m,
         check_in_distance_m, check_in_location_status, check_in_location_checked_at, check_in_office_location_id)
      values
        (p_workspace_id, v_uid, v_date, now(),
         case when v_keep_coords then round(p_latitude, 6) end, case when v_keep_coords then round(p_longitude, 6) end,
         v_accuracy,
         v_distance, v_status, now(), v_office.id)
      returning id into v_id;
    exception when unique_violation then
      v_id := null;
    end;
  end if;

  -- Written whatever happened above, so refused and failed attempts are kept.
  v_check := private.log_location_check(v_uid, p_workspace_id, v_outcome, v_rule.work_mode,
    case when v_keep_coords then p_latitude end, case when v_keep_coords then p_longitude end,
    v_accuracy, v_distance, v_office.id, v_office.radius_m, v_id);
  update public.attendance_location_checks set reason = v_reason, enforced = v_enforce where id = v_check;

  if v_refused then
    return jsonb_build_object('ok', false, 'code', 'LOCATION_REFUSED', 'location_status', v_status, 'reason', v_reason,
      'distance_m', v_distance, 'radius_m', v_office.radius_m, 'enforced', true,
      'message', 'Your location could not be confirmed for check-in.');
  end if;
  if v_id is null then
    return jsonb_build_object('ok', false, 'code', 'ALREADY_CHECKED_IN', 'message', 'You are already checked in. Check out first.');
  end if;

  perform private.log_attendance(p_workspace_id, 'CHECK_IN', 'attendance_session', v_id, v_uid,
    jsonb_build_object('location_status', v_status, 'reason', v_reason));
  return jsonb_build_object('ok', true, 'session_id', v_id, 'location_status', v_status, 'reason', v_reason,
    'distance_m', v_distance, 'radius_m', v_office.radius_m, 'enforced', v_enforce);
end;
$$;

create or replace function public.attendance_check_in(p_workspace_id uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_result jsonb;
begin
  v_result := public.attendance_check_in_with_location(p_workspace_id, null, null, null, null);
  if not (v_result ->> 'ok')::boolean then
    raise exception '%', v_result ->> 'message'
      using errcode = case when v_result ->> 'code' in ('ALREADY_CHECKED_IN', 'ALREADY_CHECKED_OUT') then '23505' else '42501' end;
  end if;
  return (v_result ->> 'session_id')::uuid;
end;
$$;

revoke all on function public.hr_set_office_location_active(uuid, boolean),
                       public.attendance_check_in_with_location(uuid, numeric, numeric, numeric, text),
                       public.attendance_check_in(uuid) from public, anon;
grant execute on function public.hr_set_office_location_active(uuid, boolean),
                          public.attendance_check_in_with_location(uuid, numeric, numeric, numeric, text),
                          public.attendance_check_in(uuid) to authenticated;

-- 5. 071's audit actions; existing GEOFENCE_ENFORCEMENT_* rows are kept (NOT VALID).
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
                    'COMPANY_WFH_CREATED', 'COMPANY_WFH_UPDATED', 'COMPANY_WFH_CANCELLED',
                    'HYBRID_SCHEDULE_SET')) not valid;
