param(
  [Parameter(Mandatory = $true, Position = 0)]
  [ValidateSet("deploy", "sync-scripts", "seed", "status")]
  [string]$Action,

  [string]$Email = "admin@ta-admin.dev",
  [string]$Name = "Super Admin",
  [string]$Profile = "ta-admin-dev",
  [string]$Region = "ap-southeast-2",
  [string]$EnvName = "dev"
)

$ErrorActionPreference = "Stop"
$env:AWS_PROFILE = $Profile
$env:PYTHONUTF8 = "1"
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$RepoRoot = Split-Path -Parent $PSScriptRoot
$TfDir = Join-Path $RepoRoot "environments\$EnvName"

Push-Location $TfDir
try {
  $InstanceId = (terraform output -raw ec2_instance_id).Trim()
  $DeployDoc  = (terraform output -raw ssm_deploy_document_name).Trim()
} finally {
  Pop-Location
}

function Invoke-SsmDoc {
  param(
    [string]$DocumentName,
    [hashtable]$Parameters
  )

  $tmp = Join-Path $env:TEMP "ta-admin-ssm.json"
  [IO.File]::WriteAllText($tmp, ($Parameters | ConvertTo-Json -Compress))

  $cmdId = aws ssm send-command `
    --no-cli-pager `
    --region $Region `
    --instance-ids $InstanceId `
    --document-name $DocumentName `
    --parameters "file://$tmp" `
    --query "Command.CommandId" `
    --output text

  Write-Host "Running $DocumentName on EC2 ($InstanceId) — command $cmdId ..."

  while ($true) {
    Start-Sleep -Seconds 4
    $res = aws ssm get-command-invocation `
      --no-cli-pager `
      --region $Region `
      --command-id $cmdId `
      --instance-id $InstanceId `
      --output json | ConvertFrom-Json

    if ($res.Status -notin @("Pending", "InProgress", "Delayed")) {
      if ($res.StandardOutputContent) { Write-Host $res.StandardOutputContent }
      if ($res.StandardErrorContent)  { Write-Host $res.StandardErrorContent -ForegroundColor Yellow }
      if ($res.Status -ne "Success")  { throw "SSM command failed with status: $($res.Status)" }
      return
    }
  }
}

switch ($Action) {
  "deploy" {
    Invoke-SsmDoc -DocumentName $DeployDoc -Parameters @{
      service   = @("all")
      tag       = @("latest")
      awsRegion = @($Region)
      env       = @($EnvName)
    }
  }

  "sync-scripts" {
    # Admin-only helper to push updated docker-compose.yml / deploy.sh directly via SSM (never via app S3 bucket)
    $composeB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(((Get-Content -Raw (Join-Path $PSScriptRoot "docker-compose.yml")) -replace "`r`n", "`n")))
    $deployB64  = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(((Get-Content -Raw (Join-Path $PSScriptRoot "deploy.sh")) -replace "`r`n", "`n")))

    Invoke-SsmDoc -DocumentName "AWS-RunShellScript" -Parameters @{
      commands = @(
        "set -euo pipefail",
        "echo '$composeB64' | base64 -d > /opt/ta-admin/docker-compose.yml",
        "echo '$deployB64'  | base64 -d > /opt/ta-admin/deploy.sh",
        "chmod 644 /opt/ta-admin/docker-compose.yml",
        "chmod 755 /opt/ta-admin/deploy.sh",
        "chown -R root:root /opt/ta-admin",
        "echo 'Synced /opt/ta-admin/docker-compose.yml and deploy.sh'"
      )
    }
  }

  "seed" {
    if ($Email -notmatch '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$') { throw "Invalid Email format" }
    if ($Name  -notmatch '^[A-Za-z0-9 ._-]{1,80}$')                        { throw "Invalid Name format" }

    Invoke-SsmDoc -DocumentName "AWS-RunShellScript" -Parameters @{
      commands = @(
        "set -euo pipefail",
        'API_CID=$(docker ps --filter "label=com.docker.compose.service=api" -q)',
        'test -n "$API_CID" || { echo "API container is not running"; exit 1; }',
        'docker exec "$API_CID" npm run prod:departments',
        "docker exec -e EMAIL='$Email' -e NAME='$Name' `"`$API_CID`" npm run prod:superadmin"
      )
    }
  }

  "status" {
    Invoke-SsmDoc -DocumentName "AWS-RunShellScript" -Parameters @{
      commands = @(
        'docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"',
        'cat /opt/ta-admin/image-tags.env 2>/dev/null || true',
        "systemctl is-active cloudflared-$EnvName && echo 'Tunnel service: cloudflared-$EnvName (active)' || echo 'Tunnel service: cloudflared-$EnvName (not active)'"
      )
    }
  }
}
