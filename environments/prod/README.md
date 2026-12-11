# Production Launch Runbook — Singapore (`ap-southeast-1`)

Everything in `environments/prod/` is pre-configured for the company AWS account in **Singapore (`ap-southeast-1`)** with production hardening enabled:
- `t4g.medium` ARM64 EC2 (0 open inbound ports, Named Cloudflare Tunnel, 30 GB encrypted EBS, 30-day CloudWatch Logs)
- Private RDS Postgres 16 (`db.t4g.small`, auto-scaling 20→100 GB, 14-day backups, `deletion_protection = true`, `prevent_destroy = true`, verified TLS)
- Private & Public S3 buckets + **CloudFront OAC** (`PriceClass_200` Singapore/APAC edge) wired automatically to `STORAGE_PUBLIC_URL_BASE`
- Encrypted SQS + DLQ (TLS-only) + **4 CloudWatch Alarms** (SQS DLQ, EC2 status check, RDS CPU, RDS storage) → **SNS → Lambda → Telegram Bot** (+ optional email)
- Private **IMMUTABLE** ECR repos (20-image retention) + locked-down `ta-admin-prod-deploy` SSM document (`sha-*` tags only)

---

## 1. Configure AWS CLI Profile for Company Account

```powershell
aws configure --profile ta-admin-prod
# Region: ap-southeast-1 | Output: json

$env:AWS_PROFILE = "ta-admin-prod"
$AccountId = aws sts get-caller-identity --query Account --output text
Write-Host "Company Account ID: $AccountId"
```

## 2. Bootstrap the Remote Terraform State S3 Bucket (One-Time)

```powershell
$StateBucket = "ta-admin-prod-tf-state-$AccountId"

aws s3api create-bucket `
  --bucket $StateBucket `
  --region ap-southeast-1 `
  --create-bucket-configuration LocationConstraint=ap-southeast-1

aws s3api put-bucket-versioning `
  --bucket $StateBucket `
  --versioning-configuration Status=Enabled

aws s3api put-public-access-block `
  --bucket $StateBucket `
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

## 3. Build Go Lambda, Fill In Company Settings & Apply Terraform

```powershell
cd environments\prod

# Build the shared Go ARM64 Lambda binary (`bootstrap`)
..\..\lambda\telegram-alert\build.ps1

Copy-Item terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your company domain, mail_from, alert_email, and GitHub org/repos

terraform init -backend-config="bucket=$StateBucket"
terraform plan
terraform apply
```

*(If `alert_email` is set, click the **Confirm subscription** link in the email AWS SNS sends you.)*

## 4. Verify AWS SES DNS & Store Runtime Secrets in SSM

1. Add the 3 `CNAME` records printed by `terraform output ses_dkim_records` into your DNS provider (Cloudflare: set **Proxy OFF / DNS only**), and request **SES Production Access** in AWS Console → SES → Account dashboard so SES can email any staff address.
2. Store the runtime tunnel & Telegram secrets in SSM (note: **AWS SES needs zero API keys** — EC2 uses its IAM Role):

```powershell
# 1. Cloudflare Zero Trust Named Tunnel token (point tunnel public hostname -> http://127.0.0.1:3000)
aws ssm put-parameter `
  --region ap-southeast-1 `
  --name "/ta-admin-infra/prod/CLOUDFLARE_TUNNEL_TOKEN" `
  --type SecureString `
  --value "YOUR_CLOUDFLARE_TUNNEL_TOKEN"

# 2. Telegram Bot alerts (from @BotFather + target group/chat ID)
aws ssm put-parameter `
  --region ap-southeast-1 `
  --name "/ta-admin-infra/prod/TELEGRAM_BOT_TOKEN" `
  --type SecureString `
  --value "123456789:YOUR_BOT_TOKEN"

aws ssm put-parameter `
  --region ap-southeast-1 `
  --name "/ta-admin-infra/prod/TELEGRAM_CHAT_ID" `
  --type String `
  --value "-100YOUR_CHAT_ID"

# Optional: send a test Telegram alert via SNS right away!
aws sns publish `
  --region ap-southeast-1 `
  --topic-arn (terraform output -raw alerts_sns_topic_arn) `
  --subject "Test Alert" `
  --message "TA Admin Singapore prod monitoring is live!"
```

`cloudflared-prod.service` on EC2 automatically picks up the token within 30 seconds and connects your company domain over HTTPS with zero open inbound ports.

## 5. Wire GitHub Actions & Deploy First Production Release

1. Create a GitHub **Environment** named `production` (or repo variables) with the Terraform outputs:
   - `AWS_DEPLOY_ROLE_ARN` = `terraform output -raw github_deploy_role_arn`
   - `EC2_INSTANCE_ID` = `terraform output -raw ec2_instance_id`
   - `AWS_REGION` = `ap-southeast-1`
   - `DEPLOY_ENV` = `prod`
2. Push/merge to `main` (or run your first prod release workflow) so both immutable `sha-*` images push to Singapore ECR and deploy cleanly via `ta-admin-prod-deploy`.
3. Seed departments and your first production Superadmin:
   ```powershell
   cd ..\..
   .\deploy\dev.ps1 seed -Profile ta-admin-prod -Region ap-southeast-1 -EnvName prod -Email "ceo@yourcompany.com" -Name "Super Admin"
   ```
