<#
  READ-ONLY geofencing observation for PRODUCTION (xvendwapsifzzftukmqa), after 071.
  Runs scripts\release\observe-geofence.sql in one READ ONLY transaction that is rolled back.
  Changes nothing. Prints aggregates only (no employee coordinates).

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\observe-production-geofence.ps1

  The password is asked hidden, kept only in this process and removed at the end.
  Log: %USERPROFILE%\TaskManagement-Backups\geofence-observe\observe-<time>.log
#>
$ErrorActionPreference = "Stop"
$Ref = "xvendwapsifzzftukmqa"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\geofence-observe"
New-Item -ItemType Directory -Force $dir | Out-Null
$log = Join-Path $dir ("observe-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "observe-geofence"

try {
  Log "Geofence observation (read-only) on $Ref via $pgHost at $(Get-Date -Format s)"
  $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\observe-geofence.sql") 2>&1
  $code = $LASTEXITCODE
  $ob = @($out | Where-Object { "$_" -like "OB|*" })
  foreach ($r in $ob) { $p = "$r".Split("|", 3); Log ("  {0,-15} {1}" -f $p[1], $p[2]) }
  if ($code -ne 0) { Log "Observation did not complete (nothing was changed):`n$($out | Where-Object { "$_" -notlike 'OB|*' } | Out-String)"; exit 3 }
  Log "Done ($($ob.Count) lines). Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
}
