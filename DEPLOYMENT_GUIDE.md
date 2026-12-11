# TA Admin — Official Infrastructure & Deployment Guideline

> **Scope:** End-to-end AWS infrastructure, Named Cloudflare Tunnel ingress, AWS SESv2 email delivery, GitHub OIDC CI/CD promotion, rollback, and Day-2 operations for **Dev**, **UAT**, and **Production** across `ta-admin-api`, `ta-admin-next`, and `ta-admin-infra`.

---

## 1. Environment Matrix (Dev · UAT · Production)

| Dimension | **Dev** (`environments/dev/`) | **UAT** (`environments/uat/`) | **Production** (`environments/prod/`) |
|---|---|---|---|
| **Purpose** | Daily developer integration & testing | QA & stakeholder sign-off before release | Live company operations |
| **AWS Region** | `ap-southeast-2` (Free Plan dev) or company dev | `ap-southeast-1` (Singapore) | `ap-southeast-1` (Singapore) |
| **VPC CIDR** | `10.0.0.0/16` | `10.2.0.0/16` | `10.1.0.0/16` |
| **Git Branch** | `develop` (auto-deploy) | `uat` (auto-deploy) | `main` (manual approval via GitHub Environment) |
| **EC2 (ARM64 Graviton)** | `t4g.micro` (1 GB + 2 GB swap), 20 GB `gp3` | `t4g.small` (2 GB + 2 GB swap), 20 GB `gp3` | `t4g.medium` (4 GB + 2 GB swap), 30 GB `gp3` |
| **RDS Postgres 16** | `db.t4g.micro`, 20 GB, 1d backup | `db.t4g.micro`, 20→50 GB auto-scale, 7d backup | `db.t4g.small`+, 20→100 GB auto-scale, 14d backup, `deletion_protection = true`, `prevent_destroy = true`, optional Multi-AZ |
| **Public Ingress** | **Named Cloudflare Tunnel** (`dev-ta-admin.<domain>`) | **Named Cloudflare Tunnel** (`uat-admin.<domain>`) | **Named Cloudflare Tunnel** (`admin.<domain>`) |
| **Media Storage (S3)** | Path-only keys in DB; S3 presigned URLs (no CDN) | Path-only keys in DB; **CloudFront OAC** (`PriceClass_200`) for public + S3 presigned URLs for private | Path-only keys in DB; **CloudFront OAC** (`PriceClass_200`) for public + S3 presigned URLs for private |
| **Email Delivery** | **AWS SESv2** via EC2 IAM Role (Sandbox mode — verified test emails only) | **AWS SESv2** via EC2 IAM Role (shares company domain, Production Access) | **AWS SESv2** via EC2 IAM Role (company domain, Production Access) |
| **Swagger Docs** | Enabled (`SWAGGER=true`) | Enabled (`SWAGGER=true`) | **Disabled** (`SWAGGER=false`) |
| **ECR Tag Policy** | `MUTABLE`, keep 10 images | `IMMUTABLE` (`sha-*`), keep 10 images | `IMMUTABLE` (`sha-*`), keep 20 images |
| **Logs & Alerts** | CloudWatch Logs (14d) | CloudWatch Logs (14d) + 2 alarms (DLQ, EC2) → SNS → Go Lambda → Telegram | CloudWatch Logs (30d) + 4 alarms (DLQ, EC2, RDS CPU, RDS Storage) → SNS → Go Lambda → Telegram |
| **Est. AWS Cost** | ~\$0/mo (Free Plan) | ~\$25–30/mo *(stop off-hours to cut ~60%)* | ~\$50–60/mo *(saves ~\$45/mo by skipping NAT GW)* |

---

## 2. Architecture & Security Baseline

