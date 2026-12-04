output "db_node_public_ips" {
  value = module.db_nodes.public_ips
}

output "db_node_private_ips" {
  value = module.db_nodes.private_ips
}