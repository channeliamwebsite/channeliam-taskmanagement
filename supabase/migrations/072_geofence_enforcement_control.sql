-- =============================================================================
-- 072_geofence_enforcement_control.sql
--
-- Geofencing, phase 4: a Super Admin switch for enforcement. APPLYING THIS
-- MIGRATION DOES NOT TURN ENFORCEMENT ON: the policy row stays
-- enforcement_enabled = false, and only public.hr_set_geofence_enforcement can
-- change it afterwards.
--
--   * 069's lock (hr_geofence_policy_enforcement_disabled, "not
--     enforcement_enabled") is replaced, in this same transaction, by:
--       - guard_geofence_policy: a trigger that refuses any change to the
--         enforcement columns, and any delete of the policy row, unless it
--         comes from hr_set_geofence_enforcement (transaction-local flag set
--         only inside that function). authenticated/anon have no write
--         privilege on the table at all; the trigger also stops service_role
--         and ad-hoc SQL from switching enforcement without an audit record.
--       - geofence_office_required: deferred constraint triggers on the
--         policy and on hr_office_locations: at commit, enforcement on
--         requires an active office.
--   * public.hr_set_geofence_enforcement(enabled, reason): Super Admins only.
--     ON needs an active office (radius 25-1000 m) and a reason (5-500
--     characters). OFF is always allowed (emergency disable, no deployment)
--     and keeps every attendance record and location check. Each change is
--     stored in hr_geofence_enforcement_changes (append-only, with the office
--     and limits in force) and in the attendance audit log.
--   * hr_set_office_location_active refuses to deactivate the last active
--     office while enforcement is on (clear message; the deferred trigger is
--     the backstop for every other path).
--   * attendance_check_in_with_location: same rules and outcomes as 071; a
--     refusal now says why (outside by N m, accuracy, permission, no
--     location, no office) and returns the accuracy figures for the screen.
--     Refused attempts still create no session and store no coordinates.
--   * The 1-argument attendance_check_in(uuid) is dropped: since phase 3 the
--     app calls only attendance_check_in_with_location (nothing else in the
--     repository or the database calls it; the release runner re-checks).
--
-- Unchanged: check-out, breaks, leave, holidays, weekly offs (Sunday off,
-- Saturday working), work arrangements, hybrid days, company WFH, the 50 m
-- accuracy limit, the 90-day coordinate retention and its daily job.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Audit actions (all of 071's, plus two)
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
                    'HYBRID_SCHEDULE_SET',
                    'GEOFENCE_ENFORCEMENT_ENABLED', 'GEOFENCE_ENFORCEMENT_DISABLED'));

-- -----------------------------------------------------------------------------
-- Policy: who changed enforcement, when and why (current state)
-- -----------------------------------------------------------------------------
alter table public.hr_geofence_policy
  add column if not exists enforcement_changed_at timestamptz,
  add column if not exists enforcement_changed_by uuid references public.profiles (id) on delete set null,
  add column if not exists enforcement_reason     text check (enforcement_reason is null or char_length(enforcement_reason) between 1 and 500);

comment on column public.hr_geofence_policy.enforcement_enabled is
  'Geofence enforcement. Changed only through hr_set_geofence_enforcement (072); a trigger refuses other writes.';

-- -----------------------------------------------------------------------------
-- History of enforcement changes (append-only)
-- -----------------------------------------------------------------------------
create table if not exists public.hr_geofence_enforcement_changes (
  id                  bigint generated always as identity primary key,
  enabled             boolean not null,
  reason              text check (reason is null or char_length(reason) between 1 and 500),
  changed_by          uuid references public.profiles (id) on delete set null,
  changed_at          timestamptz not null default now(),
  office_location_id  uuid references public.hr_office_locations (id) on delete set null,
  office_name         text,
  radius_m            integer,
  accuracy_max_m      integer,
  constraint hr_geofence_enforcement_changes_reason_on check (not enabled or reason is not null)
);
create index if not exists hr_geofence_enforcement_changes_at_idx on public.hr_geofence_enforcement_changes (changed_at desc);
comment on table public.hr_geofence_enforcement_changes is
  'Every geofence enforcement change (072): on/off, reason, who, when, and the office and limits in force. Append-only.';

create or replace function private.protect_geofence_enforcement_changes()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  raise exception 'The geofence enforcement history cannot be changed or deleted.' using errcode = '42501';
end;
$$;
drop trigger if exists protect_geofence_enforcement_changes on public.hr_geofence_enforcement_changes;
create trigger protect_geofence_enforcement_changes before update or delete on public.hr_geofence_enforcement_changes
  for each row execute function private.protect_geofence_enforcement_changes();

alter table public.hr_geofence_enforcement_changes enable row level security;
drop policy if exists "hr_geofence_enforcement_changes: super admins read" on public.hr_geofence_enforcement_changes;
create policy "hr_geofence_enforcement_changes: super admins read"
  on public.hr_geofence_enforcement_changes for select to authenticated
  using ((select private.is_super_admin()));
