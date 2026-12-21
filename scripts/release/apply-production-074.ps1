<#
  Migration 074 (shared workflow workspace) -- PRODUCTION runner.
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\apply-production-074.ps1

  Run it BEFORE merging/deploying the shared-workspace app (videos and the
  participants' shared view need 074).
  Stops at the first problem. Nothing is changed before step 4.
    1. Confirmation phrase, session-pooler host, database password (hidden; kept
       only in this process, removed at the end, never logged).
    2. Pre-flight, read-only: .env.local points to this project; connected as
       postgres; 074 file byte-identical to commit f90aad3; level 073, no 074
       row; prerequisites exist; none of 074's objects exist; foreign keys
       complete; snapshot of policies/triggers/privileges/columns/functions
       outside 074's objects; data fingerprint.
    3. Backup: pg_dump (custom) of public, private and supabase_migrations,
       verified with pg_restore --list. No verified backup = no migration.
    4. Applies 074 and its schema_migrations row in ONE transaction.
    5. Verifies bucket (private, 50 MB, 6 MIME types), the 7 read policies, the
       storage policies, kind constraint, function privileges, trigger,
       snapshot and data.
    6. Rehearsal: the 073 and 074 pgTAP tests (each one transaction, ALWAYS
       rolled back); then checks no test data survived.
  Logs and the backup go to %USERPROFILE%\TaskManagement-Backups\prod-074\ (never the repo).
  Rollback (NOT run here): supabase\rollbacks\074_shared_workflow_workspace.down.sql.
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 074 TO PRODUCTION"
$Commit = "f90aad3"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-074"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "apply-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
function Stop-Run([string]$m, [int]$code) { Log "STOP: $m Nothing was changed."; exit $code }

$M074 = "supabase\migrations\074_shared_workflow_workspace.sql"
$Tests = @("supabase\tests\database\verification_attachments.test.sql", "supabase\tests\database\shared_workflow_workspace.test.sql")
$ChangedTables = "'task_attachments'"
$NewFns = "'add_verification_attachments','workflow_shared_task_ids','time_superseded_submissions'"
$Bucket = "verification-attachments"

# Everything 074 must NOT change (outside its own policies, functions, trigger, the bucket and task_attachments constraints).
$SnapSql = @"
select md5(string_agg(x, E'\n' order by x)) || ' (' || count(*) || ' items)' from (
  select 'pol|' || schemaname || '.' || tablename || '|' || policyname || '|' || cmd || '|' || array_to_string(roles, ',') || '|' || coalesce(qual, '') || '|' || coalesce(with_check, '') as x
  from pg_policies where schemaname in ('public', 'private', 'storage')
    and policyname not like 'verification-attachments:%' and policyname not like '%: workflow participants read'
  union all
  select 'trg|' || c.oid::regclass::text || '|' || t.tgname || '|' || t.tgenabled::text || '|' || t.tgfoid::regprocedure::text
  from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
  where not t.tgisinternal and n.nspname in ('public', 'private', 'auth') and t.tgname <> 'time_superseded_submissions'
  union all
  select 'acl|' || c.oid::regclass::text || '|' || coalesce(c.relacl::text, '') || '|' || c.relrowsecurity
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('public', 'private') and c.relkind in ('r', 'v', 'm', 'p') and c.relname not in ($ChangedTables)
  union all
  select 'col|' || c.oid::regclass::text || '.' || a.attname || '|' || format_type(a.atttypid, a.atttypmod) || '|' || a.attnotnull || '|' || coalesce(a.attacl::text, '')
  from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('public', 'private') and c.relkind in ('r', 'v', 'p') and a.attnum > 0 and not a.attisdropped
    and c.relname not in ($ChangedTables)
  union all
  select 'fn|' || p.oid::regprocedure::text || '|' || coalesce(p.proacl::text, '') || '|' || p.prosecdef || '|' || coalesce(array_to_string(p.proconfig, ','), '')
         || '|' || md5(p.prosrc)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.proname not in ($NewFns)
  union all
  select 'ns|' || nspname || '|' || coalesce(nspacl::text, '') from pg_namespace where nspname in ('public', 'private')
  union all
  select 'bkt|' || id || '|' || public::text || '|' || coalesce(file_size_limit::text, '-') from storage.buckets where id <> '$Bucket'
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
$TestDataSql = "select 'users ' || (select count(*) from auth.users) || ' | attachments ' || (select count(*) from public.task_attachments) || ' | objects ' || (select count(*) from storage.objects where bucket_id = '$Bucket') || ' | code seq ' || (select last_value from public.hr_employee_code_seq)"


Write-Host "This applies migration 074 (shared workflow workspace: participant read access, videos, kept approved files) to PRODUCTION ($Ref)."
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "release-074"

$ok = $false
try {
  Log "Production migration 074 ($Ref via $pgHost) at $(Get-Date -Format s), release commit $Commit"

  # 2. Pre-flight (read-only) -------------------------------------------------
  $envFile = Join-Path $root ".env.local"
  if (-not (Test-Path $envFile)) { $envFile = Join-Path $root "..\.env.local" }
  $envUrl = (Get-Content $envFile | Where-Object { $_ -match '^NEXT_PUBLIC_SUPABASE_URL=' }) -replace '^NEXT_PUBLIC_SUPABASE_URL=', ''
  if ($envUrl -notmatch [regex]::Escape("$Ref.supabase.co")) { Stop-Run ".env.local does not point to $Ref." 2 }
  $fileHash = (& git -C $root hash-object $M074.Replace('\', '/')) 2>&1
  $commitHash = (& git -C $root rev-parse "${Commit}:supabase/migrations/074_shared_workflow_workspace.sql") 2>&1
  Log "074 file: $fileHash  commit ${Commit}: $commitHash"
  if (-not $fileHash -or "$fileHash" -ne "$commitHash") { Stop-Run "the 074 file differs from commit $Commit (or the commit is missing; git fetch first)." 2 }

  $who = Q "select current_database() || ' as ' || current_user"
  Log "Identity: $who"
  if ($who -notmatch '^postgres as postgres$') { Stop-Run "not connected as postgres to the postgres database." 2 }

  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  $has074 = Q "select count(*) from supabase_migrations.schema_migrations where version = '074'"
  Log "Level: $level  074 rows: $has074"
  if ($has074 -ne "0") { Stop-Run "074 is already recorded." 2 }
  if ($level -ne "073") { Stop-Run "expected production at 073 (latest: $level)." 2 }

  $missing = @()
  foreach ($r in @("public.tasks", "public.task_attachments", "public.task_assignees", "public.task_status_history", "public.task_publications", "public.task_comments", "storage.objects", "storage.buckets")) {
    if ((Q "select to_regclass('$r') is not null") -ne "t") { $missing += "table $r" }
  }
  foreach ($f in @("private.accessible_task_ids()", "private.current_user_role()", "private.my_workspace_ids()", "storage.foldername(text)", "public.add_verification_attachments(uuid,uuid,jsonb,integer)", "public.verification_cleanup_candidates(integer,integer)")) {
    if ((Q "select to_regprocedure('$f') is not null") -ne "t") { $missing += "function $f" }
  }
  foreach ($c in @("storage.objects.owner_id", "storage.objects.metadata", "public.tasks.workflow_type", "public.tasks.stage_kind", "public.task_publications.work_item_id", "public.task_publications.assignee_id", "public.task_attachments.kind", "public.task_attachments.expires_at")) {
    $p = $c.Split(".")
    if ((Q "select count(*) from information_schema.columns where table_schema = '$($p[0])' and table_name = '$($p[1])' and column_name = '$($p[2])'") -ne "1") { $missing += "column $c" }
  }
  if ((Q "select count(*) from pg_constraint where conname = 'task_attachments_kind_check' and conrelid = 'public.task_attachments'::regclass") -ne "1") { $missing += "constraint task_attachments_kind_check" }
  if ((Q "select count(*) from storage.buckets where id = '$Bucket'") -ne "1") { $missing += "bucket $Bucket" }
  if ($missing.Count) { Stop-Run ("schema is missing what 074 needs:`n  " + ($missing -join "`n  ")) 2 }

  $exists = Q "select concat_ws(', ',
      (select string_agg(proname, ',') from pg_proc where pronamespace = 'private'::regnamespace and proname in ('workflow_shared_task_ids', 'time_superseded_submissions')),
      (select string_agg(policyname, ',') from pg_policies where policyname like '%: workflow participants read'),
      (select string_agg(tgname, ',') from pg_trigger where tgname = 'time_superseded_submissions'),
      (select string_agg(conname, ',') from pg_constraint where conname = 'task_attachments_video_shape'))"
  if ($exists) { Stop-Run "074 objects already exist: $exists" 2 }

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
  Log "Snapshot (outside 074's objects): $snapBefore"
  Log "Test-data fingerprint: $testBefore"
  Log "Data: $dataBefore"
  Log "Pre-flight passed."

  # 3. Backup ------------------------------------------------------------------
  $dump = Join-Path $dir "prod-before-074-$stamp.dump"
  Log "Backup: pg_dump public + private + supabase_migrations -> $dump"
  $out = & pg_dump --no-password --format=custom --no-owner --no-privileges --schema=public --schema=private --schema=supabase_migrations --file=$dump 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $dump) -or (Get-Item $dump).Length -eq 0) { Stop-Run "backup failed.`n$out" 3 }
  $list = & pg_restore --list $dump 2>&1
  if ($LASTEXITCODE -ne 0) { Stop-Run "backup cannot be read back.`n$($list | Out-String)" 3 }
  $entries = ($list | Where-Object { $_ -match '^\d+;' }).Count
  $tables = ($list | Where-Object { $_ -match 'TABLE DATA public ' }).Count
  $need = @("tasks", "task_attachments", "task_status_history", "task_publications", "task_comments")
  $absent = $need | Where-Object { $t = $_; -not ($list | Where-Object { $_ -match "TABLE DATA public $t " }) }
  $migData = ($list | Where-Object { $_ -match 'TABLE DATA supabase_migrations schema_migrations' }).Count
  $size = [math]::Round((Get-Item $dump).Length / 1MB, 2)
  Log "Backup verified: $size MB, $entries entries, $tables public table-data entries, schema_migrations=$migData, missing=[$($absent -join ',')]"
  if ($entries -lt 50 -or $tables -lt 10 -or $absent -or $migData -ne 1) { Stop-Run "backup looks incomplete." 3 }

  # 4. Apply (one transaction) -------------------------------------------------
  $tmp = Join-Path $env:TEMP "prod-mig-074-$stamp.sql"
  [IO.File]::WriteAllText($tmp, ("set lock_timeout = '10s';`n" + (Get-Content (Join-Path $root $M074) -Raw -Encoding utf8) +
    "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('074', 'shared_workflow_workspace', array[]::text[]);`n"),
    (New-Object Text.UTF8Encoding($false)))
  Log "== Applying 074"
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log "FAILED 074 (rolled back; production unchanged):`n$out"; exit 5 }
  Log "OK 074 applied"

  # 5. Verification (explicit ::text casts) --------------------------------------
  $fail = @()
  if ((Q "select count(*) from supabase_migrations.schema_migrations where version = '074'") -ne "1") { $fail += "schema_migrations row 074" }
  $r = Q "select public::text || '|' || coalesce(file_size_limit::text, '-') || '|' || array_to_string(allowed_mime_types, ',') from storage.buckets where id = '$Bucket'"
  Log "  bucket (public|limit|types): $r"
  if ($r -ne "false|52428800|image/jpeg,image/png,image/webp,video/mp4,video/webm,video/quicktime") { $fail += "bucket ($r)" }
  $r = Q "select count(*) || '|' || string_agg(distinct cmd || ':' || array_to_string(roles, ','), ' ') from pg_policies where policyname like '%: workflow participants read'"
  Log "  participant read policies (count|cmd:roles): $r"
  if ($r -ne "7|SELECT:authenticated") { $fail += "participant read policies ($r)" }
  $r = Q "select string_agg(cmd || ':' || array_to_string(roles, ','), ' ' order by cmd, policyname) from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'verification-attachments:%'"
  Log "  storage policies: $r"
  if ($r -ne "DELETE:authenticated INSERT:authenticated SELECT:authenticated SELECT:authenticated") { $fail += "storage policies ($r)" }
  $r = Q "select pg_get_constraintdef(oid) from pg_constraint where conname = 'task_attachments_kind_check' and conrelid = 'public.task_attachments'::regclass"
  Log "  kind constraint: $r"
  if ($r -notmatch "VIDEO") { $fail += "kind constraint ($r)" }
  $r = Q "select (select relrowsecurity::text from pg_class where oid = 'public.task_attachments'::regclass) || '|' ||
            has_column_privilege('authenticated', 'public.task_attachments', 'kind', 'INSERT')::text || '|' ||
            has_column_privilege('authenticated', 'public.task_attachments', 'expires_at', 'UPDATE')::text"
  Log "  task_attachments (rls|insert kind|update expires_at): $r"
  if ($r -ne "true|false|false") { $fail += "task_attachments grants ($r)" }
  foreach ($f in @(@("public.add_verification_attachments(uuid,uuid,jsonb,integer)", "true|false"),
                   @("private.workflow_shared_task_ids()", "true|false"),
                   @("private.time_superseded_submissions()", "false|false"))) {
    $r = Q "select has_function_privilege('authenticated', '$($f[0])', 'EXECUTE')::text || '|' || has_function_privilege('anon', '$($f[0])', 'EXECUTE')::text"
    Log "  $($f[0]) (authenticated|anon): $r"
    if ($r -ne $f[1]) { $fail += "privileges of $($f[0]) ($r)" }
  }
  $r = Q "select count(*) from pg_trigger where tgname = 'time_superseded_submissions' and tgrelid = 'public.tasks'::regclass and tgenabled = 'O'"
  if ($r -ne "1") { $fail += "time_superseded_submissions trigger" }
  $snapAfter = Q $SnapSql
  Log "Snapshot after: $snapAfter"
  if ($snapAfter -ne $snapBefore) { $fail += "existing policies / triggers / privileges / columns / functions / buckets changed" }
  $dataAfter = Q $DataSql
  Log "Data after: $dataAfter"
  if ($dataAfter -ne $dataBefore) { Log "  Note: task data changed between the checks -- live activity; 074 changes no rows. Compare with the before line above." }
  if ($fail.Count) { Log ("VERIFY FAILED (074 is applied; report this log before anything else):`n  " + ($fail -join "`n  ")); exit 7 }
  Log "Verified: bucket, read policies, storage policies, constraint, grants, functions, trigger and snapshot."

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
  if ($rFail) { Log "REHEARSAL FAILED or incomplete (074 stays applied; report this log)."; exit 8 }
  $ok = $true
  Log "DONE: 074 applied, verified and rehearsed ($total checks). Backup: $dump  Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
