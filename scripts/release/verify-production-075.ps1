<#
  Migration 075 -- PRODUCTION check after apply (read-only, changes nothing).
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\verify-production-075.ps1
  apply-production-075.ps1 applied 075 on 2026-12-22 10:53 and then stopped at
  its first check (a missing ::text cast). This runs its steps 5 and 6 only:
  the checks, the snapshot compared with the apply run's pre-flight values, and
  the 064 / 074 / 075 pgTAP tests (each one transaction, always rolled back).
  Log: %USERPROFILE%\TaskManagement-Backups\prod-075\verify-<time>.log
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 075 TO PRODUCTION"
$Sha256 = "aaaf028891eaa88edfbff5e1b59bf172a37d3f112715bf5f8cec68ac6bdd6f01"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-075"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "verify-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
function Stop-Run([string]$m, [int]$code) { Log "STOP: $m Nothing was changed."; exit $code }

$M075 = "supabase\migrations\075_remove_workflow_verification.sql"
$Tests = @("supabase\tests\database\workflow_publishing.test.sql", "supabase\tests\database\shared_workflow_workspace.test.sql", "supabase\tests\database\remove_workflow_verification.test.sql")
$NewTriggers = "'complete_published_work_item','notify_workflow_handoff','block_new_verification'"
$ChangedFns = "'validate_task_publishing','notify_task_status','verify_publication','complete_published_work_item','notify_workflow_handoff','block_new_verification'"

# Everything 075 must NOT change (outside its functions, triggers and the verified_at column grant).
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
    and not (c.relname = 'task_publications' and a.attname = 'verified_at')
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
'@
$TestDataSql = "select 'users ' || (select count(*) from auth.users) || ' | attachments ' || (select count(*) from public.task_attachments) || ' | objects ' || (select count(*) from storage.objects) || ' | code seq ' || (select last_value from public.hr_employee_code_seq)"


foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "verify-075"

$ok = $false
try {
  Log "Check of applied 075 on $Ref via $pgHost at $(Get-Date -Format s)"
  $who = Q "select current_database() || ' as ' || current_user"
  Log "Identity: $who"
  if ($who -notmatch '^postgres as postgres$') { Log "STOP: not connected as postgres."; exit 2 }
  # Values logged by apply-production-075.ps1 before it applied 075 (2026-12-22 10:53).
  $snapBefore = "4af23d36ebd832fc92bf6c0fa8e5bb46 (944 items)"
  $testBefore = "users 14 | attachments 6 | objects 1 | code seq 24"
  $dataBefore = "tasks 2321:cbe256474118ee4ee9ad7e2f66f3cbc9 | history 4803 | publications 103:5654a5c6f65d182d755bee4689c4b8d2 | comments 404 | attachments 6:6ce0a55d30f3426f7fffe595a05592f4 | objects 1"
  $dump = "C:\Users\Hima Girish\TaskManagement-Backups\prod-075\prod-before-075-20261222-105238.dump"

  # 5. Verification (explicit ::text casts) --------------------------------------
  $fail = @()
  if ((Q "select count(*) from supabase_migrations.schema_migrations where version = '075'") -ne "1") { $fail += "schema_migrations row 075" }
  $r = Q "select string_agg(t.tgname || ':' || c.relname || ':' || t.tgenabled::text, ' ' order by t.tgname) from pg_trigger t join pg_class c on c.oid = t.tgrelid where t.tgname in ($NewTriggers)"
  Log "  new triggers: $r"
  if ($r -ne "block_new_verification:task_publications:O complete_published_work_item:tasks:O notify_workflow_handoff:tasks:O") { $fail += "triggers ($r)" }
  # verify_publication is security invoker (064); only its execute grant changes.
  foreach ($f in @(@("private.complete_published_work_item()", "true|false|false"), @("private.notify_workflow_handoff()", "true|false|false"),
                   @("private.block_new_verification()", "true|false|false"), @("private.validate_task_publishing()", "true|false|false"),
                   @("private.notify_task_status()", "true|false|false"), @("public.verify_publication(uuid)", "false|false|false"))) {
    $r = Q "select (select prosecdef::text from pg_proc where oid = '$($f[0])'::regprocedure) || '|' || has_function_privilege('authenticated', '$($f[0])', 'EXECUTE')::text || '|' || has_function_privilege('anon', '$($f[0])', 'EXECUTE')::text"
    Log "  $($f[0]) (secdef|authenticated|anon): $r"
    if ($r -ne $f[1]) { $fail += "function $($f[0]) ($r)" }
  }
  $r = Q "select (prosrc like '%p.is_required and p.published_at is null%')::text || '|' || (prosrc like '%verified_at is null%')::text from pg_proc where oid = 'private.validate_task_publishing()'::regprocedure"
  Log "  completion rule (needs published|needs verified): $r"
  if ($r -ne "true|false") { $fail += "completion rule ($r)" }
  $r = Q "select (prosrc like '%stage_kind in (''WRITING'', ''CREATIVE'')%')::text from pg_proc where oid = 'private.notify_task_status()'::regprocedure"
  if ($r -ne "true") { $fail += "notice rule ($r)" }
  $r = Q "select has_column_privilege('authenticated', 'public.task_publications', 'published_at', 'UPDATE')::text"
  Log "  publishing still recordable (update published_at): $r"
  if ($r -ne "true") { $fail += "published_at grant ($r)" }
  $snapAfter = Q $SnapSql
  Log "Snapshot after: $snapAfter"
  if ($snapAfter -ne $snapBefore) { $fail += "existing policies / triggers / privileges / columns / functions / buckets changed" }
  $dataAfter = Q $DataSql
  Log "Data after: $dataAfter"
  if ($dataAfter -ne $dataBefore) { Log "  Note: task data changed between the checks -- live activity; 075 changes no rows. Compare with the before line above." }
  if ($fail.Count) { Log ("VERIFY FAILED (075 is applied; report this log before anything else):`n  " + ($fail -join "`n  ")); exit 7 }
  Log "Verified: triggers, functions, completion rule, notice rule, verification lockdown and snapshot."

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
    if ($rCode -ne 0 -or $tap.Count -lt 20 -or $notOk -gt 0) { Log "Rehearsal: $($tap.Count) checks, $notOk failed, exit $rCode`n$($out | Out-String)"; $rFail = $true }
  }
  if ((Q $SnapSql) -ne $snapBefore) { Log "Schema snapshot changed after the rehearsal!"; $rFail = $true }
  $testAfter = Q $TestDataSql
  Log "Test-data fingerprint after: $testAfter"
  if ($testAfter -ne $testBefore) { Log "Test data survived the rehearsal!"; $rFail = $true }
  if ((Q "select count(*) from pg_extension where extname = 'pgtap'") -ne "0") { Log "Note: pgtap extension is installed (it was before, or the rollback kept it)." }
  if ($rFail) { Log "REHEARSAL FAILED or incomplete (075 stays applied; report this log)."; exit 8 }
  $ok = $true
  Log "DONE: 075 applied, verified and rehearsed ($total checks). Backup: $dump  Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
