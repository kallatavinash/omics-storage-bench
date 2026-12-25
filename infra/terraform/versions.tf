terraform {
  required_version = ">= 1.10"
  backend "s3" {}

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  # Every resource Terraform creates gets these tags, so cost reports can filter on them.
  default_tags {
    tags = {
      project    = "omics-storage-bench"
      managed-by = "terraform"
    }
  }
}
