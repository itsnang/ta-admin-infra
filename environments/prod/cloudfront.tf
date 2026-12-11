# Origin Access Control lets CloudFront read the private "public" S3 bucket securely
resource "aws_cloudfront_origin_access_control" "public_media" {
  name                              = "${local.name_prefix}-public-media-oac"
  description                       = "OAC for ${local.name_prefix} public media S3 bucket"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_distribution" "public_media" {
  enabled         = true
  is_ipv6_enabled = true
  comment         = "${local.name_prefix} public media CDN"
  price_class     = "PriceClass_200" # Includes Singapore & Asia-Pacific edge locations

  origin {
    domain_name              = aws_s3_bucket.app["public"].bucket_regional_domain_name
    origin_id                = "s3-public-media"
    origin_access_control_id = aws_cloudfront_origin_access_control.public_media.id
  }

  default_cache_behavior {
    target_origin_id       = "s3-public-media"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true
    # AWS Managed CachingOptimized policy
    cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6"
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }
}