drop policy if exists "hr_geofence_enforcement_changes: active accounts only" on public.hr_geofence_enforcement_changes;
create policy "hr_geofence_enforcement_changes: active accounts only"
  on public.hr_geofence_enforcement_changes as restrictive for all to authenticated
  using ((select private.current_user_role()) is not null)
  with check ((select private.current_user_role()) is not null);
revoke all on public.hr_geofence_enforcement_changes from public, anon, authenticated;
grant select on public.hr_geofence_enforcement_changes to authenticated;

-- -----------------------------------------------------------------------------
-- Guard: enforcement changes only through the audited function
-- -----------------------------------------------------------------------------
create or replace function private.guard_geofence_policy()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if coalesce(current_setting('app.geofence_enforcement_change', true), '') = 'audited' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_op = 'DELETE' then
    raise exception 'The geofence policy cannot be deleted.' using errcode = '42501';
  end if;
  if (new.enforcement_enabled, new.enforcement_changed_at, new.enforcement_changed_by, new.enforcement_reason)
     is distinct from (old.enforcement_enabled, old.enforcement_changed_at, old.enforcement_changed_by, old.enforcement_reason) then
    raise exception 'Geofence enforcement can only be changed by a super admin with hr_set_geofence_enforcement.' using errcode = '42501';
  end if;
  return new;
end;
$$;
drop trigger if exists guard_geofence_policy on public.hr_geofence_policy;
create trigger guard_geofence_policy before update or delete on public.hr_geofence_policy
  for each row execute function private.guard_geofence_policy();

-- At commit: enforcement on needs an active office, whatever path changed what.
create or replace function private.check_geofence_office_required()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from public.hr_geofence_policy where id and enforcement_enabled)
     and not exists (select 1 from public.hr_office_locations where is_active) then
    raise exception 'Geofence enforcement is on, so an active office location is required. Turn enforcement off first.'
      using errcode = '23514';
  end if;
  return null;
end;
$$;
drop trigger if exists geofence_office_required on public.hr_geofence_policy;
create constraint trigger geofence_office_required after update on public.hr_geofence_policy
  deferrable initially deferred for each row execute function private.check_geofence_office_required();
drop trigger if exists geofence_office_required on public.hr_office_locations;
create constraint trigger geofence_office_required after update or delete on public.hr_office_locations
  deferrable initially deferred for each row execute function private.check_geofence_office_required();

-- The guard is in place: 069's lock can go. The row is off now and stays off.
alter table public.hr_geofence_policy drop constraint if exists hr_geofence_policy_enforcement_disabled;

