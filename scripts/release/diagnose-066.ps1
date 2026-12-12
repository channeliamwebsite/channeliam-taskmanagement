<#
  READ-ONLY diagnostic for the 066 rehearsal failure ("permission denied for schema private").
  Changes nothing: every test runs inside a transaction that is rolled back.
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\diagnose-066.ps1
#>
$Ref = "xvendwapsifzzftukmqa"
foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host (same as before, e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "Not a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "diagnose-066"
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-066"
New-Item -ItemType Directory -Force $dir | Out-Null
$log = Join-Path $dir ("diagnose-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
$sql = @'
\pset pager off
\echo == schema private ACL and owner
select nspname, pg_get_userbyid(nspowner) as owner, nspacl from pg_namespace where nspname in ('private', 'public');
select r.rolname, has_schema_privilege(r.rolname, 'private', 'USAGE') as private_usage
from pg_roles r where r.rolname in ('authenticated', 'anon', 'authenticator', 'postgres', 'service_role');
\echo == owners / security of the functions involved
select p.oid::regprocedure as fn, pg_get_userbyid(p.proowner) as owner, p.prosecdef as definer, p.proconfig,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') as auth_exec
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where (n.nspname, p.proname) in (('public','create_workflow_task'), ('public','create_work_item'), ('public','create_task'),
  ('private','current_user_role'), ('private','grant_workflow_project_access'), ('private','grant_publisher_project_access'),
  ('private','can_create_task_in_project'), ('private','accessible_task_ids'), ('private','validate_task_workflow'),
  ('private','record_task_status'), ('public','list_workflow_assignable_employees'))
order by 1;
\echo == workflow tasks created recently (counts only)
select date_trunc('day', created_at)::date as day, count(*) filter (where workflow_type <> 'NONE' and stage_kind is null) as items,
       count(*) filter (where stage_kind is not null) as stages
from public.tasks where created_at > now() - interval '10 days' group by 1 order by 1;
\echo == verbose failing call (rolled back)
\set VERBOSITY verbose
begin;
select id as sa_id from public.profiles where is_active and role = 'SUPER_ADMIN' order by id limit 1 \gset
select id as om_id from public.profiles where is_active and role = 'OPERATIONAL_MANAGER' order by id limit 1 \gset
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', :'om_id', 'role', 'authenticated')::text, true) is not null as claims_set;
\echo -- 1. private.current_user_role() as OM
select private.current_user_role();
\echo -- 2. create_workflow_task as OM with no project (expected: a project error, NOT a schema error)
savepoint a;
select public.create_workflow_task(p_project_id => '00000000-0000-0000-0000-000000000000', p_title => 'diag', p_assignee_ids => array[]::uuid[], p_workflow_type => 'NEWS');
rollback to savepoint a;
\echo -- 3. same, ordinary (NONE) task
savepoint b;
select public.create_workflow_task(p_project_id => '00000000-0000-0000-0000-000000000000', p_title => 'diag', p_assignee_ids => array[]::uuid[]);
rollback to savepoint b;
rollback;
'@
$tmp = Join-Path $env:TEMP "diagnose-066.sql"
$sql | Set-Content -Path $tmp -Encoding utf8
try {
  & psql -X -v ON_ERROR_STOP=0 -f $tmp 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log
  Write-Host "`nLog: $log"
} finally {
  Remove-Item $tmp -ErrorAction SilentlyContinue
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
