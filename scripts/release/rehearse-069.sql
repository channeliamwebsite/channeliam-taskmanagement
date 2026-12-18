-- Production rehearsal for 069 (run by apply-production-069.ps1 AFTER 069 is
-- applied). ONE transaction, ALWAYS rolled back: the rehearsal's office,
-- arrangement, location check and audit rows never survive. Real people are
-- only picked (read-only). Result lines: RH|<n>|<check>|PASS / FAIL / SKIP|<detail>.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

select coalesce((select id::text from public.profiles where is_active and role = 'SUPER_ADMIN' order by id limit 1), '') as sa_id \gset
select coalesce((select id::text from public.profiles where is_active and role <> 'SUPER_ADMIN' order by (role = 'INDIVIDUAL') desc, id limit 1), '') as emp_id \gset
select (:'sa_id' <> '' and :'emp_id' <> '') as can_run \gset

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
  -- 1-6. An employee cannot change any geofence setting or GPS data
  set local role authenticated;
  select pg_temp.claims(:'emp_id') is not null as x \gset
  select pg_temp.try($q$select public.hr_save_office_location('Rehearsal 069', 12.97, 77.59)$q$) as r1 \gset
  select pg_temp.try(format('select public.hr_set_work_arrangement(%L, %L)', :'emp_id', 'REMOTE')) as r2 \gset
  select pg_temp.try(format('insert into public.hr_work_arrangements (user_id, work_mode, effective_from) values (%L, %L, current_date + 3650)', :'emp_id', 'REMOTE')) as r3 \gset
  select pg_temp.try($q$update public.attendance_sessions set check_in_location_status = 'PASSED', check_in_location_checked_at = now()$q$) as r4 \gset
  select pg_temp.try($q$update public.hr_geofence_policy set gps_accuracy_max_m = 500$q$) as r5 \gset
  select pg_temp.try($q$select private.log_location_check(gen_random_uuid(), null, 'LOCATION_CHECK_PASSED')$q$) as r6 \gset
  select (select count(*) from public.hr_work_arrangements where user_id <> (select auth.uid())) as other_rows,
         (select count(*) from public.hr_work_arrangements where user_id = (select auth.uid())) as own_rows,
         (select count(*) from public.hr_geofence_policy) as policy_rows \gset
  reset role;
  select pg_temp.rec('Employee cannot set the office', :'r1' like '42501%', :'r1');
  select pg_temp.rec('Employee cannot change own work arrangement (RPC)', :'r2' like '42501%', :'r2');
  select pg_temp.rec('Employee cannot insert a work arrangement directly', :'r3' like '42501%', :'r3');
  select pg_temp.rec('Employee cannot write GPS metadata on attendance', :'r4' like '42501%', :'r4');
  select pg_temp.rec('Employee cannot change the geofence policy', :'r5' like '42501%', :'r5');
  select pg_temp.rec('Employee cannot call the location-check logger', :'r6' like '42501%', :'r6');
  select pg_temp.rec('Employee reads own arrangement only (and the policy)',
    :other_rows = 0 and :own_rows >= 1 and :policy_rows = 1, format('own=%s others=%s policy=%s', :own_rows, :other_rows, :policy_rows));

  -- 7-10. Super admin manages office and arrangements
  set local role authenticated;
  select pg_temp.claims(:'sa_id') is not null as x \gset
  select pg_temp.try($q$select public.hr_save_office_location('Rehearsal 069 office', 12.971599, 77.594566)$q$) as r7 \gset
  select pg_temp.try(format('select public.hr_set_work_arrangement(%L, %L, current_date + 3650)', :'emp_id', 'HYBRID')) as r8 \gset
  select pg_temp.try(format('select public.hr_set_work_arrangement(%L, %L)', :'sa_id', 'OFFICE')) as r9 \gset
  select (select count(*) from public.hr_office_locations where is_active) as active_offices,
         coalesce((select radius_m from public.hr_office_locations where is_active), 0) as radius \gset
  reset role;
  select pg_temp.rec('Super admin sets the office (one active, 100 m)', :'r7' like 'OK%' and :active_offices = 1 and :radius = 100,
    :'r7' || format(' active=%s radius=%s', :active_offices, :radius));
  select pg_temp.rec('Super admin sets an employee arrangement (audited)',
    :'r8' like 'OK%' and exists (select 1 from public.attendance_audit_log where action = 'WORK_ARRANGEMENT_SET' and target_user_id = :'emp_id'::uuid and created_at = now()),
    :'r8');
  select pg_temp.rec('Super admins get no arrangement', :'r9' like '22023%', :'r9');

  -- 11. Employee still cannot see the office
  set local role authenticated;
  select pg_temp.claims(:'emp_id') is not null as x \gset
  select count(*) as emp_offices from public.hr_office_locations \gset
  reset role;
  select pg_temp.rec('Employee cannot read the office location', :emp_offices = 0, 'visible=' || :emp_offices);

  -- 12. Anonymous callers get nothing
  set local role anon;
  select pg_temp.try('select 1 from public.hr_work_arrangements') as r12 \gset
  select pg_temp.try($q$select public.hr_save_office_location('x', 1, 1)$q$) as r12b \gset
  reset role;
  select pg_temp.rec('Anon cannot read arrangements or call the RPCs', :'r12' like '42501%' and :'r12b' like '42501%', :'r12' || ' / ' || :'r12b');

  -- 13. Enforcement cannot be switched on, even by the owner
  select pg_temp.try('update public.hr_geofence_policy set enforcement_enabled = true') as r13 \gset
  select pg_temp.rec('Enforcement cannot be enabled', :'r13' like '23514%', :'r13');

  -- 14. A refused attempt's log is kept; its audit entry has no coordinates
  select pg_temp.try(format($q$select private.log_location_check(%L, null, 'LOCATION_CHECK_FAILED', 'OFFICE', 12.99, 77.62, 12.5, 3400, null, 100)$q$, :'emp_id')) as r14 \gset
  select pg_temp.rec('Refused attempt is logged without coordinates in the audit',
    :'r14' like 'OK%'
    and exists (select 1 from public.attendance_location_checks where user_id = :'emp_id'::uuid and outcome = 'LOCATION_CHECK_FAILED' and latitude = 12.99)
    and exists (select 1 from public.attendance_audit_log where action = 'LOCATION_CHECK_FAILED' and target_user_id = :'emp_id'::uuid
                and details ? 'distance_m' and not (details ? 'latitude')),
    :'r14');
\else
  insert into rh (name, status, detail) values ('Rehearsal', 'SKIP', 'need an active Super Admin and an active employee');
\endif

select 'RH|' || n || '|' || name || '|' || status || '|' || replace(coalesce(detail, ''), '|', '/') from rh order by n;
rollback;