-- -----------------------------------------------------------------------------
-- The switch
-- -----------------------------------------------------------------------------
-- Returns jsonb: { enabled, changed, changed_at, changed_by, reason,
-- office_location_id, office_name, radius_m, accuracy_max_m }.
create or replace function public.hr_set_geofence_enforcement(p_enabled boolean, p_reason text default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_policy public.hr_geofence_policy;
  v_office public.hr_office_locations;
  v_now timestamptz := now();
begin
  if v_uid is null or private.current_user_role() is null or not private.is_super_admin() then
    raise exception 'Only a super admin can turn geofence enforcement on or off.' using errcode = '42501';
  end if;
  if p_enabled is null then
    raise exception 'Choose whether geofence enforcement is on or off.' using errcode = '22023';
  end if;
  if v_reason is not null and char_length(v_reason) > 500 then
    raise exception 'Keep the reason to 500 characters or fewer.' using errcode = '22023';
  end if;
  if p_enabled and (v_reason is null or char_length(v_reason) < 5) then
    raise exception 'Give a reason (at least 5 characters) for turning geofence enforcement on.' using errcode = '22023';
  end if;

  -- Same lock as the office functions, so an office cannot change underneath.
  perform pg_advisory_xact_lock(hashtext('public.hr_office_locations'));
  select * into v_policy from public.hr_geofence_policy where id for update;
  if not found then
    raise exception 'The geofence policy is missing.' using errcode = 'P0002';
  end if;
  select * into v_office from public.hr_office_locations where is_active limit 1;

  if p_enabled then
    if v_office.id is null then
      raise exception 'Add an active office location before turning geofence enforcement on.' using errcode = '22023';
    end if;
    if v_office.radius_m is null or v_office.radius_m not between 25 and 1000 then
      raise exception 'The office radius must be between 25 and 1000 metres before turning geofence enforcement on.' using errcode = '22023';
    end if;
    if v_policy.gps_accuracy_max_m is null or v_policy.gps_accuracy_max_m not between 5 and 500
       or v_policy.location_retention_days is null or v_policy.location_retention_days not between 1 and 3650 then
      raise exception 'The geofence policy limits are not valid.' using errcode = '22023';
    end if;
  end if;

  if v_policy.enforcement_enabled = p_enabled then
    return jsonb_build_object('enabled', p_enabled, 'changed', false,
      'changed_at', v_policy.enforcement_changed_at, 'changed_by', v_policy.enforcement_changed_by, 'reason', v_policy.enforcement_reason,
      'office_location_id', v_office.id, 'office_name', v_office.name, 'radius_m', v_office.radius_m,
      'accuracy_max_m', v_policy.gps_accuracy_max_m);
  end if;

  perform set_config('app.geofence_enforcement_change', 'audited', true);
  update public.hr_geofence_policy
  set enforcement_enabled = p_enabled, enforcement_changed_at = v_now, enforcement_changed_by = v_uid,
      enforcement_reason = v_reason, updated_at = v_now, updated_by = v_uid
  where id;
  perform set_config('app.geofence_enforcement_change', '', true);

  insert into public.hr_geofence_enforcement_changes
    (enabled, reason, changed_by, changed_at, office_location_id, office_name, radius_m, accuracy_max_m)
  values (p_enabled, v_reason, v_uid, v_now, v_office.id, v_office.name, v_office.radius_m, v_policy.gps_accuracy_max_m);

  perform private.log_attendance(null,
    case when p_enabled then 'GEOFENCE_ENFORCEMENT_ENABLED' else 'GEOFENCE_ENFORCEMENT_DISABLED' end,
    'hr_geofence_policy', null, null,
    jsonb_strip_nulls(jsonb_build_object('reason', v_reason, 'office_location_id', v_office.id, 'office_name', v_office.name,
                                         'radius_m', v_office.radius_m, 'accuracy_max_m', v_policy.gps_accuracy_max_m)));

  return jsonb_build_object('enabled', p_enabled, 'changed', true, 'changed_at', v_now, 'changed_by', v_uid, 'reason', v_reason,
    'office_location_id', v_office.id, 'office_name', v_office.name, 'radius_m', v_office.radius_m,
    'accuracy_max_m', v_policy.gps_accuracy_max_m);
end;
$$;

-- -----------------------------------------------------------------------------
-- Office activation: keep the last active office while enforcement is on
-- (069's function, plus that check)
-- -----------------------------------------------------------------------------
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
  if not p_active
     and exists (select 1 from public.hr_geofence_policy where id and enforcement_enabled)
     and not exists (select 1 from public.hr_office_locations where is_active and id <> p_id) then
    raise exception 'Geofence enforcement is on, so the last active office cannot be deactivated. Turn enforcement off first.'
      using errcode = '23514';
  end if;
  if p_active then
    update public.hr_office_locations set is_active = false where is_active and id <> p_id;
  end if;
  update public.hr_office_locations set is_active = p_active where id = p_id and is_active is distinct from p_active;
end;
$$;

-- -----------------------------------------------------------------------------
-- Check-in with location (071's function; refusals now say why)
-- -----------------------------------------------------------------------------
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
  v_message text;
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
    v_message := case v_reason
      when 'OUTSIDE_RADIUS' then format('You are about %s m from the office. Check in within %s m of the office.',
                                        round(v_distance), v_office.radius_m)
      when 'ACCURACY_TOO_LOW' then format('Your location is accurate only to about %s m; %s m or better is needed.',
                                          round(p_accuracy_m), coalesce(v_policy.gps_accuracy_max_m, 50))
      when 'PERMISSION_DENIED' then 'Location access is blocked for this site. Allow location access and try again.'
      when 'POSITION_UNAVAILABLE' then 'Your device could not find its location. Turn on location services and try again.'
      when 'TIMEOUT' then 'Finding your location took too long. Try again.'
      when 'UNSUPPORTED' then 'This browser cannot share its location. Use a phone or a browser that supports location.'
      when 'NO_OFFICE_CONFIGURED' then 'No office location is set up. Ask a Super Admin.'
      when 'INVALID_LOCATION' then 'The location received was not valid. Try again.'
      else 'Your location could not be confirmed for check-in. Try again.'
    end;
    return jsonb_build_object('ok', false, 'code', 'LOCATION_REFUSED', 'location_status', v_status, 'reason', v_reason,
      'distance_m', v_distance, 'radius_m', v_office.radius_m, 'accuracy_m', v_accuracy,
      'accuracy_max_m', coalesce(v_policy.gps_accuracy_max_m, 50), 'enforced', true, 'message', v_message);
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
-- The 1-argument check-in is no longer used
-- -----------------------------------------------------------------------------
drop function if exists public.attendance_check_in(uuid);

-- -----------------------------------------------------------------------------
-- Privileges
-- -----------------------------------------------------------------------------
revoke all on function private.guard_geofence_policy(),
                       private.check_geofence_office_required(),
                       private.protect_geofence_enforcement_changes() from public, anon, authenticated;
revoke all on function public.hr_set_geofence_enforcement(boolean, text),
                       public.hr_set_office_location_active(uuid, boolean),
                       public.attendance_check_in_with_location(uuid, numeric, numeric, numeric, text) from public, anon;
grant execute on function public.hr_set_geofence_enforcement(boolean, text),
                          public.hr_set_office_location_active(uuid, boolean),
                          public.attendance_check_in_with_location(uuid, numeric, numeric, numeric, text) to authenticated;
