# Values printed after `terraform apply` (you'll plug sqs_queue_url into NestJS SQS_QUEUE_URL)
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
