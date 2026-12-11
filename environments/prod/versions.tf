terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }

  # Pass the company's S3 state bucket at init time:
  #   terraform init -backend-config="bucket=ta-admin-prod-tf-state-<COMPANY_ACCOUNT_ID>"
  backend "s3" {
    key          = "prod/terraform.tfstate"
    region       = "ap-southeast-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "ta-admin"
      Environment = var.env
      ManagedBy   = "terraform"
    }
  }
}
