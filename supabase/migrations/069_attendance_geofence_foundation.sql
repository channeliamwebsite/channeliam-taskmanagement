-- =============================================================================
-- 069_attendance_geofence_foundation.sql   (new tables, type, columns and
-- functions; backfills one OFFICE arrangement per existing employee; no
-- change to existing attendance rows, RPCs or policies)
--
-- Geofencing, phase 1: database foundation only. NOTHING IS ENFORCED YET.
-- Confirmed rules (2026-12-18), applied by the check-in RPC of a later phase:
--   * OFFICE: within the office radius (100 m) unless on approved WFH
--     (individual or company-wide), then anywhere.
--   * HYBRID: within the radius on office days; anywhere on approved WFH days.
--   * REMOTE: anywhere, no GPS required.
--   * GPS accuracy must be 50 m or better; location data is kept 90 days.
--   * One reading at check-in only; no continuous tracking.
--   * Super admins oversee attendance read-only and do not check in.
--
-- This migration:
--   1. hr_office_locations: the office (name, lat/lng, radius 100 m), at most
--      one active; super admins only, written only by RPC, audited.
--   2. hr_work_arrangements: OFFICE / REMOTE / HYBRID per employee with an
--      effective date (history kept); existing employees get OFFICE; super
--      admins write (RPC), employees read their own. Not stored in profiles,
--      which employees can update for themselves (025).
--   3. hr_geofence_policy: one row; GPS accuracy limit 50 m, retention 90 days,
--      enforcement OFF. A CHECK keeps enforcement off until a later migration
--      deliberately drops it; no grant or RPC can change this row.
--   4. attendance_sessions: nullable GPS columns (lat, lng, accuracy, distance,
--      verification status and time). Existing rows stay NULL.
--   5. attendance_location_checks + private.log_location_check: every location
--      outcome (passed, failed, permission denied, accuracy rejected, WFH or
--      remote bypass) is written independently of the session row, so a
--      refused attempt is kept. CONTRACT for the later check-in RPC: on a
--      refusal it must log and RETURN a refusal result, never RAISE (a raise
--      rolls the log back).
--   6. Six location audit actions plus OFFICE_LOCATION_UPDATED and
--      WORK_ARRANGEMENT_SET; every earlier action (incl. LEAVE_RECORDED) kept.
--   7. 90-day retention: coordinates are cleared daily (pg_cron when present);
--      outcome, distance and status are kept as attendance history.
--
-- Unchanged: attendance_check_in/_check_out/_start_break/_end_break, leave,
-- holidays, weekly offs (Saturday stays a working day), reports, existing RLS.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 6. Audit actions (all of 052's, plus the new ones)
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
                    'OFFICE_LOCATION_UPDATED', 'WORK_ARRANGEMENT_SET'));

-- -----------------------------------------------------------------------------
-- 3. Geofence policy (single row; enforcement locked off in this phase)
-- -----------------------------------------------------------------------------
create table if not exists public.hr_geofence_policy (
  id                       boolean primary key default true check (id),
  enforcement_enabled      boolean not null default false,
  gps_accuracy_max_m       integer not null default 50 check (gps_accuracy_max_m between 5 and 500),
  location_retention_days  integer not null default 90 check (location_retention_days between 1 and 3650),
  updated_at               timestamptz not null default now(),
  updated_by               uuid references public.profiles (id) on delete set null,
  -- Phase 1: enforcement cannot be switched on. The enforcing phase drops this.
  constraint hr_geofence_policy_enforcement_disabled check (not enforcement_enabled)
);

comment on table public.hr_geofence_policy is
  'Company-wide geofence policy (one row): GPS accuracy limit, location retention, enforcement switch (locked off until the enforcing phase).';

insert into public.hr_geofence_policy (id) values (true) on conflict (id) do nothing;

alter table public.hr_geofence_policy enable row level security;
drop policy if exists "hr_geofence_policy: active employees read" on public.hr_geofence_policy;
create policy "hr_geofence_policy: active employees read"
  on public.hr_geofence_policy for select to authenticated
  using ((select private.current_user_role()) is not null);

revoke all on public.hr_geofence_policy from public, anon, authenticated;
grant select on public.hr_geofence_policy to authenticated;

