# Learner Lab doesn't allow creating IAM roles, so ECS and EC2 use the existing LabRole
data "aws_iam_role" "lab_role" {
  name = "LabRole"
}

module "network" {
  source         = "./modules/network"
  service_name   = var.service_name
  container_port = var.container_port
  my_ip_cidr     = var.my_ip_cidr
}

module "ecr" {
  source          = "./modules/ecr"
  repository_name = var.ecr_repository_name
}

module "logging" {
  source            = "./modules/logging"
  service_name      = var.service_name
  retention_in_days = var.log_retention_days
}

locals {
  api_dir = "${path.module}/../api"
}

# rebuilds the image whenever any file in api/ changes
resource "docker_image" "api" {
  name = "${module.ecr.repository_url}:latest"

  build {
    context  = local.api_dir
    platform = "linux/amd64"
  }

  triggers = {
    src = sha1(join("", [for f in fileset(local.api_dir, "**") : filesha1("${local.api_dir}/${f}")]))
  }
}

resource "docker_registry_image" "api" {
  name          = docker_image.api.name
  keep_remotely = true
  triggers      = { image_id = docker_image.api.image_id }
}

module "db_nodes" {
  source            = "./modules/db_nodes"
  service_name      = var.service_name
  node_count        = var.db_node_count
  instance_type     = var.db_instance_type
  subnet_ids        = module.network.public_subnet_ids
  subnet_cidrs      = module.network.public_subnet_cidrs
  security_group_id = module.network.db_security_group_id
  schema            = file("${path.module}/../api/schema.sql")
}

module "alb" {
  source            = "./modules/alb"
  service_name      = var.service_name
  container_port    = var.container_port
  vpc_id            = module.network.vpc_id
  subnet_ids        = module.network.public_subnet_ids
  security_group_id = module.network.alb_security_group_id
}