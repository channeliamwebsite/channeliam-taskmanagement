-- =============================================================================
-- 071_attendance_gps_check_in.sql   (new functions, one new table, two new
-- columns; check-out, breaks, leave, holidays, weekly offs and reports are
-- unchanged)
--
-- Geofencing, phase 3: GPS at check-in. ENFORCEMENT STAYS OFF: 069's
-- hr_geofence_policy_enforcement_disabled lock is untouched, so every location
-- outcome is RECORDED and nobody is refused for their location yet. Phase 4
-- drops the lock (and the 1-argument check-in below) to enforce.
--
--   * public.attendance_check_in_with_location(workspace, lat, lng, accuracy,
--     location_error): the server decides everything. The browser sends only
--     what the device reported (or why it could not); there is no "inside"
--     flag to trust. Rules, in order:
--       REMOTE arrangement               -> anywhere, no GPS (BYPASSED_REMOTE)
--       approved individual WFH (leave)  -> anywhere (BYPASSED_WFH)
--       company-wide WFH day (070)       -> anywhere (BYPASSED_WFH)
--       HYBRID on a scheduled remote day -> anywhere (BYPASSED_REMOTE)
--       otherwise (OFFICE, HYBRID office day, holidays and weekly offs too):
--         location needed, accuracy <= policy (50 m), within the active
--         office's radius (great-circle distance <= radius).
--     Pending, rejected or cancelled WFH never bypasses the geofence.
--   * Every attempt that reaches the location step is written to
--     attendance_location_checks with an outcome and a reason, BEFORE the
--     session insert and without RAISE afterwards, so a refused or failed
--     attempt is kept. Coordinates are stored only for a PASSED check (and on
--     its session); refused or failed attempts keep the reason, accuracy and
--     distance only. 069's 90-day purge still clears stored coordinates.
--   * Super Admins cannot check in (oversight only), in both check-in functions.
--   * public.attendance_check_in(uuid) (the app deployed before phase 3) now
--     goes through the same function with no location, keeping its old
--     messages and error codes.
--   * Hybrid weekday schedule: hr_hybrid_remote_days lists the weekdays a
--     HYBRID employee works remotely; every other weekday is an office day, so
--     an incomplete schedule never loosens the geofence. Super Admins set it
--     with hr_set_hybrid_remote_days (audited).
--
-- Browser GPS can be spoofed (developer tools, mock-location apps). The
-- location check raises the bar and leaves an audit trail; it does not prove
-- where a person is.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Audit actions (all of 070's, plus one)
-- -----------------------------------------------------------------------------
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
                    'HYBRID_SCHEDULE_SET'));

-- -----------------------------------------------------------------------------
-- Location checks: why, and whether the check was enforced
-- -----------------------------------------------------------------------------
alter table public.attendance_location_checks
  add column if not exists reason   text,
  add column if not exists enforced boolean not null default false;
alter table public.attendance_location_checks drop constraint if exists attendance_location_checks_reason_check;
alter table public.attendance_location_checks add constraint attendance_location_checks_reason_check check (
  reason is null or reason in (
    'INSIDE_RADIUS', 'OUTSIDE_RADIUS', 'NO_OFFICE_CONFIGURED', 'NO_LOCATION', 'INVALID_LOCATION',
    'PERMISSION_DENIED', 'POSITION_UNAVAILABLE', 'TIMEOUT', 'UNSUPPORTED',
    'ACCURACY_TOO_LOW', 'REMOTE_ARRANGEMENT', 'HYBRID_REMOTE_DAY', 'APPROVED_WFH', 'COMPANY_WFH'));
comment on column public.attendance_location_checks.reason is
  'Why the check had this outcome (071). Refused or failed attempts store no coordinates.';
comment on column public.attendance_location_checks.enforced is
  'True when the outcome could refuse the check-in (enforcement on). Always false in phase 3.';

-- -----------------------------------------------------------------------------
-- Hybrid weekday schedule
-- -----------------------------------------------------------------------------
create table if not exists public.hr_hybrid_remote_days (
  user_id     uuid not null references public.profiles (id) on delete cascade,
  weekday     smallint not null check (weekday between 0 and 6),
  created_by  uuid references public.profiles (id) on delete set null,
  created_at  timestamptz not null default now(),
  primary key (user_id, weekday)
);
comment on table public.hr_hybrid_remote_days is
  'Weekdays (0 = Sunday) on which a HYBRID employee works remotely. Other weekdays are office days. Written only by hr_set_hybrid_remote_days.';

alter table public.hr_hybrid_remote_days enable row level security;
drop policy if exists "hr_hybrid_remote_days: own and super admins read" on public.hr_hybrid_remote_days;
create policy "hr_hybrid_remote_days: own and super admins read"
  on public.hr_hybrid_remote_days for select to authenticated
  using (user_id = (select auth.uid()) or (select private.is_super_admin()));
drop policy if exists "hr_hybrid_remote_days: active accounts only" on public.hr_hybrid_remote_days;
create policy "hr_hybrid_remote_days: active accounts only"
  on public.hr_hybrid_remote_days as restrictive for all to authenticated
  using ((select private.current_user_role()) is not null)
  with check ((select private.current_user_role()) is not null);
revoke all on public.hr_hybrid_remote_days from public, anon, authenticated;
grant select on public.hr_hybrid_remote_days to authenticated;

