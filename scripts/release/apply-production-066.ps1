<#
  Migration 066 (cross-department workflow assignment) -- PRODUCTION runner.
  Production Supabase project: xvendwapsifzzftukmqa (confirmed 2026-12-12 as
  Vercel Production's NEXT_PUBLIC_SUPABASE_URL).

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\apply-production-066.ps1

  Stops at the first problem. Nothing is changed before step 4.
    1. Confirmation phrase, session-pooler host (Dashboard -> Connect -> Session
       pooler), then the database password (hidden; kept only in this process,
       removed at the end, never logged).
    2. Pre-flight, read-only:
         - identity: .env.local points to this project; connected as postgres;
         - level: exactly 065 applied (065 required), no 066 row;
         - every table, column, function, trigger, policy and enum value 066
           relies on exists; none of the objects 066 creates exists yet;
         - the two functions 066 replaces are exactly the repo versions (063,
           030), so the rollback restores what production really had;
         - the API does not expose the "private" schema.
    3. Backup: pg_dump (custom) of public, private and supabase_migrations,
       verified with pg_restore --list. No verified backup = no migration.
    4. Applies 066 and its schema_migrations row in ONE transaction.
    5. Verifies functions, trigger, privileges, and that no existing
       project-access grant was modified or deleted.
    6. Rehearsal (scripts\release\rehearse-066.sql) in a transaction that is
       ALWAYS rolled back: Admin / OM / Individual / Super Admin checks with
       real accounts; nothing it creates survives.
  Logs and the backup go to %USERPROFILE%\TaskManagement-Backups\prod-066\ (never the repo).
  The rollback (supabase\rollbacks\066_...down.sql) is NOT run by this script.
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 066 TO PRODUCTION"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-066"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "apply-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
function Stop-Run([string]$m, [int]$code) { Log "STOP: $m Nothing was changed."; exit $code }
function Repo-Body([string]$file, [string]$header) {
  $t = Get-Content (Join-Path $root "supabase\migrations\$file") -Raw
  $i = $t.IndexOf($header); if ($i -lt 0) { throw "header not found in $file" }
  $a = $t.IndexOf('as $$', $i) + 5; $b = $t.IndexOf('$$;', $a)
  return $t.Substring($a, $b - $a)
}
function Squash([string]$s) { return ($s -replace '\s+', '') }

Write-Host "This applies migration 066 to PRODUCTION ($Ref)."
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (Dashboard > Connect > Session pooler, e.g. aws-0-ap-northeast-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "release-066"

$ok = $false
try {
  Log "Production migration 066 ($Ref via $pgHost) at $(Get-Date -Format s), commit $(git -C $root rev-parse --short HEAD), branch $(git -C $root branch --show-current)"

  # 2. Pre-flight (read-only) -------------------------------------------------
  $envUrl = (Get-Content (Join-Path $root ".env.local") | Where-Object { $_ -match '^NEXT_PUBLIC_SUPABASE_URL=' }) -replace '^NEXT_PUBLIC_SUPABASE_URL=', ''
  if ($envUrl -notmatch [regex]::Escape("$Ref.supabase.co")) { Stop-Run ".env.local does not point to $Ref." 2 }
  Log ("Identity: " + (Q "select current_database() || ' as ' || current_user"))
  Log ("Data: " + (Q "select (select count(*) from public.profiles) || ' profiles, ' || (select count(*) from public.workspaces) || ' workspaces, ' || (select count(*) from public.tasks) || ' tasks, ' || (select count(*) from public.project_collaborators) || ' project-access grants'"))

  if ((Q "select to_regclass('supabase_migrations.schema_migrations') is not null") -ne "t") { Stop-Run "supabase_migrations.schema_migrations is missing." 2 }
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  $has065 = Q "select count(*) from supabase_migrations.schema_migrations where version = '065'"
  $has066 = Q "select count(*) from supabase_migrations.schema_migrations where version = '066'"
  Log "Level: $level  065 row: $has065  066 row: $has066"
  if ($has065 -ne "1") { Stop-Run "migration 065 is not recorded as applied." 2 }
  if ($level -ne "065" -or $has066 -ne "0") { Stop-Run "production is not exactly at 065." 2 }

  $missing = @()
  foreach ($r in @("public.project_collaborators", "public.task_publications", "public.tasks", "public.projects", "public.workspaces",
                   "public.workspace_members", "public.profiles", "public.activity_logs", "public.departments")) {
    if ((Q "select to_regclass('$r') is not null") -ne "t") { $missing += "table $r" }
  }
  foreach ($c in @("project_collaborators.project_id", "project_collaborators.user_id", "project_collaborators.granted_by", "project_collaborators.granted_at",
                   "task_publications.work_item_id", "task_publications.assignee_id", "task_publications.published_at",
                   "tasks.project_id", "tasks.status", "tasks.workflow_type", "tasks.stage_kind", "projects.workspace_id",
                   "workspaces.is_personal", "profiles.is_active", "profiles.role", "profiles.full_name", "profiles.department_id",
                   "activity_logs.target_user_id")) {
    $t, $col = $c.Split(".")
    if ((Q "select count(*) from information_schema.columns where table_schema = 'public' and table_name = '$t' and column_name = '$col'") -ne "1") { $missing += "column $c" }
  }
  foreach ($f in @("private.can_create_task_in_project(uuid)", "private.current_user_role()",
                   "private.log_audit(uuid,uuid,uuid,public.activity_action,jsonb,jsonb)",
                   "public.create_task(uuid,text,uuid[],uuid,uuid,text,public.task_status,public.priority_level,public.task_type,date,date,date,numeric)",
                   "public.create_workflow_task(uuid,text,uuid[],public.workflow_type,public.workflow_stage_kind,uuid,uuid,uuid,text,public.priority_level,date)",
                   "public.create_work_item(uuid,text,public.workflow_type,uuid,uuid,text,public.priority_level,date,jsonb,jsonb)",
                   "private.protect_collaborator_assignments()", "private.log_collaborator_audit()",
                   "private.validate_project_collaborator()", "private.guard_task_publication()")) {
    if ((Q "select to_regprocedure('$f') is not null") -ne "t") { $missing += "function $f" }
  }
  foreach ($g in @("project_collaborators|validate_project_collaborator", "project_collaborators|protect_collaborator_assignments",
                   "project_collaborators|log_collaborator_audit", "task_publications|guard_task_publication")) {
    $t, $n = $g.Split("|")
    if ((Q "select count(*) from pg_trigger where tgrelid = 'public.$t'::regclass and tgname = '$n' and not tgisinternal and tgenabled <> 'D'") -ne "1") { $missing += "trigger $t.$n" }
  }
  foreach ($p in @("project_collaborators: operational managers grant", "project_collaborators: operational managers revoke")) {
    if ((Q "select count(*) from pg_policies where schemaname = 'public' and tablename = 'project_collaborators' and policyname = '$p'") -ne "1") { $missing += "policy `"$p`" (065)" }
  }
  if ((Q "select count(*) from pg_enum e join pg_type t on t.oid = e.enumtypid where t.typname = 'activity_action' and e.enumlabel = 'COLLABORATOR_ADDED'") -ne "1") { $missing += "activity_action COLLABORATOR_ADDED" }
  if ($missing.Count) { Stop-Run ("schema is missing what 066 needs:`n  " + ($missing -join "`n  ")) 2 }

  $present = @()
  foreach ($f in @("private.grant_workflow_project_access(uuid,uuid)", "private.grant_publisher_project_access()", "public.list_workflow_assignable_employees()")) {
    if ((Q "select to_regprocedure('$f') is not null") -eq "t") { $present += "function $f" }
  }
  if ((Q "select count(*) from pg_trigger where tgrelid = 'public.task_publications'::regclass and tgname = 'grant_publisher_project_access'") -ne "0") { $present += "trigger grant_publisher_project_access" }
  if ($present.Count) { Stop-Run ("objects created by 066 already exist:`n  " + ($present -join "`n  ")) 2 }

  # The functions 066 replaces must be exactly what the repo (and so the rollback) has.
  $drift = @()
  $live = Q "select prosrc from pg_proc where oid = to_regprocedure('public.create_workflow_task(uuid,text,uuid[],public.workflow_type,public.workflow_stage_kind,uuid,uuid,uuid,text,public.priority_level,date)')"
  if ((Squash $live) -ne (Squash (Repo-Body "063_workflow_stages_status_history.sql" "create or replace function public.create_workflow_task("))) { $drift += "public.create_workflow_task differs from 063" }
  $live = Q "select prosrc from pg_proc where oid = to_regprocedure('private.protect_collaborator_assignments()')"
  if ((Squash $live) -ne (Squash (Repo-Body "030_project_collaborators.sql" "create or replace function private.protect_collaborator_assignments()"))) { $drift += "private.protect_collaborator_assignments differs from 030" }
  if ($drift.Count) { Stop-Run ("production differs from the repo:`n  " + ($drift -join "`n  ")) 2 }

  $apiCfg = Q "select coalesce(array_to_string(rolconfig, ' ; '), '(none)') from pg_roles where rolname = 'authenticator'"
  Log "API role settings: $apiCfg"
  if ($apiCfg -match 'pgrst\.db_schemas=[^;]*\bprivate\b') { Stop-Run "the API exposes the private schema." 2 }
  Log "Pre-flight passed: 065 applied, schema compatible, no drift, private schema not exposed."

  # 3. Backup ------------------------------------------------------------------
  $dump = Join-Path $dir "prod-before-066-$stamp.dump"
  Log "Backup: pg_dump public + private + supabase_migrations -> $dump"
  $out = & pg_dump --no-password --format=custom --no-owner --no-privileges --schema=public --schema=private --schema=supabase_migrations --file=$dump 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $dump) -or (Get-Item $dump).Length -eq 0) { Stop-Run "backup failed.`n$out" 3 }
  $list = & pg_restore --list $dump 2>&1
  if ($LASTEXITCODE -ne 0) { Stop-Run "backup cannot be read back.`n$($list | Out-String)" 3 }
  $entries = ($list | Where-Object { $_ -match '^\d+;' }).Count
  $tables = ($list | Where-Object { $_ -match 'TABLE DATA public ' }).Count
  $collab = ($list | Where-Object { $_ -match 'TABLE DATA public project_collaborators' }).Count
  $migData = ($list | Where-Object { $_ -match 'TABLE DATA supabase_migrations schema_migrations' }).Count
  $size = [math]::Round((Get-Item $dump).Length / 1MB, 2)
  Log "Backup verified: $size MB, $entries entries, $tables public table-data entries, project_collaborators=$collab, schema_migrations=$migData"
  if ($entries -lt 50 -or $tables -lt 10 -or $collab -ne 1 -or $migData -ne 1) { Stop-Run "backup looks incomplete." 3 }

  # Snapshot of every existing grant, to prove nothing is modified or deleted.
  $snapSql = "select count(*) || ':' || coalesce(md5(string_agg(project_id::text || user_id::text || coalesce(granted_by::text, '') || granted_at::text, ',' order by project_id, user_id)), '') from public.project_collaborators"
  $before = Q $snapSql
  Log "Grants before: $before"

  # 4. Apply (one transaction) -------------------------------------------------
  $file = Join-Path $root "supabase\migrations\066_workflow_cross_department_assignment.sql"
  $tmp = Join-Path $env:TEMP "prod-mig-066-$stamp.sql"
  ("set lock_timeout = '10s';`n" + (Get-Content $file -Raw) +
    "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('066', 'workflow_cross_department_assignment', array[]::text[]);`n") |
    Set-Content -Path $tmp -Encoding utf8
  Log "== Applying 066"
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log "FAILED 066 (rolled back; production unchanged):`n$out"; exit 5 }
  Log "OK 066 applied"

  # 5. Verification ------------------------------------------------------------
  $fail = @()
  if ((Q "select count(*) from supabase_migrations.schema_migrations where version = '066'") -ne "1") { $fail += "schema_migrations row 066" }
  foreach ($f in @("private.grant_workflow_project_access(uuid,uuid)", "private.grant_publisher_project_access()", "public.list_workflow_assignable_employees()")) {
    if ((Q "select to_regprocedure('$f') is not null") -ne "t") { $fail += "function $f" }
  }
  if ((Q "select count(*) from pg_trigger where tgrelid = 'public.task_publications'::regclass and tgname = 'grant_publisher_project_access' and tgenabled <> 'D'") -ne "1") { $fail += "trigger grant_publisher_project_access" }
  $priv = Q "select has_function_privilege('authenticated', 'public.list_workflow_assignable_employees()', 'EXECUTE')::text || has_function_privilege('anon', 'public.list_workflow_assignable_employees()', 'EXECUTE')::text || has_function_privilege('authenticated', 'private.grant_workflow_project_access(uuid,uuid)', 'EXECUTE')::text || has_function_privilege('anon', 'private.grant_workflow_project_access(uuid,uuid)', 'EXECUTE')::text"
  if ($priv -ne "truefalsetruefalse") { $fail += "privileges (authenticated yes / anon no): $priv" }
  if ((Q "select position('grant_workflow_project_access' in prosrc) > 0 from pg_proc where oid = to_regprocedure('public.create_workflow_task(uuid,text,uuid[],public.workflow_type,public.workflow_stage_kind,uuid,uuid,uuid,text,public.priority_level,date)')") -ne "t") { $fail += "create_workflow_task not updated" }
  if ((Q "select position('task_publications' in prosrc) > 0 from pg_proc where oid = to_regprocedure('private.protect_collaborator_assignments()')") -ne "t") { $fail += "revocation guard not updated" }
  $after = Q $snapSql
  Log "Grants after:  $after"
  if ($after -ne $before) { $fail += "existing project-access grants changed" }
  if ($fail.Count) { Log ("VERIFY FAILED (066 is applied; do NOT deploy the app; report this):`n  " + ($fail -join "`n  ")); exit 7 }
  Log "Verified: functions, trigger, privileges, existing grants unchanged."

  # 6. Rehearsal (always rolled back) -----------------------------------------
  Log "== Rehearsal (one transaction, always rolled back)"
  $out = & psql -X -q -At -v ON_ERROR_STOP=1 -f (Join-Path $root "scripts\release\rehearse-066.sql") 2>&1
  $rCode = $LASTEXITCODE
  $rows = @($out | Where-Object { "$_" -like "RH|*" })
  foreach ($r in $rows) { $p = "$r".Split("|"); Log ("  {0,-5} {1,-66} {2}" -f $p[3], $p[2], $p[4]) }
  $rFail = @($rows | Where-Object { "$_" -match '\|FAIL\|' }).Count
  if ($rCode -ne 0 -or $rows.Count -eq 0) { Log "Rehearsal did not complete:`n$($out | Out-String)"; $rFail = 1 }
  if ((Q "select count(*) from public.tasks where title like 'Rehearsal % (rolled back)' or title like 'Rehearsal%stage'") -ne "0") { Log "Rehearsal rows found after rollback!"; $rFail = 1 }
  if ((Q $snapSql) -ne $before) { Log "Grants changed after the rehearsal!"; $rFail = 1 }
  if ($rFail) { Log "REHEARSAL FAILED (066 stays applied; do NOT deploy the app; report this log)."; exit 8 }
  $ok = $true
  Log "DONE: 066 applied and rehearsed. Backup: $dump  Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
