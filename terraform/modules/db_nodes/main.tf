data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

resource "random_password" "db" {
  length  = 20
  special = false
}

locals {
  subnet_count   = length(var.subnet_ids)
  node_ips       = [for i in range(var.node_count) : cidrhost(var.subnet_cidrs[i % local.subnet_count], 10 + i)]
  log_group_name = "/${var.service_name}/syncer"
}

# Sync worker logs, including replication_lag lines for the dashboard
resource "aws_cloudwatch_log_group" "syncer" {
  count             = var.enable_cloudwatch_logs ? 1 : 0
  name              = local.log_group_name
  retention_in_days = 7
}

resource "aws_instance" "node" {
  count                  = var.node_count
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.instance_type
  subnet_id              = var.subnet_ids[count.index % local.subnet_count]
  private_ip             = local.node_ips[count.index]
  vpc_security_group_ids = [var.security_group_id]
  key_name               = var.key_name
  iam_instance_profile   = "LabInstanceProfile" # Learner Lab can't create IAM roles; use the provided profile

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }

  # CRLF from a Windows checkout would break the script on EC2
  user_data = replace(templatefile("${path.module}/user_data.sh.tpl", {
    node_id = count.index + 1
    # every other node, as id:ip; a node must not list itself
    peers           = join(",", [for i, ip in local.node_ips : "${i + 1}:${ip}" if i != count.index])
    schema          = var.schema
    node_id_script  = var.node_id_script
    db_name         = var.db_name
    db_user         = var.db_user
    db_password     = random_password.db.result
    max_connections = var.max_connections
    syncer_image    = var.syncer_image
    aws_region      = var.aws_region
    cloudwatch_logs = var.enable_cloudwatch_logs
    log_group       = local.log_group_name
  }), "\r\n", "\n")

  tags = {
    Name = "${var.service_name}-db-${count.index + 1}"
    # Also makes nodes wait for the image push. Updates in place when the image changes;
    # running nodes still need run-syncer.sh to switch to the new image (see README).
    SyncerImageDigest = var.syncer_image_digest
  }

  # the worker's log driver fails to start if the log group doesn't exist yet
  depends_on = [aws_cloudwatch_log_group.syncer]

  lifecycle {
    # a new AMI or schema edit must not replace (and wipe) the nodes; see README to rebuild
    ignore_changes = [ami, user_data]

    precondition {
      condition     = contains(["us-east-1", "us-west-2"], var.aws_region)
      error_message = "Learner Lab only supports us-east-1 and us-west-2."
    }
  }
}