```mermaid
flowchart LR
  User["Staff Browser (HTTPS)"] --> CF["Cloudflare DNS / WAF / Tunnel"]
  CF -->|"Outbound Encrypted Tunnel\n(0 open inbound ports)"| CFD["cloudflared on EC2"]
  CFD -->|"127.0.0.1:3000"| Web["Next.js Admin (web)"]
  Web -->|"Docker network\nhttp://api:3000/api/v1"| Api["NestJS API + SQS Worker (api)"]
  Api -->|"TCP 5432 + Verified TLS"| RDS["Private RDS Postgres 16"]
  Api -->|"EC2 IAM Role (IMDSv2)"| S3["Encrypted S3 (Public + Private)"]
  S3 -->|"CloudFront OAC (UAT/Prod)"| CDN["CloudFront CDN"]
  Api -->|"EC2 IAM Role (IMDSv2)"| SQS["Encrypted SQS -> DLQ"]
  SQS -->|"Async Email Jobs"| Api
  Api -->|"EC2 IAM Role (Zero Keys)"| SES["AWS SESv2 (DKIM Verified)"]
  Api -.->|"awslogs"| CW["CloudWatch Logs & Alarms"]
  Web -.->|"awslogs"| CW
  SQS -.->|"DLQ Alarm"| CW
  CW -->|"SNS -> Go ARM64 Lambda"| TG["Telegram Group Bot"]
```

### Non-Negotiable Security Controls (All Environments)
1. **Zero Open Inbound Ports:** `ec2-sg` has **0 ingress rules** (no SSH 22, no HTTP 80, no HTTPS 443). User HTTPS traffic enters via an outbound **Named Cloudflare Tunnel** (`cloudflared-<env>.service`); admin shell access uses IAM-authenticated **AWS SSM Session Manager**.
2. **Strictly Private Database:** RDS sits in 2 private subnets with no internet route, `publicly_accessible = false`, EBS/RDS encryption enabled, Security Group chaining (`rds-sg` accepts TCP 5432 from `ec2-sg` only), and verified TLS (`global-bundle.pem` via `NODE_EXTRA_CA_CERTS`).
3. **Zero Static AWS or Email Keys:** EC2 authenticates to S3, SQS, SESv2, SSM, ECR, and CloudWatch exclusively via its **IAM Instance Profile** (IMDSv2 enforced, `hop_limit = 2`). GitHub Actions authenticates via **AWS IAM OIDC** (`StringEquals` on exact repo/branch `sub` claim).
4. **Locked-Down CI Deploy Surface:** GitHub Actions cannot run `AWS-RunShellScript`. It can **only** invoke the custom SSM document `ta-admin-<env>-deploy`, which validates `service` (`api` | `web` | `all`), `tag` (`sha-*`), `awsRegion`, and `env` and executes `/opt/ta-admin/deploy.sh`.
5. **Separated SSM Secret Namespaces:**
   - `/ta-admin/<env>/*` — Application config & secrets synced into `api`'s `chmod 600` `.env` on deploy.
   - `/ta-admin-infra/<env>/*` — Infrastructure-only secrets (`CLOUDFLARE_TUNNEL_TOKEN`, `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID`) that **never** enter the application container `.env` or Terraform state.
6. **Serialized, Self-Healing Deploys:** `/opt/ta-admin/deploy.sh` acquires `flock` (preventing concurrent API + Web deploy races), runs `npm run prod:migrate`, waits until **both** `api` (`/health`) and `web` (`/login`) report Docker `healthy`, and automatically rolls back on health failure.
7. **Path-Only Media Storage:** Postgres stores object keys (e.g. `media/news/uuid.jpg`), never hardcoded bucket URLs. Public media resolves to CloudFront (UAT/Prod) or presigned S3 URLs (Dev) at read time; private evidence always resolves to short-lived S3 presigned URLs.

---

## 3. Git Branching, Repositories & Promotion Workflow

The platform uses 3 clean repositories:
- **`ta-admin-api`** — NestJS REST API, TypeORM migrations, and SQS email worker
- **`ta-admin-next`** (GitHub repo `ta-admin`) — Next.js App Router standalone frontend
- **`ta-admin-infra`** — Terraform (`dev`, `uat`, `prod`), deploy scripts, and Go Telegram alert Lambda

```mermaid
flowchart LR
  Feat["feature/* branch"] -->|"PR + CI Green"| Dev["develop\nAuto-deploy -> Dev"]
  Dev -->|"PR + Dev Verified"| UAT["uat\nAuto-deploy -> UAT"]
  UAT -->|"PR + QA Sign-off\n+ GitHub Approval"| Prod["main\nDeploy -> Production"]
```

### Rules
- **Never push directly to `uat` or `main`.** Promote strictly via Pull Request after CI (`lint`, `typecheck`, `test`, `test:e2e`, `build`) passes.
- **GitHub Environments:** Configure **Settings → Environments** on both `ta-admin-api` and `ta-admin`:
  - `dev` (branch `develop`): no approval gate.
  - `uat` (branch `uat`): optional QA reviewer gate.
  - `production` (branch `main`): **Required reviewers** (Tech Lead / DevOps) enabled so Prod deploys require explicit approval.
