output "sqs_queue_url" {
  description = "Main SQS queue URL for ta-admin-api"
  value       = aws_sqs_queue.jobs.url
}

output "sqs_dlq_arn" {
  description = "Dead-letter queue ARN (used later for CloudWatch DLQ alarm)"
  value       = aws_sqs_queue.jobs_dlq.arn
}

output "s3_public_bucket" {
  description = "Public media S3 bucket name for ta-admin-api (STORAGE_BUCKET)"
  value       = aws_s3_bucket.app["public"].bucket
}

output "s3_private_bucket" {
  description = "Private documents S3 bucket name for ta-admin-api (STORAGE_PRIVATE_BUCKET)"
  value       = aws_s3_bucket.app["private"].bucket
}

output "rds_endpoint" {
  description = "Private RDS Postgres hostname (reachable only from EC2 inside the VPC)"
  value       = aws_db_instance.postgres.address
}

output "ec2_instance_id" {
  description = "EC2 instance ID (connect via AWS Console -> EC2 -> Session Manager)"
  value       = aws_instance.app.id
}

output "ecr_api_url" {
  description = "Private ECR repository URL for ta-admin-api"
  value       = aws_ecr_repository.app["api"].repository_url
}

output "ecr_web_url" {
  description = "Private ECR repository URL for ta-admin-next"
  value       = aws_ecr_repository.app["web"].repository_url
}

output "github_deploy_role_arn" {
  description = "IAM Role ARN for GitHub Actions OIDC (set as AWS_DEPLOY_ROLE_ARN repo variable)"
  value       = aws_iam_role.github_deploy.arn
}

output "ssm_deploy_document_name" {
  description = "Locked-down SSM Command document name invoked by CI and dev.ps1"
  value       = aws_ssm_document.deploy.name
}

output "ses_dkim_records" {
  description = "Add these 3 CNAME records to your DNS provider (e.g. Cloudflare, Proxy OFF / DNS only) to verify AWS SES"
  value = var.ses_domain != "" ? [
    for token in aws_sesv2_email_identity.domain[0].dkim_signing_attributes[0].tokens : {
      type  = "CNAME"
      name  = "${token}._domainkey.${var.ses_domain}"
      value = "${token}.dkim.amazonses.com"
    }
  ] : []
}
