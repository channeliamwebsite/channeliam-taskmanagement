-- =============================================================================
-- 070_company_wfh_days.sql   (new table, functions and audit actions; no
-- change to existing data, leave, holidays, weekly offs, reports or RPCs)
--
-- Geofencing, phase 2: company-wide work-from-home dates (decided 2026-12-18).
-- On such a date every employee may check in from anywhere; the later
-- check-in RPC reads this table. NOTHING IS ENFORCED YET (069's lock stays).
--   * At most one active entry per date. Entries are cancelled
--     (is_active = false), never deleted, so history is kept.
--   * A company WFH date cannot fall on an active public holiday or a weekly
--     off (hr_settings): those days need no attendance at all.
--   * Super admins only, through hr_save_company_wfh_day /
--     hr_cancel_company_wfh_day (no direct table writes); every change is
--     written to attendance_audit_log.
--   * Active employees read it (it is part of the company calendar);
--     deactivated accounts get nothing (as 032).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Audit actions (all of 069's, plus three)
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
                    'COMPANY_WFH_CREATED', 'COMPANY_WFH_UPDATED', 'COMPANY_WFH_CANCELLED'));

-- -----------------------------------------------------------------------------
-- Company-wide WFH dates
-- -----------------------------------------------------------------------------
create table if not exists public.hr_company_wfh_days (
  id           uuid primary key default gen_random_uuid(),
  name         text not null check (char_length(btrim(name)) between 2 and 120),
  wfh_date     date not null check (wfh_date between date '2000-01-01' and date '2100-12-31'),
  description  text check (description is null or char_length(description) <= 500),
  is_active    boolean not null default true,
  created_by   uuid references public.profiles (id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_by   uuid references public.profiles (id) on delete set null,
  updated_at   timestamptz not null default now()
);

comment on table public.hr_company_wfh_days is
  'Company-wide work-from-home dates (geofence bypass for everyone). One active entry per date; cancelled, never deleted. Written only by hr_save_company_wfh_day / hr_cancel_company_wfh_day.';

create unique index if not exists hr_company_wfh_days_one_per_date_idx on public.hr_company_wfh_days (wfh_date) where is_active;
create index if not exists hr_company_wfh_days_date_idx on public.hr_company_wfh_days (wfh_date);

create or replace function private.audit_hr_company_wfh_day()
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
  perform private.log_attendance(null,
    case when tg_op = 'INSERT' then 'COMPANY_WFH_CREATED'
         when old.is_active and not new.is_active then 'COMPANY_WFH_CANCELLED'
         else 'COMPANY_WFH_UPDATED' end,
    'hr_company_wfh_day', new.id, null,
    jsonb_build_object(
      'before', case when tg_op = 'UPDATE' then jsonb_build_object('name', old.name, 'date', old.wfh_date, 'active', old.is_active) end,
      'after',  jsonb_build_object('name', new.name, 'date', new.wfh_date, 'active', new.is_active)));
  return new;
end;
$$;

drop trigger if exists audit_hr_company_wfh_day on public.hr_company_wfh_days;
create trigger audit_hr_company_wfh_day before insert or update on public.hr_company_wfh_days
  for each row execute function private.audit_hr_company_wfh_day();

alter table public.hr_company_wfh_days enable row level security;
drop policy if exists "hr_company_wfh_days: active employees read" on public.hr_company_wfh_days;
create policy "hr_company_wfh_days: active employees read"
  on public.hr_company_wfh_days for select to authenticated
  using ((select private.current_user_role()) is not null);
drop policy if exists "hr_company_wfh_days: active accounts only" on public.hr_company_wfh_days;
create policy "hr_company_wfh_days: active accounts only"
  on public.hr_company_wfh_days as restrictive for all to authenticated
  using ((select private.current_user_role()) is not null)
  with check ((select private.current_user_role()) is not null);

revoke all on public.hr_company_wfh_days from public, anon, authenticated;
grant select on public.hr_company_wfh_days to authenticated;

-- Adds (p_id null) or edits an active company WFH date.
create or replace function public.hr_save_company_wfh_day(p_name text, p_date date, p_description text default null, p_id uuid default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_description text := nullif(btrim(coalesce(p_description, '')), '');
  v_id uuid;
begin
  if (select auth.uid()) is null or not private.is_super_admin() then
    raise exception 'Only a super admin can manage company work-from-home dates.' using errcode = '42501';
  end if;
  if char_length(v_name) not between 2 and 120 then
    raise exception 'Name must be 2 to 120 characters.' using errcode = '22023';
  end if;
  if p_date is null or p_date not between date '2000-01-01' and date '2100-12-31' then
    raise exception 'Choose a valid date.' using errcode = '22023';
  end if;
  if char_length(coalesce(v_description, '')) > 500 then
    raise exception 'Description must be at most 500 characters.' using errcode = '22023';
  end if;
  if exists (select 1 from public.hr_public_holidays h where h.holiday_date = p_date and h.is_active) then
    raise exception 'That date is a public holiday, so no attendance is needed.' using errcode = '22023';
  end if;
  if extract(dow from p_date)::smallint = any (coalesce((select weekly_off_days from public.hr_settings where id), '{0}'::smallint[])) then
    raise exception 'That date is a weekly off, so no attendance is needed.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtext('public.hr_company_wfh_days'));
  if exists (select 1 from public.hr_company_wfh_days d where d.wfh_date = p_date and d.is_active and d.id is distinct from p_id) then
    raise exception 'There is already a company work-from-home day on that date.' using errcode = '23505';
  end if;

  if p_id is null then
    insert into public.hr_company_wfh_days (name, wfh_date, description)
    values (v_name, p_date, v_description)
    returning id into v_id;
  else
    update public.hr_company_wfh_days
    set name = v_name, wfh_date = p_date, description = v_description
    where id = p_id and is_active
    returning id into v_id;
    if v_id is null then
      raise exception 'Company work-from-home day not found (or already cancelled).' using errcode = 'P0002';
    end if;
  end if;
  return v_id;
end;
$$;

-- Cancels an active company WFH date (kept for history).
create or replace function public.hr_cancel_company_wfh_day(p_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if (select auth.uid()) is null or not private.is_super_admin() then
    raise exception 'Only a super admin can manage company work-from-home dates.' using errcode = '42501';
  end if;
  update public.hr_company_wfh_days set is_active = false where id = p_id and is_active;
  if not found then
    raise exception 'Company work-from-home day not found (or already cancelled).' using errcode = 'P0002';
  end if;
end;
$$;

revoke all on function private.audit_hr_company_wfh_day() from public, anon, authenticated;
revoke all on function public.hr_save_company_wfh_day(text, date, text, uuid), public.hr_cancel_company_wfh_day(uuid) from public, anon;
grant execute on function public.hr_save_company_wfh_day(text, date, text, uuid), public.hr_cancel_company_wfh_day(uuid) to authenticated;
