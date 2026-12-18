<#
  Re-runs ONLY the 071 rehearsal against PRODUCTION (xvendwapsifzzftukmqa), after 071 is applied.
  Changes nothing: scripts\release\rehearse-071.sql runs in one transaction that is always
  rolled back. Afterwards this checks that no rehearsal rows remain and that the data
  fingerprint is the same as before.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\rehearse-production-071.ps1

  The password is asked hidden, kept only in this process and removed at the end.
  Log: %USERPROFILE%\TaskManagement-Backups\prod-071\rehearse-<time>.log
#>
$ErrorActionPreference = "Stop"
$Ref = "xvendwapsifzzftukmqa"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-071"
New-Item -ItemType Directory -Force $dir | Out-Null
$log = Join-Path $dir ("rehearse-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }

$DataSql = @'
select 'sessions ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || coalesce(check_out_at::text, ''), ',' order by id)), '') from public.attendance_sessions)
    || ' | breaks ' || (select count(*) from public.attendance_breaks)
    || ' | audit ' || (select count(*) from public.attendance_audit_log)
    || ' | leave ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || status::text, ',' order by id)), '') from public.hr_leave_applications)
    || ' | arrangements ' || (select count(*) from public.hr_work_arrangements)
    || ' | hybrid days ' || (select count(*) from public.hr_hybrid_remote_days)
    || ' | offices ' || (select count(*) from public.hr_office_locations)
    || ' | company wfh ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || is_active::text, ',' order by id)), '') from public.hr_company_wfh_days)
    || ' | location checks ' || (select count(*) from public.attendance_location_checks)
    || ' | notifications ' || (select count(*) from public.notifications)
    || ' | policy ' || (select enforcement_enabled::text from public.hr_geofence_policy)
'@

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "rehearse-071"

try {
  Log "Rehearsal of 071 on $Ref via $pgHost at $(Get-Date -Format s)"
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  Log "Level: $level"
  if ($level -ne "071") { Log "STOP: production is not at 071. Nothing was run."; exit 2 }
  $before = Q $DataSql
  Log "Data before: $before"
  Log "== Rehearsal (one transaction, always rolled back)"
  $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\rehearse-071.sql") 2>&1
  $rCode = $LASTEXITCODE
  $rh = @($out | Where-Object { "$_" -like "RH|*" })
  foreach ($r in $rh) { $p = "$r".Split("|"); Log ("  {0,-5} {1,-58} {2}" -f $p[3], $p[2], $p[4]) }
  $rFail = @($rh | Where-Object { "$_" -match '\|(FAIL|SKIP)\|' }).Count
  if ($rCode -ne 0 -or $rh.Count -lt 18) { Log "Rehearsal did not complete:`n$($out | Out-String)"; $rFail = 1 }
  $after = Q $DataSql
  Log "Data after: $after"
  if ($after -ne $before) { Log "DATA CHANGED after the rehearsal -- report this log."; $rFail = 1 }
  if ($rFail) { Log "REHEARSAL FAILED or incomplete. Log: $log"; exit 8 }
  Log "PASS: all $($rh.Count) rehearsal checks passed; data unchanged. Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
}
