data "aws_caller_identity" "current" {}

locals {
  name_prefix = "ta-admin-${var.env}"
}