- **Per-Environment Variables** (set as GitHub Environment Variables — zero AWS secrets needed):

| Variable | Dev | UAT | Production |
|---|---|---|---|
| `AWS_DEPLOY_ROLE_ARN` | `dev` output `github_deploy_role_arn` | `uat` output `github_deploy_role_arn` | `prod` output `github_deploy_role_arn` |
| `EC2_INSTANCE_ID` | `dev` output `ec2_instance_id` | `uat` output `ec2_instance_id` | `prod` output `ec2_instance_id` |
| `AWS_REGION` | `ap-southeast-2` | `ap-southeast-1` | `ap-southeast-1` |
| `DEPLOY_ENV` | `dev` | `uat` | `prod` |

> **GitHub OIDC `sub` Claim Tip:** GitHub may include immutable numeric owner/repo IDs in OIDC tokens (e.g. `repo:org@12345/ta-admin-api@67890:ref:refs/heads/main`). If the very first CI run returns `Not authorized to perform sts:AssumeRoleWithWebIdentity`, inspect the exact `sub` claim in AWS CloudTrail (`AssumeRoleWithWebIdentity`) and paste it into `github_deploy_repos` in `terraform.tfvars`.

---

## 4. First-Time Provisioning Runbook (Dev · UAT · Production)

> **Account Order:** If **UAT** and **Production** share the same company AWS account, provision **Production first** (`create_github_oidc_provider = true`, `create_ses_domain_identity = true`), then provision **UAT** (`create_github_oidc_provider = false`, `create_ses_domain_identity = false`) so both reuse the same account-level OIDC provider and verified SES domain.

### Step 1 — Configure AWS CLI Profile
```powershell
aws configure --profile ta-admin-company
# Region: ap-southeast-1 (or ap-southeast-2 for Dev) | Output: json

$env:AWS_PROFILE = "ta-admin-company"
$AccountId = aws sts get-caller-identity --query Account --output text
Write-Host "AWS Account ID: $AccountId"
```

### Step 2 — Bootstrap Remote Terraform State Bucket (Once per AWS Account)
```powershell
$Region      = "ap-southeast-1" # use ap-southeast-2 for Dev
$StateBucket = "ta-admin-tf-state-$AccountId"

aws s3api create-bucket `
  --bucket $StateBucket `
  --region $Region `
  --create-bucket-configuration LocationConstraint=$Region

aws s3api put-bucket-versioning `
  --bucket $StateBucket `
  --versioning-configuration Status=Enabled

aws s3api put-public-access-block `
  --bucket $StateBucket `
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```
*(UAT and Prod safely share one state bucket using separate keys `uat/terraform.tfstate` and `prod/terraform.tfstate` with native S3 locking.)*

### Step 3 — Build the Shared Go ARM64 Telegram Alert Lambda *(UAT & Prod)*
```powershell
cd ta-admin-infra
.\lambda\telegram-alert\build.ps1
```
*(Cross-compiles `lambda/telegram-alert/main.go` to `bootstrap` for `linux/arm64` on `provided.al2023` — zero Python runtime required.)*

### Step 4 — Configure `terraform.tfvars` & Apply Terraform
Replace `<ENV>` with `prod`, `uat`, or `dev`:
```powershell
cd environments\<ENV>
Copy-Item terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars: admin_url, cors_origins, ses_domain, mail_from, github_deploy_repos

