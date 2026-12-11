variable "aws_region" {
  description = "AWS region for this environment (ap-southeast-2 for Free Plan dev; ap-southeast-1 for company prod)"
  type        = string
  default     = "ap-southeast-2"
}

variable "env" {
  description = "Environment name used in resource names and tags"
  type        = string
  default     = "dev"
}

variable "ec2_instance_type" {
  description = "ARM64 Graviton EC2 instance size (t4g.micro for Free Plan dev; t4g.medium for company prod)"
  type        = string
  default     = "t4g.micro"

  validation {
    condition     = can(regex("^(t4g|m6g|m7g|c6g|c7g|r6g|r7g)\\.", var.ec2_instance_type))
    error_message = "ec2_instance_type must be an ARM64 Graviton family (e.g. t4g.micro, t4g.small, t4g.medium) to match the AL2023 ARM64 AMI and binaries."
  }
}

variable "db_instance_class" {
  description = "RDS Postgres instance size (db.t4g.micro for dev; db.t4g.small+ for prod)"
  type        = string
  default     = "db.t4g.micro"
}

variable "db_backup_retention_days" {
  description = "Automated RDS backup retention in days (1 max on Free Plan dev; 14-30 in prod)"
  type        = number
  default     = 1
}

variable "admin_url" {
  description = "Public HTTPS URL of the Next.js admin (used by API email links and CORS_ORIGINS)"
  type        = string
  default     = "http://localhost:3000"
}

variable "github_deploy_repos" {
  description = "Exact GitHub OIDC sub claims allowed to deploy this environment"
  type        = list(string)
  default = [
    "repo:itsnang@102608729/ta-admin-api@1454785181:ref:refs/heads/develop",
    "repo:itsnang@102608729/ta-admin@1353437485:ref:refs/heads/develop",
  ]
}

variable "ses_domain" {
  description = "Temporary personal domain verified in AWS SES for dev emails (e.g. yourdomain.com). Leave blank to stay in log-only mode."
  type        = string
  default     = ""
}

variable "ses_from_email" {
  description = "Sender address on ses_domain (defaults to noreply@<ses_domain>)"
  type        = string
  default     = ""
}

variable "ses_sandbox_test_emails" {
  description = "Recipient email addresses to verify while AWS SES Dev is in Sandbox mode"
  type        = list(string)
  default     = []
}
