# Learner Lab doesn't allow creating IAM roles, so ECS and EC2 use the existing LabRole
data "aws_iam_role" "lab_role" {
  name = "LabRole"
}

module "network" {
  source         = "./modules/network"
  service_name   = var.service_name
  container_port = var.container_port
  web_port       = var.web_port
  my_ip_cidr     = var.my_ip_cidr
}

module "ecr" {
  source          = "./modules/ecr"
  repository_name = var.ecr_repository_name
}

module "ecr_syncer" {
  source          = "./modules/ecr"
  repository_name = var.syncer_ecr_repository_name
}

module "logging" {
  source            = "./modules/logging"
  service_name      = var.service_name
  retention_in_days = var.log_retention_days
}

locals {
  api_dir    = "${path.module}/../api"
  syncer_dir = "${path.module}/../syncer"

  # only files that go into the image, so docs/tests/scripts edits don't redeploy
  api_build_inputs = concat(
    ["Dockerfile", "go.mod", "go.sum"],
    [for f in fileset(local.api_dir, "**/*.go") : f if !endswith(f, "_test.go")],
  )
  syncer_build_inputs = concat(
    ["Dockerfile", "go.mod", "go.sum"],
    [for f in fileset(local.syncer_dir, "**/*.go") : f if !endswith(f, "_test.go")],
  )

  # CRLF stripped so Windows and macOS/Linux checkouts hash the same
  api_src_hash = sha1(join("", [
    for f in local.api_build_inputs : "${f}:${sha1(replace(file("${local.api_dir}/${f}"), "\r\n", "\n"))}"
  ]))
}

# Built with the Docker CLI (same as a manual `docker build`), because the provider's
# built-in build fails on this directory with a corrupted build context.
resource "terraform_data" "api_build" {
  triggers_replace = local.api_src_hash

  provisioner "local-exec" {
    command = "docker build --platform linux/amd64 -t ${module.ecr.repository_url}:latest ${local.api_dir}"
  }
}

resource "docker_registry_image" "api" {
  name          = "${module.ecr.repository_url}:latest"
  keep_remotely = true
  triggers      = { build = terraform_data.api_build.id }
}

# Sync worker image, built and pushed like the API's. Running nodes don't pick up a new
# image on their own; see "Updating the sync worker" in the README.
resource "docker_image" "syncer" {
  name = "${module.ecr_syncer.repository_url}:latest"

  build {
    context  = local.syncer_dir
    platform = "linux/amd64"
  }

  triggers = {
    src = sha1(join("", [
      for f in local.syncer_build_inputs : "${f}:${sha1(replace(file("${local.syncer_dir}/${f}"), "\r\n", "\n"))}"
    ]))
  }
}

resource "docker_registry_image" "syncer" {
  name          = docker_image.syncer.name
  keep_remotely = true
  triggers      = { image_id = docker_image.syncer.image_id }
}

resource "docker_image" "gateway" {
  name = "${module.ecr.repository_url}:gateway"

  build {
    context    = local.api_dir
    platform   = "linux/amd64"
    build_args = { CMD = "./cmd/gateway" }
  }

  triggers = { src = local.api_src_hash }
}

resource "docker_registry_image" "gateway" {
  name          = docker_image.gateway.name
  keep_remotely = true
  triggers      = { image_id = docker_image.gateway.image_id }
}

module "db_nodes" {
  source            = "./modules/db_nodes"
  service_name      = var.service_name
  aws_region        = var.aws_region
  node_count        = var.db_node_count
  instance_type     = var.db_instance_type
  subnet_ids        = module.network.public_subnet_ids
  subnet_cidrs      = module.network.public_subnet_cidrs
  security_group_id = module.network.db_security_group_id
  schema            = file("${path.module}/../db/schema.sql")
  node_id_script    = file("${path.module}/../db/init/02-node-id.sh")

  syncer_image           = docker_image.syncer.name
  syncer_image_digest    = docker_registry_image.syncer.sha256_digest
  enable_cloudwatch_logs = var.enable_sync_cloudwatch_logs
}

module "alb" {
  source            = "./modules/alb"
  service_name      = var.service_name
  container_port    = var.container_port
  web_port          = var.web_port
  vpc_id            = module.network.vpc_id
  subnet_ids        = module.network.public_subnet_ids
  security_group_id = module.network.alb_security_group_id
}

module "redis" {
  source            = "./modules/redis"
  service_name      = var.service_name
  subnet_ids        = module.network.public_subnet_ids
  security_group_id = module.network.redis_security_group_id
}

locals {
  db_nodes_env = join(",", [
    for i, ip in module.db_nodes.private_ips :
    "${i + 1}=postgres://${module.db_nodes.db_user}:${module.db_nodes.db_password}@${ip}:5432/${module.db_nodes.db_name}?sslmode=disable"
  ])
}