-- -----------------------------------------------------------------------------
-- 1. Office location (at most one active)
-- -----------------------------------------------------------------------------
create table if not exists public.hr_office_locations (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(btrim(name)) between 2 and 120),
  latitude    numeric(9,6) not null check (latitude between -90 and 90),
  longitude   numeric(9,6) not null check (longitude between -180 and 180),
  radius_m    integer not null default 100 check (radius_m between 25 and 1000),
  is_active   boolean not null default true,
  created_by  uuid references public.profiles (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_by  uuid references public.profiles (id) on delete set null,
  updated_at  timestamptz not null default now(),
  constraint hr_office_locations_not_null_island check (not (latitude = 0 and longitude = 0))
);

comment on table public.hr_office_locations is
  'Office used for geofenced check-in. At most one active row; old rows are deactivated, never deleted. Written only by hr_save_office_location / hr_set_office_location_active.';

create unique index if not exists hr_office_locations_one_active_idx on public.hr_office_locations ((true)) where is_active;

create or replace function private.audit_hr_office_location()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.created_by := (select auth.uid());
    new.created_at := now();
  else
    new.created_by := old.created_by;
    new.created_at := old.created_at;
  end if;
  new.updated_by := (select auth.uid());
  new.updated_at := now();
  perform private.log_attendance(null, 'OFFICE_LOCATION_UPDATED', 'hr_office_location', new.id, null,
    jsonb_build_object(
      'before', case when tg_op = 'UPDATE' then jsonb_build_object('name', old.name, 'latitude', old.latitude, 'longitude', old.longitude,
                                                                   'radius_m', old.radius_m, 'active', old.is_active) end,
      'after',  jsonb_build_object('name', new.name, 'latitude', new.latitude, 'longitude', new.longitude,
                                   'radius_m', new.radius_m, 'active', new.is_active)));
  return new;
end;
$$;

drop trigger if exists audit_hr_office_location on public.hr_office_locations;
create trigger audit_hr_office_location before insert or update on public.hr_office_locations
  for each row execute function private.audit_hr_office_location();

alter table public.hr_office_locations enable row level security;
drop policy if exists "hr_office_locations: super admins read" on public.hr_office_locations;
create policy "hr_office_locations: super admins read"
  on public.hr_office_locations for select to authenticated
  using (private.is_super_admin());

revoke all on public.hr_office_locations from public, anon, authenticated;
grant select on public.hr_office_locations to authenticated;

-- Saves the office. p_id null: a new office that replaces the active one (the
-- old row is deactivated and kept). p_id given: edits that row.
create or replace function public.hr_save_office_location(
  p_name text,
  p_latitude numeric,
  p_longitude numeric,
  p_radius_m integer default 100,
  p_id uuid default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_id uuid;
begin
  if (select auth.uid()) is null or not private.is_super_admin() then
    raise exception 'Only a super admin can change the office location.' using errcode = '42501';
  end if;
  if char_length(v_name) not between 2 and 120 then
    raise exception 'Office name must be 2 to 120 characters.' using errcode = '22023';
  end if;
  if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180
     or (p_latitude = 0 and p_longitude = 0) then
    raise exception 'Enter a valid latitude (-90 to 90) and longitude (-180 to 180).' using errcode = '22023';
  end if;
  if p_radius_m is null or p_radius_m not between 25 and 1000 then
    raise exception 'The radius must be between 25 and 1000 metres.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtext('public.hr_office_locations'));

  if p_id is null then
    update public.hr_office_locations set is_active = false where is_active;
    insert into public.hr_office_locations (name, latitude, longitude, radius_m, is_active)
    values (v_name, round(p_latitude, 6), round(p_longitude, 6), p_radius_m, true)
    returning id into v_id;
  else
    update public.hr_office_locations
    set name = v_name, latitude = round(p_latitude, 6), longitude = round(p_longitude, 6), radius_m = p_radius_m
    where id = p_id
    returning id into v_id;
    if v_id is null then
      raise exception 'Office location not found.' using errcode = 'P0002';
    end if;
  end if;
  return v_id;
end;
$$;

-- Activates or deactivates an office (activating one deactivates the other).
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

-- -----------------------------------------------------------------------------
-- 2. Work arrangements (history by effective date; OFFICE when none applies)
-- -----------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_type where typname = 'hr_work_mode' and typnamespace = 'public'::regnamespace) then
    create type public.hr_work_mode as enum ('OFFICE', 'REMOTE', 'HYBRID');
  end if;
