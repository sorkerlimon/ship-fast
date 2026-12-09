terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # Partial backend config — fill via: terraform init -backend-config=backend.hcl
  # (backend.hcl is gitignored; see backend.hcl.example)
  backend "s3" {}
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "ship-fast"
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}
