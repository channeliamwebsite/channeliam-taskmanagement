<#
  Migration 073 (temporary verification attachments + work item delete guard) -- PRODUCTION runner.
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\apply-production-073.ps1

  Run it BEFORE merging the 073 app (the workflow pages read the new task_attachments columns).
  Stops at the first problem. Nothing is changed before step 4.
    1. Confirmation phrase, session-pooler host, database password (hidden; kept
       only in this process, removed at the end, never logged).
    2. Pre-flight, read-only: .env.local points to this project; connected as
       postgres; 073 file byte-identical to commit 995b225; level 070-072, no 073
       row; prerequisites exist (incl. storage.objects.owner_id); none of 073's
       objects exist; no bucket named verification-attachments; foreign keys
       complete; snapshot of policies/triggers/privileges/columns/functions
       outside 073's objects; data fingerprint (tasks, history, attachments).
    3. Backup: pg_dump (custom) of public, private and supabase_migrations,
       verified with pg_restore --list. No verified backup = no migration.
    4. Applies 073 and its schema_migrations row in ONE transaction.
    5. Verifies bucket (private, 10 MB, 3 MIME types), the 3 storage policies,
       column grants, function privileges, delete guard trigger, snapshot and data.
    6. Rehearsal: supabase\tests\database\verification_attachments.test.sql
       (one transaction, ALWAYS rolled back); then checks nothing survived.
  Logs and the backup go to %USERPROFILE%\TaskManagement-Backups\prod-073\ (never the repo).
  Rollback (NOT run here): supabase\rollbacks\073_verification_attachments.down.sql.
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 073 TO PRODUCTION"
$Commit = "995b225"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-073"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "apply-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
function Stop-Run([string]$m, [int]$code) { Log "STOP: $m Nothing was changed."; exit $code }

$M073 = "supabase\migrations\073_verification_attachments.sql"
$Test = "supabase\tests\database\verification_attachments.test.sql"
$ChangedTables = "'task_attachments'"
$NewFns = "'add_verification_attachments','verification_cleanup_candidates','mark_verification_attachments_expired','guard_work_item_delete'"
$Bucket = "verification-attachments"

