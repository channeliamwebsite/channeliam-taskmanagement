<#
  Migration 078 (optional priority, report submission register) -- PRODUCTION runner.
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\apply-production-078.ps1

  Run rehearse-production-078.ps1 first, and this BEFORE deploying the app
  version of branch feat/simplify-2027 (it saves tasks without a priority).
  The currently live app keeps working after 078: it always sends a priority.
  Avoid 07:00 and 09:00 IST, when the scheduled job runs.
  Stops at the first problem. Nothing is changed before step 4.
    1. Confirmation phrase, session-pooler host, database password (hidden; kept
       only in this process, removed at the end, never logged).
    2. Pre-flight, read-only: .env.local points to this project; connected as
       postgres; 078 file SHA-256; level 077; prerequisites; none of 078's
       objects exist; foreign keys complete; workspace timezones listed;
       snapshot of everything 078 must not change; data fingerprint.
    3. Backup: pg_dump (custom) of public, private and supabase_migrations,
       then really restored into a throwaway Postgres on this computer
       (verify-backup.ps1) and compared with production's tables. This takes
       about 15 seconds. No verified backup = no migration.
    4. Applies 078 and its schema_migrations row in ONE transaction.
    5. Verifies columns, functions, privileges, trigger, snapshot and data.
    6. Runs the 078 pgTAP test, ALWAYS rolled back.
  Logs and the backup go to %USERPROFILE%\TaskManagement-Backups\prod-078\ (never the repo).
  Rollback (NOT run here): supabase\rollbacks\078_optional_priority_report_submissions.down.sql
  (it refuses while tasks without a priority exist).
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 078 TO PRODUCTION"
$Sha256 = "d3aae5d0404c2abb4feb3f0509451e89a05b8a2291c39fdee7b3be3892c5a94f"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-078"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "apply-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
# Line-ending independent: git may check the file out with CRLF.
function LfHash([string]$p) {
  $t = [IO.File]::ReadAllText($p) -replace "`r`n", "`n"
  $sha = [Security.Cryptography.SHA256]::Create()
  return -join ($sha.ComputeHash((New-Object Text.UTF8Encoding($false)).GetBytes($t)) | ForEach-Object { $_.ToString("x2") })
}
function Stop-Run([string]$m, [int]$code) { Log "STOP: $m Nothing was changed."; exit $code }

$M078 = "supabase\migrations\078_optional_priority_report_submissions.sql"
$Tests = @("supabase\tests\database\optional_priority_report_submissions.test.sql")
$MinChecks = @(25)
$NewTriggers = "'capture_reporting_manager'"
$NewFns = "'capture_reporting_manager','daily_report_submissions'"
$RedefinedFns = "'create_task','create_workflow_task','create_work_item','client_report_snapshot'"
$ChangedFns = "$NewFns,$RedefinedFns"
# Privileges of the redefined functions must stay exactly as they are.
$FnAclSql = "select string_agg(oid::regprocedure::text || '|' || coalesce(proacl::text, '') || '|' || prosecdef, ' ; ' order by oid::regprocedure::text) from pg_proc where proname in ($RedefinedFns)"

