<#
  TaskManagement 2.0 -- STAGING ONLY database runner (zjldhnfsjdnpeolqxqmc).

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\staging\staging-db.ps1 -Step all

  Steps (one hidden password prompt per run; nothing is stored):
    baseline  read-only: migration level, table sizes, top pg_stat_statements
    inspect   read-only: accounts (role/team), workspaces, memberships, projects
    scenario  run scripts/staging/workflow-scenario.sql in ONE transaction (any
              failed check rolls everything back); data persists as "[QA 2.0] ..."
    uifixtures run scripts/staging/workflow-ui-fixtures.sql (one transaction): three
              small items in the states the Admin/Individual UI check needs
    tests     run every supabase/tests/database/*.test.sql (each rolls back)
    apply     apply every pending migration up to 064 in order -- each file +
              its schema_migrations row in ONE transaction; stops at the first failure
    rollback  run supabase/rollbacks/064..062 (only with -Confirm "ROLLBACK STAGING")
    redo      rollback 064..062, re-apply them, re-run tests and compare with the
              last saved "before" results (only with -Confirm "ROLLBACK STAGING")
    final     stage-approval guard (063): dry-run redo of 063+064 on real data
              (rolled back), apply the updated guard function, tests + compare,
              scenario, UI fixtures
    close     automatic item completion (064) + OM project access (065): dry run
              of 063+064+065 on real data (rolled back), apply the 064 block
              and 065, every test file + compare
    redo065   re-apply 065 after an edit (its rollback, then 065, one transaction
              each) and run only the -Only test files
    release   release readiness: dry run of all 062-065 rollbacks then all
              062-065 migrations on real data (rolled back), re-apply the
              updated 065, every test file + compare, scenario re-check
    finish    resume "final" after a dropped connection: tests from -From
              (default super_admin_deletion) + compare, a read-only count of
              LEAVE_SUBMITTED notifications per day, scenario re-check
              (rolled back), UI fixtures
    all       baseline -> apply up to 061 -> tests (before) -> apply 062-064
              -> tests (after) -> compare
  Refuses any host/user that is not the staging project. Logs go to
  %USERPROFILE%\TaskManagement-Backups\staging-workflow-2.0\ (never the repo).
#>
param(
  [ValidateSet("baseline", "inspect", "scenario", "uifixtures", "tests", "apply", "rollback", "redo", "final", "finish", "close", "redo065", "release", "all")][string]$Step = "all",
  [string]$Confirm = "",
  [string]$From = "",
  [string[]]$Only = @()
)
# psql writes notices/errors to stderr; PowerShell 5.1 would turn those into
# terminating errors under "Stop". Exit codes are checked explicitly instead.
$ErrorActionPreference = "Continue"
$Ref = "zjldhnfsjdnpeolqxqmc"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$logDir = Join-Path $env:USERPROFILE "TaskManagement-Backups\staging-workflow-2.0"
New-Item -ItemType Directory -Force $logDir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $logDir "$Step-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$sec = Read-Host "Staging ($Ref) database password" -AsSecureString
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
$env:PGUSER = "postgres.$Ref"; $env:PGDATABASE = "postgres"; $env:PGPORT = "5432"; $env:PGSSLMODE = "require"
$env:PGAPPNAME = "staging-workflow-2.0"

$hostOk = $null
foreach ($h in @("aws-1-eu-west-3.pooler.supabase.com")) {   # staging region (verified 2026-12-07)
  $env:PGHOST = $h
  $r = & psql -X -At -c "select current_database()" 2>&1 | Select-Object -Last 1
  if ($LASTEXITCODE -eq 0 -and $r -eq "postgres") { $hostOk = $h; break }
}
if (-not $hostOk) { Write-Host "Could not connect to staging: $r"; Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue; exit 1 }
Log "Connected to staging $Ref via $hostOk at $(Get-Date -Format s)"

function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return $o }

function Baseline {
  Log "== Baseline"
  Log ("Migration level: " + (Q "select max(version) from supabase_migrations.schema_migrations"))
  Log ("Rows: " + (Q "select 'tasks=' || (select count(*) from public.tasks) || ' profiles=' || (select count(*) from public.profiles) || ' time_entries=' || (select count(*) from public.time_entries) || ' activity_logs=' || (select count(*) from public.activity_logs)"))
  $has = Q "select count(*) from pg_extension where extname = 'pg_stat_statements'"
  if ($has -eq "1") {
    Log "Top 15 statements by total time (pg_stat_statements):"
    Q "select round(total_exec_time)::text || ' ms total | ' || calls || ' calls | ' || round(mean_exec_time::numeric, 2) || ' ms avg | ' || left(regexp_replace(query, '\s+', ' ', 'g'), 160) from extensions.pg_stat_statements where query ilike '%public.%' order by total_exec_time desc limit 15" | ForEach-Object { Log "  $_" }
  }
}

function Run-Tests([string]$label, [string]$from = "") {
  Log "== Tests ($label)"
  $summary = [ordered]@{}
  # One file at a time: files share fixture ids, so running them concurrently
  # makes their transactions wait on each other. Timeouts stop a stuck file
  # from blocking the run (each file is still its own rolled-back transaction).
  $env:PGOPTIONS = "-c lock_timeout=20s -c statement_timeout=120s"
  $files = @(Get-ChildItem (Join-Path $root "supabase\tests\database") -Filter "*.test.sql" | Sort-Object Name | Where-Object { (-not $from -or $_.Name -ge $from) -and (-not $Only.Count -or ($Only -join "," -split ",") -contains $_.Name) })
  $silent = 0
  foreach ($f in $files) {
    $out = & psql -X -At -f $f.FullName 2>&1 | Out-String
    $notOk = ([regex]::Matches($out, "(?m)^not ok \d+.*$") | ForEach-Object { $_.Value })
    $okCount = ([regex]::Matches($out, "(?m)^ok \d+")).Count
    # PowerShell 5.1 prefixes redirected stderr lines, so match ERROR anywhere.
    $err = ([regex]::Matches($out, "(?m)^.*ERROR:.*$") | Select-Object -First 1 | ForEach-Object { $_.Value })
    $state = if ($err -or ($okCount + $notOk.Count) -eq 0) { "ERROR" } elseif ($notOk.Count) { "FAIL" } else { "PASS" }
    $summary[$f.Name] = "$state ok=$okCount notok=$($notOk.Count)"
    Log ("  {0,-48} {1}" -f $f.Name, $summary[$f.Name])
    foreach ($n in $notOk) { Log "      $n" }
    if ($err) { Log "      $err" }
    if ($state -eq "ERROR" -and -not $err) {
      # No TAP output and no ERROR line: usually a connection problem (FATAL / timeout).
      $first = ($out -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -First 2
      Log ("      no output: " + (($first -join " | ") -replace 'password[^|]*', 'password <hidden>'))
      $silent++
      if ($silent -ge 2) { Log "  STOPPED: two files in a row produced no output -- the connection looks broken; rerun with -Step finish -From $($f.Name)"; break }
    } else { $silent = 0 }
  }
  Remove-Item Env:PGOPTIONS -ErrorAction SilentlyContinue
  $summary | ConvertTo-Json | Set-Content (Join-Path $logDir "tests-$label-$stamp.json") -Encoding utf8
  return $summary
}

function Apply([int]$UpTo = 64) {
  Log "== Apply pending migrations up to $("{0:D3}" -f $UpTo)"
  $level = [int](Q "select coalesce(max(version), '0') from supabase_migrations.schema_migrations where version ~ '^[0-9]{3}$'")
  $files = Get-ChildItem (Join-Path $root "supabase\migrations") -Filter "*.sql" |
    Where-Object { $_.Name -match '^(\d{3})_' -and [int]$Matches[1] -gt $level -and [int]$Matches[1] -le $UpTo } | Sort-Object Name
  foreach ($file in $files) {
    $n = $file.Name.Substring(0, 3)
    $name = $file.BaseName.Substring(4)
    $tmp = Join-Path $env:TEMP "staging-apply-$n.sql"
    "set lock_timeout = '10s';`n" + (Get-Content $file.FullName -Raw) + "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('$n', '$name', array[]::text[]);`n" |
      Set-Content $tmp -Encoding utf8
    $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
    $code = $LASTEXITCODE
    Remove-Item $tmp -ErrorAction SilentlyContinue
    if ($code -ne 0) { Log $out; throw "Applying $n failed -- that migration was rolled back; staging stays at the previous level." }
    Log "  $n applied ($name)"
  }
  if ($UpTo -ge 62) {
    Log ("Backfill: profiles with department = " + (Q "select count(*) from public.profiles where department_id is not null") +
         " / with unmatched team = " + (Q "select count(*) from public.profiles where team is not null and department_id is null") +
         " / status history rows = " + (Q "select count(*) from public.task_status_history"))
  }
}

function Rollback {
  if ($Confirm -ne "ROLLBACK STAGING") { throw 'Add -Confirm "ROLLBACK STAGING".' }
  foreach ($f in @("064_publishing", "063_workflow_stages_status_history", "062_departments")) {
    $out = & psql -X -v ON_ERROR_STOP=1 -f (Join-Path $root "supabase\rollbacks\$f.down.sql") 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { Log $out; throw "Rollback $f failed." }
    Log "  rolled back $f"
  }
}

function Inspect {
  Log "== Accounts (role | email | team | department | active)"
  Q "select role || ' | ' || coalesce(email,'-') || ' | ' || coalesce(team,'-') || ' | ' || coalesce((select code from public.departments d where d.id = p.department_id),'-') || ' | ' || is_active from public.profiles p order by role, email" | ForEach-Object { Log "  $_" }
  Log "== Workspaces (name | personal | members)"
  Q "select w.name || ' | ' || w.is_personal || ' | ' || string_agg(p.email || '(' || p.role || ')', ', ' order by p.email) from public.workspaces w left join public.workspace_members m on m.workspace_id = w.id left join public.profiles p on p.id = m.user_id group by w.id, w.name, w.is_personal order by w.name" | ForEach-Object { Log "  $_" }
  Log "== Projects (workspace | project | client | owner | created_by | default)"
  Q "select w.name || ' | ' || pr.name || ' | ' || coalesce(c.name, pr.client_name, '-') || ' | ' || coalesce(o.email,'-') || ' | ' || coalesce(cb.email,'-') || ' | ' || pr.is_default from public.projects pr join public.workspaces w on w.id = pr.workspace_id left join public.clients c on c.id = pr.client_id left join public.profiles o on o.id = pr.owner_id left join public.profiles cb on cb.id = pr.created_by order by w.name, pr.name" | ForEach-Object { Log "  $_" }
  Log "== Clients"
  Q "select w.name || ' | ' || c.name from public.clients c join public.workspaces w on w.id = c.workspace_id order by 1" | ForEach-Object { Log "  $_" }
  Log "== Workflow rows so far: items=$(Q "select count(*) from public.tasks where workflow_type <> 'NONE'") publications=$(Q "select count(*) from public.task_publications")"
}

# Down scripts carry their own BEGIN/COMMIT and schema_migrations bookkeeping;
# strip both so they can run inside one outer transaction.
function Strip-Tx([string]$path) {
  ((Get-Content $path) | Where-Object { $_ -notmatch '^\s*(begin|commit);\s*$' -and $_ -notmatch 'supabase_migrations\.schema_migrations' }) -join "`n"
}

function DryRun-Redo {
  Log "== Dry run: roll back 064+063, re-apply the edited 063+064 on the real staging data, then ROLLBACK (nothing kept)"
  $m = Join-Path $root "supabase\migrations"; $r = Join-Path $root "supabase\rollbacks"
  $sql = "begin;`nset local lock_timeout = '10s';`n" +
    (Strip-Tx (Join-Path $r "064_publishing.down.sql")) + "`n" + (Strip-Tx (Join-Path $r "063_workflow_stages_status_history.down.sql")) + "`n" +
    (Get-Content (Join-Path $m "063_workflow_stages_status_history.sql") -Raw) + "`n" + (Get-Content (Join-Path $m "064_publishing.sql") -Raw) + "`n" +
    "select 'DRYRUN-OK stage_guard=' || (pg_get_functiondef('private.validate_task_workflow()'::regprocedure) like '%can approve a stage%') || ' history_rows=' || (select count(*) from public.task_status_history);`nrollback;`n"
  $tmp = Join-Path $env:TEMP "staging-dryrun-redo.sql"
  Set-Content $tmp $sql -Encoding utf8
  $out = & psql -X -At -v ON_ERROR_STOP=1 -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  $line = ($out -split "`r?`n") | Where-Object { $_ -match "DRYRUN-OK" } | Select-Object -First 1
  if ($code -ne 0 -or -not $line) { Log $out; throw "Dry run failed -- rolled back, nothing changed." }
  Log "  $line (rolled back)"
}

function Apply-Guard {
  Log "== Apply the updated private.validate_task_workflow() from 063 (one transaction)"
  $text = Get-Content (Join-Path $root "supabase\migrations\063_workflow_stages_status_history.sql") -Raw
  $match = [regex]::Match($text, "(?s)create or replace function private\.validate_task_workflow\(\).*?revoke all on function private\.validate_task_workflow\(\) from public, anon, authenticated;")
  if (-not $match.Success) { throw "Could not find validate_task_workflow in 063." }
  $tmp = Join-Path $env:TEMP "staging-guard.sql"
  Set-Content $tmp ("set lock_timeout = '10s';`n" + $match.Value + "`n") -Encoding utf8
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log $out; throw "Applying the guard failed -- rolled back." }
  Log ("  guard live: " + (Q "select pg_get_functiondef('private.validate_task_workflow()'::regprocedure) like '%can approve a stage%'"))
}

function Run-SqlFile([string]$name, [string]$label) {
  Log "== $label (one transaction)"
  $out = & psql -X -At -v ON_ERROR_STOP=1 --single-transaction -f (Join-Path $PSScriptRoot $name) 2>&1 | Out-String
  $code = $LASTEXITCODE
  ($out -split "`r?`n") | Where-Object { $_ -match "PASS:|FAIL|ERROR|^\s+\[QA 2.0\]|==" } | ForEach-Object { Log ("  " + ($_ -replace '^.*NOTICE:\s*', '')) }
  if ($code -ne 0) { Log $out; throw "$label failed -- the transaction was rolled back; nothing was kept." }
  Log "$label committed."
}

function DryRun-Close {
  Log "== Dry run: roll back 064+063, re-apply 063+064, apply 065, then ROLLBACK (nothing kept)"
  $m = Join-Path $root "supabase\migrations"; $r = Join-Path $root "supabase\rollbacks"
  $sql = "begin;`nset local lock_timeout = '10s';`n" +
    (Strip-Tx (Join-Path $r "064_publishing.down.sql")) + "`n" + (Strip-Tx (Join-Path $r "063_workflow_stages_status_history.down.sql")) + "`n" +
    (Get-Content (Join-Path $m "063_workflow_stages_status_history.sql") -Raw) + "`n" + (Get-Content (Join-Path $m "064_publishing.sql") -Raw) + "`n" +
    (Get-Content (Join-Path $m "065_operational_manager_project_collaborators.sql") -Raw) + "`n" +
    "select 'DRYRUN-OK auto_complete=' || exists (select 1 from pg_trigger where tgname = 'complete_verified_work_item') || ' om_grant=' || (select count(*) from pg_policies where tablename = 'project_collaborators' and with_check like '%is_operational_manager_in_department%');`nrollback;`n"
  $tmp = Join-Path $env:TEMP "staging-dryrun-close.sql"
  Set-Content $tmp $sql -Encoding utf8
  $out = & psql -X -At -v ON_ERROR_STOP=1 -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  $line = ($out -split "`r?`n") | Where-Object { $_ -match "DRYRUN-OK" } | Select-Object -First 1
  if ($code -ne 0 -or -not $line) { Log $out; throw "Dry run failed -- rolled back, nothing changed." }
  Log "  $line (rolled back)"
}

# Release readiness of 062-065 on the real staging data: every rollback in
# reverse order, then every migration in order, inside ONE transaction that is
# rolled back (nothing kept). Proves both directions apply cleanly.
function DryRun-Release {
  Log "== Dry run: roll back 065, 064, 063, 062, re-apply 062-065, then ROLLBACK (nothing kept)"
  $m = Join-Path $root "supabase\migrations"; $r = Join-Path $root "supabase\rollbacks"
  $sql = "begin;`nset local lock_timeout = '10s';`n"
  foreach ($n in "065_operational_manager_project_collaborators", "064_publishing", "063_workflow_stages_status_history", "062_departments") {
    $sql += (Strip-Tx (Join-Path $r "$n.down.sql")) + "`n"
  }
  foreach ($n in "062_departments", "063_workflow_stages_status_history", "064_publishing", "065_operational_manager_project_collaborators") {
    $sql += (Get-Content (Join-Path $m "$n.sql") -Raw) + "`n"
  }
  $sql += "select 'DRYRUN-OK departments=' || (select count(*) from public.departments) || ' stage_guard=' || (pg_get_functiondef('private.validate_task_workflow()'::regprocedure) like '%can approve a stage%') || ' auto_complete=' || exists (select 1 from pg_trigger where tgname = 'complete_verified_work_item') || ' sa_collab_writes=' || (select count(*) from pg_policies where tablename = 'project_collaborators' and cmd in ('INSERT', 'DELETE') and coalesce(with_check, qual) like '%is_company_admin%') || ' sa_guarded=' || (select count(*) from pg_policies where tablename in ('task_comments', 'task_attachments', 'time_entries') and cmd <> 'SELECT' and coalesce(with_check, '') || coalesce(qual, '') like '%NOT%is_company_admin%');`nrollback;`n"
  $tmp = Join-Path $env:TEMP "staging-dryrun-release.sql"
  Set-Content $tmp $sql -Encoding utf8
  $out = & psql -X -At -v ON_ERROR_STOP=1 -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  $line = ($out -split "`r?`n") | Where-Object { $_ -match "DRYRUN-OK" } | Select-Object -First 1
  if ($code -ne 0 -or -not $line) { Log $out; throw "Dry run failed -- rolled back, nothing changed." }
  Log "  $line (rolled back)"
}

# 064 is already on staging: apply only its changed block (automatic completion
# trigger + verify_publication), in one transaction.
function Apply-AutoComplete {
  Log "== Apply the automatic-completion block from 064 (one transaction)"
  $text = Get-Content (Join-Path $root "supabase\migrations\064_publishing.sql") -Raw
  $match = [regex]::Match($text, "(?s)create or replace function private\.complete_verified_work_item\(\).*?grant execute on function public\.verify_publication\(uuid\) to authenticated;")
  if (-not $match.Success) { throw "Could not find the automatic-completion block in 064." }
  $tmp = Join-Path $env:TEMP "staging-autocomplete.sql"
  Set-Content $tmp ("set lock_timeout = '10s';`ndrop trigger if exists complete_verified_work_item on public.task_publications;`n" + $match.Value + "`n") -Encoding utf8
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log $out; throw "Applying the automatic-completion block failed -- rolled back." }
  Log ("  trigger live: " + (Q "select exists (select 1 from pg_trigger where tgname = 'complete_verified_work_item')"))
}

# The scenario refuses to run twice (its data persists). To re-check it after
# a change, run it once more WITHOUT that check inside a transaction that is
# rolled back: every PASS line is evaluated, nothing is kept.
function Verify-Scenario {
  Log "== Workflow scenario, verification only (rolled back, nothing kept)"
  $text = Get-Content (Join-Path $PSScriptRoot "workflow-scenario.sql") -Raw
  $guard = [regex]::Match($text, "(?s)do \$\$ begin\s+if exists \(select 1 from public\.tasks where title like '\[QA 2\.0\]%'\) then.*?end \$\$;")
  if (-not $guard.Success) { throw "Could not find the scenario's existence check." }
  $tmp = Join-Path $env:TEMP "staging-scenario-verify.sql"
  Set-Content $tmp ("begin;`n" + $text.Replace($guard.Value, "") + "`nrollback;`n") -Encoding utf8
  $out = & psql -X -At -v ON_ERROR_STOP=1 -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  ($out -split "`r?`n") | Where-Object { $_ -match "PASS:|FAIL|ERROR" } | ForEach-Object { Log ("  " + ($_ -replace '^.*NOTICE:\s*', '')) }
  if ($code -ne 0) { Log $out; throw "Scenario verification failed (rolled back)." }
  Log "Scenario verification passed (rolled back)."
}

function Compare-Results($before, $after) {
  # A regression is a file that passed before and doesn't now, or one that
  # fails more checks than before.
  Log "== Comparison (regressions = newly failing files or more failing checks)"
  $reg = 0
  foreach ($k in $after.Keys) {
    $b = if ($before.Contains($k)) { [string]$before[$k] } else { "(new)" }
    $nb = if ($b -match 'notok=(\d+)') { [int]$Matches[1] } else { 0 }
    $na = if ($after[$k] -match 'notok=(\d+)') { [int]$Matches[1] } else { 0 }
    if (($b -like "PASS*" -and $after[$k] -notlike "PASS*") -or ($b -ne "(new)" -and $na -gt $nb)) {
      $reg++; Log "  REGRESSION $k : $b -> $($after[$k])"
    }
  }
  Log "Regressions: $reg"
}

try {
  switch ($Step) {
    "baseline" { Baseline }
    "inspect" { Inspect }
    "uifixtures" {
      Log "== UI fixtures (one transaction)"
      $out = & psql -X -At -v ON_ERROR_STOP=1 --single-transaction -f (Join-Path $PSScriptRoot "workflow-ui-fixtures.sql") 2>&1 | Out-String
      $code = $LASTEXITCODE
      ($out -split "`r?`n") | Where-Object { $_ -match "PASS:|FAIL|ERROR|^\s+\[QA 2.0\]|==" } | ForEach-Object { Log ("  " + ($_ -replace '^.*NOTICE:\s*', '')) }
      if ($code -ne 0) { Log $out; throw "UI fixtures failed -- rolled back; nothing was kept." }
      Log "UI fixtures committed."
    }
    "scenario" {
      Log "== Workflow scenario (one transaction)"
      $out = & psql -X -At -v ON_ERROR_STOP=1 --single-transaction -f (Join-Path $PSScriptRoot "workflow-scenario.sql") 2>&1 | Out-String
      $code = $LASTEXITCODE
      ($out -split "`r?`n") | Where-Object { $_ -match "PASS:|FAIL|ERROR|^\s+\[QA 2.0\]|==" } | ForEach-Object { Log ("  " + ($_ -replace '^.*NOTICE:\s*', '')) }
      if ($code -ne 0) { Log $out; throw "Scenario failed -- the transaction was rolled back; nothing was kept." }
      Log "Scenario committed."
      $prev = Get-ChildItem $logDir -Filter "tests-before-*.json" | Sort-Object Name | Select-Object -Last 1
      $after = Run-Tests "post-scenario"
      if ($prev) {
        $before = @{}; (Get-Content $prev.FullName -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $before[$_.Name] = $_.Value }
        Log "Comparing against $($prev.Name)"
        Compare-Results $before $after
      }
    }
    "tests" { Run-Tests "now" | Out-Null }
    "final" {
      $prev = Get-ChildItem $logDir -Filter "tests-before-*.json" | Sort-Object Name | Select-Object -Last 1
      if (-not $prev) { throw "No saved 'before' results; run -Step all first." }
      $before = @{}; (Get-Content $prev.FullName -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $before[$_.Name] = $_.Value }
      DryRun-Redo
      Apply-Guard
      $after = Run-Tests "final"
      Log "Comparing against $($prev.Name)"
      Compare-Results $before $after
      Run-SqlFile "workflow-scenario.sql" "Workflow scenario"
      Run-SqlFile "workflow-ui-fixtures.sql" "UI fixtures"
    }
    "finish" {
      $prev = Get-ChildItem $logDir -Filter "tests-before-*.json" | Sort-Object Name | Select-Object -Last 1
      if (-not $prev) { throw "No saved 'before' results; run -Step all first." }
      $before = @{}; (Get-Content $prev.FullName -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $before[$_.Name] = $_.Value }
      Log ("  guard live: " + (Q "select pg_get_functiondef('private.validate_task_workflow()'::regprocedure) like '%can approve a stage%'"))
      Log "== Read-only: LEAVE_SUBMITTED notifications per day (counts only) and active super admins"
      Q "select coalesce(string_agg(d || ': ' || n, ', ' order by d), 'none') from (select (created_at at time zone 'Asia/Kolkata')::date::text d, count(*) n from public.notifications where type = 'LEAVE_SUBMITTED' group by 1) x" | ForEach-Object { Log "  $_" }
      Log ("  active super admins: " + (Q "select count(*) from public.profiles where role = 'SUPER_ADMIN' and is_active"))
      $start = if ($From) { $From } else { "super_admin_deletion.test.sql" }
      $after = Run-Tests "finish" $start
      Log "Comparing against $($prev.Name)"
      Compare-Results $before $after
      Verify-Scenario
      Run-SqlFile "workflow-ui-fixtures.sql" "UI fixtures"
    }
    "close" {
      $prev = Get-ChildItem $logDir -Filter "tests-before-*.json" | Sort-Object Name | Select-Object -Last 1
      if (-not $prev) { throw "No saved 'before' results; run -Step all first." }
      $before = @{}; (Get-Content $prev.FullName -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $before[$_.Name] = $_.Value }
      DryRun-Close
      Apply-AutoComplete
      Apply 65
      $after = Run-Tests "close" $From
      Log "Comparing against $($prev.Name)"
      Compare-Results $before $after
      Verify-Scenario
    }
    "redo065" {
      Log "== Re-apply 065: rollback script, then 065"
      $out = & psql -X -v ON_ERROR_STOP=1 -f (Join-Path $root "supabase\rollbacks\065_operational_manager_project_collaborators.down.sql") 2>&1 | Out-String
      if ($LASTEXITCODE -ne 0) { Log $out; throw "065 rollback failed." }
      Apply 65
      $null = Run-Tests "redo065"
    }
    "release" {
      $prev = Get-ChildItem $logDir -Filter "tests-before-*.json" | Sort-Object Name | Select-Object -Last 1
      if (-not $prev) { throw "No saved 'before' results; run -Step all first." }
      $before = @{}; (Get-Content $prev.FullName -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $before[$_.Name] = $_.Value }
      DryRun-Release
      Log "== Re-apply the updated 065: rollback script, then 065"
      $out = & psql -X -v ON_ERROR_STOP=1 -f (Join-Path $root "supabase\rollbacks\065_operational_manager_project_collaborators.down.sql") 2>&1 | Out-String
      if ($LASTEXITCODE -ne 0) { Log $out; throw "065 rollback failed." }
      Apply 65
      Log ("  migration level: " + (Q "select string_agg(version, ',' order by version) from supabase_migrations.schema_migrations where version >= '060'"))
      $after = Run-Tests "release" $From
      Log "Comparing against $($prev.Name)"
      Compare-Results $before $after
      Verify-Scenario
    }
    "apply" { Apply }
    "rollback" { Rollback }
    "all" {
      Baseline
      Apply 61                      # catch staging up with production (040-061)
      $before = Run-Tests "before"  # baseline = production schema
      Apply 64                      # 062-064
      $after = Run-Tests "after"
      Compare-Results $before $after
    }
    "redo" {
      $prev = Get-ChildItem $logDir -Filter "tests-before-*.json" | Sort-Object Name | Select-Object -Last 1
      if (-not $prev) { throw "No saved 'before' results; run -Step all first." }
      $before = @{}; (Get-Content $prev.FullName -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $before[$_.Name] = $_.Value }
      Log "Comparing against $($prev.Name)"
      Rollback
      Apply 64
      $after = Run-Tests "after"
      Compare-Results $before $after
    }
  }
  Log "Log: $log"
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
