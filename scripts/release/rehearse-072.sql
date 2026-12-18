-- Production rehearsal for 072 (run by apply-production-072.ps1 AFTER 072 is
-- applied). ONE transaction, ALWAYS rolled back: enforcement is switched ON
-- and OFF inside it only, so production never sees enforcement on. Every
-- arrangement, schedule, leave, company WFH day, session, location check,
-- history and audit row made here disappears. No accounts are created.
-- One real employee (no leave around today) is replayed through every
-- scenario; their own recent sessions are set aside inside the transaction only.
-- Result lines: RH|<n>|<check>|PASS / FAIL / SKIP|<detail>.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local statement_timeout = '120s';

select coalesce((select id::text from public.profiles where is_active and role = 'SUPER_ADMIN' order by id limit 1), '') as sa_id \gset
select coalesce((select id::text from public.profiles where is_active and role = 'ADMIN' order by id limit 1), '') as admin_id \gset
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
create function pg_temp.sw(enabled boolean, reason text) returns jsonb language plpgsql as $f$
begin
  return public.hr_set_geofence_enforcement(enabled, reason);
exception when others then
  return jsonb_build_object('error', sqlstate, 'message', sqlerrm);
end $f$;
grant execute on function pg_temp.try(text), pg_temp.ci(uuid, numeric, numeric, numeric, text), pg_temp.sw(boolean, text) to authenticated, anon;
create function pg_temp.claims(uid text) returns text language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true)
$f$;
grant execute on function pg_temp.claims(text) to authenticated;
create function pg_temp.rec(name text, ok boolean, detail text) returns void language sql as $f$
  insert into rh (name, status, detail) values (name, case when coalesce(ok, false) then 'PASS' else 'FAIL' end, detail)
$f$;