end
$$;

create table if not exists public.hr_work_arrangements (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references public.profiles (id) on delete cascade,
  work_mode       public.hr_work_mode not null default 'OFFICE',
  effective_from  date not null check (effective_from between date '2000-01-01' and date '2100-12-31'),
  created_by      uuid references public.profiles (id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_by      uuid references public.profiles (id) on delete set null,
  updated_at      timestamptz not null default now(),
  constraint hr_work_arrangements_one_per_date unique (user_id, effective_from)
);

comment on table public.hr_work_arrangements is
  'Work arrangement per employee from effective_from onwards (latest effective_from <= date applies; OFFICE when none). Written only by hr_set_work_arrangement.';

-- Existing employees (not super admins, who do not check in) start as OFFICE
-- from the day their account was created.
insert into public.hr_work_arrangements (user_id, work_mode, effective_from)
select p.id, 'OFFICE', greatest((p.created_at at time zone 'Asia/Kolkata')::date, date '2000-01-01')
from public.profiles p
where p.role <> 'SUPER_ADMIN'
  and not exists (select 1 from public.hr_work_arrangements a where a.user_id = p.id)
on conflict (user_id, effective_from) do nothing;

create or replace function private.audit_hr_work_arrangement()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.created_by := (select auth.uid());
    new.created_at := now();
  else
    new.created_by := old.created_by;
    new.created_at := old.created_at;
  end if;
  new.updated_by := (select auth.uid());
  new.updated_at := now();
  -- The backfill above runs with no signed-in user; only real changes are audited.
  if (select auth.uid()) is not null then
    perform private.log_attendance(null, 'WORK_ARRANGEMENT_SET', 'hr_work_arrangement', new.id, new.user_id,
      jsonb_build_object('effective_from', new.effective_from,
                         'before', case when tg_op = 'UPDATE' then old.work_mode end, 'after', new.work_mode));
  end if;
  return new;
end;
$$;

drop trigger if exists audit_hr_work_arrangement on public.hr_work_arrangements;
create trigger audit_hr_work_arrangement before insert or update on public.hr_work_arrangements
  for each row execute function private.audit_hr_work_arrangement();

alter table public.hr_work_arrangements enable row level security;
drop policy if exists "hr_work_arrangements: own and super admins read" on public.hr_work_arrangements;
create policy "hr_work_arrangements: own and super admins read"
  on public.hr_work_arrangements for select to authenticated
  using (user_id = (select auth.uid()) or private.is_super_admin());

revoke all on public.hr_work_arrangements from public, anon, authenticated;
grant select on public.hr_work_arrangements to authenticated;

-- The arrangement that applies to an employee on a date (OFFICE when none).
create or replace function private.work_mode_on(p_user_id uuid, p_date date)
returns public.hr_work_mode
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select a.work_mode from public.hr_work_arrangements a
     where a.user_id = p_user_id and a.effective_from <= p_date
     order by a.effective_from desc limit 1),
    'OFFICE'::public.hr_work_mode)
$$;

