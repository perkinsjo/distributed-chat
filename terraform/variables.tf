variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "service_name" {
  type    = string
  default = "chat"
}

variable "container_port" {
  type    = number
  default = 8080
}

# public IP allowed to SSH into the DB nodes, e.g. "1.2.3.4/32"
variable "my_ip_cidr" {
  type = string
}

variable "ecr_repository_name" {
  type    = string
  default = "chat-api"
}

variable "log_retention_days" {
  type    = number
  default = 3
}

variable "db_node_count" {
  type    = number
  default = 3
}

variable "db_instance_type" {
  type    = string
  default = "t3.small"
}