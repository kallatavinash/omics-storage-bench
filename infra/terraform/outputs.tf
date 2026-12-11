output "vpc_id" {
  value = module.network.vpc_id
}

output "subnet_ids" {
  value = module.network.subnet_ids
}

output "worker_security_group_id" {
  value = module.network.worker_security_group_id
}
