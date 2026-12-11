locals {
  buckets = toset(["public", "private"])
}

# Creates two buckets: aws_s3_bucket.app["public"] and aws_s3_bucket.app["private"]
resource "aws_s3_bucket" "app" {
  for_each      = local.buckets
  bucket        = "${local.name_prefix}-${each.key}-${data.aws_caller_identity.current.account_id}"
  force_destroy = var.env != "prod"
}

# Lock down both buckets (public media will be served via CloudFront OAC)
resource "aws_s3_bucket_public_access_block" "app" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.app[each.key].id

  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

# Deny all non-HTTPS (plain HTTP) requests to both buckets
data "aws_iam_policy_document" "s3_tls_only" {
  for_each = local.buckets

  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    resources = [
      aws_s3_bucket.app[each.key].arn,
      "${aws_s3_bucket.app[each.key].arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "tls_only" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.app[each.key].id
  policy   = data.aws_iam_policy_document.s3_tls_only[each.key].json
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

# Clean up abandoned multipart uploads (7d) and old private versions (90d)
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

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "public" {
  bucket = aws_s3_bucket.app["public"].id

  rule {
    id     = "abort-incomplete-multipart"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}
