terraform {
  required_version = ">= 1.10"

  # Which cloud plugin(s) Terraform downloads during `terraform init`
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # Remote state stored in your private S3 bucket (not on your laptop)
  backend "s3" {
    bucket       = "ta-admin-dev-tf-state-samnang"
    key          = "dev/terraform.tfstate"
    region       = "ap-southeast-2"
    encrypt      = true
    use_lockfile = true # Prevents two applies from running at the same time
  }
}

provider "aws" {
  region = var.aws_region

  # Automatically applied to every AWS resource created by this config
  default_tags {
    tags = {
      Project     = "ta-admin"
      Environment = var.env
      ManagedBy   = "terraform"
    }
  }
}
