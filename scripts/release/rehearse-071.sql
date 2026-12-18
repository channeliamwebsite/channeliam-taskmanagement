-- Production rehearsal for 071 (run by apply-production-071.ps1 AFTER 071 is
-- applied). ONE transaction, ALWAYS rolled back: every arrangement, schedule,
-- leave, company WFH day, office, session, location check and audit row made
-- here disappears. No accounts are created (sequences are not transactional).
-- One real employee (no leave today) is replayed through every scenario; their
-- own sessions are set aside inside the transaction only.
-- Result lines: RH|<n>|<check>|PASS / FAIL / SKIP|<detail>.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local statement_timeout = '120s';

select coalesce((select id::text from public.profiles where is_active and role = 'SUPER_ADMIN' order by id limit 1), '') as sa_id \gset
-- The employee: active, not a super admin, in a workspace, no pending/approved leave around today.
select coalesce((
  select p.id::text from public.profiles p
  join public.workspace_members m on m.user_id = p.id
  where p.is_active and p.role <> 'SUPER_ADMIN'
    and not exists (select 1 from public.hr_leave_applications l where l.user_id = p.id and l.status in ('PENDING', 'APPROVED')
                    and l.end_date >= current_date - 2 and l.start_date <= current_date + 2)
  order by (exists (select 1 from public.attendance_sessions s where s.user_id = p.id and (s.check_out_at is null or s.work_date >= current_date - 1))), p.id
  limit 1), '') as emp_id \gset
select coalesce((select m.workspace_id::text from public.workspace_members m where m.user_id = nullif(:'emp_id', '')::uuid order by m.workspace_id limit 1), '') as ws_id \gset
select (:'sa_id' <> '' and :'emp_id' <> '' and :'ws_id' <> '') as can_run \gset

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
create function pg_temp.ci(ws uuid, lat numeric, lng numeric, acc numeric, err text) returns jsonb language plpgsql as $f$
begin
  return public.attendance_check_in_with_location(ws, lat, lng, acc, err);
exception when others then
  return jsonb_build_object('ok', false, 'code', sqlstate, 'message', sqlerrm);
end $f$;
grant execute on function pg_temp.try(text), pg_temp.ci(uuid, numeric, numeric, numeric, text) to authenticated, anon;
create function pg_temp.claims(uid text) returns text language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true)
$f$;
grant execute on function pg_temp.claims(text) to authenticated;
create function pg_temp.rec(name text, ok boolean, detail text) returns void language sql as $f$
  insert into rh (name, status, detail) values (name, case when ok then 'PASS' else 'FAIL' end, detail)
$f$;

