-- READ-ONLY observation of geofencing in production (after 071). One READ ONLY
-- transaction, rolled back. Prints aggregates only: no employee coordinates,
-- no accuracy or distance per person (only counts and ranges per outcome).
-- Lines: OB|<section>|<text>
\set ON_ERROR_STOP on
begin transaction read only;
set local statement_timeout = '60s';

-- Cut-off: when 071 went live (first moment check-ins could be location-checked).
\if :{?since}
\else
  \set since '2026-12-18 08:32:00+00'
\endif

with s as (select timezone as tz, weekly_off_days from public.hr_settings where id),
     d as (select (now() at time zone (select tz from s))::date as today)
select 'OB|context|today ' || (select today from d) || ' (' || (select tz from s) || '), weekly off days ' || (select weekly_off_days::text from s)
       || ', observing since ' || :'since';

-- 1. Release ---------------------------------------------------------------
select 'OB|release|071 rows ' || count(*) filter (where version = '071') || ', latest ' || max(version)
from supabase_migrations.schema_migrations;
select 'OB|release|1-argument check-in goes through the new function: '
       || (prosrc like '%attendance_check_in_with_location%')::text
from pg_proc where oid = to_regprocedure('public.attendance_check_in(uuid)');

-- 2. Policy, lock, retention ---------------------------------------------------
select 'OB|policy|enforcement ' || enforcement_enabled::text || ', accuracy max ' || gps_accuracy_max_m
       || ' m, retention ' || location_retention_days || ' days, lock constraint '
       || (exists (select 1 from pg_constraint where conname = 'hr_geofence_policy_enforcement_disabled'))::text
from public.hr_geofence_policy;
select 'OB|retention|cron job ' || coalesce((select jobname || ' "' || schedule || '" active ' || active::text
         from cron.job where jobname = 'attendance-location-retention'), 'MISSING');
select 'OB|retention|last run ' || coalesce((select r.status || ' at ' || r.start_time::text
         from cron.job_run_details r join cron.job j on j.jobid = r.jobid
         where j.jobname = 'attendance-location-retention' order by r.start_time desc limit 1), 'none yet');
select 'OB|retention|rows with coordinates older than retention: '
       || (select count(*) from public.attendance_location_checks c, public.hr_geofence_policy p
           where c.latitude is not null and c.created_at < now() - make_interval(days => p.location_retention_days))
       || ' checks, '
       || (select count(*) from public.attendance_sessions x, public.hr_geofence_policy p
           where x.check_in_latitude is not null and coalesce(x.check_in_location_checked_at, x.check_in_at) < now() - make_interval(days => p.location_retention_days))
       || ' sessions';

-- 3. Office ----------------------------------------------------------------------
select 'OB|office|active offices ' || count(*) filter (where is_active) || ', total ' || count(*) from public.hr_office_locations;
select 'OB|office|' || name || ' | ' || latitude || ', ' || longitude || ' | radius ' || radius_m || ' m | active ' || is_active::text
       || ' | saved ' || to_char(updated_at, 'YYYY-MM-DD HH24:MI')
from public.hr_office_locations order by is_active desc, updated_at desc;

-- 4. Classification (active employees who can check in) -------------------------
with emp as (
select p.id, coalesce(h.employee_code, '?') as code, p.role::text as role,
       coalesce(private.work_mode_on(p.id, (now() at time zone (select timezone from public.hr_settings where id))::date)::text, 'NONE') as mode,
       exists (select 1 from public.hr_work_arrangements a where a.user_id = p.id) as has_row,
       (select string_agg(weekday::text, ',' order by weekday) from public.hr_hybrid_remote_days r where r.user_id = p.id) as remote_days
from public.profiles p left join public.hr_employee_profiles h on h.user_id = p.id
where p.is_active and p.role <> 'SUPER_ADMIN')
select 'OB|classification|active non-SA accounts ' || sum(n) || ': ' || string_agg(mode || ' ' || n, ', ' order by mode)
from (select mode, count(*) n from emp group by mode) t;
with emp as (
select p.id, coalesce(h.employee_code, '?') as code, p.role::text as role,
       coalesce(private.work_mode_on(p.id, (now() at time zone (select timezone from public.hr_settings where id))::date)::text, 'NONE') as mode,
       exists (select 1 from public.hr_work_arrangements a where a.user_id = p.id) as has_row,
       (select string_agg(weekday::text, ',' order by weekday) from public.hr_hybrid_remote_days r where r.user_id = p.id) as remote_days
from public.profiles p left join public.hr_employee_profiles h on h.user_id = p.id
where p.is_active and p.role <> 'SUPER_ADMIN')
select 'OB|classification|' || mode || ': ' || string_agg(code || case when not has_row then ' (default)' else '' end
       || case when remote_days is not null then ' [remote days ' || remote_days || ']' else '' end, ', ' order by code)
