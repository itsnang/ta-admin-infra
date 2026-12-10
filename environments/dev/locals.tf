# Shared read-only AWS account lookup & naming prefix used across this environment
data "aws_caller_identity" "current" {}

locals {
  name_prefix = "ta-admin-${var.env}"
}
