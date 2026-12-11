# Official AWS SSM lookup for the newest Amazon Linux 2023 ARM64 AMI (never hardcode AMI IDs)
data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

# Explicit CloudWatch log groups with 14-day retention so logs never grow infinitely ($0 under 5 GB free tier)
resource "aws_cloudwatch_log_group" "app" {
  for_each          = toset(["api", "web"])
  name              = "/ta-admin/${var.env}/${each.key}"
  retention_in_days = 14
}

resource "aws_instance" "app" {
  ami                    = data.aws_ssm_parameter.al2023_arm64.value
  instance_type          = var.ec2_instance_type
  subnet_id              = aws_subnet.public_a.id
  vpc_security_group_ids = [aws_security_group.ec2.id] # 0 inbound ports open
  iam_instance_profile   = aws_iam_instance_profile.ec2.name

  user_data = templatefile("${path.module}/../../deploy/user-data-named-tunnel.sh", {
    aws_region  = var.aws_region
    env         = var.env
    compose_b64 = base64encode(replace(file("${path.module}/../../deploy/docker-compose.yml"), "\r\n", "\n"))
    deploy_b64  = base64encode(replace(file("${path.module}/../../deploy/deploy.sh"), "\r\n", "\n"))
  })
  user_data_replace_on_change = false

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
    encrypted   = true
  }

  # EBS volumes do not inherit provider default_tags automatically
  volume_tags = {
    Name        = "${local.name_prefix}-app-root"
    Project     = "ta-admin"
    Environment = var.env
    ManagedBy   = "terraform"
  }

  # Enforce IMDSv2 (prevents SSRF credential theft); hop_limit = 2 is required
  # so Docker containers on this EC2 can reach the IAM role metadata endpoint.
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  # Prevent AWS's weekly AL2023 AMI updates from replacing your running server unexpectedly
  lifecycle {
    ignore_changes = [ami]
  }

  tags = {
    Name = "${local.name_prefix}-app"
  }
}
