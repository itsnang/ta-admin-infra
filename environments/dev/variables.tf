variable "aws_region" {
  description = "AWS region for the dev environment"
  type        = string
  default     = "ap-southeast-2"
}

variable "env" {
  description = "Environment name used in resource names and tags"
  type        = string
  default     = "dev"
}

variable "ec2_instance_type" {
  description = "ARM64 Graviton EC2 instance size (t4g.micro for Free Plan dev; t4g.medium for company prod)"
  type        = string
  default     = "t4g.micro"

  validation {
    condition     = can(regex("^(t4g|m6g|m7g|c6g|c7g|r6g|r7g)\\.", var.ec2_instance_type))
    error_message = "ec2_instance_type must be an ARM64 Graviton family (e.g. t4g.micro, t4g.small, t4g.medium) to match the AL2023 ARM64 AMI and binaries."
  }
}

variable "admin_url" {
  description = "Public HTTPS URL of the Next.js admin (used by API email links and CORS_ORIGINS)"
  type        = string
  default     = "http://localhost:3000"
}
