param(
  [Parameter(Mandatory = $true, Position = 0)]
  [ValidateSet("deploy", "seed", "tunnel", "status")]
  [string]$Action,

  [string]$Email = "admin@ta-admin.dev",
  [string]$Name = "Super Admin",
  [string]$Profile = "ta-admin-dev",
  [string]$Region = "ap-southeast-2"
)

$ErrorActionPreference = "Stop"
$env:AWS_PROFILE = $Profile
$env:PYTHONUTF8 = "1"
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$RepoRoot = Split-Path -Parent $PSScriptRoot
$TfDir = Join-Path $RepoRoot "environments\dev"

# Read live EC2 ID and S3 bucket from Terraform outputs (no hardcoded IDs)
Push-Location $TfDir
try {
  $InstanceId = (terraform output -raw ec2_instance_id).Trim()
  $PrivateBucket = (terraform output -raw s3_private_bucket).Trim()
} finally {
  Pop-Location
}

function Invoke-Ec2 {
  param([string[]]$Commands)

  $tmp = Join-Path $env:TEMP "ta-admin-ssm.json"
  $payload = @{ commands = $Commands } | ConvertTo-Json -Compress
  [IO.File]::WriteAllText($tmp, $payload)

  $cmdId = aws ssm send-command `
    --no-cli-pager `
    --region $Region `
    --instance-ids $InstanceId `
    --document-name "AWS-RunShellScript" `
    --parameters "file://$tmp" `
    --query "Command.CommandId" `
    --output text

  Write-Host "Running on EC2 ($InstanceId) — command $cmdId ..."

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
    Write-Host "Uploading deploy files to s3://$PrivateBucket/deploy/ ..."
    aws s3 cp (Join-Path $PSScriptRoot "docker-compose.yml") "s3://$PrivateBucket/deploy/docker-compose.yml" --region $Region --no-cli-pager
    aws s3 cp (Join-Path $PSScriptRoot "deploy.sh")          "s3://$PrivateBucket/deploy/deploy.sh"          --region $Region --no-cli-pager

    Invoke-Ec2 @(
      "set -euo pipefail",
      "aws s3 cp s3://$PrivateBucket/deploy/docker-compose.yml /opt/ta-admin/docker-compose.yml --region $Region",
      "aws s3 cp s3://$PrivateBucket/deploy/deploy.sh /opt/ta-admin/deploy.sh --region $Region",
      "sed -i 's/\r$//' /opt/ta-admin/docker-compose.yml /opt/ta-admin/deploy.sh",
      "chmod +x /opt/ta-admin/deploy.sh",
      "/opt/ta-admin/deploy.sh"
    )
  }

  "seed" {
    Invoke-Ec2 @(
      "set -euo pipefail",
      'API_CID=$(docker ps --filter "label=com.docker.compose.service=api" -q)',
      'test -n "$API_CID" || { echo "API container is not running"; exit 1; }',
      'docker exec "$API_CID" npm run prod:departments',
      "docker exec -e EMAIL='$Email' -e NAME='$Name' `"`$API_CID`" npm run prod:superadmin"
    )
  }

  "tunnel" {
    Invoke-Ec2 @(
      "set -euo pipefail",
      'CF_BIN=$(command -v cloudflared)',
      'cat <<EOF > /etc/systemd/system/cloudflared-quick.service',
      '[Unit]',
      'Description=Cloudflare Quick Tunnel (dev)',
      'After=network-online.target docker.service',
      'Wants=network-online.target',
      '[Service]',
      'ExecStart=${CF_BIN} tunnel --no-autoupdate --url http://127.0.0.1:3000',
      'Restart=always',
      'RestartSec=5',
      '[Install]',
      'WantedBy=multi-user.target',
      'EOF',
      'systemctl daemon-reload',
      'systemctl enable --now cloudflared-quick',
      'for i in $(seq 1 15); do URL=$(journalctl -u cloudflared-quick --no-pager -n 100 | grep -oE "https://[a-z0-9-]+\.trycloudflare\.com" | tail -n 1 || true); if [ -n "$URL" ]; then echo "LIVE_URL=$URL"; exit 0; fi; sleep 2; done',
      'echo "Tunnel started — run: journalctl -u cloudflared-quick -n 30"'
    )
  }

  "status" {
    Invoke-Ec2 @(
      'docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"',
      'journalctl -u cloudflared-quick --no-pager -n 100 2>/dev/null | grep -oE "https://[a-z0-9-]+\.trycloudflare\.com" | tail -n 1 || echo "Tunnel not started"'
    )
  }
}
