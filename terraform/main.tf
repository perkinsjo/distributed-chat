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