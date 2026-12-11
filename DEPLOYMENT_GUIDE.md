# TA Admin — Official Infrastructure & Deployment Guideline

> **Scope:** End-to-end AWS infrastructure, CI/CD release promotion, security baseline, rollback, and operations for **Dev**, **UAT**, and **Production** (`ta-admin-api`, `ta-admin-next`, `ta-admin-infra`).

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
| **Public Media (S3)** | Private S3 (no CDN) | S3 + **CloudFront OAC** (`PriceClass_200`) | S3 + **CloudFront OAC** (`PriceClass_200`) |
| **Public Ingress** | Ephemeral `trycloudflare.com` tunnel | **Named Cloudflare Tunnel** (`uat-admin.<domain>`) | **Named Cloudflare Tunnel** (`admin.<domain>`) |
| **Swagger Docs** | Enabled (`SWAGGER=true`) | Enabled (`SWAGGER=true`) | **Disabled** (`SWAGGER=false`) |
| **ECR Tag Policy** | `MUTABLE`, keep 10 images | `IMMUTABLE` (`sha-*`), keep 10 images | `IMMUTABLE` (`sha-*`), keep 20 images |
| **Logs & Alerts** | CloudWatch Logs (14d) | CloudWatch Logs (14d) + DLQ & EC2 alarms → SNS → Go Lambda → Telegram | CloudWatch Logs (30d) + 4 alarms (DLQ, EC2, RDS CPU, RDS Storage) → SNS → Go Lambda → Telegram |
| **Est. AWS Cost** | ~\$0/mo (Free Plan) | ~\$25–30/mo *(stop off-hours to cut ~60%)* | ~\$50–60/mo *(saves ~\$45/mo by skipping NAT GW)* |

---

## 2. Architecture & Security Baseline

```mermaid
flowchart LR
  User["Staff Browser (HTTPS)"] --> CF["Cloudflare DNS / WAF / Tunnel"]
  CF -->|"Outbound Tunnel\n(0 open inbound ports)"| CFD["cloudflared on EC2"]
  CFD -->|"127.0.0.1:3000"| Web["Next.js Container (web)"]
  Web -->|"Docker network\nhttp://api:3000/api/v1"| Api["NestJS API + Worker (api)"]
  Api -->|"TCP 5432 + Verified TLS"| RDS["Private RDS Postgres 16"]
  Api -->|"EC2 IAM Role (IMDSv2)"| S3["Encrypted S3 (Public + Private)"]
  S3 -->|"CloudFront OAC"| CDN["CloudFront CDN (Public Media)"]
  Api -->|"EC2 IAM Role (IMDSv2)"| SQS["Encrypted SQS -> DLQ"]
  Api -.->|"awslogs"| CW["CloudWatch Logs & Alarms"]
  Web -.->|"awslogs"| CW
  SQS -.->|"DLQ Alarm"| CW
  CW -->|"SNS -> Go ARM64 Lambda"| TG["Telegram Group Bot"]
```

### Non-Negotiable Security Controls (All Environments)
1. **Zero Open Inbound Ports:** `ec2-sg` has **0 ingress rules** (no SSH 22, no HTTP 80, no HTTPS 443). User traffic enters via outbound Cloudflare Tunnel; admin access uses IAM-authenticated **AWS SSM Session Manager**.
2. **Strictly Private Database:** RDS lives in 2 private subnets with no internet route, `publicly_accessible = false`, disk encryption enabled, Security Group chaining (`rds-sg` trusts `ec2-sg` only), and verified TLS (`global-bundle.pem` via `NODE_EXTRA_CA_CERTS`).
3. **Zero Static AWS Keys:** EC2 authenticates to AWS via its **IAM Role** (IMDSv2 enforced, `hop_limit = 2`). GitHub Actions authenticates via **AWS IAM OIDC** (`StringEquals` on exact repo/branch `sub` claim).
4. **Locked-Down CI Deploy Surface:** GitHub Actions cannot run `AWS-RunShellScript`. It can **only** invoke our custom SSM document (`ta-admin-<env>-deploy`), which validates `service` (`api` | `web` | `all`), `tag` (`sha-*`), `awsRegion`, and `env` and executes `/opt/ta-admin/deploy.sh`.
5. **Separated SSM Secret Namespaces:**
   - `/ta-admin/<env>/*` — Application config & secrets synced into `api`'s `chmod 600` `.env`.
   - `/ta-admin-infra/<env>/*` — Infrastructure-only secrets (`CLOUDFLARE_TUNNEL_TOKEN`, `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID`) that **never** enter the application container `.env` or Terraform state.
6. **Serialized, Self-Healing Deploys:** `/opt/ta-admin/deploy.sh` acquires `flock` (preventing parallel API + Web deploy races), runs `npm run prod:migrate`, waits until **both** `api` (`/health`) and `web` (`/login`) report Docker `healthy`, and automatically rolls back on health failure.

---

## 3. Git Branching & Promotion Workflow