\if :can_run
  select (now() at time zone private.workspace_timezone(:'ws_id'::uuid))::date::text as wd \gset
  select extract(dow from :'wd'::date)::int as dow \gset

  -- Set aside (in this transaction only) the employee's open and recent sessions,
  -- any real company WFH day on the date, and make sure an office exists.
  update public.attendance_sessions set check_out_at = coalesce(check_out_at, check_in_at), work_date = work_date - 36500
  where user_id = :'emp_id'::uuid and (check_out_at is null or work_date >= :'wd'::date - 1);
  update public.hr_company_wfh_days set is_active = false where wfh_date = :'wd'::date and is_active;
  select (select count(*) from public.hr_office_locations where is_active) = 0 as need_office \gset
  \if :need_office
    select pg_temp.claims(:'sa_id') is not null as x \gset
    insert into public.hr_office_locations (name, latitude, longitude, radius_m) values ('Rehearsal 071 office', 12.971599, 77.594566, 100);
  \endif
  select latitude::text as olat, longitude::text as olng, radius_m as orad from public.hr_office_locations where is_active \gset
  select (:'olat'::numeric + 0.0004)::text as in_lat, (:'olat'::numeric + case when :'olat'::numeric > 80 then -0.02 else 0.02 end)::text as out_lat \gset

  -- 1-3. Super admin: cannot check in; still oversees
  set local role authenticated;
  select pg_temp.claims(:'sa_id') is not null as x \gset
  select pg_temp.ci(:'ws_id'::uuid, :'olat'::numeric, :'olng'::numeric, 5, null) ->> 'code' as r1 \gset
  select pg_temp.try(format('select public.attendance_check_in(%L)', :'ws_id')) as r2 \gset
  select pg_temp.try(format('select public.attendance_check_in_requirement(%L)', :'ws_id')) as r3a \gset
  select (select count(*) from public.attendance_location_checks) >= 0 as sa_reads \gset
  reset role;
  select pg_temp.rec('Super admin cannot check in (new RPC)', :'r1' = '42501', :'r1');
  select pg_temp.rec('Super admin cannot check in (old RPC)', :'r2' like '42501%', :'r2');
  select pg_temp.rec('Super admin still reads location checks', :'sa_reads' and :'r3a' like 'OK%', :'r3a');

  -- A scenario: SA sets the arrangement (and schedule), the employee checks in,
  -- then the rehearsal session is removed so the next scenario can run.
  create function pg_temp.scenario(sa text, emp text, ws uuid, wd date, mode text, remote smallint[], lat numeric, lng numeric, acc numeric, err text)
  returns jsonb language plpgsql as $f$
  declare r jsonb;
  begin
    perform pg_temp.claims(sa);
    set local role authenticated;
    perform public.hr_set_work_arrangement(emp::uuid, mode::public.hr_work_mode, wd);
    perform public.hr_set_hybrid_remote_days(emp::uuid, remote);
    perform pg_temp.claims(emp);
    r := pg_temp.ci(ws, lat, lng, acc, err);
    reset role;
    delete from public.attendance_breaks where session_id = (r ->> 'session_id')::uuid;
    delete from public.attendance_sessions where id = (r ->> 'session_id')::uuid;
    return r;
  end $f$;

  -- 4-5. OFFICE inside / outside the radius
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', :'in_lat'::numeric, :'olng'::numeric, 15, null) as r4 \gset
  select pg_temp.rec('OFFICE inside the radius passes', :'r4'::jsonb ->> 'location_status' = 'PASSED' and (:'r4'::jsonb ->> 'ok')::boolean, :'r4');
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', :'out_lat'::numeric, :'olng'::numeric, 15, null) as r5 \gset
  select pg_temp.rec('OFFICE outside the radius fails (recorded, not enforced)',
    :'r5'::jsonb ->> 'reason' = 'OUTSIDE_RADIUS' and (:'r5'::jsonb ->> 'ok')::boolean and (:'r5'::jsonb ->> 'enforced') = 'false', :'r5');

  -- 6. REMOTE
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'REMOTE', '{}', null, null, null, null) as r6 \gset
  select pg_temp.rec('REMOTE checks in anywhere without GPS', :'r6'::jsonb ->> 'reason' = 'REMOTE_ARRANGEMENT', :'r6');

  -- 7-8. HYBRID office day / remote day
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'HYBRID', array[(:dow + 1) % 7]::smallint[], :'out_lat'::numeric, :'olng'::numeric, 15, null) as r7 \gset
  select pg_temp.rec('HYBRID office day is geofenced', :'r7'::jsonb ->> 'reason' = 'OUTSIDE_RADIUS', :'r7');
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'HYBRID', array[:dow]::smallint[], null, null, null, null) as r8 \gset
  select pg_temp.rec('HYBRID remote day checks in anywhere', :'r8'::jsonb ->> 'reason' = 'HYBRID_REMOTE_DAY', :'r8');

  -- 9-10. Approved / pending individual WFH (an OFFICE employee)
  insert into public.hr_leave_applications (user_id, leave_type, start_date, end_date, working_days, reason, status, decided_by, decided_at)
  values (:'emp_id'::uuid, 'WFH', :'wd'::date, :'wd'::date, 1, 'Rehearsal 071', 'APPROVED', :'sa_id'::uuid, now());
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', null, null, null, null) as r9 \gset
  select pg_temp.rec('Approved WFH checks in anywhere', :'r9'::jsonb ->> 'reason' = 'APPROVED_WFH', :'r9');
  update public.hr_leave_applications set status = 'PENDING', decided_by = null, decided_at = null where user_id = :'emp_id'::uuid and reason = 'Rehearsal 071';
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', null, null, null, null) as r10 \gset
  select pg_temp.rec('Pending WFH does not bypass the geofence', :'r10'::jsonb ->> 'reason' = 'NO_LOCATION', :'r10');
  delete from public.hr_leave_applications where user_id = :'emp_id'::uuid and reason = 'Rehearsal 071';

  -- 11. Company-wide WFH
  insert into public.hr_company_wfh_days (name, wfh_date) values ('Rehearsal 071', :'wd'::date);
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', null, null, null, null) as r11 \gset
  select pg_temp.rec('Company-wide WFH checks in anywhere', :'r11'::jsonb ->> 'reason' = 'COMPANY_WFH', :'r11');
  update public.hr_company_wfh_days set is_active = false where name = 'Rehearsal 071';

  -- 12-13. Permission denied; accuracy worse than the limit
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', null, null, null, 'PERMISSION_DENIED') as r12 \gset
  select pg_temp.rec('GPS permission denied is recorded', :'r12'::jsonb ->> 'location_status' = 'PERMISSION_DENIED', :'r12');
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', :'olat'::numeric, :'olng'::numeric, 120, null) as r13 \gset
  select pg_temp.rec('Accuracy worse than 50 m is rejected', :'r13'::jsonb ->> 'reason' = 'ACCURACY_TOO_LOW', :'r13');

  -- 14-16. Old check-in, employee limits, check-out and breaks
  set local role authenticated;
  select pg_temp.claims(:'emp_id') is not null as x \gset
  select pg_temp.try(format('select public.attendance_check_in(%L)', :'ws_id')) as r14 \gset
  select pg_temp.try(format('select public.attendance_check_in(%L)', :'ws_id')) as r14b \gset
  select pg_temp.try(format('select public.hr_set_hybrid_remote_days(%L, %L::smallint[])', :'emp_id', '{1,2}')) as r15 \gset
  select pg_temp.try('select public.attendance_start_break()') as r16a \gset
  select pg_temp.try('select public.attendance_end_break()') as r16b \gset
  select pg_temp.try('select public.attendance_check_out()') as r16c \gset
  reset role;
  select pg_temp.rec('Old 1-argument check-in still works, one per day', :'r14' like 'OK%' and :'r14b' like '23505%', :'r14' || ' / ' || :'r14b');
  select pg_temp.rec('Employee cannot set hybrid remote days', :'r15' like '42501%', :'r15');
  select pg_temp.rec('Breaks and check-out unchanged', :'r16a' like 'OK%' and :'r16b' like 'OK%' and :'r16c' like 'OK%', :'r16a' || ' / ' || :'r16b' || ' / ' || :'r16c');

  -- 17-18. What was stored
  select string_agg(outcome || ':' || coalesce(reason, '-'), ',' order by created_at, id) as outcomes,
         count(*) filter (where latitude is not null) as with_coords,
         count(*) filter (where latitude is not null and outcome <> 'LOCATION_CHECK_PASSED') as refused_with_coords,
         count(*) filter (where enforced) as enforced_rows,
         count(*) as attempts,
         count(*) filter (where outcome = 'LOCATION_CHECK_PASSED') as passed,
         count(*) filter (where session_id is null) as unlinked
  from public.attendance_location_checks where user_id = :'emp_id'::uuid and created_at = now() \gset
  select pg_temp.rec('Every attempt logged; coordinates only for the passed one',
    :attempts = 11 and :passed = 1 and :with_coords = 1 and :refused_with_coords = 0 and :enforced_rows = 0,
    format('attempts %s, passed %s, with coordinates %s, refused with coordinates %s, enforced %s, without session %s: %s',
           :attempts, :passed, :with_coords, :refused_with_coords, :enforced_rows, :unlinked, :'outcomes'));
  select pg_temp.rec('Audit entries hold no coordinates, enforcement still off and locked',
    not exists (select 1 from public.attendance_audit_log where created_at = now() and details ?| array['latitude', 'longitude'])
    and (select not enforcement_enabled from public.hr_geofence_policy)
    and exists (select 1 from pg_constraint where conname = 'hr_geofence_policy_enforcement_disabled'),
    'enforcement off');
\else
  insert into rh (name, status, detail) values ('Rehearsal', 'SKIP', 'need an active Super Admin and an employee in a workspace with no leave around today');
\endif

select 'RH|' || n || '|' || name || '|' || status || '|' || replace(coalesce(detail, ''), '|', '/') from rh order by n;
rollback;
