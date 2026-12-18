-- Production rehearsal for 070 (run by apply-production-070.ps1 AFTER 070 is
-- applied). ONE transaction, ALWAYS rolled back: the rehearsal's company WFH
-- days, any helper holiday and their audit rows never survive. Real people are
-- only picked (read-only). Result lines: RH|<n>|<check>|PASS / FAIL / SKIP|<detail>.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

select coalesce((select id::text from public.profiles where is_active and role = 'SUPER_ADMIN' order by id limit 1), '') as sa_id \gset
select coalesce((select id::text from public.profiles where is_active and role <> 'SUPER_ADMIN' order by (role = 'INDIVIDUAL') desc, id limit 1), '') as emp_id \gset
select (:'sa_id' <> '' and :'emp_id' <> '') as can_run \gset

-- Dates about ten years ahead, so nothing real is touched: two free working
-- days, a weekly off, and a holiday (an existing active one, else a helper row).
create temporary table rh_days as
  select d::date as d, extract(dow from d)::smallint = any (coalesce((select weekly_off_days from public.hr_settings where id), '{0}'::smallint[])) as off
  from generate_series(current_date + 3650, current_date + 3720, interval '1 day') d
  where not exists (select 1 from public.hr_public_holidays h where h.holiday_date = d::date and h.is_active)
    and not exists (select 1 from public.hr_company_wfh_days w where w.wfh_date = d::date and w.is_active);
select (select d from rh_days where not off order by d limit 1)::text as day1,
       (select d from rh_days where not off order by d offset 1 limit 1)::text as day2,
       coalesce((select d from rh_days where off order by d limit 1)::text, '') as offday \gset
select coalesce((select holiday_date::text from public.hr_public_holidays where is_active order by holiday_date desc limit 1), '') as holiday \gset

create temporary table rh (n serial, name text, status text, detail text);
create function pg_temp.try(q text) returns text language plpgsql as $f$
declare n bigint;
begin
  execute q;
  get diagnostics n = row_count;
  return 'OK ' || n || ' row(s)';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $f$;
grant execute on function pg_temp.try(text) to authenticated, anon;
create function pg_temp.claims(uid text) returns text language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true)
$f$;
create function pg_temp.rec(name text, ok boolean, detail text) returns void language sql as $f$
  insert into rh (name, status, detail) values (name, case when ok then 'PASS' else 'FAIL' end, detail)
$f$;

