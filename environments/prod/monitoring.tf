resource "aws_sns_topic" "alerts" {
  name = "${local.name_prefix}-alerts"
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alert_email != "" ? 1 : 0
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# ── SNS -> Go ARM64 Lambda -> Telegram Bot ($0/mo under AWS Lambda Free Tier) ─
data "archive_file" "telegram_alert" {
  count       = var.enable_telegram_alerts ? 1 : 0
  type        = "zip"
  source_file = "${path.module}/../../lambda/telegram-alert/bootstrap"
  output_path = "${path.module}/.terraform/telegram-alert.zip"
}

resource "aws_cloudwatch_log_group" "telegram_lambda" {
  count             = var.enable_telegram_alerts ? 1 : 0
  name              = "/aws/lambda/${local.name_prefix}-telegram-alert"
  retention_in_days = 14
}

data "aws_iam_policy_document" "lambda_assume" {
  count = var.enable_telegram_alerts ? 1 : 0
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "telegram_lambda" {
  count              = var.enable_telegram_alerts ? 1 : 0
  name               = "${local.name_prefix}-telegram-alert-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume[0].json
}

data "aws_iam_policy_document" "telegram_lambda" {
  count = var.enable_telegram_alerts ? 1 : 0

  statement {
    sid = "CloudWatchLogs"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["${aws_cloudwatch_log_group.telegram_lambda[0].arn}:*"]
  }

  statement {
    sid     = "ReadTelegramSsmSecrets"
    actions = ["ssm:GetParameters"]
    resources = [
      "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/ta-admin-infra/${var.env}/TELEGRAM_BOT_TOKEN",
      "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/ta-admin-infra/${var.env}/TELEGRAM_CHAT_ID",
    ]
  }
}

resource "aws_iam_policy" "telegram_lambda" {
  count  = var.enable_telegram_alerts ? 1 : 0
  name   = "${local.name_prefix}-telegram-alert-policy"
  policy = data.aws_iam_policy_document.telegram_lambda[0].json
}

resource "aws_iam_role_policy_attachment" "telegram_lambda" {
  count      = var.enable_telegram_alerts ? 1 : 0
  role       = aws_iam_role.telegram_lambda[0].name
  policy_arn = aws_iam_policy.telegram_lambda[0].arn
}

resource "aws_lambda_function" "telegram_alert" {
  count            = var.enable_telegram_alerts ? 1 : 0
  function_name    = "${local.name_prefix}-telegram-alert"
  role             = aws_iam_role.telegram_lambda[0].arn
  handler          = "bootstrap"
  runtime          = "provided.al2023"
  architectures    = ["arm64"]
  memory_size      = 128
  timeout          = 10
  filename         = data.archive_file.telegram_alert[0].output_path
  source_code_hash = data.archive_file.telegram_alert[0].output_base64sha256

  environment {
    variables = {
      ENV = var.env
    }
  }

  depends_on = [aws_cloudwatch_log_group.telegram_lambda]
}

resource "aws_lambda_permission" "sns_telegram" {
  count         = var.enable_telegram_alerts ? 1 : 0
  statement_id  = "AllowExecutionFromSNS"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.telegram_alert[0].function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.alerts.arn
}

resource "aws_sns_topic_subscription" "telegram" {
  count     = var.enable_telegram_alerts ? 1 : 0
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.telegram_alert[0].arn
}

# 1. Alert immediately when any failed email/job lands in the SQS Dead-Letter Queue
resource "aws_cloudwatch_metric_alarm" "sqs_dlq_messages" {
  alarm_name          = "${local.name_prefix}-sqs-dlq-not-empty"
  alarm_description   = "One or more background jobs moved to the Dead-Letter Queue"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    QueueName = aws_sqs_queue.jobs_dlq.name
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
}

# 2. Alert if the EC2 instance fails AWS system or instance status checks
resource "aws_cloudwatch_metric_alarm" "ec2_status_check" {
  alarm_name          = "${local.name_prefix}-ec2-status-check-failed"
  alarm_description   = "Production EC2 instance failed AWS health checks"
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"

  dimensions = {
    InstanceId = aws_instance.app.id
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
}

# 3. Alert if RDS Postgres CPU stays above 80% for 10 minutes
resource "aws_cloudwatch_metric_alarm" "rds_high_cpu" {
  alarm_name          = "${local.name_prefix}-rds-high-cpu"
  alarm_description   = "Production RDS Postgres CPU > 80% for 10 minutes"
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.postgres.identifier
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
}

# 4. Alert if RDS Postgres free storage drops below 2 GB
resource "aws_cloudwatch_metric_alarm" "rds_low_storage" {
  alarm_name          = "${local.name_prefix}-rds-low-storage"
  alarm_description   = "Production RDS Postgres free storage < 2 GB"
  namespace           = "AWS/RDS"
  metric_name         = "FreeStorageSpace"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 1
  threshold           = 2147483648 # 2 GB in bytes
  comparison_operator = "LessThanThreshold"

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.postgres.identifier
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
}