-- Replaces an employee's remote weekdays (empty array: every weekday is an office day).
create or replace function public.hr_set_hybrid_remote_days(p_user_id uuid, p_weekdays smallint[])
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_before smallint[];
  v_after smallint[];
begin
  if (select auth.uid()) is null or not private.is_super_admin() then
    raise exception 'Only a super admin can change work arrangements.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.profiles where id = p_user_id) then
    raise exception 'Employee not found.' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.profiles where id = p_user_id and role = 'SUPER_ADMIN') then
    raise exception 'Super admins do not check in, so they have no work arrangement.' using errcode = '22023';
  end if;
  if exists (select 1 from unnest(coalesce(p_weekdays, '{}')) w where w is null or w not between 0 and 6) then
    raise exception 'Choose weekdays from Sunday to Saturday.' using errcode = '22023';
  end if;
  select coalesce(array_agg(distinct w order by w), '{}') into v_after from unnest(coalesce(p_weekdays, '{}')) w;

  perform pg_advisory_xact_lock(hashtext('public.hr_hybrid_remote_days:' || p_user_id::text));
  select coalesce(array_agg(weekday order by weekday), '{}') into v_before from public.hr_hybrid_remote_days where user_id = p_user_id;
  if v_before = v_after then
    return;
  end if;

  delete from public.hr_hybrid_remote_days where user_id = p_user_id;
  insert into public.hr_hybrid_remote_days (user_id, weekday, created_by)
  select p_user_id, w, (select auth.uid()) from unnest(v_after) w;

  perform private.log_attendance(null, 'HYBRID_SCHEDULE_SET', 'hr_hybrid_remote_days', null, p_user_id,
    jsonb_build_object('before', to_jsonb(v_before), 'after', to_jsonb(v_after)));
end;
$$;

-- -----------------------------------------------------------------------------
-- Which location rule applies to a person on a date
-- -----------------------------------------------------------------------------
-- Returns the work mode and, when the geofence does not apply, the reason
-- (REMOTE_ARRANGEMENT, APPROVED_WFH, COMPANY_WFH, HYBRID_REMOTE_DAY).
create or replace function private.check_in_location_rule(p_user_id uuid, p_date date, out work_mode public.hr_work_mode, out bypass text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  work_mode := private.work_mode_on(p_user_id, p_date);
  if work_mode = 'REMOTE' then
    bypass := 'REMOTE_ARRANGEMENT';
  elsif exists (select 1 from public.hr_leave_applications l
                where l.user_id = p_user_id and l.leave_type = 'WFH' and l.status = 'APPROVED'
                  and p_date between l.start_date and l.end_date) then
    bypass := 'APPROVED_WFH';
  elsif exists (select 1 from public.hr_company_wfh_days d where d.wfh_date = p_date and d.is_active) then
    bypass := 'COMPANY_WFH';
  elsif work_mode = 'HYBRID'
        and exists (select 1 from public.hr_hybrid_remote_days h
                    where h.user_id = p_user_id and h.weekday = extract(dow from p_date)::smallint) then
    bypass := 'HYBRID_REMOTE_DAY';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- What the check-in screen should ask for (the check-in decides again)
-- -----------------------------------------------------------------------------
create or replace function public.attendance_check_in_requirement(p_workspace_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_date date;
  v_rule record;
  v_policy public.hr_geofence_policy;
begin
  if v_uid is null or private.current_user_role() is null then
    raise exception 'Sign in with an active account to record attendance' using errcode = '42501';
  end if;
  if private.is_super_admin() then
    return jsonb_build_object('can_check_in', false, 'reason', 'SUPER_ADMIN');
  end if;
  if p_workspace_id is null or not private.is_workspace_member(p_workspace_id) then
    raise exception 'You can only record attendance in a workspace you belong to' using errcode = '42501';
  end if;
  v_date := (now() at time zone private.workspace_timezone(p_workspace_id))::date;
  select * into v_rule from private.check_in_location_rule(v_uid, v_date);
  select * into v_policy from public.hr_geofence_policy where id;
  return jsonb_build_object(
    'can_check_in', true,
    'work_date', v_date,
    'work_mode', v_rule.work_mode,
    'location_required', v_rule.bypass is null,
    'bypass', v_rule.bypass,
    'enforced', coalesce(v_policy.enforcement_enabled, false),
    'accuracy_max_m', coalesce(v_policy.gps_accuracy_max_m, 50),
    'office_configured', exists (select 1 from public.hr_office_locations where is_active));
end;
$$;

-- -----------------------------------------------------------------------------
-- Check-in with location
-- -----------------------------------------------------------------------------
-- Returns jsonb: { ok, code, message, session_id, location_status, reason,
-- distance_m, radius_m, enforced }. Expected refusals are RETURNED (not
-- raised) so the location log written before them is kept.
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

-- -----------------------------------------------------------------------------
-- The 1-argument check-in (app before phase 3): same function, no location
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.check_in_location_rule(uuid, date) from public, anon, authenticated;
revoke all on function public.attendance_check_in_with_location(uuid, numeric, numeric, numeric, text),
                       public.attendance_check_in_requirement(uuid),
                       public.hr_set_hybrid_remote_days(uuid, smallint[]),
                       public.attendance_check_in(uuid) from public, anon;
grant execute on function public.attendance_check_in_with_location(uuid, numeric, numeric, numeric, text),
                          public.attendance_check_in_requirement(uuid),
                          public.hr_set_hybrid_remote_days(uuid, smallint[]),
                          public.attendance_check_in(uuid) to authenticated;
