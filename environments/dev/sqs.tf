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

# Enforce HTTPS-only (TLS) in transit for both SQS queues
data "aws_iam_policy_document" "sqs_tls_only" {
  for_each = {
    jobs     = aws_sqs_queue.jobs.arn
    jobs_dlq = aws_sqs_queue.jobs_dlq.arn
  }

  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["sqs:*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    resources = [each.value]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_sqs_queue_policy" "tls_only" {
  for_each = {
    jobs     = aws_sqs_queue.jobs.id
    jobs_dlq = aws_sqs_queue.jobs_dlq.id
  }

  queue_url = each.value
  policy    = data.aws_iam_policy_document.sqs_tls_only[each.key].json
}
