# Verifies the company domain in AWS SES (Singapore) with Easy DKIM.
# Set `create_ses_domain_identity = false` if another environment in the same AWS account already verified `ses_domain`.
resource "aws_sesv2_email_identity" "domain" {
  count          = var.ses_domain != "" && var.create_ses_domain_identity ? 1 : 0
  email_identity = var.ses_domain

  dkim_signing_attributes {
    next_signing_key_length = "RSA_2048_BIT"
  }
}