```mermaid
flowchart LR
  Feat["feature/* branch"] -->|"PR + CI Green"| Dev["develop\nAuto-deploy -> Dev"]
  Dev -->|"PR + Dev Verified"| UAT["uat\nAuto-deploy -> UAT"]
  UAT -->|"PR + QA Sign-off\n+ GitHub Approval"| Prod["main\nDeploy -> Production"]
```

### Rules
- **Never push directly to `uat` or `main`.** All promotions happen via Pull Request after CI (`lint`, `typecheck`, `test`, `test:e2e`, `build`) passes.
- **GitHub Environments (recommended for UAT & Prod):**
  Configure **Settings → Environments** on both `ta-admin-api` and `ta-admin`:
  - `dev` (branch `develop`): no approval gate.
  - `uat` (branch `uat`): no approval gate (or QA lead).
  - `production` (branch `main`): **Required reviewers** (Tech Lead / DevOps) enabled so Prod deploys require an explicit human click.
- **Per-Environment Variables** (set as GitHub Environment Variables — zero AWS secret keys needed):

| Variable | Dev | UAT | Production |
|---|---|---|---|
| `AWS_DEPLOY_ROLE_ARN` | `dev` output `github_deploy_role_arn` | `uat` output `github_deploy_role_arn` | `prod` output `github_deploy_role_arn` |
| `EC2_INSTANCE_ID` | `dev` output `ec2_instance_id` | `uat` output `ec2_instance_id` | `prod` output `ec2_instance_id` |
| `AWS_REGION` | `ap-southeast-2` | `ap-southeast-1` | `ap-southeast-1` |
| `DEPLOY_ENV` | `dev` | `uat` | `prod` |

---

## 4. First-Time Provisioning Runbook (UAT & Production)

> Provision **Production** first if UAT and Prod share the same company AWS account (so Prod creates the account-global GitHub OIDC provider and UAT sets `create_github_oidc_provider = false`).

### Step 1 — Configure AWS CLI Profile
```powershell
aws configure --profile ta-admin-company
# Region: ap-southeast-1 | Output: json

$env:AWS_PROFILE = "ta-admin-company"
$AccountId = aws sts get-caller-identity --query Account --output text
Write-Host "Company Account ID: $AccountId"
```

### Step 2 — Bootstrap Remote Terraform State Bucket (Once per AWS Account)
```powershell
$StateBucket = "ta-admin-tf-state-$AccountId"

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
*(Both `environments/uat/` and `environments/prod/` safely share this bucket using separate state keys: `uat/terraform.tfstate` and `prod/terraform.tfstate` with native S3 file locking.)*

### Step 3 — Build the Shared Go ARM64 Telegram Alert Lambda
```powershell
cd ta-admin-infra
.\lambda\telegram-alert\build.ps1
```

### Step 4 — Provision Environment (`prod` or `uat`)
Replace `<ENV>` with `prod` or `uat`:
```powershell
cd environments\<ENV>
Copy-Item terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with domain, mail_from, GitHub org/repos, and create_github_oidc_provider

terraform init -backend-config="bucket=$StateBucket"
terraform plan
terraform apply
```

### Step 5 — Verify AWS SES DNS & Store Runtime Secrets in SSM
1. Add the 3 `CNAME` records printed by `terraform output ses_dkim_records` in Cloudflare DNS (**Proxy OFF / DNS only**). In Prod, request **SES Production Access** in AWS Console → SES → Account dashboard (in Dev/Sandbox, click the verification link sent to your `ses_sandbox_test_emails`).
2. Store the tunnel & Telegram secrets in SSM (**AWS SES requires zero API keys** — EC2 authenticates via its IAM Role):

Replace `<ENV>` with `prod` or `uat`:
```powershell
# 1. Cloudflare Zero Trust Named Tunnel token (point public hostname -> http://127.0.0.1:3000)
aws ssm put-parameter --region ap-southeast-1 --type SecureString `
  --name "/ta-admin-infra/<ENV>/CLOUDFLARE_TUNNEL_TOKEN" `
  --value "YOUR_CLOUDFLARE_TUNNEL_TOKEN"

# 3. Telegram Group Bot credentials (add bot to group; get negative chat ID via getUpdates)
aws ssm put-parameter --region ap-southeast-1 --type SecureString `
  --name "/ta-admin-infra/<ENV>/TELEGRAM_BOT_TOKEN" `
  --value "123456789:YOUR_BOT_TOKEN"

aws ssm put-parameter --region ap-southeast-1 --type String `
  --name "/ta-admin-infra/<ENV>/TELEGRAM_CHAT_ID" `
  --value "-100YOUR_GROUP_CHAT_ID"

# Verify Telegram alerting works immediately
aws sns publish --region ap-southeast-1 `
  --topic-arn (terraform output -raw alerts_sns_topic_arn) `
  --subject "Provisioning Check" `
  --message "TA Admin <ENV> (ap-southeast-1) alerts are connected."
```

