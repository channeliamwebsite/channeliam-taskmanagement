<#
  Proves that a production backup can be restored, by restoring it.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\verify-backup.ps1 -Dump "<file.dump>"

  "pg_restore --list" only reads the table of contents. The backups of December
  2026 passed that check although stock Postgres refuses to create most of their
  tables: Supabase stores a private column option (pg_attver) that the dump
  repeats and stock Postgres rejects.

    1. Starts a throwaway Postgres on 127.0.0.1 (random port and password) in a
       new folder under %TEMP%, with stand-ins for what the backup refers to but
       does not contain: auth.users, auth.uid(), btree_gist and the API roles.
    2. Restores everything, stopping at the first error. Only the pg_attver
       option is left out; table data is passed through untouched.
    3. Compares the restored row count of every table with the rows in the file.
    4. Stops the throwaway Postgres and deletes its folder, also after a failure.

  Never connects to production: every PG* variable is removed first and only
  127.0.0.1 is used. Needs the PostgreSQL 17 tools (initdb included).
  The backup holds no logins (auth.users), stored files, scheduled jobs or
  privileges, so this does not prove that a whole project can be rebuilt from it.

  -CountsOut <file>  writes "schema.table|rows" for every table in the backup.
  -RunSql <files>    then runs these psql scripts, in order, on the restored copy
                     and prints their output (rehearses a migration on real data).
  Exit code: 0 = restored completely, 1 = not proven.
#>
param([Parameter(Mandatory = $true)][string]$Dump, [string]$CountsOut = "", [string[]]$RunSql = @())
$ErrorActionPreference = "Stop"
foreach ($v in @(Get-ChildItem Env: | Where-Object { $_.Name -like "PG*" })) { Remove-Item "Env:$($v.Name)" }

$utf8 = New-Object Text.UTF8Encoding($false)
$clock = [Diagnostics.Stopwatch]::StartNew()
$work = Join-Path $env:TEMP ("verify-backup-" + [guid]::NewGuid().ToString("N"))
$data = Join-Path $work "data"
$started = $false; $code = 1; $step = 0

