<#
  Migration 077 (monthly recurrence, same-day generation) -- PRODUCTION runner.
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\apply-production-077.ps1

  Run rehearse-production-077.ps1 first, and this BEFORE deploying the app
  version that offers Repeat: Monthly (that version reads day_of_month).
  Avoid 07:00 and 09:00 IST, when the scheduled job runs.
  Stops at the first problem. Nothing is changed before step 4.
    1. Confirmation phrase, session-pooler host, database password (hidden; kept
       only in this process, removed at the end, never logged).
    2. Pre-flight, read-only: .env.local points to this project; connected as
       postgres; 077 file SHA-256; level 076; prerequisites; none of 077's
       objects exist; foreign keys complete; snapshot of everything 077 must
       not change; data fingerprint (tasks and recurring schedules included).
    3. Backup: pg_dump (custom) of public, private and supabase_migrations,
       verified with pg_restore --list. No verified backup = no migration.
    4. Applies 077 and its schema_migrations row in ONE transaction.
    5. Verifies the type, column, functions, triggers, cron, snapshot and data.
    6. Runs both recurrence pgTAP tests, each ALWAYS rolled back.
  Logs and the backup go to %USERPROFILE%\TaskManagement-Backups\prod-077\ (never the repo).
  Rollback (NOT run here): supabase\rollbacks\077_monthly_recurrence_same_day_generation.down.sql.
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 077 TO PRODUCTION"
$Sha256 = "1c3eafdfc156cb0ae4545e4213c4d4ee7d7ba43569ee4d58f696d98e6c854077"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-077"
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

$M077 = "supabase\migrations\077_monthly_recurrence_same_day_generation.sql"
$Tests = @("supabase\tests\database\recurring_tasks_my_day.test.sql", "supabase\tests\database\recurring_task_occurrences.test.sql")
$NewTriggers = "'set_recurring_schedule_workspace','validate_recurring_schedule_assignees'"
$NewFns = "'set_recurring_schedule_workspace','validate_recurring_schedule_assignees','can_be_assigned_in_project'"
$ChangedFns = "$NewFns,'generate_recurring_task_occurrences','generate_first_occurrence'"

# Everything 077 must NOT change (outside recurring_schedules.day_of_month, its functions and triggers).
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
    and not (c.relname = 'recurring_schedules' and a.attname = 'day_of_month')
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
'@
$TestDataSql = "select 'users ' || (select count(*) from auth.users) || ' | attachments ' || (select count(*) from public.task_attachments) || ' | objects ' || (select count(*) from storage.objects) || ' | code seq ' || (select last_value from public.hr_employee_code_seq)"


Write-Host "This applies migration 077 (monthly recurrence, same-day generation of recurring tasks) to PRODUCTION ($Ref)."
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "release-077"

