<#
  TaskManagement 2.0 -- STAGING ONLY database runner (zjldhnfsjdnpeolqxqmc).

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\staging\staging-db.ps1 -Step all

  Steps (one hidden password prompt per run; nothing is stored):
    baseline  read-only: migration level, table sizes, top pg_stat_statements
    tests     run every supabase/tests/database/*.test.sql (each rolls back)
    apply     apply 062, 063, 064 -- each file + its schema_migrations row in
              ONE transaction (ON_ERROR_STOP); stops at the first failure
    rollback  run supabase/rollbacks/064..062 (only with -Confirm "ROLLBACK STAGING")
    all       baseline -> tests (before) -> apply -> tests (after) -> compare
  Refuses any host/user that is not the staging project. Logs go to
  %USERPROFILE%\TaskManagement-Backups\staging-workflow-2.0\ (never the repo).
#>
param(
  [ValidateSet("baseline", "tests", "apply", "rollback", "all")][string]$Step = "all",
  [string]$Confirm = ""
)
$ErrorActionPreference = "Stop"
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
foreach ($h in @("aws-0-ap-south-1.pooler.supabase.com", "aws-0-ap-northeast-1.pooler.supabase.com", "aws-1-ap-south-1.pooler.supabase.com")) {
  $env:PGHOST = $h
  $r = & psql -X -At -c "select current_database()" 2>$null
  if ($LASTEXITCODE -eq 0 -and $r -eq "postgres") { $hostOk = $h; break }
}
if (-not $hostOk) { throw "Could not connect to staging (wrong password or pooler host)." }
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

function Run-Tests([string]$label) {
  Log "== Tests ($label)"
  $summary = [ordered]@{}
  foreach ($f in Get-ChildItem (Join-Path $root "supabase\tests\database") -Filter "*.test.sql" | Sort-Object Name) {
    $out = & psql -X -At -f $f.FullName 2>&1 | Out-String
    $notOk = ([regex]::Matches($out, "(?m)^not ok \d+.*$") | ForEach-Object { $_.Value })
    $okCount = ([regex]::Matches($out, "(?m)^ok \d+")).Count
    $err = ([regex]::Matches($out, "(?m)^psql:.*ERROR:.*$") | Select-Object -First 1 | ForEach-Object { $_.Value })
    $state = if ($err) { "ERROR" } elseif ($notOk.Count) { "FAIL" } else { "PASS" }
    $summary[$f.Name] = "$state ok=$okCount notok=$($notOk.Count)"
    Log ("  {0,-48} {1}" -f $f.Name, $summary[$f.Name])
    foreach ($n in $notOk) { Log "      $n" }
    if ($err) { Log "      $err" }
  }
  $summary | ConvertTo-Json | Set-Content (Join-Path $logDir "tests-$label-$stamp.json") -Encoding utf8
  return $summary
}

function Apply {
  Log "== Apply 062-064"
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  foreach ($n in @("062", "063", "064")) {
    $done = Q "select count(*) from supabase_migrations.schema_migrations where version = '$n'"
    if ($done -eq "1") { Log "  $n already applied -- skipped"; continue }
    $file = Get-ChildItem (Join-Path $root "supabase\migrations") -Filter "${n}_*.sql" | Select-Object -First 1
    $name = $file.BaseName.Substring(4)
    $tmp = Join-Path $env:TEMP "staging-apply-$n.sql"
    "set lock_timeout = '10s';`n" + (Get-Content $file.FullName -Raw) + "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('$n', '$name', array[]::text[]);`n" |
      Set-Content $tmp -Encoding utf8
    $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
    Remove-Item $tmp -ErrorAction SilentlyContinue
    if ($LASTEXITCODE -ne 0) { Log $out; throw "Applying $n failed -- rolled back, staging stays at the previous level." }
    Log "  $n applied"
  }
  Log ("Backfill: profiles with department = " + (Q "select count(*) from public.profiles where department_id is not null") +
       " / with unmatched team = " + (Q "select count(*) from public.profiles where team is not null and department_id is null") +
       " / status history rows = " + (Q "select count(*) from public.task_status_history"))
}

function Rollback {
  if ($Confirm -ne "ROLLBACK STAGING") { throw 'Add -Confirm "ROLLBACK STAGING".' }
  foreach ($f in @("064_publishing", "063_workflow_stages_status_history", "062_departments")) {
    $out = & psql -X -v ON_ERROR_STOP=1 -f (Join-Path $root "supabase\rollbacks\$f.down.sql") 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { Log $out; throw "Rollback $f failed." }
    Log "  rolled back $f"
  }
}

try {
  switch ($Step) {
    "baseline" { Baseline }
    "tests" { Run-Tests "now" | Out-Null }
    "apply" { Apply }
    "rollback" { Rollback }
    "all" {
      Baseline
      $before = Run-Tests "before"
      Apply
      $after = Run-Tests "after"
      Log "== Comparison (regressions = PASS before, not PASS after)"
      $reg = 0
      foreach ($k in $after.Keys) {
        $b = if ($before.Contains($k)) { $before[$k] } else { "(new)" }
        if ($b -like "PASS*" -and $after[$k] -notlike "PASS*") { $reg++; Log "  REGRESSION $k : $b -> $($after[$k])" }
      }
      Log "Regressions: $reg"
    }
  }
  Log "Log: $log"
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
