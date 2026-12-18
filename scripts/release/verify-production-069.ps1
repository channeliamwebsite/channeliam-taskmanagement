<#
  Migration 069 -- PRODUCTION verification only (069 is already applied; this never applies it).
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\verify-production-069.ps1

  Read-only except the rehearsal, which runs in ONE transaction that is ALWAYS
  rolled back (scripts\release\rehearse-069.sql). Checks:
    - 069 recorded; enforcement off and locked;
    - the four new tables: RLS on, authenticated SELECT only, no direct writes, anon nothing, 2 policies;
    - RPC privileges (authenticated yes, anon no) and private helpers (nobody);
    - rehearsal with a real Super Admin and employee: SA writes through the RPCs,
      employees cannot write anything directly or through the RPCs, anon is blocked;
    - nothing from the rehearsal survives; attendance data unchanged.
  Log: %USERPROFILE%\TaskManagement-Backups\prod-069\verify-<time>.log
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "VERIFY 069"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-069"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "verify-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }

$DataSql = @'
select 'sessions ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || user_id::text || workspace_id::text || work_date::text || check_in_at::text || coalesce(check_out_at::text, '-'), ',' order by id)), '') from public.attendance_sessions)
    || ' | breaks ' || (select count(*) from public.attendance_breaks)
    || ' | audit ' || (select count(*) || ':' || coalesce(max(id), 0) from public.attendance_audit_log)
    || ' | arrangements ' || (select count(*) || '/' || count(*) filter (where work_mode = 'OFFICE') from public.hr_work_arrangements)
    || ' | offices ' || (select count(*) from public.hr_office_locations)
    || ' | checks ' || (select count(*) from public.attendance_location_checks)
'@

Write-Host "This VERIFIES migration 069 on PRODUCTION ($Ref). It does not apply or change anything."
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }
foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "verify-069"

$ok = $false
try {
  Log "Production verification of 069 ($Ref via $pgHost) at $(Get-Date -Format s)"
  $envUrl = (Get-Content (Join-Path $root ".env.local") | Where-Object { $_ -match '^NEXT_PUBLIC_SUPABASE_URL=' }) -replace '^NEXT_PUBLIC_SUPABASE_URL=', ''
  if ($envUrl -notmatch [regex]::Escape("$Ref.supabase.co")) { Log "STOP: .env.local does not point to $Ref."; exit 2 }
  $who = Q "select current_database() || ' as ' || current_user"
  Log "Identity: $who"
  if ($who -notmatch '^postgres as postgres$') { Log "STOP: not connected as postgres."; exit 2 }

  $fail = @()
  if ((Q "select count(*) from supabase_migrations.schema_migrations where version = '069'") -ne "1") { $fail += "069 is not recorded" }
  foreach ($t in @("hr_geofence_policy", "hr_office_locations", "hr_work_arrangements", "attendance_location_checks")) {
    # Explicit ::text casts, so booleans read 'true' / 'false'.
    $r = Q "select c.relrowsecurity::text || '|' || has_table_privilege('authenticated', c.oid, 'SELECT')::text || '|' ||
              (has_table_privilege('authenticated', c.oid, 'INSERT') or has_table_privilege('authenticated', c.oid, 'UPDATE')
               or has_table_privilege('authenticated', c.oid, 'DELETE') or has_table_privilege('authenticated', c.oid, 'TRUNCATE'))::text || '|' ||
              (has_table_privilege('anon', c.oid, 'SELECT') or has_table_privilege('anon', c.oid, 'INSERT')
               or has_table_privilege('anon', c.oid, 'UPDATE') or has_table_privilege('anon', c.oid, 'DELETE'))::text || '|' ||
              (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname)::text
            from pg_class c where c.oid = to_regclass('public.$t')"
    Log "  $t (rls|auth select|auth write|anon any|policies): $r"
    if ($r -ne "true|true|false|false|2") { $fail += "table $t security ($r)" }
  }
  $pol = Q "select string_agg(tablename || ':' || policyname || ':' || permissive || ':' || cmd, ' ; ' order by tablename, policyname) from pg_policies
            where schemaname = 'public' and tablename in ('hr_geofence_policy','hr_office_locations','hr_work_arrangements','attendance_location_checks')"
  Log "Policies: $pol"
  foreach ($f in @("public.hr_save_office_location(text,numeric,numeric,integer,uuid)", "public.hr_set_office_location_active(uuid,boolean)", "public.hr_set_work_arrangement(uuid,public.hr_work_mode,date)")) {
    $r = Q "select has_function_privilege('authenticated', '$f', 'EXECUTE')::text || '|' || has_function_privilege('anon', '$f', 'EXECUTE')::text"
    Log "  $f (authenticated|anon): $r"
    if ($r -ne "true|false") { $fail += "privileges of $f ($r)" }
  }
  foreach ($f in @("private.work_mode_on(uuid,date)", "private.log_location_check(uuid,uuid,text,public.hr_work_mode,numeric,numeric,numeric,numeric,uuid,integer,uuid)",
                   "private.purge_expired_attendance_locations(timestamp with time zone)", "private.geofence_distance_m(double precision,double precision,double precision,double precision)")) {
    $r = Q "select has_function_privilege('authenticated', '$f', 'EXECUTE')::text || '|' || has_function_privilege('anon', '$f', 'EXECUTE')::text"
    Log "  $f (authenticated|anon): $r"
    if ($r -ne "false|false") { $fail += "privileges of $f ($r)" }
  }
  $policy = Q "select enforcement_enabled::text || '|' || gps_accuracy_max_m || '|' || location_retention_days from public.hr_geofence_policy"
  Log "Policy (enforcement|accuracy|retention): $policy"
  if ($policy -ne "false|50|90") { $fail += "geofence policy ($policy)" }
  $dataBefore = Q $DataSql
  Log "Data: $dataBefore"

  Log "== Rehearsal (one transaction, always rolled back)"
  $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\rehearse-069.sql") 2>&1
  $rCode = $LASTEXITCODE
  $rh = @($out | Where-Object { "$_" -like "RH|*" })
  foreach ($r in $rh) { $p = "$r".Split("|"); Log ("  {0,-5} {1,-58} {2}" -f $p[3], $p[2], $p[4]) }
  if ($rCode -ne 0 -or $rh.Count -lt 14) { Log "Rehearsal did not complete:`n$($out | Out-String)"; $fail += "rehearsal incomplete" }
  if (@($rh | Where-Object { "$_" -match '\|(FAIL|SKIP)\|' }).Count) { $fail += "rehearsal checks failed" }
  $dataAfter = Q $DataSql
  Log "Data after rehearsal: $dataAfter"
  if ($dataAfter -ne $dataBefore) { $fail += "data changed after the rolled-back rehearsal" }

  if ($fail.Count) { Log ("VERIFY FAILED:`n  " + ($fail -join "`n  ")); exit 7 }
  $ok = $true
  Log "DONE: 069 verified on production (security, privileges, policy, rehearsal). Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