$ok = $false
try {
  Log "Production migration 077 ($Ref via $pgHost) at $(Get-Date -Format s)"

  # 2. Pre-flight (read-only) -------------------------------------------------
  $envFile = Join-Path $root ".env.local"
  if (-not (Test-Path $envFile)) { $envFile = Join-Path $root "..\.env.local" }
  $envUrl = (Get-Content $envFile | Where-Object { $_ -match '^NEXT_PUBLIC_SUPABASE_URL=' }) -replace '^NEXT_PUBLIC_SUPABASE_URL=', ''
  if ($envUrl -notmatch [regex]::Escape("$Ref.supabase.co")) { Stop-Run ".env.local does not point to $Ref." 2 }
  $fileHash = LfHash (Join-Path $root $M077)
  Log "077 file SHA-256 (LF): $fileHash (expected: $Sha256)"
  if ($fileHash -ne $Sha256) { Stop-Run "the 077 file differs from the reviewed file." 2 }

  $who = Q "select current_database() || ' as ' || current_user"
  Log "Identity: $who"
  if ($who -notmatch '^postgres as postgres$') { Stop-Run "not connected as postgres to the postgres database." 2 }

  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  Log "Level: $level"
  if ($level -ne "076") { Stop-Run "expected production at 076 (latest: $level)." 2 }

  $missing = @()
  foreach ($r in @("public.recurring_schedules", "public.recurring_occurrence_exclusions", "public.project_collaborators", "cron.job")) {
    if ((Q "select to_regclass('$r') is not null") -ne "t") { $missing += "table $r" }
  }
  foreach ($f in @("private.generate_recurring_task_occurrences(integer,uuid)", "public.generate_first_occurrence(uuid)", "private.workspace_timezone(uuid)", "private.is_active_workspace_member(uuid,uuid)", "private.can_create_project(uuid)")) {
    if ((Q "select to_regprocedure('$f') is not null") -ne "t") { $missing += "function $f" }
  }
  if ($missing.Count) { Stop-Run ("schema is missing what 077 needs:`n  " + ($missing -join "`n  ")) 2 }

  $exists = Q "select concat_ws(', ',
      (select string_agg(proname, ',') from pg_proc where proname in ($NewFns)),
      (select string_agg(tgname, ',') from pg_trigger where tgname in ($NewTriggers)),
      (select 'recurring_schedules.day_of_month' from information_schema.columns where table_schema = 'public' and table_name = 'recurring_schedules' and column_name = 'day_of_month'))"
  if ($exists) { Stop-Run "077 objects already exist: $exists" 2 }
  # The rehearsal of 2026-12-29 found no generation job in production; 077 creates it only if pg_cron is installed.
  if ((Q "select count(*) from pg_extension where extname = 'pg_cron'") -ne "1") { Stop-Run "pg_cron is not installed, so 077 could not schedule the job." 2 }
  Log ("Generation job before: " + (Q "select coalesce((select schedule || ' active=' || active from cron.job where jobname = 'generate-recurring-task-occurrences'), 'ABSENT (077 creates it)')"))
  Log ("All scheduled jobs before: " + (Q "select coalesce(string_agg(coalesce(jobname, '(unnamed)') || ' [' || schedule || '] active=' || active, '; ' order by jobname), '(none)') from cron.job"))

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
  Log "Snapshot (outside 077's objects): $snapBefore"
  Log "Test-data fingerprint: $testBefore"
  Log "Data: $dataBefore"
  Log "Pre-flight passed."

  # 3. Backup ------------------------------------------------------------------
  $dump = Join-Path $dir "prod-before-077-$stamp.dump"
  Log "Backup: pg_dump public + private + supabase_migrations -> $dump"
  $out = & pg_dump --no-password --format=custom --no-owner --no-privileges --schema=public --schema=private --schema=supabase_migrations --file=$dump 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $dump) -or (Get-Item $dump).Length -eq 0) { Stop-Run "backup failed.`n$out" 3 }
  $list = & pg_restore --list $dump 2>&1
  if ($LASTEXITCODE -ne 0) { Stop-Run "backup cannot be read back.`n$($list | Out-String)" 3 }
  $entries = ($list | Where-Object { $_ -match '^\d+;' }).Count
  $tables = ($list | Where-Object { $_ -match 'TABLE DATA public ' }).Count
  $need = @("recurring_schedules", "profiles", "tasks", "task_assignees", "notifications")
  $absent = $need | Where-Object { $t = $_; -not ($list | Where-Object { $_ -match "TABLE DATA public $t " }) }
  $migData = ($list | Where-Object { $_ -match 'TABLE DATA supabase_migrations schema_migrations' }).Count
  $size = [math]::Round((Get-Item $dump).Length / 1MB, 2)
  Log "Backup verified: $size MB, $entries entries, $tables public table-data entries, schema_migrations=$migData, missing=[$($absent -join ',')]"
  if ($entries -lt 50 -or $tables -lt 10 -or $absent -or $migData -ne 1) { Stop-Run "backup looks incomplete." 3 }

  # 4. Apply (one transaction) -------------------------------------------------
  $tmp = Join-Path $env:TEMP "prod-mig-077-$stamp.sql"
  [IO.File]::WriteAllText($tmp, ("set lock_timeout = '10s';`n" + (Get-Content (Join-Path $root $M077) -Raw -Encoding utf8) +
    "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('077', 'monthly_recurrence_same_day_generation', array[]::text[]);`n"),
    (New-Object Text.UTF8Encoding($false)))
  Log "== Applying 077"
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log "FAILED 077 (rolled back; production unchanged):`n$out"; exit 5 }
  Log "OK 077 applied"

  # 5. Verification (explicit ::text casts) --------------------------------------
  $fail = @()
  if ((Q "select count(*) from supabase_migrations.schema_migrations where version = '077'") -ne "1") { $fail += "schema_migrations row 077" }
  $r = Q "select string_agg(enumlabel, ',' order by enumsortorder) from pg_enum where enumtypid = 'public.recurrence_type'::regtype"
  Log "  recurrence types: $r"
  if ($r -ne "ONE_TIME,DAILY,WEEKDAYS,WEEKLY,CUSTOM_WEEKDAYS,MONTHLY") { $fail += "recurrence_type ($r)" }
  $r = Q "select string_agg(conname, ',' order by conname) from pg_constraint where conrelid = 'public.recurring_schedules'::regclass and conname in ('recurring_schedules_days_required', 'recurring_schedules_day_of_month_check')"
  if ($r -ne "recurring_schedules_day_of_month_check,recurring_schedules_days_required") { $fail += "constraints ($r)" }
  $r = Q "select string_agg(oid::regprocedure::text || '|' || prosecdef::text || '|' || has_function_privilege('authenticated', oid, 'EXECUTE')::text || '|' || has_function_privilege('anon', oid, 'EXECUTE')::text, ' ' order by proname) from pg_proc where proname in ('generate_recurring_task_occurrences', 'generate_first_occurrence')"
  Log "  functions (secdef|authenticated|anon): $r"
  if ($r -ne "generate_first_occurrence(uuid)|true|true|false private.generate_recurring_task_occurrences(integer,uuid,timestamp with time zone)|true|false|false") { $fail += "functions ($r)" }
  $r = Q "select string_agg(t.tgname || ':' || c.relname || ':' || t.tgenabled::text, ' ' order by t.tgname) from pg_trigger t join pg_class c on c.oid = t.tgrelid where t.tgname in ($NewTriggers)"
  Log "  triggers: $r"
  if ($r -ne "set_recurring_schedule_workspace:recurring_schedules:O validate_recurring_schedule_assignees:recurring_schedules:O") { $fail += "triggers ($r)" }
  $r = Q "select string_agg(schedule || '|' || active::text || '|' || command, ' ') from cron.job where jobname = 'generate-recurring-task-occurrences'"
  Log "  cron: $r"
  if ($r -ne "30 1,3 * * *|true|select private.generate_recurring_task_occurrences()") { $fail += "cron ($r)" }
  $snapAfter = Q $SnapSql
  Log "Snapshot after: $snapAfter"
  if ($snapAfter -ne $snapBefore) { $fail += "existing policies / triggers / privileges / columns / functions / buckets changed" }
  $dataAfter = Q $DataSql
  Log "Data after: $dataAfter"
  if ($dataAfter -ne $dataBefore) { Log "  Note: task data changed between the checks -- live activity; 077 changes no rows. Compare with the before line above." }
  if ($fail.Count) { Log ("VERIFY FAILED (077 is applied; report this log before anything else):`n  " + ($fail -join "`n  ")); exit 7 }
  Log "Verified: type, constraints, functions, triggers, cron and snapshot."

  # 6. Rehearsal: both pgTAP tests, each always rolled back ---------------------
  $total = 0; $rFail = $false
  foreach ($Test in $Tests) {
    Log "== Rehearsal ($Test; one transaction, always rolled back)"
    $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root $Test) 2>&1
    $rCode = $LASTEXITCODE
    $tap = @($out | Where-Object { "$_" -match '^(not )?ok \d+' })
    foreach ($t in $tap) { Log "  $t" }
    $notOk = @($tap | Where-Object { "$_" -match '^not ok' }).Count
    $total += $tap.Count
    if ($rCode -ne 0 -or $tap.Count -lt 37 -or $notOk -gt 0) { Log "Rehearsal: $($tap.Count) checks, $notOk failed, exit $rCode`n$($out | Out-String)"; $rFail = $true }
  }
  if ((Q $SnapSql) -ne $snapBefore) { Log "Schema snapshot changed after the rehearsal!"; $rFail = $true }
  $testAfter = Q $TestDataSql
  Log "Test-data fingerprint after: $testAfter"
  if ($testAfter -ne $testBefore) { Log "Test data survived the rehearsal!"; $rFail = $true }
  if ((Q "select count(*) from pg_extension where extname = 'pgtap'") -ne "0") { Log "Note: pgtap extension is installed (it was before, or the rollback kept it)." }
  if ($rFail) { Log "REHEARSAL FAILED or incomplete (077 stays applied; report this log)."; exit 8 }
  $ok = $true
  Log "DONE: 077 applied, verified and rehearsed ($total checks). Backup: $dump  Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
