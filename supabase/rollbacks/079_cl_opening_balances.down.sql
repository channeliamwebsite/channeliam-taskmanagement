-- Rollback of 079: credits are counted from the joining month again (036), so
-- the old, too high balances return. Leave applications are not touched.
begin;
create or replace function private.hr_cl_first_month(p_user uuid)
returns date
language sql stable security definer set search_path = ''
as $$
  select date_trunc('month', coalesce(h.joining_date, (p.created_at at time zone 'Asia/Kolkata')::date))::date
  from public.profiles p
  left join public.hr_employee_profiles h on h.user_id = p.id
  where p.id = p_user
$$;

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

drop table if exists public.hr_cl_opening_credits;
alter table public.hr_settings drop column if exists cl_credits_start_month;
commit;
