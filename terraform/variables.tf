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

variable "ecs_count" {
  type    = number
  default = 2
}

# API task size, must be a valid Fargate pair (256/512, 512/1024, 1024/2048)
variable "api_cpu" {
  type    = number
  default = 256
}

variable "api_memory" {
  type    = number
  default = 512
}

variable "min_capacity" {
  type    = number
  default = 2
}

variable "max_capacity" {
  type    = number
  default = 4
}

variable "cpu_target" {
  type    = number
  default = 70
}

variable "scale_out_cooldown" {
  type    = number
  default = 60
}

variable "scale_in_cooldown" {
  type    = number
  default = 120
}

variable "gateway_count" {
  type    = number
  default = 1
}

variable "web_port" {
  type    = number
  default = 3000
}

variable "syncer_ecr_repository_name" {
  type    = string
  default = "chat-syncer"
}

# Set false if the lab blocks CloudWatch Logs for EC2; the lag widget is then left off
# the dashboard and worker logs stay on each node (sudo docker logs syncer).
variable "enable_sync_cloudwatch_logs" {
  type    = bool
  default = true
}