\if :can_run
  select (select coalesce(max(id), 0) from public.attendance_audit_log) as audit_mark \gset

  -- 1-3. An employee cannot write; reads the calendar
  set local role authenticated;
  select pg_temp.claims(:'emp_id') is not null as x \gset
  select pg_temp.try(format('select public.hr_save_company_wfh_day(%L, %L)', 'Rehearsal 070', :'day1')) as r1 \gset
  select pg_temp.try(format('insert into public.hr_company_wfh_days (name, wfh_date) values (%L, %L)', 'Rehearsal 070', :'day1')) as r2 \gset
  select pg_temp.try('select 1 from public.hr_company_wfh_days') as r3 \gset
  reset role;
  select pg_temp.rec('Employee cannot add a company WFH day (RPC)', :'r1' like '42501%', :'r1');
  select pg_temp.rec('Employee cannot insert one directly', :'r2' like '42501%', :'r2');
  select pg_temp.rec('Employee can read the company WFH calendar', :'r3' like 'OK%', :'r3');

  -- 4-7. Super admin adds; duplicates, holidays and weekly offs are refused
  set local role authenticated;
  select pg_temp.claims(:'sa_id') is not null as x \gset
  select pg_temp.try(format('select public.hr_save_company_wfh_day(%L, %L, %L)', 'Rehearsal 070', :'day1', 'rolled back')) as r4 \gset
  select pg_temp.try(format('select public.hr_save_company_wfh_day(%L, %L)', 'Rehearsal 070 again', :'day1')) as r5 \gset
  reset role;
  select pg_temp.rec('Super admin adds a company WFH day', :'r4' like 'OK%', :'r4' || ' on ' || :'day1');
  select pg_temp.rec('A second active entry on the same date is refused', :'r5' like '23505%', :'r5');

  select (:'holiday' = '') as need_holiday \gset
  \if :need_holiday
    insert into public.hr_public_holidays (name, holiday_date) values ('Rehearsal 070 holiday', :'day2'::date);
    select :'day2' as holiday \gset
  \endif
  set local role authenticated;
  select pg_temp.claims(:'sa_id') is not null as x \gset
  select pg_temp.try(format('select public.hr_save_company_wfh_day(%L, %L)', 'Rehearsal 070 holiday', :'holiday')) as r6 \gset
  select pg_temp.try(format('select public.hr_save_company_wfh_day(%L, %L)', 'Rehearsal 070 off', :'offday')) as r7 \gset
  reset role;
  select pg_temp.rec('Not on a public holiday', :'r6' like '22023%holiday%', :'r6' || ' on ' || :'holiday');
  select pg_temp.rec('Not on a weekly off', :'offday' <> '' and :'r7' like '22023%weekly off%', :'r7' || ' on ' || :'offday');

  -- 8-9. The employee sees it but cannot cancel it
  set local role authenticated;
  select pg_temp.claims(:'emp_id') is not null as x \gset
  select count(*) as emp_sees from public.hr_company_wfh_days where name = 'Rehearsal 070' \gset
  select pg_temp.try(format('select public.hr_cancel_company_wfh_day(id) from public.hr_company_wfh_days where wfh_date = %L', :'day1')) as r9 \gset
  select pg_temp.try('update public.hr_company_wfh_days set is_active = false') as r9b \gset
  reset role;
  select pg_temp.rec('Active employee sees the new day', :emp_sees = 1, 'rows=' || :emp_sees);
  select pg_temp.rec('Employee cannot cancel it (RPC or directly)', :'r9' like '42501%' and :'r9b' like '42501%', :'r9' || ' / ' || :'r9b');

  -- 10-12. Super admin edits and cancels; cancelling twice is refused
  set local role authenticated;
  select pg_temp.claims(:'sa_id') is not null as x \gset
  select coalesce((select id::text from public.hr_company_wfh_days where wfh_date = :'day1'::date and is_active), '00000000-0000-0000-0000-000000000000') as wfh_id \gset
  select pg_temp.try(format('select public.hr_save_company_wfh_day(%L, %L, null, %L)', 'Rehearsal 070 moved', :'day1', :'wfh_id')) as r10 \gset
  select pg_temp.try(format('select public.hr_cancel_company_wfh_day(%L)', :'wfh_id')) as r11 \gset
  select pg_temp.try(format('select public.hr_cancel_company_wfh_day(%L)', :'wfh_id')) as r12 \gset
  reset role;
  select pg_temp.rec('Super admin edits it', :'r10' like 'OK%', :'r10');
  select pg_temp.rec('Super admin cancels it (kept, inactive)', :'r11' like 'OK%'
    and exists (select 1 from public.hr_company_wfh_days where id = :'wfh_id'::uuid and not is_active), :'r11');
  select pg_temp.rec('Cancelling twice is refused', :'r12' like 'P0002%', :'r12');

  -- 13. Each change is audited, by the super admin
  select coalesce(string_agg(action, ',' order by id), '') as audit_actions,
         count(*) filter (where actor_id is distinct from :'sa_id'::uuid) as audit_other
  from public.attendance_audit_log where id > :audit_mark and action like 'COMPANY_WFH_%' \gset
  select pg_temp.rec('Changes are audited (created, updated, cancelled)',
    :'audit_actions' = 'COMPANY_WFH_CREATED,COMPANY_WFH_UPDATED,COMPANY_WFH_CANCELLED' and :audit_other = 0, :'audit_actions');

  -- 14. Anonymous callers get nothing
  set local role anon;
  select pg_temp.try('select 1 from public.hr_company_wfh_days') as r14 \gset
  select pg_temp.try(format('select public.hr_save_company_wfh_day(%L, %L)', 'Rehearsal 070 anon', :'day2')) as r14b \gset
  reset role;
  select pg_temp.rec('Anon cannot read or add', :'r14' like '42501%' and :'r14b' like '42501%', :'r14' || ' / ' || :'r14b');
\else
  insert into rh (name, status, detail) values ('Rehearsal', 'SKIP', 'need an active Super Admin and an active employee');
\endif

select 'RH|' || n || '|' || name || '|' || status || '|' || replace(coalesce(detail, ''), '|', '/') from rh order by n;
rollback;
