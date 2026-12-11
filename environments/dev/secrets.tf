# Auto-generate 48-char distinct app secrets (API requires >= 32 chars)
resource "random_password" "app_secrets" {
  for_each = toset(["API_KEY", "JWT_ACCESS_SECRET", "JWT_REFRESH_SECRET"])
  length   = 48
  special  = false
}

locals {
  # Plain config parameters stored in SSM ($0/mo)
  ssm_config = merge(
    {
      DATABASE_HOST          = aws_db_instance.postgres.address
      DATABASE_PORT          = tostring(aws_db_instance.postgres.port)
      DATABASE_USERNAME      = aws_db_instance.postgres.username
      DATABASE_NAME          = aws_db_instance.postgres.db_name
      DATABASE_SSL           = "true"
      STORAGE_REGION         = var.aws_region
      STORAGE_BUCKET         = aws_s3_bucket.app["public"].bucket
      STORAGE_PRIVATE_BUCKET = aws_s3_bucket.app["private"].bucket
      SQS_QUEUE_URL          = aws_sqs_queue.jobs.url
      SQS_REGION             = var.aws_region
      TRUST_PROXY            = "1"
      SWAGGER                = var.env != "prod" ? "true" : "false"
      ADMIN_URL              = var.admin_url
      CORS_ORIGINS           = var.admin_url
    },
    var.ses_domain != "" ? {
      MAIL_SES_REGION = var.aws_region
      MAIL_FROM       = var.ses_from_email != "" ? var.ses_from_email : "noreply@${var.ses_domain}"
      MAIL_FROM_NAME  = "T.A Coin Admin (Dev)"
    } : {},
  )

  # Encrypted SecureString secrets stored in SSM ($0/mo)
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