terraform init -backend-config="bucket=$StateBucket"
terraform plan
terraform apply
```

### Step 5 — Verify AWS SESv2 Domain (DKIM) & Production Access
1. Print the 3 Easy DKIM CNAME records:
   ```powershell
   terraform output ses_dkim_records
   ```
2. Add all 3 `CNAME` records in Cloudflare DNS (**Proxy OFF / DNS only**).
3. Wait 2–5 minutes and confirm `VerifiedForSendingStatus = true` and `DkimAttributes.Status = SUCCESS`:
   ```powershell
   aws sesv2 get-email-identity --region $Region --email-identity yourcompany.com
   ```
4. **For Production (and shared UAT):** Open **AWS Console → Amazon SES → Account dashboard → Request production access** (free, ~24h approval) so SES can deliver emails to any employee address.
   *(In Dev Sandbox mode, add test recipients to `ses_sandbox_test_emails` in `terraform.tfvars`, apply, and click the confirmation email AWS sends to each inbox.)*

### Step 6 — Create Named Cloudflare Tunnel & Store Token in SSM
1. In **Cloudflare One → Networks → Connectors → Create a tunnel → Cloudflared**:
   - Name the tunnel `prod-ta-admin` (or `uat-ta-admin` / `dev-ta-admin`).
   - Copy the tunnel token (`eyJ...`).
2. Add a **Published application route** on that tunnel **before** visiting the URL in your browser (prevents ISP negative DNS caching):
   - Subdomain + Domain: e.g. `admin.yourcompany.com` (or `uat-admin.yourcompany.com`)
   - Service: `HTTP` → `127.0.0.1:3000`
   - Cloudflare automatically creates the proxied DNS tunnel record.
3. Store the token in the infra-only SSM namespace (never in app `.env` or Terraform state):
   ```powershell
   aws ssm put-parameter --region $Region --type SecureString --overwrite `
     --name "/ta-admin-infra/<ENV>/CLOUDFLARE_TUNNEL_TOKEN" `
     --value "YOUR_CLOUDFLARE_TUNNEL_TOKEN"
   ```
   `cloudflared-<ENV>.service` on EC2 automatically polls SSM every 30 seconds, connects outbound to Cloudflare, and brings the HTTPS domain live with zero open inbound ports.
4. *(Optional extra lock for company-only access)*: In **Cloudflare One → Access → Applications**, protect `admin.yourcompany.com` with an email-domain policy (`@yourcompany.com`) or Google/Microsoft SSO (free up to 50 users).

### Step 7 — Store Telegram Group Alert Credentials *(UAT & Prod)*
1. Create a bot with `@BotFather`, add it to your Ops Telegram group, and fetch the negative group chat ID (`-100...`) via `https://api.telegram.org/bot<TOKEN>/getUpdates`.
2. Store both parameters in SSM and send a test alert:
   ```powershell
   aws ssm put-parameter --region $Region --type SecureString --overwrite `
     --name "/ta-admin-infra/<ENV>/TELEGRAM_BOT_TOKEN" `
     --value "123456789:YOUR_BOT_TOKEN"

   aws ssm put-parameter --region $Region --type String --overwrite `
     --name "/ta-admin-infra/<ENV>/TELEGRAM_CHAT_ID" `
     --value "-100YOUR_GROUP_CHAT_ID"

   aws sns publish --region $Region `
     --topic-arn (terraform output -raw alerts_sns_topic_arn) `
     --subject "Provisioning Check" `
     --message "TA Admin <ENV> ($Region) alerts are connected."
   ```

### Step 8 — First Application Release & Superadmin Seed
1. Set the 4 GitHub Environment variables (`AWS_DEPLOY_ROLE_ARN`, `EC2_INSTANCE_ID`, `AWS_REGION`, `DEPLOY_ENV`) from `terraform output`.
2. Trigger CI on `develop` / `uat` / `main` for both `ta-admin-api` and `ta-admin-next` so ARM64 images build, push to ECR, run TypeORM migrations on RDS, and start healthy containers.
3. Seed core departments and create your initial Superadmin (prints a one-time generated password):
   ```powershell
   cd ..\..
   .\deploy\dev.ps1 seed `
     -Profile ta-admin-company `
     -Region $Region `
     -EnvName <ENV> `
     -Email "admin@yourcompany.com" `
     -Name "Super Admin"
   ```

---

## 5. Standard Release & Verification Checklist

### Before Merging to `uat` or `main`
- [ ] All CI checks pass (`lint`, `typecheck`, `test`, `test:e2e`, `build`).
- [ ] Database migrations are **backward-compatible** (additive columns first; never drop a column still referenced by running containers in the same deploy).
- [ ] Any new environment variables were added to `secrets.tf` and applied via `terraform apply` **before** merging app code.
- [ ] For Production: QA has verified and signed off on the exact release commit in UAT.

### After GitHub Actions Deploy Succeeds
- [ ] `Build ARM64 & Deploy` job exited green with `Deploy healthy! (api=sha-..., web=sha-...)`.
- [ ] Open `https://<env-domain>/login` and verify login + dashboard load cleanly.
- [ ] Trigger a test email (e.g. Forgot Password or Staff Invite) and verify:
  - Delivered via **AWS SESv2** (`noreply@<domain>`)
  - Button/link points to `https://<env-domain>/login` (never `localhost:3000`).
