terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0, < 7.0"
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
