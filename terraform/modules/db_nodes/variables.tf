variable "service_name" {
  type = string
}

variable "aws_region" {
  type = string
}

variable "node_count" {
  type = number
}

variable "instance_type" {
  type = string

  # Learner Lab caps instance sizes; adjust the pattern if your lab allows other families
  validation {
    condition     = can(regex("^t(2|3|3a)\\.(nano|micro|small|medium|large)$", var.instance_type))
    error_message = "Use a t2, t3 or t3a instance no larger than large (Learner Lab limit)."
  }
}

variable "subnet_ids" {
  type = list(string)
}

variable "subnet_cidrs" {
  type = list(string)
}

variable "security_group_id" {
  type        = string
  description = "Must allow TCP 5432 between the nodes, or peers can't sync"
}

variable "key_name" {
  type    = string
  default = "vockey" # Learner Lab's built-in key pair
}

variable "schema" {
  type        = string
  description = "Full schema, including node_info, sync_state and the sync triggers"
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

variable "syncer_image" {
  type        = string
  description = "Sync worker image by tag, e.g. <repo_url>:latest"
}

variable "syncer_image_digest" {
  type        = string
  description = "Digest of the pushed worker image; used to make nodes wait for the push"
}

variable "enable_cloudwatch_logs" {
  type    = bool
  default = true
}