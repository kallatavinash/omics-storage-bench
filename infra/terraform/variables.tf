variable "region" {
  description = "AWS region for the whole stack."
  type        = string
  default     = "us-east-2"
}

variable "name" {
  description = "Prefix for resource names. osb-tf keeps them apart from the hand-built osb-* resources."
  type        = string
  default     = "osb-tf"
}
