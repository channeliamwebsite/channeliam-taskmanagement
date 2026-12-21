<#
  Migration 073 -- PRODUCTION rehearsal only (073 must already be applied).
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\rehearse-production-073.ps1

  Changes nothing: runs supabase\tests\database\verification_attachments.test.sql
  in ONE transaction that always rolls back, then checks no data survived.
  Log: %USERPROFILE%\TaskManagement-Backups\prod-073\rehearse-<time>.log
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-073"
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
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "rehearse-073"
try {
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  Log "Rehearsal of 073 on $Ref at $(Get-Date -Format s); level $level"
  if ($level -ne "073") { Log "STOP: production is not at 073."; exit 2 }
  $before = Q $DataSql
  Log "Data before: $before"
  $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "supabase\tests\database\verification_attachments.test.sql") 2>&1
  $code = $LASTEXITCODE
  $tap = @($out | Where-Object { "$_" -match '^(not )?ok \d+' })
  foreach ($t in $tap) { Log "  $t" }
  $notOk = @($tap | Where-Object { "$_" -match '^not ok' }).Count
  $after = Q $DataSql
  Log "Data after:  $after"
  if ($code -ne 0 -or $tap.Count -lt 20 -or $notOk -gt 0) { Log "REHEARSAL FAILED: $($tap.Count) checks, $notOk failed, exit $code`n$($out | Out-String)"; exit 8 }
  if ($after -ne $before) { Log "REHEARSAL LEFT DATA BEHIND (report this log)."; exit 9 }
  Log "PASS: $($tap.Count) checks, nothing left behind. Log: $log"
} finally { Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue }
