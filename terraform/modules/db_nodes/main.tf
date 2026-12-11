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
  subnet_count = length(var.subnet_ids)
  node_ips     = [for i in range(var.node_count) : cidrhost(var.subnet_cidrs[i % local.subnet_count], 10 + i)]
}

resource "aws_instance" "node" {
  count                  = var.node_count
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.instance_type
  subnet_id              = var.subnet_ids[count.index % local.subnet_count]
  private_ip             = local.node_ips[count.index]
  vpc_security_group_ids = [var.security_group_id]
  key_name               = var.key_name
  iam_instance_profile   = "LabInstanceProfile"

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }

  # CRLF from a Windows checkout would break the script on EC2
  user_data = replace(templatefile("${path.module}/user_data.sh.tpl", {
    node_id = count.index + 1
    # syncer format: the other nodes only, as id:ip
    peers           = join(",", [for i, ip in local.node_ips : "${i + 1}:${ip}" if i != count.index])
    schema          = var.schema
    node_id_script  = var.node_id_script
    db_name         = var.db_name
    db_user         = var.db_user
    db_password     = random_password.db.result
    max_connections = var.max_connections
  }), "\r\n", "\n")

  tags = {
    Name = "${var.service_name}-db-${count.index + 1}"
  }

  # a new AMI or schema edit must not replace (and wipe) the nodes; see README to rebuild
  lifecycle {
    ignore_changes = [ami, user_data]
  }
}