# Everything 073 must NOT change (outside task_attachments and its own new objects).
$SnapSql = @"
select md5(string_agg(x, E'\n' order by x)) || ' (' || count(*) || ' items)' from (
  select 'pol|' || schemaname || '.' || tablename || '|' || policyname || '|' || cmd || '|' || array_to_string(roles, ',') || '|' || coalesce(qual, '') || '|' || coalesce(with_check, '') as x
  from pg_policies where schemaname in ('public', 'private', 'storage')
    and policyname not like 'verification-attachments:%'
  union all
  select 'trg|' || c.oid::regclass::text || '|' || t.tgname || '|' || t.tgenabled::text || '|' || t.tgfoid::regprocedure::text
  from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
  where not t.tgisinternal and n.nspname in ('public', 'private', 'auth') and t.tgname <> 'guard_work_item_delete'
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

Write-Host "This applies migration 073 (verification attachments + work item delete guard) to PRODUCTION ($Ref)."
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "release-073"

$ok = $false
try {
  Log "Production migration 073 ($Ref via $pgHost) at $(Get-Date -Format s), release commit $Commit"

  # 2. Pre-flight (read-only) -------------------------------------------------
  $envFile = Join-Path $root ".env.local"
  if (-not (Test-Path $envFile)) { $envFile = Join-Path $root "..\.env.local" }
  $envUrl = (Get-Content $envFile | Where-Object { $_ -match '^NEXT_PUBLIC_SUPABASE_URL=' }) -replace '^NEXT_PUBLIC_SUPABASE_URL=', ''
  if ($envUrl -notmatch [regex]::Escape("$Ref.supabase.co")) { Stop-Run ".env.local does not point to $Ref." 2 }
  $fileHash = (& git -C $root hash-object $M073.Replace('\', '/')) 2>&1
  $commitHash = (& git -C $root rev-parse "${Commit}:supabase/migrations/073_verification_attachments.sql") 2>&1
  Log "073 file: $fileHash  commit ${Commit}: $commitHash"
  if (-not $fileHash -or "$fileHash" -ne "$commitHash") { Stop-Run "the 073 file differs from commit $Commit (or the commit is missing; git fetch first)." 2 }

  $who = Q "select current_database() || ' as ' || current_user"
  Log "Identity: $who"
  if ($who -notmatch '^postgres as postgres$') { Stop-Run "not connected as postgres to the postgres database." 2 }

  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  $has073 = Q "select count(*) from supabase_migrations.schema_migrations where version = '073'"
  Log "Level: $level  073 rows: $has073"
  if ($has073 -ne "0") { Stop-Run "073 is already recorded." 2 }
  if ($level -notin @("070", "071", "072")) { Stop-Run "expected production at 070-072 (latest: $level)." 2 }

  $missing = @()
  foreach ($r in @("public.tasks", "public.task_attachments", "public.task_assignees", "public.task_status_history", "public.task_publications", "public.task_comments", "storage.objects", "storage.buckets")) {
    if ((Q "select to_regclass('$r') is not null") -ne "t") { $missing += "table $r" }
  }
  foreach ($f in @("private.accessible_task_ids()", "private.current_user_role()", "storage.foldername(text)")) {
    if ((Q "select to_regprocedure('$f') is not null") -ne "t") { $missing += "function $f" }
  }
  foreach ($c in @("storage.objects.owner_id", "storage.objects.metadata", "public.tasks.workflow_type", "public.task_publications.work_item_id")) {
    $p = $c.Split(".")
    if ((Q "select count(*) from information_schema.columns where table_schema = '$($p[0])' and table_name = '$($p[1])' and column_name = '$($p[2])'") -ne "1") { $missing += "column $c" }
  }
  if ($missing.Count) { Stop-Run ("schema is missing what 073 needs:`n  " + ($missing -join "`n  ")) 2 }

  $exists = Q "select concat_ws(', ',
      (select string_agg(attname, ',') from pg_attribute where attrelid = 'public.task_attachments'::regclass and attname in ('kind','storage_path','description','submission_id','expires_at','expired_at') and not attisdropped),
      (select string_agg(proname, ',') from pg_proc where pronamespace in ('public'::regnamespace, 'private'::regnamespace) and proname in ($NewFns)),
      (select string_agg(id, ',') from storage.buckets where id = '$Bucket'),
      (select string_agg(policyname, ',') from pg_policies where policyname like 'verification-attachments:%'))"
  if ($exists) { Stop-Run "073 objects already exist: $exists" 2 }

  $fk = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\check-foreign-keys.sql") 2>&1 | Where-Object { "$_" -like "FKSUM|*" }
  Log "Foreign keys: $fk"
  if ("$fk" -notmatch '\|missing=0\|') { Stop-Run "foreign keys are missing (run repair-production-foreign-keys.ps1 -CheckOnly)." 2 }
  $apiCfg = Q "select coalesce(array_to_string(rolconfig, ' ; '), '(none)') from pg_roles where rolname = 'authenticator'"
  if ($apiCfg -match 'pgrst\.db_schemas=[^;]*\bprivate\b') { Stop-Run "the API exposes the private schema." 2 }
  $pgtap = Q "select count(*) from pg_available_extensions where name = 'pgtap'"
  if ($pgtap -ne "1") { Stop-Run "pgtap is not available for the rehearsal." 2 }

  $snapBefore = Q $SnapSql
  $dataBefore = Q $DataSql
  Log "Snapshot (outside 073's objects): $snapBefore"
  Log "Data: $dataBefore"
  Log "Pre-flight passed."

  # 3. Backup ------------------------------------------------------------------
  $dump = Join-Path $dir "prod-before-073-$stamp.dump"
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
  $tmp = Join-Path $env:TEMP "prod-mig-073-$stamp.sql"
  ("set lock_timeout = '10s';`n" + (Get-Content (Join-Path $root $M073) -Raw) +
    "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('073', 'verification_attachments', array[]::text[]);`n") |
    Set-Content -Path $tmp -Encoding utf8
  Log "== Applying 073"
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log "FAILED 073 (rolled back; production unchanged):`n$out"; exit 5 }
  Log "OK 073 applied"

  # 5. Verification (explicit ::text casts) --------------------------------------
  $fail = @()
  if ((Q "select count(*) from supabase_migrations.schema_migrations where version = '073'") -ne "1") { $fail += "schema_migrations row 073" }
  $r = Q "select public::text || '|' || coalesce(file_size_limit::text, '-') || '|' || array_to_string(allowed_mime_types, ',') from storage.buckets where id = '$Bucket'"
  Log "  bucket (public|limit|types): $r"
  if ($r -ne "false|10485760|image/jpeg,image/png,image/webp") { $fail += "bucket ($r)" }
  $r = Q "select string_agg(cmd || ':' || array_to_string(roles, ','), ' ' order by cmd) from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'verification-attachments:%'"
  Log "  storage policies: $r"
  if ($r -ne "DELETE:authenticated INSERT:authenticated SELECT:authenticated") { $fail += "storage policies ($r)" }
  $r = Q "select (select relrowsecurity::text from pg_class where oid = 'public.task_attachments'::regclass) || '|' ||
            has_column_privilege('authenticated', 'public.task_attachments', 'file_url', 'INSERT')::text || '|' ||
            has_column_privilege('authenticated', 'public.task_attachments', 'kind', 'INSERT')::text || '|' ||
            has_column_privilege('authenticated', 'public.task_attachments', 'expires_at', 'INSERT')::text || '|' ||
            has_column_privilege('authenticated', 'public.task_attachments', 'expires_at', 'UPDATE')::text"
  Log "  task_attachments (rls|insert file_url|insert kind|insert expires_at|update expires_at): $r"
  if ($r -ne "true|true|false|false|false") { $fail += "task_attachments grants ($r)" }
  foreach ($f in @(@("public.add_verification_attachments(uuid,uuid,jsonb,integer)", "true|false|false"),
                   @("public.verification_cleanup_candidates(integer,integer)", "false|false|true"),
                   @("public.mark_verification_attachments_expired(uuid[])", "false|false|true"),
                   @("private.guard_work_item_delete()", "false|false|false"))) {
    $r = Q "select has_function_privilege('authenticated', '$($f[0])', 'EXECUTE')::text || '|' || has_function_privilege('anon', '$($f[0])', 'EXECUTE')::text || '|' || has_function_privilege('service_role', '$($f[0])', 'EXECUTE')::text"
    Log "  $($f[0]) (authenticated|anon|service_role): $r"
    if ($r -ne $f[1]) { $fail += "privileges of $($f[0]) ($r)" }
  }
  $r = Q "select count(*) from pg_trigger where tgname = 'guard_work_item_delete' and tgrelid = 'public.tasks'::regclass and tgenabled = 'O'"
  if ($r -ne "1") { $fail += "delete guard trigger" }
  $snapAfter = Q $SnapSql
  Log "Snapshot after: $snapAfter"
  if ($snapAfter -ne $snapBefore) { $fail += "existing policies / triggers / privileges / columns / functions / buckets changed" }
  $dataAfter = Q $DataSql
  Log "Data after: $dataAfter"
  if ($dataAfter -ne $dataBefore) { $fail += "task / history / publication / comment / attachment / storage data changed" }
  if ($fail.Count) { Log ("VERIFY FAILED (073 is applied; report this log before anything else):`n  " + ($fail -join "`n  ")); exit 7 }
  Log "Verified: bucket, storage policies, grants, functions, trigger, snapshot and data unchanged."

  # 6. Rehearsal: the pgTAP test, always rolled back ---------------------------
  Log "== Rehearsal ($Test; one transaction, always rolled back)"
  $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root $Test) 2>&1
  $rCode = $LASTEXITCODE
  $tap = @($out | Where-Object { "$_" -match '^(not )?ok \d+' })
  foreach ($t in $tap) { Log "  $t" }
  $notOk = @($tap | Where-Object { "$_" -match '^not ok' }).Count
  $rFail = $false
  if ($rCode -ne 0 -or $tap.Count -lt 20 -or $notOk -gt 0) { Log "Rehearsal: $($tap.Count) checks, $notOk failed, exit $rCode`n$($out | Out-String)"; $rFail = $true }
  if ((Q $SnapSql) -ne $snapBefore -or (Q $DataSql) -ne $dataBefore) { Log "Snapshot or data changed after the rehearsal!"; $rFail = $true }
  if ((Q "select count(*) from pg_extension where extname = 'pgtap'") -ne "0") { Log "Note: pgtap extension is installed (it was before, or the rollback kept it)." }
  if ($rFail) { Log "REHEARSAL FAILED or incomplete (073 stays applied; report this log)."; exit 8 }
  $ok = $true
  Log "DONE: 073 applied, verified and rehearsed ($($tap.Count) checks). Backup: $dump  Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
