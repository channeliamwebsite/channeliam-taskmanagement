-- 079: Casual Leave starts from verified opening balances.
--
-- 036 credited 1 CL for every month since an employee's joining date, which
-- includes months before this system was in use, so balances were too high.
-- Confirmed on 2027-01-02: everyone has the January 2027 credit, and one
-- employee also still has the December 2026 credit.
--
--   * Monthly credits start with hr_settings.cl_credits_start_month
--     (January 2027), or the joining month if that is later. Nobody receives
--     credits for earlier months, whatever their joining date.
--   * hr_cl_opening_credits holds credits that existed before that month: one
--     row per credit, which expires like any other credit of its month.
--   * Unchanged: 1 CL on the 1st of each month, valid for 3 calendar months,
--     oldest first, at most 12 a year, and every check when applying,
--     recording and approving. Every screen reads these same functions.
--
-- No leave application is changed or deleted. Leave taken before the
-- start month stays as it is and uses none of these credits (the opening
-- credits are what was left after it). New CL for those dates is refused.

alter table public.hr_settings
  add column if not exists cl_credits_start_month date not null default '2027-01-01'
  constraint hr_settings_cl_start_is_month check (extract(day from cl_credits_start_month) = 1);

comment on column public.hr_settings.cl_credits_start_month is
  'First month for which monthly CL credits are given (079). Earlier credits exist only in hr_cl_opening_credits.';

create table if not exists public.hr_cl_opening_credits (
  user_id       uuid not null references public.profiles (id) on delete cascade,
  credit_month  date not null check (extract(day from credit_month) = 1),
  created_at    timestamptz not null default now(),
  primary key (user_id, credit_month)
);

comment on table public.hr_cl_opening_credits is
  'CL credits from before hr_settings.cl_credits_start_month, one row per credit (079). Written only by migrations.';

alter table public.hr_cl_opening_credits enable row level security;
drop policy if exists "hr_cl_opening_credits: own and super admins read" on public.hr_cl_opening_credits;
create policy "hr_cl_opening_credits: own and super admins read"
  on public.hr_cl_opening_credits for select to authenticated
  using (user_id = (select auth.uid()) or private.is_super_admin());
drop policy if exists "hr_cl_opening_credits: active accounts only" on public.hr_cl_opening_credits;
create policy "hr_cl_opening_credits: active accounts only"
  on public.hr_cl_opening_credits as restrictive for all to authenticated
  using ((select private.current_user_role()) is not null)
  with check ((select private.current_user_role()) is not null);
revoke all on public.hr_cl_opening_credits from public, anon, authenticated;
grant select on public.hr_cl_opening_credits to authenticated;

-- First month an employee receives a monthly CL credit.
create or replace function private.hr_cl_first_month(p_user uuid)
returns date
language sql stable security definer set search_path = ''
as $$
  select greatest(
    date_trunc('month', coalesce(h.joining_date, (p.created_at at time zone 'Asia/Kolkata')::date))::date,
    (select s.cl_credits_start_month from public.hr_settings s where s.id))
  from public.profiles p
  left join public.hr_employee_profiles h on h.user_id = p.id
  where p.id = p_user
$$;

-- FIFO allocation: as 036, plus the opening credits.
create or replace function private.hr_cl_allocate(
  p_user uuid,
  p_statuses public.hr_leave_status[],
  p_include uuid default null,
  p_extra_start date default null,
  p_extra_end date default null,
  p_today date default null)
returns table (credit_month date, expires_on date, used integer, shortfall integer)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_today date := coalesce(p_today, private.hr_today());
  v_first date := private.hr_cl_first_month(p_user);
  v_start date := (select cl_credits_start_month from public.hr_settings where id);
  v_last date;
  v_offs smallint[] := coalesce((select weekly_off_days from public.hr_settings where id), '{0}'::smallint[]);
  v_months date[] := '{}';
  v_used integer[] := '{}';
  v_short integer := 0;
  v_m date;
  v_cap numeric;
  v_day date;
  v_hit integer;
  i integer;
