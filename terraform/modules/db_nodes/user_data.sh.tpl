#!/bin/bash
set -x
dnf install -y docker
systemctl enable --now docker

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

# sync worker goes here once it's ready, node ${node_id}, peers ${peers}
