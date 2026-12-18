<#
  Migration 069 (geofencing phase 1: database foundation, enforcement OFF) -- PRODUCTION runner.
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\apply-production-069.ps1

  Stops at the first problem. Nothing is changed before step 4.
    1. Confirmation phrase, session-pooler host, database password (hidden; kept
       only in this process, removed at the end, never logged).
    2. Pre-flight, read-only:
         - identity: .env.local points to this project; connected as postgres;
         - the 069 file is byte-identical to commit 86b18a1;
         - level: 066-068 recorded, latest is 068, no 069 row;
         - prerequisites exist; none of 069's objects exist yet;
         - the audit-action CHECK is exactly 052's list and every audit row fits 069's list;
         - foreign keys: none missing; the API does not expose "private";
         - snapshot of policies, triggers, privileges, columns and EVERY function
           body outside 069's new objects (compared again afterwards);
         - fingerprint of attendance sessions, breaks and the audit log.
    3. Backup: pg_dump (custom) of public, private and supabase_migrations,
       verified with pg_restore --list. No verified backup = no migration.
    4. Applies 069 and its schema_migrations row in ONE transaction.
    5. Verifies tables, GPS columns, RLS, grants, function privileges, audit
       actions, policy (enforcement off), backfill, unchanged attendance RPCs,
       snapshot and data fingerprint.
    6. Rehearsal (scripts\release\rehearse-069.sql), ALWAYS rolled back, with
       real Super Admin / employee accounts; then checks nothing survived.
  Logs and the backup go to %USERPROFILE%\TaskManagement-Backups\prod-069\ (never the repo).
  Rollback (NOT run here): supabase\rollbacks\069_attendance_geofence_foundation.down.sql.
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 069 TO PRODUCTION"
$Commit = "86b18a1"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-069"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "apply-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
function Stop-Run([string]$m, [int]$code) { Log "STOP: $m Nothing was changed."; exit $code }
function Actions([string]$def) { return (([regex]::Matches($def, "'([A-Z_]+)'") | ForEach-Object { $_.Groups[1].Value }) | Sort-Object -Unique) -join "," }

$M069 = "supabase\migrations\069_attendance_geofence_foundation.sql"
$NewTables = "'hr_geofence_policy','hr_office_locations','hr_work_arrangements','attendance_location_checks'"
$NewFns = "'hr_save_office_location','hr_set_office_location_active','hr_set_work_arrangement','audit_hr_office_location','audit_hr_work_arrangement','work_mode_on','geofence_distance_m','log_location_check','purge_expired_attendance_locations'"
$NewCols = "'check_in_latitude','check_in_longitude','check_in_accuracy_m','check_in_distance_m','check_in_location_status','check_in_location_checked_at','check_in_office_location_id'"
$Actions052 = "BREAK_END,BREAK_START,CHECK_IN,CHECK_OUT,HOLIDAY_CANCELLED,HOLIDAY_CREATED,HOLIDAY_UPDATED,HR_PROFILE_UPDATED,IDENTITY_UPDATED,LEAVE_ALLOWANCE_SET,LEAVE_APPLIED,LEAVE_APPROVED,LEAVE_CANCELLED,LEAVE_POLICY_UPDATED,LEAVE_RECORDED,LEAVE_REJECTED,PAN_REVEALED,SETTINGS_UPDATED"
$Added069 = @("LOCATION_CHECK_PASSED", "LOCATION_CHECK_FAILED", "LOCATION_PERMISSION_DENIED", "GPS_ACCURACY_REJECTED", "GEOFENCE_BYPASSED_WFH", "GEOFENCE_BYPASSED_REMOTE", "OFFICE_LOCATION_UPDATED", "WORK_ARRANGEMENT_SET")
$Actions069 = (($Actions052.Split(",") + $Added069) | Sort-Object -Unique) -join ","
$AuditDefSql = "select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'public.attendance_audit_log'::regclass and conname = 'attendance_audit_log_action_check'"
$AttendanceRpcs = @("public.attendance_check_in(uuid)", "public.attendance_check_out()", "public.attendance_start_break()", "public.attendance_end_break()")
$RpcSql = "select string_agg(p.oid::regprocedure::text || '=' || md5(p.prosrc) || '/' || coalesce(p.proacl::text, ''), ' ; ' order by p.oid::regprocedure::text) from pg_proc p where p.oid in (" + (($AttendanceRpcs | ForEach-Object { "to_regprocedure('$_')" }) -join ",") + ")"