- [ ] Verify public media loads cleanly via CloudFront (`STORAGE_PUBLIC_URL_BASE`) in UAT/Prod (or presigned URLs in Dev) and private evidence downloads via S3 presigned URLs.
- [ ] Check CloudWatch Logs `/ta-admin/<env>/api` and `/ta-admin/<env>/web` for zero startup errors.

---

## 6. Rollback & Incident Recovery

### A. Instant Manual Rollback (Previous Immutable Image)
Every CI release is tagged `sha-<7chars>` in ECR (10 kept in Dev/UAT, 20 in Prod). To roll back `api` or `web`:
```powershell
$env:AWS_PROFILE = "ta-admin-company"
$InstanceId = terraform -chdir=environments/prod output -raw ec2_instance_id

aws ssm send-command `
  --region ap-southeast-1 `
  --instance-ids $InstanceId `
  --document-name "ta-admin-prod-deploy" `
  --parameters "service=api,tag=sha-GOODSHA,awsRegion=ap-southeast-1,env=prod"
```
*(If the bad release included a destructive schema migration, revert/restore RDS before rolling back the app image.)*

### B. Automatic Rollback on Failed Health Check
If a newly deployed `api` or `web` container fails its Docker health check within ~75 seconds, `/opt/ta-admin/deploy.sh` automatically restarts the previous `CURRENT_API_TAG` / `CURRENT_WEB_TAG` from `/opt/ta-admin/image-tags.env` and fails the CI job.

### C. Database Recovery (RDS Point-in-Time Restore)
Production retains **14 days** of automated backups (7 days in UAT). In **AWS Console → RDS → `ta-admin-prod-postgres` → Actions → Restore to point in time**, restore to a new recovery instance first so you never overwrite live data prematurely.

### D. Private Document Recovery (S3 Versioning)
Private bucket versioning retains overwritten/deleted evidence & signed PDFs for **90 days** in Prod (30 days in UAT). Restore via **AWS Console → S3 → Show versions**.

### E. Failed Background Jobs (SQS DLQ)
When Telegram alerts `ta-admin-<env>-sqs-dlq-not-empty`:
1. Inspect CloudWatch Logs `/ta-admin/<env>/api` for the underlying job or AWS SESv2 error.
2. Fix the root cause (e.g. SES sandbox unverified recipient, DKIM DNS record drift, or SES daily sending quota).
3. In **AWS Console → SQS → `ta-admin-<env>-jobs-dlq` → Start DLQ redrive** to replay failed jobs back into `ta-admin-<env>-jobs`.

---

## 7. Day-2 Operations & Cost Control

- **Server Shell (Zero SSH):** **AWS Console → EC2 → `ta-admin-<env>-app` → Connect → Session Manager**.
- **Check Running Containers, Active Tags & Tunnel Status:**
  ```powershell
  .\deploy\dev.ps1 status -Profile ta-admin-company -Region ap-southeast-1 -EnvName prod
  ```
- **Push Updated `deploy.sh` or `docker-compose.yml` to an Existing Server:**
  ```powershell
  .\deploy\dev.ps1 sync-scripts -Profile ta-admin-company -Region ap-southeast-1 -EnvName prod
  ```
- **Rotate App Secrets (`JWT_*`, `API_KEY`, `DATABASE_PASSWORD`):**
  Update in SSM (or `terraform taint` + `terraform apply` in a maintenance window), then trigger `ta-admin-<env>-deploy` (or `.\deploy\dev.ps1 deploy ...`) so `deploy.sh` refreshes `/opt/ta-admin/.env` and recreates `api`.
- **Rotate Cloudflare Tunnel Token:**
  Update `/ta-admin-infra/<env>/CLOUDFLARE_TUNNEL_TOKEN` in SSM, then restart `cloudflared-<env>.service` via Session Manager (`sudo systemctl restart cloudflared-<env>`).
- **Save ~60% on UAT Off-Hours:** Stop `ta-admin-uat-app` (EC2) and temporarily stop `ta-admin-uat-postgres` (RDS) nights/weekends when QA is idle (AWS auto-restarts stopped RDS after 7 days).
- **Monthly Hygiene:** Run `terraform plan` in each environment to confirm zero configuration drift and review ECR vulnerability scan results.
