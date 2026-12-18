<#
  Migration 071 (geofencing phase 3: GPS at check-in, RECORDED ONLY; enforcement stays OFF) -- PRODUCTION runner.
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\apply-production-071.ps1

  Run it BEFORE deploying the phase 3 app (the check-in screen calls the new functions).
  The app already deployed keeps working: attendance_check_in(uuid) goes through the new
  function with no location. From this migration on, Super Admins cannot check in.
  Stops at the first problem. Nothing is changed before step 4.
    1. Confirmation phrase, session-pooler host, database password (hidden; kept
       only in this process, removed at the end, never logged).
    2. Pre-flight, read-only:
         - identity: .env.local points to this project; connected as postgres;
         - the 071 file is byte-identical to the pinned release commit;
         - level: 068-070 recorded, latest is 070, no 071 row;
         - prerequisites exist; none of 071's objects exist yet; attendance_check_in(uuid) is 033's;
         - the audit-action CHECK is exactly 070's list and every audit row fits 071's list;
         - geofence enforcement is off (069's lock);
         - foreign keys: none missing; the API does not expose "private";
         - snapshot of policies, triggers, privileges, columns and EVERY function
           body outside 071's new objects and the replaced attendance_check_in(uuid);
         - fingerprint of attendance, leave, holidays, settings and geofence data.
    3. Backup: pg_dump (custom) of public, private and supabase_migrations,
       verified with pg_restore --list. No verified backup = no migration.
    4. Applies 071 and its schema_migrations row in ONE transaction, then reloads the API schema cache.
    5. Verifies the new table and columns, function privileges, the 1-argument wrapper,
       audit actions, enforcement still off, check-out and break RPCs, snapshot and data.
    6. Rehearsal (scripts\release\rehearse-071.sql), ALWAYS rolled back, replaying every
       check-in scenario with one real employee; then checks nothing survived.
  Logs and the backup go to %USERPROFILE%\TaskManagement-Backups\prod-071\ (never the repo).
  Rollback (NOT run here): supabase\rollbacks\071_attendance_gps_check_in.down.sql.
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 071 TO PRODUCTION"
$Commit = "b0b146f"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-071"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "apply-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
function Stop-Run([string]$m, [int]$code) { Log "STOP: $m Nothing was changed."; exit $code }
function Actions([string]$def) { return (([regex]::Matches($def, "'([A-Z_]+)'") | ForEach-Object { $_.Groups[1].Value }) | Sort-Object -Unique) -join "," }

$M071 = "supabase\migrations\071_attendance_gps_check_in.sql"
$NewTables = "'hr_hybrid_remote_days'"
$NewFns = "'attendance_check_in_with_location','attendance_check_in_requirement','hr_set_hybrid_remote_days','check_in_location_rule','attendance_check_in'"
$NewCols = "'reason','enforced'"
$Actions070 = (@("BREAK_END", "BREAK_START", "CHECK_IN", "CHECK_OUT", "COMPANY_WFH_CANCELLED", "COMPANY_WFH_CREATED", "COMPANY_WFH_UPDATED",
  "GEOFENCE_BYPASSED_REMOTE", "GEOFENCE_BYPASSED_WFH", "GPS_ACCURACY_REJECTED", "HOLIDAY_CANCELLED", "HOLIDAY_CREATED", "HOLIDAY_UPDATED",
  "HR_PROFILE_UPDATED", "IDENTITY_UPDATED", "LEAVE_ALLOWANCE_SET", "LEAVE_APPLIED", "LEAVE_APPROVED", "LEAVE_CANCELLED", "LEAVE_POLICY_UPDATED",
  "LEAVE_RECORDED", "LEAVE_REJECTED", "LOCATION_CHECK_FAILED", "LOCATION_CHECK_PASSED", "LOCATION_PERMISSION_DENIED", "OFFICE_LOCATION_UPDATED",
  "PAN_REVEALED", "SETTINGS_UPDATED", "WORK_ARRANGEMENT_SET") | Sort-Object -Unique) -join ","
$Actions071 = (($Actions070.Split(",") + @("HYBRID_SCHEDULE_SET")) | Sort-Object -Unique) -join ","
$AuditDefSql = "select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'public.attendance_audit_log'::regclass and conname = 'attendance_audit_log_action_check'"
$AttendanceRpcs = @("public.attendance_check_out()", "public.attendance_start_break()", "public.attendance_end_break()")
$RpcSql = "select string_agg(p.oid::regprocedure::text || '=' || md5(p.prosrc) || '/' || coalesce(p.proacl::text, ''), ' ; ' order by p.oid::regprocedure::text) from pg_proc p where p.oid in (" + (($AttendanceRpcs | ForEach-Object { "to_regprocedure('$_')" }) -join ",") + ")"

# Everything 071 must NOT change (outside its new objects, its two new columns and the replaced 1-argument check-in).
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
    and c.relname not in ($NewTables) and not (c.relname = 'attendance_location_checks' and a.attname in ($NewCols))
  union all
  select 'fn|' || p.oid::regprocedure::text || '|' || coalesce(p.proacl::text, '') || '|' || p.prosecdef || '|' || coalesce(array_to_string(p.proconfig, ','), '')
         || '|' || md5(p.prosrc)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.proname not in ($NewFns)
  union all
  select 'ns|' || nspname || '|' || coalesce(nspacl::text, '') from pg_namespace where nspname in ('public', 'private')
) s
"@
$DataSql = @'
select 'sessions ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || user_id::text || workspace_id::text || work_date::text || check_in_at::text || coalesce(check_out_at::text, '-') || coalesce(check_in_location_status, '-'), ',' order by id)), '') from public.attendance_sessions)
    || ' | breaks ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || session_id::text || started_at::text || coalesce(ended_at::text, '-'), ',' order by id)), '') from public.attendance_breaks)
    || ' | audit ' || (select count(*) || ':' || coalesce(max(id), 0) from public.attendance_audit_log)
    || ' | leave ' || (select count(*) from public.hr_leave_applications)
    || ' | holidays ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || holiday_date::text || is_active::text, ',' order by id)), '') from public.hr_public_holidays)
    || ' | settings ' || (select weekly_off_days::text || '/' || scheduled_minutes || '/' || break_allowance_minutes from public.hr_settings where id)
    || ' | policy ' || (select enforcement_enabled::text || '/' || gps_accuracy_max_m || '/' || location_retention_days from public.hr_geofence_policy)
    || ' | offices ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || latitude::text || longitude::text || radius_m::text || is_active::text, ',' order by id)), '') from public.hr_office_locations)
    || ' | arrangements ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || work_mode::text || effective_from::text, ',' order by id)), '') from public.hr_work_arrangements)
    || ' | location checks ' || (select count(*) from public.attendance_location_checks)
    || ' | company wfh ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || wfh_date::text || is_active::text, ',' order by id)), '') from public.hr_company_wfh_days)
