# Trust policy: only the AWS EC2 service may assume this role
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ec2" {
  name               = "${local.name_prefix}-ec2-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

# Gives you shell access via AWS SSM Session Manager with SSH port 22 completely closed
resource "aws_iam_role_policy_attachment" "ec2_ssm_core" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Least-privilege app permissions (scoped strictly to THIS env's ECR, S3, SQS, SSM, and logs)
data "aws_iam_policy_document" "ec2_app" {
  # ECR auth token is account-global by AWS design; image pulls are scoped strictly to this env's repos
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "EcrPullAppRepos"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
    ]
    resources = values(aws_ecr_repository.app)[*].arn
  }

  statement {
    sid = "S3Buckets"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:ListBucket",
    ]
    resources = [
      aws_s3_bucket.app["public"].arn,
      "${aws_s3_bucket.app["public"].arn}/*",
      aws_s3_bucket.app["private"].arn,
      "${aws_s3_bucket.app["private"].arn}/*",
    ]
  }

  statement {
    sid = "SqsQueue"
    actions = [
      "sqs:SendMessage",
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
    ]
    resources = [aws_sqs_queue.jobs.arn]
  }

  statement {
    sid = "SsmReadConfig"
    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:GetParametersByPath",
    ]
    # Include both base path and wildcard so GetParametersByPath works with or without trailing slash
    resources = [
      "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/ta-admin/${var.env}",
      "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/ta-admin/${var.env}/*",
      "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/ta-admin-infra/${var.env}/CLOUDFLARE_TUNNEL_TOKEN",
    ]
  }

  statement {
    sid = "CloudWatchLogs"
    actions = [
      "logs:CreateLogStream",
      "logs:DescribeLogStreams",
      "logs:PutLogEvents",
    ]
    resources = [
      for lg in values(aws_cloudwatch_log_group.app) : "${lg.arn}:*"
    ]
  }

  dynamic "statement" {
    for_each = var.ses_domain != "" ? [1] : []
    content {
      sid       = "SesSendEmail"
      actions   = ["ses:SendEmail", "ses:SendRawEmail"]
      resources = ["*"]

      condition {
        test     = "StringLike"
        variable = "ses:FromAddress"
        values   = ["*@${var.ses_domain}"]
      }
    }
  }
}

resource "aws_iam_policy" "ec2_app" {
  name   = "${local.name_prefix}-ec2-app-policy"
  policy = data.aws_iam_policy_document.ec2_app.json
}

resource "aws_iam_role_policy_attachment" "ec2_app" {
  role       = aws_iam_role.ec2.name
  policy_arn = aws_iam_policy.ec2_app.arn
}

# Wrapper AWS requires to attach an IAM Role to an EC2 instance
resource "aws_iam_instance_profile" "ec2" {
  name = "${local.name_prefix}-ec2-profile"
  role = aws_iam_role.ec2.name
}
