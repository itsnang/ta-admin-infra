variable "aws_region" {
  description = "AWS region for company production (Singapore)"
  type        = string
  default     = "ap-southeast-1"
}

variable "env" {
  description = "Environment name used in resource names and tags"
  type        = string
  default     = "prod"
}

variable "ec2_instance_type" {
  description = "ARM64 Graviton EC2 instance size (t4g.medium = 4 GB RAM recommended for prod)"
  type        = string
  default     = "t4g.medium"

  validation {
    condition     = can(regex("^(t4g|m6g|m7g|c6g|c7g|r6g|r7g)\\.", var.ec2_instance_type))
    error_message = "ec2_instance_type must be an ARM64 Graviton family (e.g. t4g.small, t4g.medium, m7g.medium)."
  }
}

variable "db_instance_class" {
  description = "RDS Postgres instance size for production"
  type        = string
  default     = "db.t4g.small"
}

variable "db_multi_az" {
  description = "Enable Multi-AZ standby replica for automatic RDS failover (set true if high availability is required)"
  type        = bool
  default     = false
}

variable "db_backup_retention_days" {
  description = "Automated RDS backup retention in days"
  type        = number
  default     = 14
}

variable "admin_url" {
  description = "Production HTTPS URL of the Next.js admin (e.g. https://admin.company.com)"
  type        = string
}

variable "cors_origins" {
  description = "Comma-separated CORS origins allowed by the API (defaults to admin_url if empty)"
  type        = string
  default     = ""
}

variable "ses_domain" {
  description = "Company domain verified in AWS SES for production emails (e.g. yourcompany.com)"
  type        = string
}

variable "create_ses_domain_identity" {
  description = "Set false if this AWS account already verified ses_domain in SES"
  type        = bool
  default     = true
}

variable "mail_from" {
  description = "Verified AWS SES sender address on ses_domain (e.g. noreply@yourcompany.com)"
  type        = string
}

variable "mail_from_name" {
  description = "Display name for outgoing production emails"
  type        = string
  default     = "T.A Coin Admin"
}

variable "alert_email" {
  description = "Optional email address for CloudWatch/SNS alerts. Leave blank to use Telegram only."
  type        = string
  default     = ""
}

variable "enable_telegram_alerts" {
  description = "Deploy SNS -> Lambda -> Telegram Bot notifier (reads bot token & chat ID from SSM)"
  type        = bool
  default     = true
}

variable "create_github_oidc_provider" {
  description = "Set false if the company AWS account already has an IAM OIDC provider for token.actions.githubusercontent.com"
  type        = bool
  default     = true
}

variable "github_deploy_repos" {
  description = "Exact GitHub OIDC sub claims allowed to deploy prod (e.g. repo:ORG/ta-admin-api:ref:refs/heads/main)"
  type        = list(string)
}