### Step 6 — First Application Release & Database Seed
1. Set the 4 GitHub Environment variables from Step 3's table using `terraform output`.
2. Merge/run the CI workflow on `uat` or `main` so both immutable `sha-*` images build, push to ECR, run TypeORM migrations on RDS, and start healthy containers.
3. Seed core departments and your initial Superadmin account (prints a one-time generated password):
   ```powershell
   cd ..\..
   .\deploy\dev.ps1 seed `
     -Profile ta-admin-company `
     -Region ap-southeast-1 `
     -EnvName <ENV> `
     -Email "admin@yourcompany.com" `
     -Name "Super Admin"
   ```

---

## 5. Standard Release & Verification Checklist

### Before Merging to `uat` / `main`
- [ ] All CI checks pass (`lint`, `typecheck`, `test`, `test:e2e`, `build`).
- [ ] Any new TypeORM database migrations are **backward-compatible** (additive columns first; never drop a column still referenced by running code in the same release).
- [ ] Any new environment variables have been added to `secrets.tf` and applied via `terraform apply` **before** merging app code.
- [ ] For Production: QA has signed off on the exact release commit in UAT.

### After GitHub Actions Deploy Succeeds
- [ ] GitHub Actions `Build ARM64 & Deploy` job exited green (`Deploy healthy! (api=sha-..., web=sha-...)`).
- [ ] Open `https://<env-domain>/login` and verify login + dashboard load cleanly.
- [ ] Check CloudWatch Logs `/ta-admin/<env>/api` and `/ta-admin/<env>/web` for zero startup errors.
- [ ] Confirm public media renders cleanly via CloudFront (`STORAGE_PUBLIC_URL_BASE`) and private evidence downloads via S3 presigned URLs.

---

## 6. Rollback & Incident Recovery

### A. Instant Application Rollback (Previous Immutable Image)
Every release is tagged `sha-<7chars>` in ECR (last 10 kept in UAT, last 20 in Prod). To roll back `api` or `web` to a known-good commit SHA:

```powershell
$env:AWS_PROFILE = "ta-admin-company"
$InstanceId = terraform -chdir=environments/prod output -raw ec2_instance_id

aws ssm send-command `
  --region ap-southeast-1 `
  --instance-ids $InstanceId `
  --document-name "ta-admin-prod-deploy" `
  --parameters "service=api,tag=sha-GOODSHA,awsRegion=ap-southeast-1,env=prod"
```
*(Note: If the bad release included a destructive DB migration, revert or restore RDS first before rolling back the app image.)*

### B. Automatic Rollback on Failed Health Check
If a newly deployed `api` or `web` container fails its Docker health check within ~75 seconds, `/opt/ta-admin/deploy.sh` automatically restarts the previous `CURRENT_API_TAG` / `CURRENT_WEB_TAG` from `/opt/ta-admin/image-tags.env` and fails the CI job.

### C. Database Recovery (RDS Point-in-Time Restore)
Production retains **14 days** of automated backups. In AWS Console → **RDS → `ta-admin-prod-postgres` → Actions → Restore to point in time** to spin up a recovery instance without overwriting live data until verified.

### D. Private Document Recovery (S3 Versioning)
Private bucket versioning retains overwritten/deleted evidence & signed PDFs for **90 days** in Prod (30 days in UAT). Restore via AWS Console → **S3 → Show versions**.

### E. Failed Background Jobs (SQS DLQ)
When Telegram alerts `ta-admin-prod-sqs-dlq-not-empty`:
1. Inspect CloudWatch Logs `/ta-admin/prod/api` for the underlying Resend/job error.
2. Fix the root cause (e.g. invalid Resend key or domain limit).
3. In AWS Console → **SQS → `ta-admin-prod-jobs-dlq` → Start DLQ redrive** to replay failed jobs back to `ta-admin-prod-jobs`.

---

## 7. Day-2 Operations & Cost Control

- **Server Shell (Zero SSH):** AWS Console → **EC2 → `ta-admin-<env>-app` → Connect → Session Manager**.
- **Check Running Containers & Active Tags:**
  ```powershell
  .\deploy\dev.ps1 status -Profile ta-admin-company -Region ap-southeast-1 -EnvName prod
  ```
- **Update `deploy.sh` or `docker-compose.yml` on an Existing Server:**
  ```powershell
  .\deploy\dev.ps1 sync-scripts -Profile ta-admin-company -Region ap-southeast-1 -EnvName prod
  ```
- **Rotate App Secrets (`JWT_*`, `API_KEY`, `DATABASE_PASSWORD`):**
  Update in SSM (or `terraform taint` + `terraform apply` during a maintenance window), then run `ta-admin-<env>-deploy` so `deploy.sh` refreshes `/opt/ta-admin/.env` and recreates `api`.
- **Save ~60% on UAT Off-Hours:** Stop `ta-admin-uat-app` (EC2) and temporarily stop `ta-admin-uat-postgres` (RDS) nights/weekends when QA is idle (AWS auto-restarts stopped RDS after 7 days).
- **Monthly Hygiene:** Run `terraform plan` in each environment to confirm zero configuration drift and review ECR vulnerability scan findings.
