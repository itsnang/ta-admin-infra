resource "random_password" "app_secrets" {
  for_each = toset(["API_KEY", "JWT_ACCESS_SECRET", "JWT_REFRESH_SECRET"])
  length   = 48
  special  = false
}

locals {
  ssm_config = {
    DATABASE_HOST           = aws_db_instance.postgres.address
    DATABASE_PORT           = tostring(aws_db_instance.postgres.port)
    DATABASE_USERNAME       = aws_db_instance.postgres.username
    DATABASE_NAME           = aws_db_instance.postgres.db_name
    DATABASE_SSL            = "true"
    STORAGE_REGION          = var.aws_region
    STORAGE_BUCKET          = aws_s3_bucket.app["public"].bucket
    STORAGE_PRIVATE_BUCKET  = aws_s3_bucket.app["private"].bucket
    STORAGE_PUBLIC_URL_BASE = "https://${aws_cloudfront_distribution.public_media.domain_name}"
    SQS_QUEUE_URL           = aws_sqs_queue.jobs.url
    SQS_REGION              = var.aws_region
    TRUST_PROXY             = "1"
    SWAGGER                 = "true" # Enabled in UAT for QA API testing (disabled in prod)
    ADMIN_URL               = var.admin_url
    CORS_ORIGINS            = var.cors_origins != "" ? var.cors_origins : var.admin_url
    MAIL_SES_REGION         = var.aws_region
    MAIL_FROM               = var.mail_from
    MAIL_FROM_NAME          = var.mail_from_name
  }

  ssm_secrets = merge(
    { DATABASE_PASSWORD = random_password.db.result },
    { for k, v in random_password.app_secrets : k => v.result }
  )
}

resource "aws_ssm_parameter" "config" {
  for_each = local.ssm_config
  name     = "/ta-admin/${var.env}/${each.key}"
  type     = "String"
  value    = each.value
}

resource "aws_ssm_parameter" "secrets" {
  for_each = local.ssm_secrets
  name     = "/ta-admin/${var.env}/${each.key}"
  type     = "SecureString"
  value    = each.value
}
