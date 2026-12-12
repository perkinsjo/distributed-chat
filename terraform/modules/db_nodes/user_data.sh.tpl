#!/bin/bash
set -x
dnf install -y docker
systemctl enable --now docker   # containers below come back on their own when the lab restarts the instance

mkdir -p /opt/chat
cat > /opt/chat/schema.sql <<'SCHEMA_EOF'
${schema}
SCHEMA_EOF

cat > /opt/chat/02-node-id.sh <<'NODE_ID_EOF'
${node_id_script}
NODE_ID_EOF
chmod 755 /opt/chat/02-node-id.sh

# postgres 18 keeps its data under /var/lib/postgresql/18, so the volume mounts the parent
docker run -d --name postgres --restart always -p 5432:5432 \
  -e POSTGRES_USER=${db_user} \
  -e POSTGRES_PASSWORD=${db_password} \
  -e POSTGRES_DB=${db_name} \
  -e NODE_ID=${node_id} \
  -v pgdata:/var/lib/postgresql \
  -v /opt/chat/schema.sql:/docker-entrypoint-initdb.d/01-schema.sql:ro \
  -v /opt/chat/02-node-id.sh:/docker-entrypoint-initdb.d/02-node-id.sh:ro \
  postgres:18-alpine -c max_connections=${max_connections}

# Pulls the latest worker image and (re)starts the worker. Rerun after pushing a new image:
#   sudo /opt/chat/run-syncer.sh
cat > /opt/chat/run-syncer.sh <<'RUN_EOF'
#!/bin/bash
set -e
aws ecr get-login-password --region ${aws_region} | \
  docker login --username AWS --password-stdin ${split("/", syncer_image)[0]}
docker pull ${syncer_image}
docker rm -f syncer 2>/dev/null || true
# Host network, not the postgres container's: a postgres restart would otherwise leave the
# worker on a dead network. Local DB via the published port at localhost:5432, peers at their private IPs.
# If it starts before Postgres is ready, it exits and --restart brings it back.
docker run -d --name syncer --restart always --network host \
%{ if cloudwatch_logs ~}
  --log-driver awslogs --log-opt awslogs-region=${aws_region} \
  --log-opt awslogs-group=${log_group} --log-opt awslogs-stream=node-${node_id} \
%{ endif ~}
  -e NODE_ID=${node_id} \
  -e PEERS=${peers} \
  -e DB_USER=${db_user} \
  -e DB_PASSWORD=${db_password} \
  -e DB_NAME=${db_name} \
  ${syncer_image}
RUN_EOF
chmod 700 /opt/chat/run-syncer.sh

# Retry for ~10 minutes in case ECR or the network isn't ready yet on first boot
for attempt in $(seq 1 30); do
  /opt/chat/run-syncer.sh && break
  sleep 20
done
