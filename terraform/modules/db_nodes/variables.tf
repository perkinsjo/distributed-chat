variable "service_name" {
  type = string
}

variable "node_count" {
  type = number
}

variable "instance_type" {
  type = string
}

variable "subnet_ids" {
  type = list(string)
}

variable "subnet_cidrs" {
  type = list(string)
}

variable "security_group_id" {
  type = string
}

variable "key_name" {
  type    = string
  default = "vockey"
}

variable "schema" {
  type = string
}

# sets node_info.node_id from NODE_ID on first boot
variable "node_id_script" {
  type = string
}

variable "db_name" {
  type    = string
  default = "chat"
}

variable "db_user" {
  type    = string
  default = "chat"
}

variable "max_connections" {
  type    = number
  default = 200
}