# Everything 069 must NOT change (outside its own new objects).
$SnapSql = @"
select md5(string_agg(x, E'\n' order by x)) || ' (' || count(*) || ' items)' from (
  select 'pol|' || schemaname || '.' || tablename || '|' || policyname || '|' || cmd || '|' || array_to_string(roles, ',') || '|' || coalesce(qual, '') || '|' || coalesce(with_check, '') as x
  from pg_policies where schemaname in ('public', 'private') and tablename not in ($NewTables)
  union all
  select 'trg|' || c.oid::regclass::text || '|' || t.tgname || '|' || t.tgenabled::text || '|' || t.tgfoid::regprocedure::text
  from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
  where not t.tgisinternal and n.nspname in ('public', 'private', 'auth') and c.relname not in ($NewTables)
  union all
  select 'acl|' || c.oid::regclass::text || '|' || coalesce(c.relacl::text, '') || '|' || c.relrowsecurity
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('public', 'private') and c.relkind in ('r', 'v', 'm', 'p') and c.relname not in ($NewTables)
  union all
  select 'col|' || c.oid::regclass::text || '.' || a.attname || '|' || format_type(a.atttypid, a.atttypmod) || '|' || a.attnotnull || '|' || coalesce(a.attacl::text, '')
  from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('public', 'private') and c.relkind in ('r', 'v', 'p') and a.attnum > 0 and not a.attisdropped
    and c.relname not in ($NewTables) and not (c.relname = 'attendance_sessions' and a.attname in ($NewCols))
  union all
  select 'fn|' || p.oid::regprocedure::text || '|' || coalesce(p.proacl::text, '') || '|' || p.prosecdef || '|' || coalesce(array_to_string(p.proconfig, ','), '')
         || '|' || md5(p.prosrc)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.proname not in ($NewFns)
  union all
  select 'ns|' || nspname || '|' || coalesce(nspacl::text, '') from pg_namespace where nspname in ('public', 'private')
) s
"@
$DataSql = @'
select 'sessions ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || user_id::text || workspace_id::text || work_date::text || check_in_at::text || coalesce(check_out_at::text, '-'), ',' order by id)), '') from public.attendance_sessions)
    || ' | breaks ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || session_id::text || started_at::text || coalesce(ended_at::text, '-'), ',' order by id)), '') from public.attendance_breaks)
    || ' | audit ' || (select count(*) || ':' || coalesce(max(id), 0) from public.attendance_audit_log)
    || ' | leave ' || (select count(*) from public.hr_leave_applications)
    || ' | holidays ' || (select count(*) from public.hr_public_holidays)
    || ' | settings ' || (select weekly_off_days::text || '/' || scheduled_minutes || '/' || break_allowance_minutes from public.hr_settings where id)
'@

Write-Host "This applies migration 069 (geofencing foundation, enforcement OFF) to PRODUCTION ($Ref)."
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "release-069"