# Everything 078 must NOT change (outside the priority columns, daily_reports.reporting_manager_id, its functions and trigger).
$SnapSql = @"
select md5(string_agg(x, E'\n' order by x)) || ' (' || count(*) || ' items)' from (
  select 'pol|' || schemaname || '.' || tablename || '|' || policyname || '|' || cmd || '|' || array_to_string(roles, ',') || '|' || coalesce(qual, '') || '|' || coalesce(with_check, '') as x
  from pg_policies where schemaname in ('public', 'private', 'storage')
  union all
  select 'trg|' || c.oid::regclass::text || '|' || t.tgname || '|' || t.tgenabled::text || '|' || t.tgfoid::regprocedure::text
  from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
  where not t.tgisinternal and n.nspname in ('public', 'private', 'auth') and t.tgname not in ($NewTriggers)
  union all
  select 'acl|' || c.oid::regclass::text || '|' || coalesce(c.relacl::text, '') || '|' || c.relrowsecurity
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('public', 'private') and c.relkind in ('r', 'v', 'm', 'p')
  union all
  select 'col|' || c.oid::regclass::text || '.' || a.attname || '|' || format_type(a.atttypid, a.atttypmod) || '|' || a.attnotnull || '|' || coalesce(a.attacl::text, '')
  from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('public', 'private') and c.relkind in ('r', 'v', 'p') and a.attnum > 0 and not a.attisdropped
    and not (c.relname in ('tasks', 'recurring_schedules') and a.attname = 'priority')
    and not (c.relname = 'daily_reports' and a.attname = 'reporting_manager_id')
  union all
  select 'fn|' || p.oid::regprocedure::text || '|' || coalesce(p.proacl::text, '') || '|' || p.prosecdef || '|' || coalesce(array_to_string(p.proconfig, ','), '')
         || '|' || md5(p.prosrc)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.proname not in ($ChangedFns)
  union all
  select 'ns|' || nspname || '|' || coalesce(nspacl::text, '') from pg_namespace where nspname in ('public', 'private')
  union all
  select 'bkt|' || id || '|' || public::text || '|' || coalesce(file_size_limit::text, '-') from storage.buckets
) s
"@
$DataSql = @'
select 'tasks ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || status::text || title || coalesce(parent_task_id::text, '-'), ',' order by id)), '') from public.tasks)
    || ' | history ' || (select count(*) from public.task_status_history)
    || ' | publications ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || coalesce(published_at::text, '-') || coalesce(verified_at::text, '-'), ',' order by id)), '') from public.task_publications)
    || ' | comments ' || (select count(*) from public.task_comments)
    || ' | attachments ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || file_url, ',' order by id)), '') from public.task_attachments)
    || ' | objects ' || (select count(*) from storage.objects)
    || ' | schedules ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || title || recurrence_type::text || status::text || workspace_id::text || assignee_ids::text || coalesce(days_of_week::text, '-'), ',' order by id)), '') from public.recurring_schedules)
    || ' | occurrences ' || (select count(*) from public.tasks where recurring_schedule_id is not null)
    || ' | reports ' || (select count(*) || ':' || coalesce(md5(string_agg(id::text || report_date::text || coalesce(morning_submitted_at::text, '-') || coalesce(evening_submitted_at::text, '-'), ',' order by id)), '') from public.daily_reports)
    || ' | priorities ' || (select count(priority) || '/' || count(*) from public.tasks)
'@
$TestDataSql = "select 'users ' || (select count(*) from auth.users) || ' | attachments ' || (select count(*) from public.task_attachments) || ' | objects ' || (select count(*) from storage.objects) || ' | code seq ' || (select last_value from public.hr_employee_code_seq)"


Write-Host "This applies migration 078 (optional priority, report submission register) to PRODUCTION ($Ref)."
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "release-078"

