<#
  TaskManagement 2.0 -- STAGING ONLY database runner (zjldhnfsjdnpeolqxqmc).

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\staging\staging-db.ps1 -Step all

  Steps (one hidden password prompt per run; nothing is stored):
    baseline  read-only: migration level, table sizes, top pg_stat_statements
    tests     run every supabase/tests/database/*.test.sql (each rolls back)
    apply     apply every pending migration up to 064 in order -- each file +
              its schema_migrations row in ONE transaction; stops at the first failure
    rollback  run supabase/rollbacks/064..062 (only with -Confirm "ROLLBACK STAGING")
    redo      rollback 064..062, re-apply them, re-run tests and compare with the
              last saved "before" results (only with -Confirm "ROLLBACK STAGING")
    all       baseline -> apply up to 061 -> tests (before) -> apply 062-064
              -> tests (after) -> compare
  Refuses any host/user that is not the staging project. Logs go to
  %USERPROFILE%\TaskManagement-Backups\staging-workflow-2.0\ (never the repo).
#>
param(
  [ValidateSet("baseline", "tests", "apply", "rollback", "redo", "all")][string]$Step = "all",
  [string]$Confirm = ""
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

function Run-Tests([string]$label) {
  Log "== Tests ($label)"
  $summary = [ordered]@{}
  # One file at a time: files share fixture ids, so running them concurrently
  # makes their transactions wait on each other. Timeouts stop a stuck file
  # from blocking the run (each file is still its own rolled-back transaction).
  $env:PGOPTIONS = "-c lock_timeout=20s -c statement_timeout=120s"
  $files = @(Get-ChildItem (Join-Path $root "supabase\tests\database") -Filter "*.test.sql" | Sort-Object Name)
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
    "tests" { Run-Tests "now" | Out-Null }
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