from emp group by mode order by mode;
with emp as (
select p.id, coalesce(h.employee_code, '?') as code, p.role::text as role,
       coalesce(private.work_mode_on(p.id, (now() at time zone (select timezone from public.hr_settings where id))::date)::text, 'NONE') as mode,
       exists (select 1 from public.hr_work_arrangements a where a.user_id = p.id) as has_row,
       (select string_agg(weekday::text, ',' order by weekday) from public.hr_hybrid_remote_days r where r.user_id = p.id) as remote_days
from public.profiles p left join public.hr_employee_profiles h on h.user_id = p.id
where p.is_active and p.role <> 'SUPER_ADMIN')
select 'OB|classification|HYBRID without remote days: ' || count(*) filter (where mode = 'HYBRID' and remote_days is null)
       || '; remote days set on non-HYBRID: ' || count(*) filter (where mode <> 'HYBRID' and remote_days is not null)
       || '; by role: ' || (select string_agg(role || ' ' || n, ', ') from (select role, count(*) n from emp group by role) r)
from emp;
select 'OB|classification|future-dated arrangement changes: ' || count(*)
from public.hr_work_arrangements a where a.effective_from > (now() at time zone (select timezone from public.hr_settings where id))::date;

-- 5. Location checks (aggregates, no coordinates) -------------------------------
select 'OB|checks|total ' || count(*) || ', since 071 ' || count(*) filter (where created_at >= :'since'::timestamptz)
       || ', employees ' || count(distinct user_id) || ', first ' || coalesce(min(created_at)::text, '-') || ', last ' || coalesce(max(created_at)::text, '-')
from public.attendance_location_checks;
select 'OB|checks|' || outcome || ' / ' || coalesce(reason, '(no reason)') || ' / ' || coalesce(work_mode::text, '-')
       || ': ' || count(*) || ' (with coordinates ' || count(*) filter (where latitude is not null)
       || ', accuracy ' || coalesce(round(min(accuracy_m))::text || '-' || round(max(accuracy_m))::text || ' m', 'n/a')
       || ', distance ' || coalesce(round(min(distance_m))::text || '-' || round(max(distance_m))::text || ' m', 'n/a')
       || ', enforced ' || count(*) filter (where enforced) || ', no session ' || count(*) filter (where session_id is null) || ')'
from public.attendance_location_checks group by outcome, reason, work_mode order by outcome, reason;
select 'OB|privacy|refused/failed/bypassed checks with coordinates: '
       || count(*) filter (where latitude is not null and outcome <> 'LOCATION_CHECK_PASSED')
       || '; passed checks without coordinates: ' || count(*) filter (where latitude is null and outcome = 'LOCATION_CHECK_PASSED')
from public.attendance_location_checks;
select 'OB|privacy|sessions with coordinates but not PASSED: '
       || count(*) filter (where check_in_latitude is not null and check_in_location_status is distinct from 'PASSED')
       || '; audit entries holding coordinates: '
       || (select count(*) from public.attendance_audit_log where details ?| array['latitude', 'longitude', 'lat', 'lng'])
from public.attendance_sessions;
select 'OB|checks|per employee since 071: ' || coalesce(string_agg(code || ' ' || n || ' (' || outcomes || ')', '; ' order by code), 'none')
from (select coalesce(h.employee_code, '?') code, count(*) n,
             string_agg(distinct coalesce(c.reason, c.outcome), ',') outcomes
      from public.attendance_location_checks c left join public.hr_employee_profiles h on h.user_id = c.user_id
      where c.created_at >= :'since'::timestamptz group by 1) t;

-- 6. Sessions since 071 ------------------------------------------------------------
select 'OB|sessions|since 071: ' || count(*) || ', with location status ' || count(*) filter (where check_in_location_status is not null)
       || ', WITHOUT location status ' || count(*) filter (where check_in_location_status is null)
       || ', by Super Admins ' || count(*) filter (where user_id in (select id from public.profiles where role = 'SUPER_ADMIN'))
       || '; statuses: ' || coalesce((select string_agg(st || ' ' || n, ', ') from (select coalesce(check_in_location_status, 'none') st, count(*) n
            from public.attendance_sessions where check_in_at >= :'since'::timestamptz group by 1) t), '-')
from public.attendance_sessions where check_in_at >= :'since'::timestamptz;
select 'OB|sessions|open now ' || count(*) filter (where check_out_at is null)
       || ', open longer than 16 h ' || count(*) filter (where check_out_at is null and check_in_at < now() - interval '16 hours')
       || ', closed sessions longer than 16 h in last 30 days ' || count(*) filter (where check_out_at is not null and check_out_at - check_in_at > interval '16 hours' and check_in_at > now() - interval '30 days')
from public.attendance_sessions;

-- 7. Bypass inputs ---------------------------------------------------------------
select 'OB|wfh|approved individual WFH covering today or later: ' || count(*) filter (where status = 'APPROVED')
       || ', pending: ' || count(*) filter (where status = 'PENDING')
from public.hr_leave_applications
where leave_type = 'WFH' and end_date >= (now() at time zone (select timezone from public.hr_settings where id))::date;
select 'OB|wfh|company WFH days today or later: ' || coalesce(string_agg(wfh_date::text, ', ' order by wfh_date), 'none')
from public.hr_company_wfh_days where is_active and wfh_date >= (now() at time zone (select timezone from public.hr_settings where id))::date;
select 'OB|holidays|upcoming: ' || coalesce(string_agg(holiday_date::text, ', ' order by holiday_date), 'none')
from public.hr_public_holidays where is_active and holiday_date >= (now() at time zone (select timezone from public.hr_settings where id))::date;

rollback;