$ok = $false
try {
  Log "Production migration 078 ($Ref via $pgHost) at $(Get-Date -Format s)"

  # 2. Pre-flight (read-only) -------------------------------------------------
  $envFile = Join-Path $root ".env.local"
  if (-not (Test-Path $envFile)) { $envFile = Join-Path $root "..\.env.local" }
  $envUrl = (Get-Content $envFile | Where-Object { $_ -match '^NEXT_PUBLIC_SUPABASE_URL=' }) -replace '^NEXT_PUBLIC_SUPABASE_URL=', ''
  if ($envUrl -notmatch [regex]::Escape("$Ref.supabase.co")) { Stop-Run ".env.local does not point to $Ref." 2 }
  $fileHash = LfHash (Join-Path $root $M078)
  Log "078 file SHA-256 (LF): $fileHash (expected: $Sha256)"
  if ($fileHash -ne $Sha256) { Stop-Run "the 078 file differs from the reviewed file." 2 }

  $who = Q "select current_database() || ' as ' || current_user"
  Log "Identity: $who"
  if ($who -notmatch '^postgres as postgres$') { Stop-Run "not connected as postgres to the postgres database." 2 }

  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  Log "Level: $level"
  if ($level -ne "077") { Stop-Run "expected production at 077 (latest: $level)." 2 }

  $missing = @()
  foreach ($r in @("public.tasks", "public.recurring_schedules", "public.daily_reports", "public.profiles", "public.workspace_members")) {
    if ((Q "select to_regclass('$r') is not null") -ne "t") { $missing += "table $r" }
  }
  foreach ($f in @("private.current_user_role()", "private.client_report_snapshot(uuid,date,date,smallint)", "public.generate_first_occurrence(uuid)")) {
    if ((Q "select to_regprocedure('$f') is not null") -ne "t") { $missing += "function $f" }
  }
  if ($missing.Count) { Stop-Run ("schema is missing what 078 needs:`n  " + ($missing -join "`n  ")) 2 }

  $exists = Q "select concat_ws(', ',
      (select string_agg(proname, ',') from pg_proc where proname in ($NewFns)),
      (select string_agg(tgname, ',') from pg_trigger where tgname in ($NewTriggers)),
      (select 'daily_reports.reporting_manager_id' from information_schema.columns where table_schema = 'public' and table_name = 'daily_reports' and column_name = 'reporting_manager_id'))"
  if ($exists) { Stop-Run "078 objects already exist: $exists" 2 }
  if ((Q "select count(distinct proname) from pg_proc where proname in ($RedefinedFns)") -ne "4" -or (Q "select count(*) from pg_proc where proname in ($RedefinedFns)") -ne "4") { Stop-Run "the four functions 078 redefines do not exist exactly once each." 2 }
  # The app shows and stores company time (Asia/Kolkata). Workspaces with another timezone are listed, never changed.
  Log ("Workspaces not in Asia/Kolkata: " + (Q "select coalesce(string_agg(name || ' = ' || timezone, '; ' order by name), '(none)') from public.workspaces where timezone <> 'Asia/Kolkata'"))

  $fk = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\check-foreign-keys.sql") 2>&1 | Where-Object { "$_" -like "FKSUM|*" }
  Log "Foreign keys: $fk"
  if ("$fk" -notmatch '\|missing=0\|') { Stop-Run "foreign keys are missing (run repair-production-foreign-keys.ps1 -CheckOnly)." 2 }
  $apiCfg = Q "select coalesce(array_to_string(rolconfig, ' ; '), '(none)') from pg_roles where rolname = 'authenticator'"
  if ($apiCfg -match 'pgrst\.db_schemas=[^;]*\bprivate\b') { Stop-Run "the API exposes the private schema." 2 }
  $pgtap = Q "select count(*) from pg_available_extensions where name = 'pgtap'"
  if ($pgtap -ne "1") { Stop-Run "pgtap is not available for the rehearsal." 2 }

  $snapBefore = Q $SnapSql
  $dataBefore = Q $DataSql
  $testBefore = Q $TestDataSql
  $aclBefore = Q $FnAclSql
  Log "Snapshot (outside 078's objects): $snapBefore"
  Log "Test-data fingerprint: $testBefore"
  Log "Data: $dataBefore"
  Log "Pre-flight passed."

  # 3. Backup ------------------------------------------------------------------
  $dump = Join-Path $dir "prod-before-078-$stamp.dump"
  Log "Backup: pg_dump public + private + supabase_migrations -> $dump"
  $out = & pg_dump --no-password --format=custom --no-owner --no-privileges --schema=public --schema=private --schema=supabase_migrations --file=$dump 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $dump) -or (Get-Item $dump).Length -eq 0) { Stop-Run "backup failed.`n$out" 3 }
  $list = & pg_restore --list $dump 2>&1
  if ($LASTEXITCODE -ne 0) { Stop-Run "backup cannot be read back.`n$($list | Out-String)" 3 }
  $entries = ($list | Where-Object { $_ -match '^\d+;' }).Count
  $tables = ($list | Where-Object { $_ -match 'TABLE DATA public ' }).Count
  $need = @("daily_reports", "recurring_schedules", "profiles", "tasks", "task_assignees")
  $absent = $need | Where-Object { $t = $_; -not ($list | Where-Object { $_ -match "TABLE DATA public $t " }) }
  $migData = ($list | Where-Object { $_ -match 'TABLE DATA supabase_migrations schema_migrations' }).Count
  $size = [math]::Round((Get-Item $dump).Length / 1MB, 2)
  Log "Backup contents: $size MB, $entries entries, $tables public table-data entries, schema_migrations=$migData, missing=[$($absent -join ',')]"
  if ($entries -lt 50 -or $tables -lt 10 -or $absent -or $migData -ne 1) { Stop-Run "backup looks incomplete." 3 }

  # The list above is only the table of contents: prove that the backup restores.
  $countsFile = Join-Path $env:TEMP "prod-backup-counts-$stamp.txt"
  $out = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "verify-backup.ps1") -Dump $dump -CountsOut $countsFile 2>&1 | Out-String
  $vCode = $LASTEXITCODE
  Log "Backup restore test: $($out.Trim())"
  if ($vCode -ne 0 -or $out -notmatch 'RESTORE OK' -or -not (Test-Path $countsFile)) { Stop-Run "the backup could not be restored in the test." 3 }
  $inBackup = @{}; foreach ($l in (Get-Content $countsFile)) { $k, $v = $l -split '\|'; $inBackup[$k] = [int]$v }
  Remove-Item $countsFile
  # Every production table must be in the backup, and none may be empty there but filled in production.
  $live = Q "select format('%I.%I', n.nspname, c.relname) || '|' || (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from %I.%I', n.nspname, c.relname), false, true, '')))[1]::text from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.relkind = 'r' and n.nspname in ('public', 'private', 'supabase_migrations') order by 1"
  $gaps = @(); $moved = @(); $liveTables = @($live -split "`n" | Where-Object { $_ })
  foreach ($l in $liveTables) {
    $k, $v = $l.Trim() -split '\|'
    if (-not $inBackup.ContainsKey($k)) { $gaps += "$k is not in the backup" }
    elseif ([int]$v -gt 0 -and $inBackup[$k] -eq 0) { $gaps += "$k is empty in the backup but has $v rows" }
    elseif ([int]$v -ne $inBackup[$k]) { $moved += "$k $($inBackup[$k])->$v" }
  }
  if ($gaps.Count -or $liveTables.Count -lt 10) { Stop-Run "the backup does not match production: $($gaps -join '; ')" 3 }
  Log "Backup compared with production: $($liveTables.Count) tables; changed since the backup (live activity): $(if ($moved.Count) { $moved -join ', ' } else { 'none' })"
  Log "Backup verified."

  # 4. Apply (one transaction) -------------------------------------------------
  $tmp = Join-Path $env:TEMP "prod-mig-078-$stamp.sql"
  [IO.File]::WriteAllText($tmp, ("set lock_timeout = '10s';`n" + (Get-Content (Join-Path $root $M078) -Raw -Encoding utf8) +
    "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('078', 'optional_priority_report_submissions', array[]::text[]);`n"),
    (New-Object Text.UTF8Encoding($false)))
  Log "== Applying 078"
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log "FAILED 078 (rolled back; production unchanged):`n$out"; exit 5 }
  Log "OK 078 applied"

  # 5. Verification (explicit ::text casts) --------------------------------------
  $fail = @()
  if ((Q "select count(*) from supabase_migrations.schema_migrations where version = '078'") -ne "1") { $fail += "schema_migrations row 078" }
  $r = Q "select string_agg(c.relname || '.' || a.attname || ':' || a.attnotnull::text || ':' || a.atthasdef::text, ' ' order by c.relname) from pg_attribute a join pg_class c on c.oid = a.attrelid where c.oid in ('public.tasks'::regclass, 'public.recurring_schedules'::regclass) and a.attname = 'priority'"
  Log "  priority columns (not null:default): $r"
  if ($r -ne "recurring_schedules.priority:false:false tasks.priority:false:false") { $fail += "priority columns ($r)" }
  $r = Q "select string_agg(oid::regprocedure::text || '|' || prosecdef::text || '|' || has_function_privilege('authenticated', oid, 'EXECUTE')::text || '|' || has_function_privilege('anon', oid, 'EXECUTE')::text, ' ' order by proname) from pg_proc where proname in ($NewFns)"
  Log "  new functions (secdef|authenticated|anon): $r"
  if ($r -ne "private.capture_reporting_manager()|true|false|false daily_report_submissions(date,date)|true|true|false") { $fail += "functions ($r)" }
  $aclAfter = Q $FnAclSql
  if ($aclAfter -ne $aclBefore) { $fail += "privileges of the redefined functions changed (before: $aclBefore / after: $aclAfter)" }
  $r = Q "select string_agg(t.tgname || ':' || c.relname || ':' || t.tgenabled::text, ' ') from pg_trigger t join pg_class c on c.oid = t.tgrelid where t.tgname in ($NewTriggers)"
  Log "  trigger: $r"
  if ($r -ne "capture_reporting_manager:daily_reports:O") { $fail += "trigger ($r)" }
  $snapAfter = Q $SnapSql
  Log "Snapshot after: $snapAfter"
  if ($snapAfter -ne $snapBefore) { $fail += "existing policies / triggers / privileges / columns / functions / buckets changed" }
  $dataAfter = Q $DataSql
  Log "Data after: $dataAfter"
  if ($dataAfter -ne $dataBefore) { Log "  Note: task data changed between the checks -- live activity; 078 changes no rows. Compare with the before line above." }
  if ($fail.Count) { Log ("VERIFY FAILED (078 is applied; report this log before anything else):`n  " + ($fail -join "`n  ")); exit 7 }
  Log "Verified: columns, functions, privileges, trigger and snapshot."

  # 6. Rehearsal: the pgTAP test, always rolled back ---------------------
  $total = 0; $rFail = $false
  for ($i = 0; $i -lt $Tests.Count; $i++) {
    $Test = $Tests[$i]
    Log "== Rehearsal ($Test; one transaction, always rolled back)"
    $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root $Test) 2>&1
    $rCode = $LASTEXITCODE
    $tap = @($out | Where-Object { "$_" -match '^(not )?ok \d+' })
    foreach ($t in $tap) { Log "  $t" }
    $notOk = @($tap | Where-Object { "$_" -match '^not ok' }).Count
    $total += $tap.Count
    if ($rCode -ne 0 -or $tap.Count -lt $MinChecks[$i] -or $notOk -gt 0) { Log "Rehearsal: $($tap.Count) checks, $notOk failed, exit $rCode`n$($out | Out-String)"; $rFail = $true }
  }
  if ((Q $SnapSql) -ne $snapBefore) { Log "Schema snapshot changed after the rehearsal!"; $rFail = $true }
  $testAfter = Q $TestDataSql
  Log "Test-data fingerprint after: $testAfter"
  if ($testAfter -ne $testBefore) { Log "Test data survived the rehearsal!"; $rFail = $true }
  if ((Q "select count(*) from pg_extension where extname = 'pgtap'") -ne "0") { Log "Note: pgtap extension is installed (it was before, or the rollback kept it)." }
  if ($rFail) { Log "REHEARSAL FAILED or incomplete (078 stays applied; report this log)."; exit 8 }
  $ok = $true
  Log "DONE: 078 applied, verified and rehearsed ($total checks). Backup: $dump  Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