module "ecs" {
  source = "./modules/ecs"

  service_name = var.service_name

  # pinning by digest makes ECS roll out new tasks when the code changes
  image = "${module.ecr.repository_url}@${docker_registry_image.api.sha256_digest}"

  container_port     = var.container_port
  subnet_ids         = module.network.public_subnet_ids
  security_group_ids = [module.network.ecs_security_group_id]
  execution_role_arn = data.aws_iam_role.lab_role.arn
  task_role_arn      = data.aws_iam_role.lab_role.arn
  log_group_name     = module.logging.log_group_name
  ecs_count          = var.ecs_count
  cpu                = tostring(var.api_cpu)
  memory             = tostring(var.api_memory)
  region             = var.aws_region
  target_group_arn   = module.alb.target_group_arn

  environment = {
    PORT               = tostring(var.container_port)
    DB_NODES           = local.db_nodes_env
    DB_MAX_CONNS       = "10"
    DB_ATTEMPT_TIMEOUT = "2s"
    DB_HEALTH_INTERVAL = "2s"
    LOG_LEVEL          = "info"
    REDIS_ADDR         = module.redis.address
  }

  # the listener has to exist before tasks register, and the DB nodes should be up first
  depends_on = [module.alb, module.db_nodes]
}

module "autoscaling" {
  source             = "./modules/autoscaling"
  cluster_name       = module.ecs.cluster_name
  service_name       = module.ecs.service_name
  min_capacity       = var.min_capacity
  max_capacity       = var.max_capacity
  cpu_target         = var.cpu_target
  scale_out_cooldown = var.scale_out_cooldown
  scale_in_cooldown  = var.scale_in_cooldown
}

module "gateway" {
  source = "./modules/ecs"

  service_name = "${var.service_name}-gateway"
  image        = "${module.ecr.repository_url}@${docker_registry_image.gateway.sha256_digest}"

  container_port     = var.container_port
  subnet_ids         = module.network.public_subnet_ids
  security_group_ids = [module.network.ecs_security_group_id]
  execution_role_arn = data.aws_iam_role.lab_role.arn
  task_role_arn      = data.aws_iam_role.lab_role.arn
  log_group_name     = module.logging.log_group_name
  ecs_count          = var.gateway_count
  region             = var.aws_region
  target_group_arn   = module.alb.gateway_target_group_arn

  environment = {
    PORT               = tostring(var.container_port)
    DB_NODES           = local.db_nodes_env
    DB_ATTEMPT_TIMEOUT = "2s"
    DB_HEALTH_INTERVAL = "2s"
    REDIS_ADDR         = module.redis.address
  }

  depends_on = [module.alb, module.db_nodes, module.redis]
}

module "ecr_web" {
  source          = "./modules/ecr"
  repository_name = "${var.service_name}-web"
}

locals {
  web_dir = "${path.module}/../web"

  web_build_inputs = concat(
    ["Dockerfile", "package.json", "package-lock.json", "next.config.ts", "tsconfig.json"],
    [for f in fileset(local.web_dir, "src/**/*.{ts,tsx,css}") : f],
  )

  web_src_hash = sha1(join("", [
    for f in local.web_build_inputs : "${f}:${sha1(replace(file("${local.web_dir}/${f}"), "\r\n", "\n"))}"
  ]))

  ws_url = "ws://${module.alb.alb_dns_name}/ws"
}

resource "docker_image" "web" {
  name = "${module.ecr_web.repository_url}:latest"

  build {
    context    = local.web_dir
    dockerfile = abspath("${local.web_dir}/Dockerfile")
    builder    = "default"
    platform   = "linux/amd64"
    build_args = { NEXT_PUBLIC_WS_URL = local.ws_url }
  }

  triggers = { src = local.web_src_hash, ws_url = local.ws_url }
}

resource "docker_registry_image" "web" {
  name          = docker_image.web.name
  keep_remotely = true
  triggers      = { image_id = docker_image.web.image_id }
}

module "web" {
  source = "./modules/ecs"

  service_name = "${var.service_name}-web"
  image        = "${module.ecr_web.repository_url}@${docker_registry_image.web.sha256_digest}"

  container_port     = var.web_port
  subnet_ids         = module.network.public_subnet_ids
  security_group_ids = [module.network.ecs_security_group_id]
  execution_role_arn = data.aws_iam_role.lab_role.arn
  task_role_arn      = data.aws_iam_role.lab_role.arn
  log_group_name     = module.logging.log_group_name
  ecs_count          = 1
  cpu                = "512"
  memory             = "1024"
  region             = var.aws_region
  target_group_arn   = module.alb.web_target_group_arn

  environment = {
    API_URL = "http://${module.alb.alb_dns_name}"
  }

  depends_on = [module.alb]
}