# The running server still holds the output files of "pg_ctl start".
function ReadShared([string]$p) {
  $r = New-Object IO.StreamReader((New-Object IO.FileStream($p, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)), $utf8)
  try { return $r.ReadToEnd() } finally { $r.Dispose() }
}
# Output goes to files: postgres would otherwise keep a captured pipe open.
function Run([string]$exe, [string]$arguments) {
  $script:step++
  $o = Join-Path $work "out$script:step.txt"; $e = Join-Path $work "err$script:step.txt"
  $p = Start-Process -FilePath $exe -ArgumentList $arguments -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
  $null = $p.Handle   # keeps ExitCode available
  if (-not $p.WaitForExit(180000)) { $p.Kill(); throw "$(Split-Path -Leaf $exe) did not finish within 3 minutes" }
  $out = ReadShared $o; $err = ReadShared $e
  if ($p.ExitCode -ne 0) {
    $lines = @(($err + "`n" + $out) -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 8)
    throw "$(Split-Path -Leaf $exe) failed (exit $($p.ExitCode)):`n  $($lines -join "`n  ")"
  }
  return $out
}
function Sql([string]$name, [string]$text) {
  $f = Join-Path $work "$name.sql"
  [IO.File]::WriteAllText($f, $text, $utf8)
  return Run $psql "-X -q -At -w -h 127.0.0.1 -p $port -U postgres -d postgres -v ON_ERROR_STOP=1 --single-transaction -f `"$f`""
}

try {
  $Dump = (Resolve-Path -LiteralPath $Dump).Path
  $bin = Split-Path -Parent (Get-Command psql -CommandType Application | Select-Object -First 1).Source
  $psql = Join-Path $bin "psql.exe"; $initdb = Join-Path $bin "initdb.exe"; $ctl = Join-Path $bin "pg_ctl.exe"; $restore = Join-Path $bin "pg_restore.exe"
  foreach ($x in @($initdb, $ctl, $restore)) { if (-not (Test-Path $x)) { throw "$x is missing (the full PostgreSQL 17 installation is needed)" } }
  New-Item -ItemType Directory -Path $work | Out-Null

  # 1. Read the backup. Only statements are filtered, never the rows of a COPY block.
  $sections = @{}; $rows = [ordered]@{}; $dropped = 0
  foreach ($s in @("pre-data", "data", "post-data")) {
    $f = Join-Path $work "raw.sql"
    $null = Run $restore "--no-owner --no-privileges --section=$s -f `"$f`" `"$Dump`""
    $sb = New-Object Text.StringBuilder
    $table = $null
    foreach ($line in ([IO.File]::ReadAllText($f, $utf8) -split "`r?`n")) {
      if ($table) {
        if ($line -ceq '\.') { $table = $null } else { $rows[$table]++ }
      } elseif ($s -eq "data" -and $line -cmatch '^COPY (\S+) \(.*\) FROM stdin;$') {
        $table = $Matches[1]; $rows[$table] = 0
      } elseif ($s -eq "pre-data" -and $line -cmatch '^ALTER TABLE ONLY \S+ ALTER COLUMN \S+ SET \(.*pg_attver=.*\);$') {
        $dropped++
        $keep = @(($line -creplace '^.* SET \((.*)\);$', '$1') -split ',\s*' | Where-Object { $_ -notmatch '^pg_attver=' })
        if (-not $keep.Count) { continue }
        $line = ($line -creplace ' SET \(.*\);$', '') + " SET (" + ($keep -join ", ") + ");"
      }
      $null = $sb.Append($line).Append("`n")
    }
    if ($table) { throw "the data of $table ends early" }
    $sections[$s] = $sb.ToString()
    Remove-Item $f
  }
  if (-not $rows.Count) { throw "the backup contains no table data" }

  # 2. Throwaway Postgres.
  $listener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
  $listener.Start(); $port = $listener.LocalEndpoint.Port; $listener.Stop()
  $pw = [guid]::NewGuid().ToString("N")
  $pwFile = Join-Path $work "pw.txt"
  [IO.File]::WriteAllText($pwFile, $pw, $utf8)
  $null = Run $initdb "-D `"$data`" -U postgres --encoding=UTF8 --locale=C --auth=scram-sha-256 --pwfile=`"$pwFile`" --no-sync"
  Remove-Item $pwFile
  [IO.File]::AppendAllText((Join-Path $data "postgresql.conf"), "`nlisten_addresses = '127.0.0.1'`nport = $port`nfsync = off`nfull_page_writes = off`nsynchronous_commit = off`n", $utf8)
  $started = $true
  $null = Run $ctl "-D `"$data`" -l `"$(Join-Path $work 'server.log')`" -w -t 60 start"
  $env:PGPASSWORD = $pw

  $null = Sql "stand-ins" @'
drop schema public cascade;
create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
create schema extensions; create extension btree_gist with schema extensions;
create schema auth; create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as 'select null::uuid';
'@

  # 3. Restore: tables, rows, then constraints, indexes, triggers and policies.
  $null = Sql "pre-data" $sections["pre-data"]
  $null = Sql "data" $sections["data"]
  $null = Sql "logins" "insert into auth.users select id from public.profiles;"
  $null = Sql "post-data" $sections["post-data"]

  # 4. Compare.
  $got = @{}
  $counts = Sql "counts" @'
select format('%I.%I', n.nspname, c.relname) || '|' || (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from %I.%I', n.nspname, c.relname), false, true, '')))[1]::text
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where c.relkind = 'r' and n.nspname in ('public', 'private', 'supabase_migrations');
'@
  foreach ($l in ($counts -split "`r?`n" | Where-Object { $_ })) { $k, $v = $l -split '\|'; $got[$k] = [int]$v }
  $bad = @($rows.Keys | Where-Object { $got[$_] -ne $rows[$_] } | ForEach-Object { "$_ (file $($rows[$_]), restored $($got[$_]))" })
  $bad += @($got.Keys | Where-Object { -not $rows.Contains($_) } | ForEach-Object { "$_ (no data section in the file)" })
  if ($bad.Count) { throw "row counts differ: $($bad -join '; ')" }
  $objects = (Sql "objects" @'
select (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private')) || ' functions, '
    || (select count(*) from pg_policies where schemaname in ('public', 'private')) || ' policies, '
    || (select count(*) from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname in ('public', 'private')) || ' triggers, '
    || (select count(*) from pg_constraint where contype = 'f' and convalidated) || ' foreign keys';
'@).Trim()
  if ($CountsOut) { [IO.File]::WriteAllLines($CountsOut, [string[]]@($rows.Keys | ForEach-Object { "$_|$($rows[$_])" }), $utf8) }
  $sum = ($rows.Values | Measure-Object -Sum).Sum
  Write-Output "RESTORE OK: $($rows.Count) tables, $sum rows, $objects; $dropped pg_attver options left out; $([int]$clock.Elapsed.TotalSeconds) s."
  foreach ($f in $RunSql) {
    Write-Output (Run $psql "-X -q -At -w -h 127.0.0.1 -p $port -U postgres -d postgres -v ON_ERROR_STOP=1 -f `"$((Resolve-Path -LiteralPath $f).Path)`"").TrimEnd()
  }
  $code = 0
} catch {
  Write-Output "RESTORE OR REHEARSAL FAILED: $($_.Exception.Message)"
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  $running = $false
  if ($started -and (Test-Path (Join-Path $data "postmaster.pid"))) {
    try { $null = Run $ctl "-D `"$data`" -m immediate -w -t 30 stop" } catch { $running = $true }
  }
  if (Test-Path $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
  if ($running -or (Test-Path $work)) { Write-Output "WARNING: $work (a copy of production data) could not be removed completely; stop the postgres process that uses it and delete the folder." }
}
exit $code
