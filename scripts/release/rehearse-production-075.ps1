<#
  Migration 075 -- PRODUCTION rehearsal BEFORE applying it (production at 074).
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\rehearse-production-075.ps1

  Changes nothing: for each test it opens ONE transaction, applies
  supabase\migrations\075_remove_workflow_verification.sql inside it, runs the
  test (Writing -> Creative -> Posting -> Completed with no verification,
  send-back, notices, verification lockdown) and ROLLS BACK. Then checks that
  no data, function or grant survived.
  Log: %USERPROFILE%\TaskManagement-Backups\prod-075\rehearse-<time>.log
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-075"
New-Item -ItemType Directory -Force $dir | Out-Null
$log = Join-Path $dir ("rehearse-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
$DataSql = @'
select 'tasks ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || status::text || title || coalesce(parent_task_id::text, '-'), ',' order by id)), '') from public.tasks)
    || ' | history ' || (select count(*) from public.task_status_history)
    || ' | publications ' || (select count(*) from public.task_publications)
    || ' | comments ' || (select count(*) from public.task_comments)
    || ' | attachments ' || (select count(*) from public.task_attachments)
    || ' | objects ' || (select count(*) from storage.objects)
    || ' | users ' || (select count(*) from auth.users)
    || ' | pgtap ' || (select count(*) from pg_extension where extname = 'pgtap')
    || ' | code seq ' || (select last_value from public.hr_employee_code_seq)
    || ' | notifications ' || (select count(*) || ':' || coalesce(max(created_at)::text, '') from public.notifications)
    || ' | 075 fns ' || (select count(*) from pg_proc where proname in ('notify_workflow_handoff', 'complete_published_work_item', 'block_new_verification'))
    || ' | verify grant ' || has_function_privilege('authenticated', 'public.verify_publication(uuid)', 'execute')::text
    || ' | verified_at grant ' || has_column_privilege('authenticated', 'public.task_publications', 'verified_at', 'update')::text
    || ' | publishing rule ' || (select md5(prosrc) from pg_proc where proname = 'validate_task_publishing')
    || ' | status notice ' || (select md5(prosrc) from pg_proc where proname = 'notify_task_status')
    || ' | code default ' || (select pg_get_expr(d.adbin, d.adrelid) from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum where d.adrelid = 'public.hr_employee_profiles'::regclass and a.attname = 'employee_code')
'@

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "rehearse-075"
try {
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  Log "Rehearsal of 075 on $Ref at $(Get-Date -Format s); level $level"
  if ($level -ne "074") { Log "STOP: production must be at 074 (075 not yet applied)."; exit 2 }
  # Existing records the change touches (read-only counts).
  Log ("Affected: " + (Q @'
select 'open items waiting only for verification ' || (select count(*) from public.tasks t where t.parent_task_id is null and t.workflow_type <> 'NONE' and t.status not in ('COMPLETED', 'CANCELLED')
          and exists (select 1 from public.task_publications p where p.work_item_id = t.id)
          and not exists (select 1 from public.task_publications p where p.work_item_id = t.id and p.is_required and p.published_at is null)
          and not exists (select 1 from public.tasks c where c.parent_task_id = t.id and c.stage_kind is not null and c.status not in ('COMPLETED', 'CANCELLED')))
    || ' | writing/creative stages in review ' || (select count(*) from public.tasks where parent_task_id is not null and stage_kind in ('WRITING', 'CREATIVE') and status = 'IN_REVIEW')
    || ' | publications published ' || (select count(*) from public.task_publications where published_at is not null)
    || ' | verified ' || (select count(*) from public.task_publications where verified_at is not null)
    || ' | published not verified ' || (select count(*) from public.task_publications where published_at is not null and verified_at is null)
'@))
  $before = Q $DataSql
  Log "Data before: $before"
  $migration = Get-Content -Raw -Encoding utf8 (Join-Path $root "supabase\migrations\075_remove_workflow_verification.sql")
  $total = 0; $failed = 0; $bad = $false
  foreach ($test in @("workflow_publishing.test.sql", "shared_workflow_workspace.test.sql", "remove_workflow_verification.test.sql")) {
    $body = Get-Content -Raw -Encoding utf8 (Join-Path $root "supabase\tests\database\$test")
    # One transaction: 075, then the test body (its own BEGIN removed); the test ends with ROLLBACK.
    $body = [regex]::Replace($body, '(?m)^begin;\s*$', '', 1)
    $tmp = Join-Path $env:TEMP ("rehearse-075-" + [guid]::NewGuid() + ".sql")
    [IO.File]::WriteAllText($tmp, ("begin;`n" + $migration + "`n" + $body), (New-Object Text.UTF8Encoding($false)))  # no BOM for psql
    try { $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f $tmp 2>&1; $code = $LASTEXITCODE } finally { Remove-Item $tmp -ErrorAction SilentlyContinue }
    $tap = @($out | Where-Object { "$_" -match '^(not )?ok \d+' })
    Log "-- $test"
    foreach ($t in $tap) { Log "  $t" }
    $notOk = @($tap | Where-Object { "$_" -match '^not ok' }).Count
    $total += $tap.Count; $failed += $notOk
    if ($code -ne 0 -or $tap.Count -lt 15 -or $notOk -gt 0) { $bad = $true; Log "FAILED: $test exit $code`n$($out | Out-String)" }
  }
  $after = Q $DataSql
  Log "Data after:  $after"
  if ($bad) { Log "REHEARSAL FAILED: $total checks, $failed failed"; exit 8 }
  if ($after -ne $before) { Log "REHEARSAL LEFT DATA BEHIND (report this log)."; exit 9 }
  Log "PASS: $total checks, 075 rolled back, nothing left behind. Log: $log"
} finally { Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue }
