variable "name" {
  description = "Prefix for resource names."
  type        = string
}

variable "vpc_cidr" {
  description = "Address range for the VPC."
  type        = string
}

variable "az_count" {
  description = "How many availability zones get a public subnet. More zones = more Spot capacity pools."
  type        = number
  default     = 3
}
