output "private_ips" {
  value = local.node_ips
}

output "public_ips" {
  description = "Change every time the lab restarts the instances"
  value       = aws_instance.node[*].public_ip
}

output "instance_ids" {
  value = aws_instance.node[*].id
}

output "db_name" {
  value = var.db_name
}

output "db_user" {
  value = var.db_user
}

output "db_password" {
  value     = random_password.db.result
  sensitive = true
}

output "syncer_log_group" {
  value = var.enable_cloudwatch_logs ? local.log_group_name : null
}