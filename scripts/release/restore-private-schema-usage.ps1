<#
  Restores the one schema grant production lost in the database move:
      grant usage on schema private to authenticated;      (migration 002, line 23)
  Without it every security-invoker function that names private.* fails with
  "permission denied for schema private" -- create_workflow_task (all workflow
  creation) and set_task_assignees. RLS policies and triggers are not affected
  (they are stored pre-resolved), which is why the rest of the app works.
  The private schema stays unexposed by the API; no function, table or policy changes.
  Afterwards it re-runs scripts\release\rehearse-066.sql (always rolled back).
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\restore-private-schema-usage.ps1
#>
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "RESTORE PRIVATE USAGE"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }
foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "Not a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "restore-private-usage"
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-066"
New-Item -ItemType Directory -Force $dir | Out-Null
$log = Join-Path $dir ("restore-private-usage-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
try {
  Log "Restore private schema usage on $Ref at $(Get-Date -Format s)"
  Log ("Before: private ACL = '" + (Q "select coalesce(nspacl::text, '(default: owner only)') from pg_namespace where nspname = 'private'") + "'")
  Log ("Before: authenticated/anon usage = " + (Q "select has_schema_privilege('authenticated','private','USAGE')::text || '/' || has_schema_privilege('anon','private','USAGE')::text"))
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -c "set lock_timeout = '10s'; grant usage on schema private to authenticated;" 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) { Log "FAILED (nothing changed):`n$out"; exit 5 }
  $after = Q "select has_schema_privilege('authenticated','private','USAGE')::text || '/' || has_schema_privilege('anon','private','USAGE')::text"
  Log "After:  authenticated/anon usage = $after"
  if ($after -ne "true/false") { Log "VERIFY FAILED"; exit 7 }

  Log "== Rehearsal 066 (one transaction, always rolled back)"
  $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\rehearse-066.sql") 2>&1
  $rCode = $LASTEXITCODE
  $rows = @($out | Where-Object { "$_" -like "RH|*" })
  foreach ($r in $rows) { $p = "$r".Split("|"); Log ("  {0,-5} {1,-66} {2}" -f $p[3], $p[2], $p[4]) }
  $rFail = @($rows | Where-Object { "$_" -match '\|FAIL\|' }).Count
  if ($rCode -ne 0 -or $rows.Count -eq 0) { Log "Rehearsal did not complete:`n$($out | Out-String)"; $rFail = 1 }
  Log ("Leftovers after rollback: " + (Q "select count(*) from public.tasks where title like 'Rehearsal%'") + " tasks, " + (Q "select count(*) from public.project_collaborators") + " grants")
  if ($rFail) { Log "REHEARSAL FAILED -- report this log."; exit 8 }
  Log "DONE: usage restored and 066 rehearsal passed. Log: $log"
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
