# Dead-Letter Queue: catches messages that fail processing 5 times
resource "aws_sqs_queue" "jobs_dlq" {
  name                      = "${local.name_prefix}-jobs-dlq"
  message_retention_seconds = 1209600 # 14 days
  sqs_managed_sse_enabled   = true
}

# Main background job queue (used by NestJS QueueService for emails)
resource "aws_sqs_queue" "jobs" {
  name                       = "${local.name_prefix}-jobs"
  visibility_timeout_seconds = 60 # Seconds a worker has before a failed job retries
  receive_wait_time_seconds  = 20 # Long polling (fewer empty polls = stays free)
  sqs_managed_sse_enabled    = true

  # Referencing jobs_dlq.arn tells Terraform to create the DLQ first automatically
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.jobs_dlq.arn
    maxReceiveCount     = 5
  })
}

# Only the main jobs queue is allowed to redrive failed messages into this DLQ
resource "aws_sqs_queue_redrive_allow_policy" "jobs_dlq" {
  queue_url = aws_sqs_queue.jobs_dlq.id

  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.jobs.arn]
  })
}
