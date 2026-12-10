# Read-only lookup of the current AWS account ID (keeps bucket names globally unique without personal names)
data "aws_caller_identity" "current" {}

locals {
  buckets = toset(["public", "private"])
}

# Creates two buckets: aws_s3_bucket.app["public"] and aws_s3_bucket.app["private"]
resource "aws_s3_bucket" "app" {
  for_each = local.buckets
  bucket   = "ta-admin-${var.env}-${each.key}-${data.aws_caller_identity.current.account_id}"
}

# Lock down both buckets (even public media stays private behind CloudFront OAC)
resource "aws_s3_bucket_public_access_block" "app" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.app[each.key].id

  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

# Encrypt all uploaded files at rest (AES256 = $0)
resource "aws_s3_bucket_server_side_encryption_configuration" "app" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.app[each.key].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Private bucket only: keep old versions so incident evidence / signed PDFs can't be wiped
resource "aws_s3_bucket_versioning" "private" {
  bucket = aws_s3_bucket.app["private"].id

  versioning_configuration {
    status = "Enabled"
  }
}

# Auto-delete old overwritten/deleted versions after 90 days to keep storage tiny
resource "aws_s3_bucket_lifecycle_configuration" "private" {
  depends_on = [aws_s3_bucket_versioning.private]
  bucket     = aws_s3_bucket.app["private"].id

  rule {
    id     = "expire-noncurrent-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
}