'@

Write-Host "This applies migration 071 (GPS at check-in, recorded only; enforcement stays OFF) to PRODUCTION ($Ref)."
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "release-071"

$ok = $false
try {
  Log "Production migration 071 ($Ref via $pgHost) at $(Get-Date -Format s), release commit $Commit"

  # 2. Pre-flight (read-only) -------------------------------------------------
  $envUrl = (Get-Content (Join-Path $root ".env.local") | Where-Object { $_ -match '^NEXT_PUBLIC_SUPABASE_URL=' }) -replace '^NEXT_PUBLIC_SUPABASE_URL=', ''
  if ($envUrl -notmatch [regex]::Escape("$Ref.supabase.co")) { Stop-Run ".env.local does not point to $Ref." 2 }
  $fileHash = (& git -C $root hash-object $M071.Replace('\', '/')) 2>&1
  $commitHash = (& git -C $root rev-parse "${Commit}:supabase/migrations/071_attendance_gps_check_in.sql") 2>&1
  Log "071 file: $fileHash  commit ${Commit}: $commitHash"
  if (-not $fileHash -or "$fileHash" -ne "$commitHash") { Stop-Run "the 071 file differs from commit $Commit (or the commit is missing; git fetch first)." 2 }

  $who = Q "select current_database() || ' as ' || current_user"
  Log "Identity: $who"
  if ($who -notmatch '^postgres as postgres$') { Stop-Run "not connected as postgres to the postgres database." 2 }

  if ((Q "select to_regclass('supabase_migrations.schema_migrations') is not null") -ne "t") { Stop-Run "supabase_migrations.schema_migrations is missing." 2 }
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  $rows = Q "select string_agg(version, ',' order by version) from supabase_migrations.schema_migrations where version in ('068','069','070','071')"
  Log "Level: $level  rows: $rows"
  if ($rows -ne "068,069,070") { Stop-Run "expected 068,069,070 recorded and no 071 (found: $rows)." 2 }
  if ($level -ne "070") { Stop-Run "production is not at 070 (latest: $level)." 2 }

  $missing = @()
  foreach ($r in @("public.attendance_sessions", "public.attendance_breaks", "public.attendance_audit_log", "public.profiles", "public.hr_settings",
                   "public.hr_leave_applications", "public.hr_public_holidays", "public.hr_geofence_policy", "public.hr_office_locations",
                   "public.hr_work_arrangements", "public.attendance_location_checks", "public.hr_company_wfh_days", "public.workspace_members")) {
    if ((Q "select to_regclass('$r') is not null") -ne "t") { $missing += "table $r" }
  }
  foreach ($f in @("private.log_attendance(uuid,text,text,uuid,uuid,jsonb)", "private.is_super_admin()", "private.current_user_role()",
                   "private.is_workspace_member(uuid)", "private.workspace_timezone(uuid)", "private.work_mode_on(uuid,date)",
                   "private.geofence_distance_m(double precision,double precision,double precision,double precision)",
                   "private.log_location_check(uuid,uuid,text,public.hr_work_mode,numeric,numeric,numeric,numeric,uuid,integer,uuid)",
                   "public.attendance_check_in(uuid)", "public.hr_set_work_arrangement(uuid,public.hr_work_mode,date)") + $AttendanceRpcs) {
    if ((Q "select to_regprocedure('$f') is not null") -ne "t") { $missing += "function $f" }
  }
  if ($missing.Count) { Stop-Run ("schema is missing what 071 needs:`n  " + ($missing -join "`n  ")) 2 }

  $exists = Q "select concat_ws(', ', (select string_agg(relname, ',') from pg_class where relnamespace = 'public'::regnamespace and relname in ($NewTables)),
                 (select string_agg(proname, ',') from pg_proc where pronamespace in ('public'::regnamespace, 'private'::regnamespace) and proname in ($NewFns) and proname <> 'attendance_check_in'),
                 (select string_agg(attname, ',') from pg_attribute where attrelid = 'public.attendance_location_checks'::regclass and attname in ($NewCols) and not attisdropped),
                 (select string_agg(p.oid::regprocedure::text, ',') from pg_proc p where p.proname = 'attendance_check_in' and p.pronamespace = 'public'::regnamespace and p.pronargs <> 1))"
  if ($exists) { Stop-Run "071 objects already exist: $exists" 2 }
  $checkInSrc = Q "select (prosrc like '%attendance_check_in_with_location%')::text from pg_proc where oid = to_regprocedure('public.attendance_check_in(uuid)')"
  Log "attendance_check_in(uuid) already a 071 wrapper: $checkInSrc"
  if ($checkInSrc -ne "false") { Stop-Run "attendance_check_in(uuid) is not the 033 version." 2 }

  $auditBefore = Actions (Q $AuditDefSql)
  Log "Audit actions now: $auditBefore"
  if ($auditBefore -ne $Actions070) { Stop-Run "the audit-action CHECK is not 070's list (unexpected schema difference)." 2 }
  $inList = "'" + ($Actions071.Split(",") -join "','") + "'"
  $badRows = Q "select count(*) from public.attendance_audit_log where action not in ($inList)"
  if ($badRows -ne "0") { Stop-Run "$badRows audit rows have actions outside 071's list." 2 }

  $policy = Q "select enforcement_enabled::text || '|' || (select count(*) from pg_constraint where conname = 'hr_geofence_policy_enforcement_disabled') from public.hr_geofence_policy"
  Log "Geofence enforcement|lock: $policy"
  if ($policy -ne "false|1") { Stop-Run "geofence enforcement is not off and locked ($policy)." 2 }

  $fk = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\check-foreign-keys.sql") 2>&1 | Where-Object { "$_" -like "FKSUM|*" }
  Log "Foreign keys: $fk"
  if ("$fk" -notmatch '\|missing=0\|') { Stop-Run "foreign keys are missing (run repair-production-foreign-keys.ps1 -CheckOnly)." 2 }
  $apiCfg = Q "select coalesce(array_to_string(rolconfig, ' ; '), '(none)') from pg_roles where rolname = 'authenticator'"
  if ($apiCfg -match 'pgrst\.db_schemas=[^;]*\bprivate\b') { Stop-Run "the API exposes the private schema." 2 }

  $rpcBefore = Q $RpcSql
  $snapBefore = Q $SnapSql
  $dataBefore = Q $DataSql
  Log "Attendance RPCs: $rpcBefore"
  Log "Snapshot (outside 071's objects): $snapBefore"
  Log "Data: $dataBefore"
  Log "Pre-flight passed."

  # 3. Backup ------------------------------------------------------------------
  $dump = Join-Path $dir "prod-before-071-$stamp.dump"
  Log "Backup: pg_dump public + private + supabase_migrations -> $dump"
  $out = & pg_dump --no-password --format=custom --no-owner --no-privileges --schema=public --schema=private --schema=supabase_migrations --file=$dump 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $dump) -or (Get-Item $dump).Length -eq 0) { Stop-Run "backup failed.`n$out" 3 }
  $list = & pg_restore --list $dump 2>&1
  if ($LASTEXITCODE -ne 0) { Stop-Run "backup cannot be read back.`n$($list | Out-String)" 3 }
  $entries = ($list | Where-Object { $_ -match '^\d+;' }).Count
  $tables = ($list | Where-Object { $_ -match 'TABLE DATA public ' }).Count
  $attData = ($list | Where-Object { $_ -match 'TABLE DATA public attendance_sessions ' }).Count
  $auditData = ($list | Where-Object { $_ -match 'TABLE DATA public attendance_audit_log ' }).Count
  $holData = ($list | Where-Object { $_ -match 'TABLE DATA public hr_public_holidays ' }).Count
  $migData = ($list | Where-Object { $_ -match 'TABLE DATA supabase_migrations schema_migrations' }).Count
  $size = [math]::Round((Get-Item $dump).Length / 1MB, 2)
  Log "Backup verified: $size MB, $entries entries, $tables public table-data entries, attendance_sessions=$attData, attendance_audit_log=$auditData, hr_public_holidays=$holData, schema_migrations=$migData"
  if ($entries -lt 50 -or $tables -lt 10 -or $attData -ne 1 -or $auditData -ne 1 -or $holData -ne 1 -or $migData -ne 1) { Stop-Run "backup looks incomplete." 3 }

  # 4. Apply (one transaction) -------------------------------------------------
  $tmp = Join-Path $env:TEMP "prod-mig-071-$stamp.sql"
  ("set lock_timeout = '10s';`n" + (Get-Content (Join-Path $root $M071) -Raw) +
    "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('071', 'attendance_gps_check_in', array[]::text[]);`n" +
    "notify pgrst, 'reload schema';`n") |
    Set-Content -Path $tmp -Encoding utf8
  Log "== Applying 071"
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log "FAILED 071 (rolled back; production unchanged):`n$out"; exit 5 }
  Log "OK 071 applied"
  if ($out -match 'NOTICE') { Log ($out -split "`n" | Where-Object { $_ -match 'NOTICE' } | Out-String).Trim() }

  # 5. Verification (explicit ::text casts: concat_ws would print booleans as t/f) ----
  $fail = @()
  if ((Q "select count(*) from supabase_migrations.schema_migrations where version = '071'") -ne "1") { $fail += "schema_migrations row 071" }
  $r = Q "select c.relrowsecurity::text || '|' || has_table_privilege('authenticated', c.oid, 'SELECT')::text || '|' ||
            (has_table_privilege('authenticated', c.oid, 'INSERT') or has_table_privilege('authenticated', c.oid, 'UPDATE') or has_table_privilege('authenticated', c.oid, 'DELETE') or has_table_privilege('authenticated', c.oid, 'TRUNCATE'))::text || '|' ||
            has_table_privilege('anon', c.oid, 'SELECT')::text || '|' ||
            (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname) || '|' ||
            (select count(*) from public.hr_hybrid_remote_days)
          from pg_class c where c.oid = to_regclass('public.hr_hybrid_remote_days')"
  Log "  hr_hybrid_remote_days (rls|auth select|auth write|anon select|policies|rows): $r"
  if ($r -ne "true|true|false|false|2|0") { $fail += "table hr_hybrid_remote_days security ($r)" }
  $cols = Q "select count(*) || '|' || (select count(*) from public.attendance_location_checks where reason is not null or enforced)
             from pg_attribute where attrelid = 'public.attendance_location_checks'::regclass and attname in ($NewCols) and not attisdropped"
  Log "Location-check columns present | rows using them: $cols"
  if ($cols -ne "2|0") { $fail += "location-check columns ($cols)" }
  foreach ($f in @("public.attendance_check_in_with_location(uuid,numeric,numeric,numeric,text)", "public.attendance_check_in_requirement(uuid)",
                   "public.hr_set_hybrid_remote_days(uuid,smallint[])", "public.attendance_check_in(uuid)")) {
    $r = Q "select has_function_privilege('authenticated', '$f', 'EXECUTE')::text || '|' || has_function_privilege('anon', '$f', 'EXECUTE')::text"
    if ($r -ne "true|false") { $fail += "privileges of $f ($r)" }
  }
  $r = Q "select has_function_privilege('authenticated', 'private.check_in_location_rule(uuid,date)', 'EXECUTE')::text || '|' || has_function_privilege('anon', 'private.check_in_location_rule(uuid,date)', 'EXECUTE')::text"
  if ($r -ne "false|false") { $fail += "privileges of private.check_in_location_rule ($r)" }
  $over = Q "select count(*) from pg_proc where proname = 'attendance_check_in' and pronamespace = 'public'::regnamespace"
  $wrap = Q "select (prosrc like '%attendance_check_in_with_location%')::text from pg_proc where oid = to_regprocedure('public.attendance_check_in(uuid)')"
  Log "attendance_check_in overloads: $over; 1-argument version goes through the new function: $wrap"
  if ($over -ne "1" -or $wrap -ne "true") { $fail += "attendance_check_in(uuid) ($over overloads, wrapper $wrap)" }
  $auditAfter = Actions (Q $AuditDefSql)
  Log "Audit actions after: $auditAfter"
  if ($auditAfter -ne $Actions071) { $fail += "audit-action CHECK is not 070's list + HYBRID_SCHEDULE_SET" }
  $policyAfter = Q "select enforcement_enabled::text || '|' || (select count(*) from pg_constraint where conname = 'hr_geofence_policy_enforcement_disabled') from public.hr_geofence_policy"
  if ($policyAfter -ne "false|1") { $fail += "geofence enforcement ($policyAfter)" }
  $rpcAfter = Q $RpcSql
  if ($rpcAfter -ne $rpcBefore) { $fail += "check-out / break RPCs changed" } else { Log "Check-out and break RPCs unchanged (bodies and privileges)." }
  $snapAfter = Q $SnapSql
  Log "Snapshot after: $snapAfter"
  if ($snapAfter -ne $snapBefore) { $fail += "existing policies / triggers / privileges / columns / functions changed" }
  $dataAfter = Q $DataSql
  Log "Data after: $dataAfter"
  if ($dataAfter -ne $dataBefore) { $fail += "attendance / leave / holiday / settings / geofence data changed" }
  if ($fail.Count) { Log ("VERIFY FAILED (071 is applied; report this log before anything else):`n  " + ($fail -join "`n  ")); exit 7 }
  Log "Verified: table, columns, RLS, grants, audit actions, 1-argument wrapper, enforcement off and locked, check-out/break RPCs, snapshot and data unchanged."

  # 6. Rehearsal (always rolled back) -----------------------------------------
  Log "== Rehearsal (one transaction, always rolled back)"
  $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\rehearse-071.sql") 2>&1
  $rCode = $LASTEXITCODE
  $rh = @($out | Where-Object { "$_" -like "RH|*" })
  foreach ($r in $rh) { $p = "$r".Split("|"); Log ("  {0,-5} {1,-58} {2}" -f $p[3], $p[2], $p[4]) }
  $rFail = @($rh | Where-Object { "$_" -match '\|(FAIL|SKIP)\|' }).Count
  if ($rCode -ne 0 -or $rh.Count -lt 17) { Log "Rehearsal did not complete:`n$($out | Out-String)"; $rFail = 1 }
  $left = Q "select (select count(*) from public.hr_hybrid_remote_days) + (select count(*) from public.hr_office_locations where name = 'Rehearsal 071 office') + (select count(*) from public.hr_company_wfh_days where name like 'Rehearsal 071%') + (select count(*) from public.hr_leave_applications where reason = 'Rehearsal 071')"
  Log "Rehearsal rows left after rollback: $left"
  if ($left -ne "0") { $rFail = 1 }
  if ((Q $SnapSql) -ne $snapBefore -or (Q $DataSql) -ne $dataBefore) { Log "Snapshot or data changed after the rehearsal!"; $rFail = 1 }
  if ($rFail) { Log "REHEARSAL FAILED or incomplete (071 stays applied; enforcement is off; report this log)."; exit 8 }
  $ok = $true
  Log "DONE: 071 applied, verified and rehearsed. Backup: $dump  Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