begin
  if v_first is null then
    return;
  end if;

  -- Credits up to the later of this month and the last CL day considered.
  select date_trunc('month', greatest(v_today, coalesce(max(r.e), v_today)))::date into v_last
  from (
    select a.end_date as e from public.hr_leave_applications a
    where a.user_id = p_user and a.leave_type = 'CL' and (a.status = any(p_statuses) or a.id = p_include)
    union all
    select p_extra_end where p_extra_end is not null
  ) r;

  -- Opening credits (079) come first: they are the only credits from before
  -- the monthly credits started, and expire like any credit of their month.
  for v_m in
    select o.credit_month from public.hr_cl_opening_credits o
    where o.user_id = p_user and o.credit_month < v_first and o.credit_month <= v_last
    order by o.credit_month
  loop
    v_months := array_append(v_months, v_m);
    v_used := array_append(v_used, 0);
  end loop;

  v_m := v_first;
  while v_m <= v_last loop
    v_cap := least(coalesce(private.hr_leave_allowance(p_user, 'CL', extract(year from v_m)::int), 12), 12);
    if extract(month from v_m) <= v_cap then
      v_months := array_append(v_months, v_m);
      v_used := array_append(v_used, 0);
    end if;
    v_m := (v_m + interval '1 month')::date;
  end loop;

  -- Working CL days in date order; each takes the oldest credit valid that day.
  for v_day in
    select g.d::date
    from (
      select a.start_date as s, a.end_date as e from public.hr_leave_applications a
      where a.user_id = p_user and a.leave_type = 'CL' and (a.status = any(p_statuses) or a.id = p_include)
      union all
      select p_extra_start, p_extra_end where p_extra_start is not null and p_extra_end is not null
    ) r
    cross join lateral generate_series(r.s, r.e, interval '1 day') as g(d)
    where extract(dow from g.d)::smallint <> all (v_offs)
      and not exists (select 1 from public.hr_public_holidays h where h.holiday_date = g.d::date and h.is_active)
    order by 1
  loop
    -- Opening credits are net of leave before the start month (079).
    if v_day < v_start then
      v_short := v_short + 1;
      continue;
    end if;
    v_hit := null;
    for i in 1 .. coalesce(array_length(v_months, 1), 0) loop
      if v_used[i] = 0 and v_months[i] <= v_day and v_day <= private.hr_cl_expiry(v_months[i]) then
        v_hit := i;
        exit;
      end if;
    end loop;
    if v_hit is null then
      v_short := v_short + 1;
    else
      v_used[v_hit] := 1;
    end if;
  end loop;

  if coalesce(array_length(v_months, 1), 0) = 0 then
    return query select null::date, null::date, 0, v_short;
    return;
  end if;
  return query
    select m.month, private.hr_cl_expiry(m.month), m.used, v_short
    from unnest(v_months, v_used) as m(month, used);
end;
$$;

-- The one confirmed opening credit: December 2026, usable until 28 February 2027.
-- Adds nothing in a database without this employee.
insert into public.hr_cl_opening_credits (user_id, credit_month)
select p.id, date '2026-12-01' from public.profiles p where p.id = 'd2a38697-6bb2-41c4-9df7-b93ba59d8279'
on conflict do nothing;

-- Production only: stop (and undo everything) unless, on 2027-01-02, this
-- employee holds exactly two credits and everyone else one (before any use).
do $$
declare
  v_wrong text;
begin
  if not exists (select 1 from public.profiles where id = 'd2a38697-6bb2-41c4-9df7-b93ba59d8279') then
    return;
  end if;
  select string_agg(c.id || ' has ' || c.credits, ', ') into v_wrong
  from (
    select p.id, (select count(*) from private.hr_cl_allocate(p.id, '{}', null, null, null, '2027-01-02') a
                  where a.credit_month <= '2027-01-02' and a.expires_on >= '2027-01-02') as credits
    from public.profiles p
    where private.hr_cl_first_month(p.id) <= '2027-01-02'
  ) c
  where c.credits <> case when c.id = 'd2a38697-6bb2-41c4-9df7-b93ba59d8279' then 2 else 1 end;
  if v_wrong is not null then
    raise exception 'CL credits differ from the confirmed ones: %', v_wrong;
  end if;
end;
$$;