\if :can_run
  select (now() at time zone private.workspace_timezone(:'ws_id'::uuid))::date::text as wd \gset
  select extract(dow from :'wd'::date)::int as dow \gset
  select coalesce(max(id), 0) as audit_mark from public.attendance_audit_log \gset

  -- Set aside (in this transaction only) the employee's open and recent sessions
  -- and any real company WFH day on the date.
  update public.attendance_sessions set check_out_at = coalesce(check_out_at, check_in_at), work_date = work_date - 36500
  where user_id = :'emp_id'::uuid and (check_out_at is null or work_date >= :'wd'::date - 1);
  update public.hr_company_wfh_days set is_active = false where wfh_date = :'wd'::date and is_active;

  -- 1. Starting point: off, no lock constraint, guard present
  select pg_temp.rec('Enforcement is off after the migration',
    (select not enforcement_enabled from public.hr_geofence_policy)
    and not exists (select 1 from pg_constraint where conname = 'hr_geofence_policy_enforcement_disabled')
    and exists (select 1 from pg_trigger where tgname = 'guard_geofence_policy'), 'off, guarded');

  -- 2. Direct writes cannot switch it (as the table owner)
  select pg_temp.try('update public.hr_geofence_policy set enforcement_enabled = not enforcement_enabled') as r2 \gset
  select pg_temp.rec('Direct UPDATE cannot bypass the switch', :'r2' like '42501%', :'r2');

  -- 3. Enabling without an active office is rejected (offices set aside in this transaction only)
  create temporary table office_set_aside as select id from public.hr_office_locations where is_active;
  update public.hr_office_locations set is_active = false where id in (select id from office_set_aside);
  set local role authenticated;
  select pg_temp.claims(:'sa_id') is not null as x \gset
  select pg_temp.sw(true, 'Rehearsal 072 without office') as r3 \gset
  reset role;
  select pg_temp.rec('Enabling without an active office is rejected', :'r3'::jsonb ->> 'error' = '22023', :'r3');
  update public.hr_office_locations set is_active = true where id in (select id from office_set_aside);
  select (select count(*) from public.hr_office_locations where is_active) = 0 as need_office \gset
  \if :need_office
    insert into public.hr_office_locations (name, latitude, longitude, radius_m) values ('Rehearsal 072 office', 12.971599, 77.594566, 100);
  \endif
  select name as oname, latitude::text as olat, longitude::text as olng, radius_m as orad from public.hr_office_locations where is_active \gset
  select (:'olat'::numeric + 0.0004)::text as in_lat, (:'olat'::numeric + case when :'olat'::numeric > 80 then -0.02 else 0.02 end)::text as out_lat \gset

  -- 4-6. Who may switch; the reason is mandatory
  set local role authenticated;
  select pg_temp.claims(coalesce(nullif(:'admin_id', ''), :'emp_id')) is not null as x \gset
  select pg_temp.sw(true, 'Rehearsal 072 admin') as r4 \gset
  select pg_temp.claims(:'emp_id') is not null as x \gset
  select pg_temp.sw(true, 'Rehearsal 072 employee') as r4b \gset
  select pg_temp.claims(:'sa_id') is not null as x \gset
  select pg_temp.sw(true, '   ') as r5 \gset
  select pg_temp.sw(true, 'Rehearsal 072 activation') as r6 \gset
  reset role;
  select pg_temp.rec('An admin and an employee cannot switch enforcement', :'r4'::jsonb ->> 'error' = '42501' and :'r4b'::jsonb ->> 'error' = '42501',
    case when :'admin_id' = '' then '(no ADMIN account; employee used) ' else '' end || :'r4');
  select pg_temp.rec('A missing reason is rejected', :'r5'::jsonb ->> 'error' = '22023', :'r5');
  select pg_temp.rec('A super admin turns enforcement on with a reason',
    :'r6'::jsonb ->> 'enabled' = 'true' and :'r6'::jsonb ->> 'changed' = 'true' and (select enforcement_enabled from public.hr_geofence_policy), :'r6');

  -- Scenario: SA sets the arrangement (and schedule), the employee checks in;
  -- any session made is removed so the next scenario can run.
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

  -- 7-15. Enforced check-ins
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', :'in_lat'::numeric, :'olng'::numeric, 15, null) as r7 \gset
  select pg_temp.rec('OFFICE inside the radius checks in', (:'r7'::jsonb ->> 'ok') = 'true' and :'r7'::jsonb ->> 'enforced' = 'true', :'r7');
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', :'out_lat'::numeric, :'olng'::numeric, 15, null) as r8 \gset
  select pg_temp.rec('OFFICE outside the radius is refused', :'r8'::jsonb ->> 'code' = 'LOCATION_REFUSED' and :'r8'::jsonb ->> 'reason' = 'OUTSIDE_RADIUS', :'r8');
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', :'olat'::numeric, :'olng'::numeric, 120, null) as r9 \gset
  select pg_temp.rec('Accuracy worse than 50 m is refused', :'r9'::jsonb ->> 'reason' = 'ACCURACY_TOO_LOW' and :'r9'::jsonb ->> 'code' = 'LOCATION_REFUSED', :'r9');
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', null, null, null, 'PERMISSION_DENIED') as r10 \gset
  select pg_temp.rec('GPS permission denied is refused', :'r10'::jsonb ->> 'reason' = 'PERMISSION_DENIED' and :'r10'::jsonb ->> 'code' = 'LOCATION_REFUSED', :'r10');
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'REMOTE', '{}', null, null, null, null) as r11 \gset
  select pg_temp.rec('REMOTE checks in without GPS', (:'r11'::jsonb ->> 'ok') = 'true' and :'r11'::jsonb ->> 'reason' = 'REMOTE_ARRANGEMENT', :'r11');
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'HYBRID', array[(:dow + 1) % 7]::smallint[], :'out_lat'::numeric, :'olng'::numeric, 15, null) as r12 \gset
  select pg_temp.rec('HYBRID office day outside is refused', :'r12'::jsonb ->> 'code' = 'LOCATION_REFUSED', :'r12');
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'HYBRID', array[:dow]::smallint[], null, null, null, null) as r13 \gset
  select pg_temp.rec('HYBRID remote day checks in anywhere', (:'r13'::jsonb ->> 'ok') = 'true' and :'r13'::jsonb ->> 'reason' = 'HYBRID_REMOTE_DAY', :'r13');
  insert into public.hr_leave_applications (user_id, leave_type, start_date, end_date, working_days, reason, status, decided_by, decided_at)
  values (:'emp_id'::uuid, 'WFH', :'wd'::date, :'wd'::date, 1, 'Rehearsal 072', 'APPROVED', :'sa_id'::uuid, now());
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', null, null, null, null) as r14 \gset
  select pg_temp.rec('Approved WFH checks in anywhere', (:'r14'::jsonb ->> 'ok') = 'true' and :'r14'::jsonb ->> 'reason' = 'APPROVED_WFH', :'r14');
  delete from public.hr_leave_applications where user_id = :'emp_id'::uuid and reason = 'Rehearsal 072';
  insert into public.hr_company_wfh_days (name, wfh_date) values ('Rehearsal 072', :'wd'::date);
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', null, null, null, null) as r15 \gset
  select pg_temp.rec('Company-wide WFH checks in anywhere', (:'r15'::jsonb ->> 'ok') = 'true' and :'r15'::jsonb ->> 'reason' = 'COMPANY_WFH', :'r15');
  update public.hr_company_wfh_days set is_active = false where name = 'Rehearsal 072';

  -- 16. Super admin cannot check in
  set local role authenticated;
  select pg_temp.claims(:'sa_id') is not null as x \gset
  select pg_temp.ci(:'ws_id'::uuid, :'olat'::numeric, :'olng'::numeric, 5, null) ->> 'code' as r16 \gset
  -- 17. The last active office cannot be deactivated while on
  select pg_temp.try(format('select public.hr_set_office_location_active(%L, false)',
    (select id from public.hr_office_locations where is_active limit 1))) as r17 \gset
  reset role;
  select pg_temp.rec('Super admin cannot check in', :'r16' = '42501', :'r16');
  select pg_temp.rec('The last active office cannot be deactivated while on', :'r17' like '23514%', :'r17');

  -- 18-19. Retry: refusals then success, no duplicates; breaks and check-out unchanged
  select pg_temp.scenario(:'sa_id', :'emp_id', :'ws_id', :'wd', 'OFFICE', '{}', null, null, null, null) as x18 \gset
  set local role authenticated;
  select pg_temp.claims(:'emp_id') is not null as x \gset
  select pg_temp.ci(:'ws_id'::uuid, :'out_lat'::numeric, :'olng'::numeric, 15, null) ->> 'code' as r18a \gset
  select pg_temp.ci(:'ws_id'::uuid, :'out_lat'::numeric, :'olng'::numeric, 15, null) ->> 'code' as r18b \gset
  select pg_temp.ci(:'ws_id'::uuid, :'in_lat'::numeric, :'olng'::numeric, 15, null) ->> 'ok' as r18c \gset
  select pg_temp.ci(:'ws_id'::uuid, :'in_lat'::numeric, :'olng'::numeric, 15, null) ->> 'code' as r18d \gset
  select pg_temp.try('select public.attendance_start_break()') as r19a \gset
  select pg_temp.try('select public.attendance_end_break()') as r19b \gset
  select pg_temp.try('select public.attendance_check_out()') as r19c \gset
  reset role;
  select count(*) as today_sessions from public.attendance_sessions where user_id = :'emp_id'::uuid and work_date = :'wd'::date \gset
  select pg_temp.rec('Retrying makes exactly one session',
    :'r18a' = 'LOCATION_REFUSED' and :'r18b' = 'LOCATION_REFUSED' and :'r18c' = 'true' and :'r18d' = 'ALREADY_CHECKED_IN' and :today_sessions = 1,
    format('%s / %s / %s / %s; sessions today %s', :'r18a', :'r18b', :'r18c', :'r18d', :today_sessions));
  select pg_temp.rec('Breaks and check-out unchanged', :'r19a' like 'OK%' and :'r19b' like 'OK%' and :'r19c' like 'OK%', :'r19a' || ' / ' || :'r19b' || ' / ' || :'r19c');
  delete from public.attendance_breaks where session_id in (select id from public.attendance_sessions where user_id = :'emp_id'::uuid and work_date = :'wd'::date);
  delete from public.attendance_sessions where user_id = :'emp_id'::uuid and work_date = :'wd'::date;

  -- 20-21. Emergency disable: immediate, audited; check-in unrestricted again
  set local role authenticated;
  select pg_temp.claims(:'sa_id') is not null as x \gset
  select pg_temp.sw(false, null) as r20 \gset
  select pg_temp.claims(:'emp_id') is not null as x \gset
  select pg_temp.ci(:'ws_id'::uuid, :'out_lat'::numeric, :'olng'::numeric, 15, null) as r21 \gset
  reset role;
  select pg_temp.rec('Emergency disable works without a reason', :'r20'::jsonb ->> 'enabled' = 'false' and :'r20'::jsonb ->> 'changed' = 'true', :'r20');
  select pg_temp.rec('After disabling, an outside check-in succeeds (recorded only)',
    (:'r21'::jsonb ->> 'ok') = 'true' and :'r21'::jsonb ->> 'enforced' = 'false' and :'r21'::jsonb ->> 'reason' = 'OUTSIDE_RADIUS', :'r21');

  -- 22-24. What was stored
  select count(*) filter (where latitude is not null and outcome <> 'LOCATION_CHECK_PASSED') as refused_with_coords,
         count(*) filter (where enforced and outcome not in ('LOCATION_CHECK_PASSED', 'GEOFENCE_BYPASSED_REMOTE', 'GEOFENCE_BYPASSED_WFH') and session_id is not null) as refused_with_session,
         count(*) filter (where enforced and outcome not in ('LOCATION_CHECK_PASSED', 'GEOFENCE_BYPASSED_REMOTE', 'GEOFENCE_BYPASSED_WFH')) as refused,
         count(*) as attempts
  from public.attendance_location_checks where user_id = :'emp_id'::uuid and created_at = now() \gset
  select pg_temp.rec('Refused attempts kept, without coordinates or sessions',
    :refused >= 7 and :refused_with_coords = 0 and :refused_with_session = 0,
    format('attempts %s, refused %s, refused with coordinates %s, refused with a session %s', :attempts, :refused, :refused_with_coords, :refused_with_session));
  select string_agg(enabled::text || ':' || coalesce(reason, '-') || ':' || (changed_by = :'sa_id'::uuid)::text, ',' order by id) as hist
  from public.hr_geofence_enforcement_changes where changed_at = now() \gset
  select string_agg(action, ',' order by id) as aud from public.attendance_audit_log where id > :audit_mark and action like 'GEOFENCE_ENFORCEMENT%' \gset
  select pg_temp.rec('History and audit record both changes, by the super admin',
    :'hist' = 'true:Rehearsal 072 activation:true,false:-:true' and :'aud' = 'GEOFENCE_ENFORCEMENT_ENABLED,GEOFENCE_ENFORCEMENT_DISABLED',
    :'hist' || ' | ' || :'aud');
  select pg_temp.rec('Audit entries hold no coordinates; old 1-argument check-in gone; enforcement off',
    not exists (select 1 from public.attendance_audit_log where id > :audit_mark and details ?| array['latitude', 'longitude'])
    and to_regprocedure('public.attendance_check_in(uuid)') is null
    and (select not enforcement_enabled from public.hr_geofence_policy),
    'checked');
\else
  insert into rh (name, status, detail) values ('Rehearsal', 'SKIP', 'need an active Super Admin and an employee in a workspace with no leave around today');
\endif

select 'RH|' || n || '|' || name || '|' || status || '|' || replace(coalesce(detail, ''), '|', '/') from rh order by n;
rollback;
