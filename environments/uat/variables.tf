variable "aws_region" {
  description = "AWS region for UAT (Singapore, mirrors production)"
  type        = string
  default     = "ap-southeast-1"
}

variable "env" {
  description = "Environment name used in resource names and tags"
  type        = string
  default     = "uat"
}

variable "ec2_instance_type" {
  description = "ARM64 Graviton EC2 instance size (t4g.small = 2 GB RAM recommended for UAT)"
  type        = string
  default     = "t4g.small"

  validation {
    condition     = can(regex("^(t4g|m6g|m7g|c6g|c7g|r6g|r7g)\\.", var.ec2_instance_type))
    error_message = "ec2_instance_type must be an ARM64 Graviton family (e.g. t4g.micro, t4g.small, t4g.medium)."
  }
}

variable "db_instance_class" {
  description = "RDS Postgres instance size for UAT"
  type        = string
  default     = "db.t4g.micro"
}

variable "db_backup_retention_days" {
  description = "Automated RDS backup retention in days"
  type        = number
  default     = 7
}

variable "admin_url" {
  description = "UAT HTTPS URL of the Next.js admin (e.g. https://uat-admin.company.com)"
  type        = string
}

variable "cors_origins" {
  description = "Comma-separated CORS origins allowed by the API (defaults to admin_url if empty)"
  type        = string
  default     = ""
}

variable "ses_domain" {
  description = "Domain verified in AWS SES for UAT emails (e.g. yourcompany.com)"
  type        = string
}

variable "create_ses_domain_identity" {
  description = "Keep false if UAT shares the same AWS account and ses_domain already verified by Prod"
  type        = bool
  default     = false
}

variable "mail_from" {
  description = "Verified AWS SES sender address on ses_domain (e.g. uat-noreply@yourcompany.com)"
  type        = string
}

variable "mail_from_name" {
  description = "Display name for outgoing UAT emails"
  type        = string
  default     = "T.A Coin Admin (UAT)"
}

variable "alert_email" {
  description = "Optional email address for UAT CloudWatch/SNS alerts"
  type        = string
  default     = ""
}

variable "enable_telegram_alerts" {
  description = "Deploy SNS -> Go Lambda -> Telegram Bot notifier for UAT alarms"
  type        = bool
  default     = true
}

variable "create_github_oidc_provider" {
  description = "Set false if this AWS account already has an IAM OIDC provider for token.actions.githubusercontent.com (e.g. shared with prod)"
  type        = bool
  default     = false
}

variable "github_deploy_repos" {
  description = "Exact GitHub OIDC sub claims allowed to deploy UAT (e.g. repo:ORG/ta-admin-api:ref:refs/heads/uat)"
  type        = list(string)
}
