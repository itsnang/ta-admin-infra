# Values printed after `terraform apply` (you'll plug sqs_queue_url into NestJS SQS_QUEUE_URL)
output "sqs_queue_url" {
  description = "Main SQS queue URL for ta-admin-api"
  value       = aws_sqs_queue.jobs.url
}

output "sqs_dlq_arn" {
  description = "Dead-letter queue ARN (used later for CloudWatch DLQ alarm)"
  value       = aws_sqs_queue.jobs_dlq.arn
}
