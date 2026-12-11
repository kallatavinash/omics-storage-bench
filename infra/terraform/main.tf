# Root module: wires the building blocks together.
# Session 1 builds only the network. Storage, Batch and the head node come next.

module "network" {
  source = "./modules/network"

  name     = var.name
  vpc_cidr = "10.20.0.0/16"
  az_count = 3
}
