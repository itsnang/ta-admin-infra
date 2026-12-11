output "sqs_queue_url" {
  description = "Main SQS queue URL for ta-admin-api (UAT)"
  value       = aws_sqs_queue.jobs.url
}

output "sqs_dlq_arn" {
  description = "Dead-letter queue ARN (UAT)"
  value       = aws_sqs_queue.jobs_dlq.arn
}

output "s3_public_bucket" {
  description = "Public media S3 bucket name (served via CloudFront OAC)"
  value       = aws_s3_bucket.app["public"].bucket
}

output "s3_private_bucket" {
  description = "Private documents S3 bucket name"
  value       = aws_s3_bucket.app["private"].bucket
}

output "cloudfront_public_media_url" {
  description = "HTTPS CloudFront URL wired into SSM STORAGE_PUBLIC_URL_BASE"
  value       = "https://${aws_cloudfront_distribution.public_media.domain_name}"
}

output "rds_endpoint" {
  description = "Private RDS Postgres hostname (UAT)"
  value       = aws_db_instance.postgres.address
}

output "ec2_instance_id" {
  description = "UAT EC2 instance ID (connect via AWS Console -> EC2 -> Session Manager)"
  value       = aws_instance.app.id
}

output "ecr_api_url" {
  description = "Private ECR repository URL for ta-admin-api (UAT)"
  value       = aws_ecr_repository.app["api"].repository_url
}

output "ecr_web_url" {
  description = "Private ECR repository URL for ta-admin-next (UAT)"
  value       = aws_ecr_repository.app["web"].repository_url
}

output "github_deploy_role_arn" {
  description = "IAM Role ARN for GitHub Actions OIDC (set as AWS_DEPLOY_ROLE_ARN for uat environment)"
  value       = aws_iam_role.github_deploy.arn
}

output "ssm_deploy_document_name" {
  description = "Locked-down SSM Command document name invoked by UAT CI"
  value       = aws_ssm_document.deploy.name
}

output "alerts_sns_topic_arn" {
  description = "SNS Topic ARN receiving UAT CloudWatch alerts"
  value       = aws_sns_topic.alerts.arn
}

output "ses_dkim_records" {
  description = "Add these 3 CNAME records in DNS (Proxy OFF / DNS only) if UAT created its own SES identity"
  value = var.ses_domain != "" && var.create_ses_domain_identity ? [
    for token in aws_sesv2_email_identity.domain[0].dkim_signing_attributes[0].tokens : {
      type  = "CNAME"
      name  = "${token}._domainkey.${var.ses_domain}"
      value = "${token}.dkim.amazonses.com"
    }
  ] : []
}
