# Optional AWS SES domain & sandbox test recipient identities for Dev.
# Set `ses_domain` and `ses_sandbox_test_emails` in `environments/dev/terraform.tfvars` to enable real emails.
resource "aws_sesv2_email_identity" "domain" {
  count          = var.ses_domain != "" ? 1 : 0
  email_identity = var.ses_domain

  dkim_signing_attributes {
    next_signing_key_length = "RSA_2048_BIT"
  }
}

# While AWS SES is in Sandbox mode, recipient addresses must also be verified once (AWS emails a 1-click link).
resource "aws_sesv2_email_identity" "sandbox_recipient" {
  for_each       = toset(var.ses_sandbox_test_emails)
  email_identity = each.value
}
