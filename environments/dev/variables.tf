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
