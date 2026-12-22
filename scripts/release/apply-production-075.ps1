<#
  Migration 075 (remove workflow verification) -- PRODUCTION runner.
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\apply-production-075.ps1

  Run it BEFORE deploying the app without the Verify button (items could not
  complete otherwise). Rehearsed on production 2026-12-22 (117/117, rolled back).
  Stops at the first problem. Nothing is changed before step 4.
    1. Confirmation phrase, session-pooler host, database password (hidden; kept
       only in this process, removed at the end, never logged).
    2. Pre-flight, read-only: .env.local points to this project; connected as
       postgres; 075 file SHA-256 equals the rehearsed file; level 074, no 075
       row; prerequisites exist; none of 075's objects exist; foreign keys
       complete; snapshot of policies/triggers/privileges/columns/functions
       outside 075's objects; data fingerprint.
    3. Backup: pg_dump (custom) of public, private and supabase_migrations,
       verified with pg_restore --list. No verified backup = no migration.
    4. Applies 075 and its schema_migrations row in ONE transaction.
    5. Verifies the new triggers and functions, the completion rule, the
       notice rule, the verification lockdown, the snapshot and the data.
    6. Rehearsal: the 064, 074 and 075 pgTAP tests (each one transaction,
       ALWAYS rolled back); then checks no test data survived.
  Logs and the backup go to %USERPROFILE%\TaskManagement-Backups\prod-075\ (never the repo).
  Rollback (NOT run here): supabase\rollbacks\075_remove_workflow_verification.down.sql.
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 075 TO PRODUCTION"
$Sha256 = "aaaf028891eaa88edfbff5e1b59bf172a37d3f112715bf5f8cec68ac6bdd6f01"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-075"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "apply-$stamp.log"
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


Write-Host "This applies migration 075 (remove workflow verification: Writing -> Creative -> Posting -> Completed) to PRODUCTION ($Ref)."
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "release-075"

