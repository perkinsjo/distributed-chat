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

output "dashboard_url" {
  value = "https://${var.aws_region}.console.aws.amazon.com/cloudwatch/home?region=${var.aws_region}#dashboards:name=${aws_cloudwatch_dashboard.main.dashboard_name}"
}

output "ws_url" {
  value = local.ws_url
}

output "web_url" {
  value = "http://${module.alb.alb_dns_name}:${var.web_port}"
}

output "syncer_log_group" {
  value = module.db_nodes.syncer_log_group
}
