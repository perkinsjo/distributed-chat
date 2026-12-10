output "private_ips" {
  value = local.node_ips
}

output "public_ips" {
  value = aws_instance.node[*].public_ip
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