$ok = $false
try {
  Log "Production migration 075 ($Ref via $pgHost) at $(Get-Date -Format s)"

  # 2. Pre-flight (read-only) -------------------------------------------------
  $envFile = Join-Path $root ".env.local"
  if (-not (Test-Path $envFile)) { $envFile = Join-Path $root "..\.env.local" }
  $envUrl = (Get-Content $envFile | Where-Object { $_ -match '^NEXT_PUBLIC_SUPABASE_URL=' }) -replace '^NEXT_PUBLIC_SUPABASE_URL=', ''
  if ($envUrl -notmatch [regex]::Escape("$Ref.supabase.co")) { Stop-Run ".env.local does not point to $Ref." 2 }
  $fileHash = (Get-FileHash -Algorithm SHA256 (Join-Path $root $M075)).Hash.ToLower()
  Log "075 file SHA-256: $fileHash (rehearsed: $Sha256)"
  if ($fileHash -ne $Sha256) { Stop-Run "the 075 file differs from the rehearsed file." 2 }

  $who = Q "select current_database() || ' as ' || current_user"
  Log "Identity: $who"
  if ($who -notmatch '^postgres as postgres$') { Stop-Run "not connected as postgres to the postgres database." 2 }

  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  $has075 = Q "select count(*) from supabase_migrations.schema_migrations where version = '075'"
  Log "Level: $level  075 rows: $has075"
  if ($has075 -ne "0") { Stop-Run "075 is already recorded." 2 }
  if ($level -ne "074") { Stop-Run "expected production at 074 (latest: $level)." 2 }

  $missing = @()
  foreach ($r in @("public.tasks", "public.task_publications", "public.task_assignees", "public.notifications", "public.profiles", "public.task_status_history")) {
    if ((Q "select to_regclass('$r') is not null") -ne "t") { $missing += "table $r" }
  }
  foreach ($f in @("private.validate_task_publishing()", "private.notify_task_status()", "private.guard_task_publication()", "public.verify_publication(uuid)", "public.mark_publication_published(uuid,text,timestamp with time zone)", "auth.uid()")) {
    if ((Q "select to_regprocedure('$f') is not null") -ne "t") { $missing += "function $f" }
  }
  foreach ($c in @("public.tasks.stage_kind", "public.tasks.workflow_type", "public.tasks.parent_task_id", "public.task_publications.published_at", "public.task_publications.verified_at", "public.task_publications.is_required", "public.task_publications.assignee_id")) {
    $p = $c.Split(".")
    if ((Q "select count(*) from information_schema.columns where table_schema = '$($p[0])' and table_name = '$($p[1])' and column_name = '$($p[2])'") -ne "1") { $missing += "column $c" }
  }
  if ((Q "select count(*) from pg_enum where enumtypid = 'public.notification_type'::regtype and enumlabel in ('TASK_STATUS_CHANGED', 'TASK_COMPLETED')") -ne "2") { $missing += "notification types" }
  foreach ($t in @("validate_task_publishing", "notify_task_status", "guard_task_publication")) {
    if ((Q "select count(*) from pg_trigger where tgname = '$t' and not tgisinternal") -ne "1") { $missing += "trigger $t" }
  }
  if ($missing.Count) { Stop-Run ("schema is missing what 075 needs:`n  " + ($missing -join "`n  ")) 2 }

  $exists = Q "select concat_ws(', ',
      (select string_agg(proname, ',') from pg_proc where pronamespace = 'private'::regnamespace and proname in ('complete_published_work_item', 'notify_workflow_handoff', 'block_new_verification')),
      (select string_agg(tgname, ',') from pg_trigger where tgname in ('complete_published_work_item', 'notify_workflow_handoff', 'block_new_verification')))"
  if ($exists) { Stop-Run "075 objects already exist: $exists" 2 }
  Log ("Affected records: " + (Q "select 'open items waiting only for verification ' || (select count(*) from public.tasks t where t.parent_task_id is null and t.workflow_type <> 'NONE' and t.status not in ('COMPLETED', 'CANCELLED') and exists (select 1 from public.task_publications p where p.work_item_id = t.id) and not exists (select 1 from public.task_publications p where p.work_item_id = t.id and p.is_required and p.published_at is null) and not exists (select 1 from public.tasks c where c.parent_task_id = t.id and c.stage_kind is not null and c.status not in ('COMPLETED', 'CANCELLED'))) || ' | writing/creative in review ' || (select count(*) from public.tasks where parent_task_id is not null and stage_kind in ('WRITING', 'CREATIVE') and status = 'IN_REVIEW') || ' | verified publications ' || (select count(*) from public.task_publications where verified_at is not null)"))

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
  Log "Snapshot (outside 075's objects): $snapBefore"
  Log "Test-data fingerprint: $testBefore"
  Log "Data: $dataBefore"
  Log "Pre-flight passed."

  # 3. Backup ------------------------------------------------------------------
  $dump = Join-Path $dir "prod-before-075-$stamp.dump"
  Log "Backup: pg_dump public + private + supabase_migrations -> $dump"
  $out = & pg_dump --no-password --format=custom --no-owner --no-privileges --schema=public --schema=private --schema=supabase_migrations --file=$dump 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $dump) -or (Get-Item $dump).Length -eq 0) { Stop-Run "backup failed.`n$out" 3 }
  $list = & pg_restore --list $dump 2>&1
  if ($LASTEXITCODE -ne 0) { Stop-Run "backup cannot be read back.`n$($list | Out-String)" 3 }
  $entries = ($list | Where-Object { $_ -match '^\d+;' }).Count
  $tables = ($list | Where-Object { $_ -match 'TABLE DATA public ' }).Count
  $need = @("tasks", "task_publications", "task_status_history", "notifications", "task_assignees")
  $absent = $need | Where-Object { $t = $_; -not ($list | Where-Object { $_ -match "TABLE DATA public $t " }) }
  $migData = ($list | Where-Object { $_ -match 'TABLE DATA supabase_migrations schema_migrations' }).Count
  $size = [math]::Round((Get-Item $dump).Length / 1MB, 2)
  Log "Backup verified: $size MB, $entries entries, $tables public table-data entries, schema_migrations=$migData, missing=[$($absent -join ',')]"
  if ($entries -lt 50 -or $tables -lt 10 -or $absent -or $migData -ne 1) { Stop-Run "backup looks incomplete." 3 }

  # 4. Apply (one transaction) -------------------------------------------------
  $tmp = Join-Path $env:TEMP "prod-mig-075-$stamp.sql"
  [IO.File]::WriteAllText($tmp, ("set lock_timeout = '10s';`n" + (Get-Content (Join-Path $root $M075) -Raw -Encoding utf8) +
    "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('075', 'remove_workflow_verification', array[]::text[]);`n"),
    (New-Object Text.UTF8Encoding($false)))
  Log "== Applying 075"
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log "FAILED 075 (rolled back; production unchanged):`n$out"; exit 5 }
  Log "OK 075 applied"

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