-- Sets an employee's arrangement from a date (default: today, India time).
create or replace function public.hr_set_work_arrangement(p_user_id uuid, p_work_mode public.hr_work_mode, p_effective_from date default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_date date := coalesce(p_effective_from, (now() at time zone 'Asia/Kolkata')::date);
  v_role text;
  v_id uuid;
begin
  if (select auth.uid()) is null or not private.is_super_admin() then
    raise exception 'Only a super admin can change work arrangements.' using errcode = '42501';
  end if;
  if p_work_mode is null then
    raise exception 'Choose Office, Remote or Hybrid.' using errcode = '22023';
  end if;
  if v_date not between date '2000-01-01' and date '2100-12-31' then
    raise exception 'Choose a valid effective date.' using errcode = '22023';
  end if;
  select role::text into v_role from public.profiles where id = p_user_id;
  if v_role is null then
    raise exception 'Employee not found.' using errcode = 'P0002';
  end if;
  if v_role = 'SUPER_ADMIN' then
    raise exception 'Super admins do not check in, so they have no work arrangement.' using errcode = '22023';
  end if;

  insert into public.hr_work_arrangements (user_id, work_mode, effective_from)
  values (p_user_id, p_work_mode, v_date)
  on conflict (user_id, effective_from) do update set work_mode = excluded.work_mode
  returning id into v_id;
  return v_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. GPS metadata on attendance sessions (nullable; existing rows stay NULL)
-- -----------------------------------------------------------------------------
alter table public.attendance_sessions
  add column if not exists check_in_latitude           numeric(9,6),
  add column if not exists check_in_longitude          numeric(9,6),
  add column if not exists check_in_accuracy_m         numeric(8,2),
  add column if not exists check_in_distance_m         numeric(10,2),
  add column if not exists check_in_location_status    text,
  add column if not exists check_in_location_checked_at timestamptz,
  add column if not exists check_in_office_location_id uuid references public.hr_office_locations (id) on delete set null;

alter table public.attendance_sessions drop constraint if exists attendance_sessions_location_check;
alter table public.attendance_sessions add constraint attendance_sessions_location_check check (
  (check_in_latitude is null) = (check_in_longitude is null)
  and (check_in_latitude is null or (check_in_latitude between -90 and 90 and check_in_longitude between -180 and 180))
  and (check_in_accuracy_m is null or check_in_accuracy_m > 0)
  and (check_in_distance_m is null or check_in_distance_m >= 0)
  and (check_in_location_status is null or check_in_location_status in
        ('PASSED', 'FAILED', 'PERMISSION_DENIED', 'ACCURACY_REJECTED', 'BYPASSED_WFH', 'BYPASSED_REMOTE'))
  and ((check_in_location_status is null) = (check_in_location_checked_at is null))
);

comment on column public.attendance_sessions.check_in_location_status is
  'Geofence result at check-in (NULL before geofencing or when not checked). Coordinates and accuracy are cleared after the retention period; status and distance are kept.';

-- -----------------------------------------------------------------------------
-- 5. Location checks: kept whether or not the check-in succeeded
-- -----------------------------------------------------------------------------
create table if not exists public.attendance_location_checks (
  id                  uuid primary key default gen_random_uuid(),
  user_id             uuid not null references public.profiles (id) on delete cascade,
  workspace_id        uuid references public.workspaces (id) on delete set null,
  session_id          uuid references public.attendance_sessions (id) on delete set null,
  outcome             text not null check (outcome in ('LOCATION_CHECK_PASSED', 'LOCATION_CHECK_FAILED', 'LOCATION_PERMISSION_DENIED',
                                                       'GPS_ACCURACY_REJECTED', 'GEOFENCE_BYPASSED_WFH', 'GEOFENCE_BYPASSED_REMOTE')),
  work_mode           public.hr_work_mode,
  latitude            numeric(9,6),
  longitude           numeric(9,6),
  accuracy_m          numeric(8,2) check (accuracy_m is null or accuracy_m > 0),
  distance_m          numeric(10,2) check (distance_m is null or distance_m >= 0),
  office_location_id  uuid references public.hr_office_locations (id) on delete set null,
  radius_m            integer,
  created_at          timestamptz not null default now(),
  constraint attendance_location_checks_coords check (
    (latitude is null) = (longitude is null)
    and (latitude is null or (latitude between -90 and 90 and longitude between -180 and 180)))
);

comment on table public.attendance_location_checks is
  'One row per check-in location check, including refused attempts. Written only by private.log_location_check. Coordinates are cleared after the retention period.';

create index if not exists attendance_location_checks_user_idx on public.attendance_location_checks (user_id, created_at desc);
create index if not exists attendance_location_checks_created_idx on public.attendance_location_checks (created_at) where latitude is not null;

alter table public.attendance_location_checks enable row level security;
drop policy if exists "attendance_location_checks: own and super admins read" on public.attendance_location_checks;
create policy "attendance_location_checks: own and super admins read"
  on public.attendance_location_checks for select to authenticated
  using (user_id = (select auth.uid()) or private.is_super_admin());

revoke all on public.attendance_location_checks from public, anon, authenticated;
grant select on public.attendance_location_checks to authenticated;

-- Deactivated accounts get nothing from the new tables (as 032).
do $$
declare t text;
begin
  foreach t in array array['hr_geofence_policy', 'hr_office_locations', 'hr_work_arrangements', 'attendance_location_checks'] loop
    execute format('drop policy if exists %I on public.%I', t || ': active accounts only', t);
    execute format('create policy %I on public.%I as restrictive for all to authenticated
                      using ((select private.current_user_role()) is not null)
                      with check ((select private.current_user_role()) is not null)', t || ': active accounts only', t);
  end loop;
end
$$;

-- Great-circle distance in metres (haversine, mean Earth radius).
create or replace function private.geofence_distance_m(p_lat1 double precision, p_lng1 double precision, p_lat2 double precision, p_lng2 double precision)
returns double precision
language sql immutable strict parallel safe set search_path = ''
as $$
  select 2 * 6371008.8 * asin(least(1, sqrt(
    power(sin(radians(p_lat2 - p_lat1) / 2), 2)
    + cos(radians(p_lat1)) * cos(radians(p_lat2)) * power(sin(radians(p_lng2 - p_lng1) / 2), 2))))
$$;

-- Records one location check and its audit entry (no coordinates in the audit
-- log). Called by the later check-in RPC for passes, bypasses and refusals.
create or replace function private.log_location_check(
  p_user_id uuid,
  p_workspace_id uuid,
  p_outcome text,
  p_work_mode public.hr_work_mode default null,
  p_latitude numeric default null,
  p_longitude numeric default null,
  p_accuracy_m numeric default null,
  p_distance_m numeric default null,
  p_office_location_id uuid default null,
  p_radius_m integer default null,
  p_session_id uuid default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
begin
  insert into public.attendance_location_checks
    (user_id, workspace_id, session_id, outcome, work_mode, latitude, longitude, accuracy_m, distance_m, office_location_id, radius_m)
  values
    (p_user_id, p_workspace_id, p_session_id, p_outcome, p_work_mode, round(p_latitude, 6), round(p_longitude, 6),
     round(p_accuracy_m, 2), round(p_distance_m, 2), p_office_location_id, p_radius_m)
  returning id into v_id;

  perform private.log_attendance(p_workspace_id, p_outcome, 'attendance_location_check', v_id, p_user_id,
    jsonb_strip_nulls(jsonb_build_object('work_mode', p_work_mode, 'distance_m', round(p_distance_m),
                                         'accuracy_m', round(p_accuracy_m), 'radius_m', p_radius_m,
                                         'session_id', p_session_id)));
  return v_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- 7. Retention: clear coordinates older than the policy's retention period
-- -----------------------------------------------------------------------------
create or replace function private.purge_expired_attendance_locations(p_now timestamptz default now())
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_cutoff timestamptz := p_now - make_interval(days => coalesce((select location_retention_days from public.hr_geofence_policy where id), 90));
  v_sessions integer;
  v_checks integer;
begin
  update public.attendance_sessions
  set check_in_latitude = null, check_in_longitude = null, check_in_accuracy_m = null
  where check_in_latitude is not null and coalesce(check_in_location_checked_at, check_in_at) < v_cutoff;
  get diagnostics v_sessions = row_count;

  update public.attendance_location_checks
  set latitude = null, longitude = null, accuracy_m = null
  where latitude is not null and created_at < v_cutoff;
  get diagnostics v_checks = row_count;

  return v_sessions + v_checks;
end;
$$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('attendance-location-retention', '30 20 * * *', 'select private.purge_expired_attendance_locations()');
  else
    raise notice 'pg_cron is not installed; schedule "select private.purge_expired_attendance_locations()" daily.';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- Function privileges
-- -----------------------------------------------------------------------------
revoke all on function private.audit_hr_office_location(), private.audit_hr_work_arrangement(),
  private.work_mode_on(uuid, date),
  private.geofence_distance_m(double precision, double precision, double precision, double precision),
  private.log_location_check(uuid, uuid, text, public.hr_work_mode, numeric, numeric, numeric, numeric, uuid, integer, uuid),
  private.purge_expired_attendance_locations(timestamptz)
  from public, anon, authenticated;

revoke all on function public.hr_save_office_location(text, numeric, numeric, integer, uuid),
  public.hr_set_office_location_active(uuid, boolean),
  public.hr_set_work_arrangement(uuid, public.hr_work_mode, date)
  from public, anon;
grant execute on function public.hr_save_office_location(text, numeric, numeric, integer, uuid),
  public.hr_set_office_location_active(uuid, boolean),
  public.hr_set_work_arrangement(uuid, public.hr_work_mode, date)
  to authenticated;
