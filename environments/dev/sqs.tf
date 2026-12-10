# Dead-Letter Queue: catches messages that fail processing 5 times
resource "aws_sqs_queue" "jobs_dlq" {
  name                      = "ta-admin-${var.env}-jobs-dlq"
  message_retention_seconds = 1209600 # 14 days
}

# Main background job queue (used by NestJS QueueService for emails)
resource "aws_sqs_queue" "jobs" {
  name                       = "ta-admin-${var.env}-jobs"
  visibility_timeout_seconds = 60 # Seconds a worker has before a failed job retries
  receive_wait_time_seconds  = 20 # Long polling (fewer empty polls = stays free)

  # Referencing jobs_dlq.arn tells Terraform to create the DLQ first automatically
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.jobs_dlq.arn
    maxReceiveCount     = 5
  })
}
