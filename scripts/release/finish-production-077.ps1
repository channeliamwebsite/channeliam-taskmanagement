<#
  Migration 077 follow-up -- PRODUCTION runner. Production Supabase project: xvendwapsifzzftukmqa.
  077 was applied on 2026-12-29; its verification then found that anon may
  execute public.generate_first_occurrence (left over from before 077: 059
  revokes it, and 077 keeps existing privileges). The function refuses callers
  who are not signed in, so this only restores the intended privilege.

    1. Asks for the pooler host and database password (hidden, never logged).
    2. Requires level 077 and the function; takes a snapshot.
    3. In one transaction: revokes EXECUTE from public and anon, keeps authenticated.
    4. Verifies 077 (type, constraints, functions, triggers, cron, snapshot).
    5. Runs both recurrence pgTAP tests, each ALWAYS rolled back.
  Changes no table data. Safe to run again. Avoid 07:00 and 09:00 IST.
  Log: %USERPROFILE%\TaskManagement-Backups\prod-077\finish-<time>.log
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-077"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "finish-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
function Stop-Run([string]$m, [int]$code) { Log "STOP: $m Nothing was changed."; exit $code }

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
$TestDataSql = "select 'users ' || (select count(*) from auth.users) || ' | attachments ' || (select count(*) from public.task_attachments) || ' | objects ' || (select count(*) from storage.objects) || ' | code seq ' || (select last_value from public.hr_employee_code_seq)"

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "finish-077"

$ok = $false
try {
  Log "077 follow-up ($Ref via $pgHost) at $(Get-Date -Format s)"

  if ((Q "select current_user") -ne "postgres") { Stop-Run "not connected as postgres." 2 }
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  Log "Level: $level"
  if ($level -ne "077") { Stop-Run "expected production at 077 (latest: $level)." 2 }
  $snapBefore = Q $SnapSql
  $testBefore = Q $TestDataSql
  $aclSql = "select coalesce(proacl::text, '(default)') from pg_proc where oid = 'public.generate_first_occurrence(uuid)'::regprocedure"
  Log ("Privileges before: " + (Q $aclSql))

  $out = & psql -X -q -v ON_ERROR_STOP=1 --single-transaction -c "set local lock_timeout = '10s'" -c "revoke all on function public.generate_first_occurrence(uuid) from public, anon" -c "grant execute on function public.generate_first_occurrence(uuid) to authenticated" 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) { Log "FAILED (rolled back):`n$out"; exit 5 }
  Log ("Privileges after: " + (Q $aclSql))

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
  Log "DONE: 077 verified and rehearsed ($total checks). Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