$ok = $false
try {
  Log "Production migration 069 ($Ref via $pgHost) at $(Get-Date -Format s), release commit $Commit"

  # 2. Pre-flight (read-only) -------------------------------------------------
  $envUrl = (Get-Content (Join-Path $root ".env.local") | Where-Object { $_ -match '^NEXT_PUBLIC_SUPABASE_URL=' }) -replace '^NEXT_PUBLIC_SUPABASE_URL=', ''
  if ($envUrl -notmatch [regex]::Escape("$Ref.supabase.co")) { Stop-Run ".env.local does not point to $Ref." 2 }
  $fileHash = (& git -C $root hash-object $M069.Replace('\', '/')) 2>&1
  $commitHash = (& git -C $root rev-parse "${Commit}:supabase/migrations/069_attendance_geofence_foundation.sql") 2>&1
  Log "069 file: $fileHash  commit ${Commit}: $commitHash"
  if (-not $fileHash -or "$fileHash" -ne "$commitHash") { Stop-Run "the 069 file differs from commit $Commit (or the commit is missing)." 2 }

  $who = Q "select current_database() || ' as ' || current_user"
  Log "Identity: $who"
  if ($who -notmatch '^postgres as postgres$') { Stop-Run "not connected as postgres to the postgres database." 2 }

  if ((Q "select to_regclass('supabase_migrations.schema_migrations') is not null") -ne "t") { Stop-Run "supabase_migrations.schema_migrations is missing." 2 }
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  $rows = Q "select string_agg(version, ',' order by version) from supabase_migrations.schema_migrations where version in ('066','067','068','069')"
  Log "Level: $level  rows: $rows"
  if ($rows -ne "066,067,068") { Stop-Run "expected 066,067,068 recorded and no 069 (found: $rows)." 2 }
  if ($level -ne "068") { Stop-Run "production is not at 068 (latest: $level)." 2 }

  $missing = @()
  foreach ($r in @("public.attendance_sessions", "public.attendance_breaks", "public.attendance_audit_log", "public.profiles", "public.workspaces", "public.hr_settings", "public.hr_leave_applications", "public.hr_public_holidays")) {
    if ((Q "select to_regclass('$r') is not null") -ne "t") { $missing += "table $r" }
  }
  foreach ($f in @("private.log_attendance(uuid,text,text,uuid,uuid,jsonb)", "private.is_super_admin()", "private.current_user_role()") + $AttendanceRpcs) {
    if ((Q "select to_regprocedure('$f') is not null") -ne "t") { $missing += "function $f" }
  }
  if ($missing.Count) { Stop-Run ("schema is missing what 069 needs:`n  " + ($missing -join "`n  ")) 2 }

  $exists = Q "select concat_ws(', ', (select string_agg(relname, ',') from pg_class where relnamespace = 'public'::regnamespace and relname in ($NewTables)),
                 (select string_agg(attname, ',') from pg_attribute where attrelid = 'public.attendance_sessions'::regclass and attname in ($NewCols) and not attisdropped),
                 (select string_agg(proname, ',') from pg_proc where pronamespace in ('public'::regnamespace, 'private'::regnamespace) and proname in ($NewFns)),
                 (select typname from pg_type where typname = 'hr_work_mode' and typnamespace = 'public'::regnamespace))"
  if ($exists) { Stop-Run "069 objects already exist: $exists" 2 }

  $auditBefore = Actions (Q $AuditDefSql)
  Log "Audit actions now: $auditBefore"
  if ($auditBefore -ne $Actions052) { Stop-Run "the audit-action CHECK is not 052's list (unexpected schema difference)." 2 }
  $inList = "'" + ($Actions069.Split(",") -join "','") + "'"
  $badRows = Q "select count(*) from public.attendance_audit_log where action not in ($inList)"
  if ($badRows -ne "0") { Stop-Run "$badRows audit rows have actions outside 069's list." 2 }

  $fk = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\check-foreign-keys.sql") 2>&1 | Where-Object { "$_" -like "FKSUM|*" }
  Log "Foreign keys: $fk"
  if ("$fk" -notmatch '\|missing=0\|') { Stop-Run "foreign keys are missing (run repair-production-foreign-keys.ps1 -CheckOnly)." 2 }
  $apiCfg = Q "select coalesce(array_to_string(rolconfig, ' ; '), '(none)') from pg_roles where rolname = 'authenticator'"
  if ($apiCfg -match 'pgrst\.db_schemas=[^;]*\bprivate\b') { Stop-Run "the API exposes the private schema." 2 }

  $cron = Q "select exists (select 1 from pg_extension where extname = 'pg_cron')"
  $employees = Q "select count(*) from public.profiles where role <> 'SUPER_ADMIN'"
  $rpcBefore = Q $RpcSql
  $snapBefore = Q $SnapSql
  $dataBefore = Q $DataSql
  Log "pg_cron installed: $cron; employees to backfill as OFFICE: $employees"
  Log "Attendance RPCs: $rpcBefore"
  Log "Snapshot (outside 069's objects): $snapBefore"
  Log "Data: $dataBefore"
  Log "Pre-flight passed."

  # 3. Backup ------------------------------------------------------------------
  $dump = Join-Path $dir "prod-before-069-$stamp.dump"
  Log "Backup: pg_dump public + private + supabase_migrations -> $dump"
  $out = & pg_dump --no-password --format=custom --no-owner --no-privileges --schema=public --schema=private --schema=supabase_migrations --file=$dump 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $dump) -or (Get-Item $dump).Length -eq 0) { Stop-Run "backup failed.`n$out" 3 }
  $list = & pg_restore --list $dump 2>&1
  if ($LASTEXITCODE -ne 0) { Stop-Run "backup cannot be read back.`n$($list | Out-String)" 3 }
  $entries = ($list | Where-Object { $_ -match '^\d+;' }).Count
  $tables = ($list | Where-Object { $_ -match 'TABLE DATA public ' }).Count
  $attData = ($list | Where-Object { $_ -match 'TABLE DATA public attendance_sessions ' }).Count
  $auditData = ($list | Where-Object { $_ -match 'TABLE DATA public attendance_audit_log ' }).Count
  $migData = ($list | Where-Object { $_ -match 'TABLE DATA supabase_migrations schema_migrations' }).Count
  $size = [math]::Round((Get-Item $dump).Length / 1MB, 2)
  Log "Backup verified: $size MB, $entries entries, $tables public table-data entries, attendance_sessions=$attData, attendance_audit_log=$auditData, schema_migrations=$migData"
  if ($entries -lt 50 -or $tables -lt 10 -or $attData -ne 1 -or $auditData -ne 1 -or $migData -ne 1) { Stop-Run "backup looks incomplete." 3 }

  # 4. Apply (one transaction) -------------------------------------------------
  $tmp = Join-Path $env:TEMP "prod-mig-069-$stamp.sql"
  ("set lock_timeout = '10s';`n" + (Get-Content (Join-Path $root $M069) -Raw) +
    "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('069', 'attendance_geofence_foundation', array[]::text[]);`n") |
    Set-Content -Path $tmp -Encoding utf8
  Log "== Applying 069"
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log "FAILED 069 (rolled back; production unchanged):`n$out"; exit 5 }
  Log "OK 069 applied"
  if ($out -match 'NOTICE') { Log ($out -split "`n" | Where-Object { $_ -match 'NOTICE' } | Out-String).Trim() }

  # 5. Verification ------------------------------------------------------------
  $fail = @()
  if ((Q "select count(*) from supabase_migrations.schema_migrations where version = '069'") -ne "1") { $fail += "schema_migrations row 069" }
  foreach ($t in @("hr_geofence_policy", "hr_office_locations", "hr_work_arrangements", "attendance_location_checks")) {
    $r = Q "select concat_ws('|', c.relrowsecurity, has_table_privilege('authenticated', c.oid, 'SELECT'),
              has_table_privilege('authenticated', c.oid, 'INSERT') or has_table_privilege('authenticated', c.oid, 'UPDATE') or has_table_privilege('authenticated', c.oid, 'DELETE') or has_table_privilege('authenticated', c.oid, 'TRUNCATE'),
              has_table_privilege('anon', c.oid, 'SELECT'),
              (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname))
            from pg_class c where c.oid = to_regclass('public.$t')"
    Log "  $t (rls|auth select|auth write|anon select|policies): $r"
    # concat_ws prints booleans with their output function (t/f), not as 'true'/'false'.
    if ($r -ne "t|t|f|f|2") { $fail += "table $t security ($r)" }
  }
  $cols = Q "select count(*) || '/' || (select count(*) from public.attendance_sessions where check_in_latitude is not null or check_in_location_status is not null)
             from pg_attribute where attrelid = 'public.attendance_sessions'::regclass and attname in ($NewCols) and not attisdropped"
  Log "GPS columns present / rows with GPS data: $cols"
  if ($cols -ne "7/0") { $fail += "GPS columns ($cols)" }
  foreach ($f in @("public.hr_save_office_location(text,numeric,numeric,integer,uuid)", "public.hr_set_office_location_active(uuid,boolean)", "public.hr_set_work_arrangement(uuid,public.hr_work_mode,date)")) {
    $r = Q "select has_function_privilege('authenticated', '$f', 'EXECUTE') || '|' || has_function_privilege('anon', '$f', 'EXECUTE')"
    if ($r -ne "true|false") { $fail += "privileges of $f ($r)" }
  }
  foreach ($f in @("private.work_mode_on(uuid,date)", "private.log_location_check(uuid,uuid,text,public.hr_work_mode,numeric,numeric,numeric,numeric,uuid,integer,uuid)",
                   "private.purge_expired_attendance_locations(timestamp with time zone)", "private.geofence_distance_m(double precision,double precision,double precision,double precision)")) {
    $r = Q "select has_function_privilege('authenticated', '$f', 'EXECUTE') || '|' || has_function_privilege('anon', '$f', 'EXECUTE')"
    if ($r -ne "false|false") { $fail += "privileges of $f ($r)" }
  }
  $auditAfter = Actions (Q $AuditDefSql)
  Log "Audit actions after: $auditAfter"
  if ($auditAfter -ne $Actions069) { $fail += "audit-action CHECK is not 052's list + the 8 new actions" }
  $policy = Q "select enforcement_enabled || '|' || gps_accuracy_max_m || '|' || location_retention_days || '|' || (select count(*) from pg_constraint where conname = 'hr_geofence_policy_enforcement_disabled') from public.hr_geofence_policy"
  Log "Policy (enforcement|accuracy|retention|lock): $policy"
  if ($policy -ne "false|50|90|1") { $fail += "geofence policy ($policy)" }
  $backfill = Q "select count(*) || '|' || count(*) filter (where work_mode = 'OFFICE') || '|' || (select count(*) from public.hr_office_locations) || '|' || (select count(*) from public.attendance_location_checks) from public.hr_work_arrangements"
  Log "Arrangements (all|office) | offices | location checks: $backfill"
  if ($backfill -ne "$employees|$employees|0|0") { $fail += "backfill ($backfill, expected $employees OFFICE rows)" }
  if ($cron -eq "t") {
    $job = Q "select count(*) from cron.job where jobname = 'attendance-location-retention'"
    Log "Retention job scheduled: $job"
    if ($job -ne "1") { $fail += "retention cron job" }
  }
  $rpcAfter = Q $RpcSql
  if ($rpcAfter -ne $rpcBefore) { $fail += "attendance RPCs changed" } else { Log "Attendance RPCs unchanged (bodies and privileges)." }
  $snapAfter = Q $SnapSql
  Log "Snapshot after: $snapAfter"
  if ($snapAfter -ne $snapBefore) { $fail += "existing policies / triggers / privileges / columns / functions changed" }
  $dataAfter = Q $DataSql
  Log "Data after: $dataAfter"
  if ($dataAfter -ne $dataBefore) { $fail += "attendance / leave / holiday / settings data changed" }
  if ($fail.Count) { Log ("VERIFY FAILED (069 is applied; report this log before anything else):`n  " + ($fail -join "`n  ")); exit 7 }
  Log "Verified: tables, GPS columns, RLS, grants, audit actions, enforcement off and locked, backfill, RPCs, snapshot and data unchanged."

  # 6. Rehearsal (always rolled back) -----------------------------------------
  Log "== Rehearsal (one transaction, always rolled back)"
  $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\rehearse-069.sql") 2>&1
  $rCode = $LASTEXITCODE
  $rh = @($out | Where-Object { "$_" -like "RH|*" })
  foreach ($r in $rh) { $p = "$r".Split("|"); Log ("  {0,-5} {1,-58} {2}" -f $p[3], $p[2], $p[4]) }
  $rFail = @($rh | Where-Object { "$_" -match '\|(FAIL|SKIP)\|' }).Count
  if ($rCode -ne 0 -or $rh.Count -lt 14) { Log "Rehearsal did not complete:`n$($out | Out-String)"; $rFail = 1 }
  $left = Q "select (select count(*) from public.hr_office_locations) + (select count(*) from public.attendance_location_checks) + (select count(*) from public.hr_work_arrangements where work_mode <> 'OFFICE')"
  Log "Rehearsal rows left after rollback: $left"
  if ($left -ne "0") { $rFail = 1 }
  if ((Q $SnapSql) -ne $snapBefore -or (Q $DataSql) -ne $dataBefore) { Log "Snapshot or data changed after the rehearsal!"; $rFail = 1 }
  if ($rFail) { Log "REHEARSAL FAILED or incomplete (069 stays applied; enforcement is off; report this log)."; exit 8 }
  $ok = $true
  Log "DONE: 069 applied, verified and rehearsed. Backup: $dump  Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
