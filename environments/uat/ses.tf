# Verifies the UAT domain in AWS SES (Singapore) with Easy DKIM.
# Keep `create_ses_domain_identity = false` if UAT shares the same company domain & AWS account as Prod.
resource "aws_sesv2_email_identity" "domain" {
  count          = var.ses_domain != "" && var.create_ses_domain_identity ? 1 : 0
  email_identity = var.ses_domain

  dkim_signing_attributes {
    next_signing_key_length = "RSA_2048_BIT"
  }
}
