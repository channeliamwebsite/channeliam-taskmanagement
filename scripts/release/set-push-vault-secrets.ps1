<#
  Browser push (076): adds the two Supabase Vault secrets that switch push on.
  PRODUCTION runner. Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\set-push-vault-secrets.ps1

  1. Asks for the webhook secret (hidden) -- the PUSH_WEBHOOK_SECRET value set
     in Vercel -- and tests it against the live delivery route with an empty
     request. That sends no push and changes nothing. It stops here when the
     secret differs from Vercel's or the VAPID variables are missing there.
  2. Asks for the confirmation, pooler host and database password (hidden).
  3. In ONE transaction creates (or updates) push_deliver_url and
     push_webhook_secret in Vault and checks that both read back correctly.
  Neither the secret nor the password is ever printed or logged.
  Switch push off again: delete from vault.secrets
    where name in ('push_deliver_url', 'push_webhook_secret');
  Log: %USERPROFILE%\TaskManagement-Backups\prod-076\vault-<time>.log
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Url = "https://channeliam-taskmanagement.vercel.app/api/push/deliver"
$Phrase = "TURN ON PUSH"
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-076"
New-Item -ItemType Directory -Force $dir | Out-Null
$log = Join-Path $dir ("vault-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
function Read-Hidden([string]$prompt) {
  $sec = Read-Host $prompt -AsSecureString
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
  try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
try {
  Log "Push Vault secrets for $Ref at $(Get-Date -Format s)"
  Log "Delivery URL: $Url"

  # 1. The secret must match the live deployment ---------------------------------
  $secret = Read-Hidden "PUSH_WEBHOOK_SECRET (the value set in Vercel)"
  if ($secret -notmatch '^[\x21-\x7e]+$') { Log "STOP: the secret is empty or has spaces / special characters. Nothing was changed."; exit 1 }
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  $status = 0
  try {
    $res = Invoke-WebRequest -UseBasicParsing -Method Post -Uri $Url -Headers @{ Authorization = "Bearer $secret" } -ContentType "application/json" -Body "{}" -MaximumRedirection 0 -TimeoutSec 30 -ErrorAction Stop
    $status = [int]$res.StatusCode
  } catch { if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode } }
  # 400 = secret accepted, VAPID configured, empty request refused (expected).
  switch ($status) {
    400 { Log "Live check: the secret matches Vercel and the VAPID keys are set." }
    401 { Log "STOP: the live app refuses this secret (401). It differs from PUSH_WEBHOOK_SECRET in Vercel, or that variable was added after the last deployment (redeploy). Nothing was changed."; exit 2 }
    503 { Log "STOP: the secret matches, but the VAPID variables are missing in the live deployment (503). Set them for Production and redeploy. Nothing was changed."; exit 2 }
    default { Log "STOP: unexpected answer from the live app (HTTP $status). Nothing was changed."; exit 2 }
  }

  # 2. Confirm and connect --------------------------------------------------------
  Write-Host "This switches browser push ON in PRODUCTION for everyone who enabled it in Settings."
  if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Log "Not confirmed -- nothing was changed."; exit 1 }
  $pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
  if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Log "That does not look like a Supabase pooler host -- nothing was changed."; exit 1 }
  $env:PGPASSWORD = Read-Hidden "PRODUCTION ($Ref) database password"
  $env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
  $env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "push-vault"
  $level = Q "select count(*) from supabase_migrations.schema_migrations where version = '076'"
  if ($level -ne "1") { Log "STOP: 076 is not applied. Nothing was changed."; exit 2 }

  # 3. Create or update both, one transaction ---------------------------------------
  # Sent on stdin (not on a command line); terse errors never echo the statement.
  $lit = $secret.Replace("'", "''")
  $sql = @"
\set VERBOSITY terse
set standard_conforming_strings = on;
do `$push_vault_setup`$
declare
  r record;
  v_id uuid;
begin
  for r in select * from (values ('push_deliver_url', '$Url'), ('push_webhook_secret', '$lit')) as v(name, val) loop
    select id into v_id from vault.secrets where name = r.name;
    if v_id is null then
      perform vault.create_secret(r.val, r.name);
    else
      perform vault.update_secret(v_id, r.val);
    end if;
    if (select decrypted_secret from vault.decrypted_secrets where name = r.name) is distinct from r.val then
      raise exception 'Vault secret % did not read back correctly', r.name;
    end if;
  end loop;
end
`$push_vault_setup`$;
"@
  $out = $sql | & psql -X -q -v ON_ERROR_STOP=1 --single-transaction -f - 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) { Log ("FAILED (rolled back; nothing changed): " + $out.Replace($secret, "***")); exit 5 }

  Log ("Vault secrets present: " + (Q "select string_agg(name, ', ' order by name) from vault.secrets where name in ('push_deliver_url', 'push_webhook_secret')"))
  Log ("Subscribed browsers: " + (Q "select count(*) || ' (' || count(distinct user_id) || ' people)' from public.push_subscriptions"))
  Log "DONE: browser push is on. Log: $log"
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  $secret = $null; $lit = $null; $sql = $null
}
