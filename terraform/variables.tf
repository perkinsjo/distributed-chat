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

# your public IP for SSH to the DB nodes, e.g. "1.2.3.4/32" (set in terraform.tfvars, not committed)
variable "my_ip_cidr" {
  type = string
}