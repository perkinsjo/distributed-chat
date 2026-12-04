output "db_node_public_ips" {
  value = module.db_nodes.public_ips
}

output "db_node_private_ips" {
  value = module.db_nodes.private_ips
}

output "alb_url" {
  value = "http://${module.alb.alb_dns_name}"
}

output "ecs_cluster_name" {
  value = module.ecs.cluster_name
}

output "ecs_service_name" {
  value = module.ecs.service_name
}